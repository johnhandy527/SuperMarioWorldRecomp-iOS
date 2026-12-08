#define _POSIX_C_SOURCE 200809L
#include "SMWPCMCaptureSink.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

struct SMWPCMCaptureSink {
  FILE *file;
  int16_t *ring;
  size_t capacity_frames;
  uint16_t channels;
  uint32_t sample_rate;
  atomic_uint_fast64_t write_frame;
  atomic_uint_fast64_t read_frame;
  atomic_uint_fast64_t frames_written;
  atomic_uint_fast64_t frames_dropped;
  atomic_uint_fast64_t io_errors;
  atomic_int stopping;
  pthread_t worker;
  int worker_started;
};

static void put_u16le(uint8_t *p, uint16_t v) {
  p[0] = (uint8_t)(v & 0xffu);
  p[1] = (uint8_t)(v >> 8);
}

static void put_u32le(uint8_t *p, uint32_t v) {
  p[0] = (uint8_t)(v & 0xffu);
  p[1] = (uint8_t)((v >> 8) & 0xffu);
  p[2] = (uint8_t)((v >> 16) & 0xffu);
  p[3] = (uint8_t)(v >> 24);
}

static int write_wav_header(FILE *file, uint32_t sample_rate,
                            uint16_t channels, uint32_t data_bytes) {
  uint8_t header[44] = {0};
  const uint16_t bits_per_sample = 16;
  const uint32_t byte_rate = sample_rate * channels * (bits_per_sample / 8u);
  const uint16_t block_align = (uint16_t)(channels * (bits_per_sample / 8u));
  memcpy(header + 0, "RIFF", 4);
  put_u32le(header + 4, 36u + data_bytes);
  memcpy(header + 8, "WAVEfmt ", 8);
  put_u32le(header + 16, 16);
  put_u16le(header + 20, 1);
  put_u16le(header + 22, channels);
  put_u32le(header + 24, sample_rate);
  put_u32le(header + 28, byte_rate);
  put_u16le(header + 32, block_align);
  put_u16le(header + 34, bits_per_sample);
  memcpy(header + 36, "data", 4);
  put_u32le(header + 40, data_bytes);
  if (fseek(file, 0, SEEK_SET) != 0) return 0;
  return fwrite(header, sizeof(header), 1, file) == 1;
}

static void *writer_main(void *opaque) {
  SMWPCMCaptureSink *sink = (SMWPCMCaptureSink *)opaque;
  const struct timespec idle = {0, 1000000};
  for (;;) {
    uint64_t read_frame = atomic_load_explicit(&sink->read_frame, memory_order_relaxed);
    uint64_t write_frame = atomic_load_explicit(&sink->write_frame, memory_order_acquire);
    if (read_frame == write_frame) {
      if (atomic_load_explicit(&sink->stopping, memory_order_acquire)) break;
      nanosleep(&idle, NULL);
      continue;
    }
    uint64_t available = write_frame - read_frame;
    size_t offset = (size_t)(read_frame % sink->capacity_frames);
    size_t contiguous = sink->capacity_frames - offset;
    if ((uint64_t)contiguous > available) contiguous = (size_t)available;
    size_t samples = contiguous * sink->channels;
    if (fwrite(sink->ring + offset * sink->channels,
               sizeof(int16_t), samples, sink->file) != samples) {
      atomic_fetch_add_explicit(&sink->io_errors, 1, memory_order_relaxed);
    } else {
      atomic_fetch_add_explicit(&sink->frames_written, contiguous, memory_order_relaxed);
    }
    atomic_store_explicit(&sink->read_frame, read_frame + contiguous, memory_order_release);
  }
  return NULL;
}

SMWPCMCaptureSink *SMWPCMCaptureSinkOpen(const char *path,
                                         uint32_t sample_rate,
                                         uint16_t channels,
                                         size_t capacity_frames) {
  if (!path || !path[0] || sample_rate == 0 || channels == 0 ||
      channels > 8 || capacity_frames < 2 ||
      capacity_frames > SIZE_MAX / channels / sizeof(int16_t)) return NULL;
  SMWPCMCaptureSink *sink = (SMWPCMCaptureSink *)calloc(1, sizeof(*sink));
  if (!sink) return NULL;
  sink->capacity_frames = capacity_frames;
  sink->channels = channels;
  sink->sample_rate = sample_rate;
  atomic_init(&sink->write_frame, 0);
  atomic_init(&sink->read_frame, 0);
  atomic_init(&sink->frames_written, 0);
  atomic_init(&sink->frames_dropped, 0);
  atomic_init(&sink->io_errors, 0);
  atomic_init(&sink->stopping, 0);
  sink->ring = (int16_t *)malloc(capacity_frames * channels * sizeof(int16_t));
  sink->file = fopen(path, "wb+");
  if (!sink->ring || !sink->file ||
      !write_wav_header(sink->file, sample_rate, channels, 0) ||
      pthread_create(&sink->worker, NULL, writer_main, sink) != 0) {
    if (sink->file) fclose(sink->file);
    free(sink->ring);
    free(sink);
    return NULL;
  }
  sink->worker_started = 1;
  return sink;
}

int SMWPCMCaptureSinkPushS16(SMWPCMCaptureSink *sink,
                             const int16_t *interleaved,
                             size_t frame_count) {
  if (!sink || !interleaved || frame_count == 0 ||
      atomic_load_explicit(&sink->stopping, memory_order_relaxed)) return 0;
  uint64_t write_frame = atomic_load_explicit(&sink->write_frame, memory_order_relaxed);
  uint64_t read_frame = atomic_load_explicit(&sink->read_frame, memory_order_acquire);
  uint64_t used = write_frame - read_frame;
  if (frame_count > sink->capacity_frames - (size_t)used) {
    atomic_fetch_add_explicit(&sink->frames_dropped, frame_count, memory_order_relaxed);
    return 0;
  }
  size_t offset = (size_t)(write_frame % sink->capacity_frames);
  size_t first = sink->capacity_frames - offset;
  if (first > frame_count) first = frame_count;
  memcpy(sink->ring + offset * sink->channels, interleaved,
         first * sink->channels * sizeof(int16_t));
  if (first < frame_count) {
    memcpy(sink->ring, interleaved + first * sink->channels,
           (frame_count - first) * sink->channels * sizeof(int16_t));
  }
  atomic_store_explicit(&sink->write_frame, write_frame + frame_count, memory_order_release);
  return 1;
}

void SMWPCMCaptureSinkClose(SMWPCMCaptureSink *sink,
                            SMWPCMCaptureStats *stats) {
  if (!sink) return;
  atomic_store_explicit(&sink->stopping, 1, memory_order_release);
  if (sink->worker_started) pthread_join(sink->worker, NULL);
  uint64_t frames = atomic_load_explicit(&sink->frames_written, memory_order_relaxed);
  uint64_t bytes64 = frames * sink->channels * sizeof(int16_t);
  if (bytes64 > UINT32_MAX ||
      !write_wav_header(sink->file, sink->sample_rate, sink->channels,
                        bytes64 <= UINT32_MAX ? (uint32_t)bytes64 : 0) ||
      fflush(sink->file) != 0) {
    atomic_fetch_add_explicit(&sink->io_errors, 1, memory_order_relaxed);
  }
  if (stats) {
    stats->frames_written = frames;
    stats->frames_dropped = atomic_load_explicit(&sink->frames_dropped, memory_order_relaxed);
    stats->io_errors = atomic_load_explicit(&sink->io_errors, memory_order_relaxed);
  }
  fclose(sink->file);
  free(sink->ring);
  free(sink);
}

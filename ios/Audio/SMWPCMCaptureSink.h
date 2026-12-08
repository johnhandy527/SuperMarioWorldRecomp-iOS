#ifndef SMW_PCM_CAPTURE_SINK_H
#define SMW_PCM_CAPTURE_SINK_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SMWPCMCaptureSink SMWPCMCaptureSink;

typedef struct SMWPCMCaptureStats {
  uint64_t frames_written;
  uint64_t frames_dropped;
  uint64_t io_errors;
} SMWPCMCaptureStats;

/* Creates a WAV capture sink. File I/O is performed on a worker thread. */
SMWPCMCaptureSink *SMWPCMCaptureSinkOpen(const char *path,
                                         uint32_t sample_rate,
                                         uint16_t channels,
                                         size_t capacity_frames);

/* Single-producer real-time callback: copies a complete interleaved S16 block.
 * Returns 1 when queued, 0 when the bounded queue is full or closing. */
int SMWPCMCaptureSinkPushS16(SMWPCMCaptureSink *sink,
                             const int16_t *interleaved,
                             size_t frame_count);

/* Stops the worker, finalizes the WAV header, and frees the sink. */
void SMWPCMCaptureSinkClose(SMWPCMCaptureSink *sink,
                            SMWPCMCaptureStats *stats);

#ifdef __cplusplus
}
#endif

#endif

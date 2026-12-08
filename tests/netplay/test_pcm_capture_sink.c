#include "SMWPCMCaptureSink.h"

#include <stdint.h>
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
  if (argc != 2) {
    fprintf(stderr, "usage: %s output.wav\n", argv[0]);
    return 2;
  }
  SMWPCMCaptureSink *sink = SMWPCMCaptureSinkOpen(argv[1], 48000, 2, 64);
  if (!sink) return 3;
  int16_t samples[16] = {
      0, 100, 1, 101, 2, 102, 3, 103,
      4, 104, 5, 105, 6, 106, 7, 107};
  if (!SMWPCMCaptureSinkPushS16(sink, samples, 8)) {
    SMWPCMCaptureSinkClose(sink, NULL);
    return 4;
  }
  SMWPCMCaptureStats stats = {0};
  SMWPCMCaptureSinkClose(sink, &stats);
  if (stats.frames_written != 8 || stats.frames_dropped != 0 ||
      stats.io_errors != 0) {
    fprintf(stderr, "unexpected stats: written=%llu dropped=%llu errors=%llu\n",
            (unsigned long long)stats.frames_written,
            (unsigned long long)stats.frames_dropped,
            (unsigned long long)stats.io_errors);
    return 5;
  }
  return 0;
}

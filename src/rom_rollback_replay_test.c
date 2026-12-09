/* ROM-backed rollback replay test. Built only with SMW_ROM_ROLLBACK_REPLAY_TEST.
 * The ROM remains a caller-owned local file and is never copied into the repo. */
#if defined(SMW_ROM_ROLLBACK_REPLAY_TEST)
#include "common_rtl.h"
#include "desktop/host_engine.h"
#include "mods/coop/coop_runtime.h"
#include "netplay/snes_state_digest.h"
#include "rom_identity.h"
#include "runner_input.h"
#include "snes/ppu.h"
#include "snesrecomp_rom_identity.h"
#include "ios/smw_ios_game.h"
#include "smw_renderer.h"
#include "smw_rtl.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if !defined(SNESRECOMP_NET_ROLLBACK)
#error "ROM-backed rollback replay test requires SNESRECOMP_NET_ROLLBACK"
#endif

extern const RtlGameInfo kSmwGameInfo;
extern void SmwRendererInstallHooks(void);

enum {
  CHECKPOINT_TICK = 32,
  REPLAY_FRAME_COUNT = 16,
  LATE_INPUT_A = 3,
  LATE_INPUT_B = 6,
  LATE_INPUT_C = 11
};

static const uint16_t kPlayer1Inputs[REPLAY_FRAME_COUNT] = {
  0x0088, 0x0008, 0x0080, 0x0000, 0x0003, 0x0001, 0x0088, 0x0008,
  0x0080, 0x0003, 0x0000, 0x0088, 0x0001, 0x0008, 0x0080, 0x0003
};
static const uint16_t kPlayer2Inputs[REPLAY_FRAME_COUNT] = {
  0x0003, 0x0001, 0x0000, 0x0088, 0x0008, 0x0080, 0x0003, 0x0000,
  0x0001, 0x0088, 0x0008, 0x0080, 0x0003, 0x0001, 0x0000, 0x0088
};

static uint8_t *read_rom(const char *path, size_t *out_size) {
  FILE *file = fopen(path, "rb");
  long length;
  uint8_t *bytes;
  if (!file) {
    fprintf(stderr, "cannot open ROM: %s\n", path);
    return NULL;
  }
  if (fseek(file, 0, SEEK_END) || (length = ftell(file)) <= 0 ||
      fseek(file, 0, SEEK_SET)) {
    fclose(file);
    fprintf(stderr, "cannot determine ROM size: %s\n", path);
    return NULL;
  }
  bytes = (uint8_t *)malloc((size_t)length);
  if (!bytes || fread(bytes, 1, (size_t)length, file) != (size_t)length) {
    free(bytes);
    fclose(file);
    fprintf(stderr, "cannot read ROM: %s\n", path);
    return NULL;
  }
  fclose(file);
  *out_size = (size_t)length;
  return bytes;
}

static int same_parts(const SnesStateDigestParts *a,
                      const SnesStateDigestParts *b) {
  return a->cpu == b->cpu && a->wram == b->wram &&
      a->apu == b->apu && a->ppu == b->ppu &&
      a->dma == b->dma && a->cart == b->cart &&
      a->master == b->master;
}

static void print_parts(const char *label, const SnesStateDigestParts *p) {
  printf("%s master=%08x cpu=%08x wram=%08x apu=%08x "
         "ppu=%08x dma=%08x cart=%08x\n",
         label, p->master, p->cpu, p->wram, p->apu, p->ppu, p->dma, p->cart);
}

static int run_tick(uint32_t tick, uint16_t p1, uint16_t p2) {
  uint32_t word = SnesInputPackSeat(p1, 0) |
      SnesInputPackSeat(p2, 1) | (3u << 30);
  if (!smw_ios_rom_replay_test_frame(word, tick)) {
    fprintf(stderr, "generated SMW frame %u was not admitted\n", tick);
    return 0;
  }
  return 1;
}

static int run_replay_window(int predict_missing_remote_inputs) {
  for (uint32_t i = 0; i < REPLAY_FRAME_COUNT; ++i) {
    uint16_t p1 = kPlayer1Inputs[i];
    uint16_t p2 = kPlayer2Inputs[i];
    if (predict_missing_remote_inputs &&
        (i == LATE_INPUT_A || i == LATE_INPUT_B || i == LATE_INPUT_C))
      p2 = 0; /* The remote seat was predicted neutral until its packet arrived. */
    if (!run_tick(CHECKPOINT_TICK + i, p1, p2))
      return 0;
  }
  return 1;
}

int smw_rom_rollback_replay_test_main(int argc, char **argv) {
  size_t rom_size = 0, snapshot_capacity, snapshot_size;
  uint8_t *rom = NULL, *snapshot = NULL;
  SnesRomFacts facts = {0};
  char explanation[512] = {0};
  Snes *machine;
  SnesStateDigestParts reference, predicted, corrected, repeated;
  int result = 1;

  if (argc != 2) {
    fprintf(stderr, "usage: SuperMarioWorldSNESRecomp <path-to-authorized-smw-rom>\n");
    return 2;
  }
  rom = read_rom(argv[1], &rom_size);
  if (!rom) goto done;
  if (snes_rom_identity_check_image(rom, rom_size, NULL, 0,
          SNESRECOMP_ROM_EXPECTED_SHA256, "Super Mario World", NULL,
          &facts, explanation, sizeof(explanation)) != kSnesRom_Ok) {
    fprintf(stderr, "ROM identity rejected: %s\n",
            explanation[0] ? explanation : "unsupported image");
    goto done;
  }
  /* Every delayed packet must replace a non-neutral prediction; otherwise
   * the harness would claim multiple corrections while exercising fewer. */
  if (!kPlayer2Inputs[LATE_INPUT_A] || !kPlayer2Inputs[LATE_INPUT_B] ||
      !kPlayer2Inputs[LATE_INPUT_C]) {
    fprintf(stderr, "late remote-input test frames must all be non-neutral\n");
    goto done;
  }

  /* Boot the real generated guest and production title descriptor. The
   * test-only selector bypasses only the interactive player-count menu. */
  SmwCoopEnable(true);
  machine = snesrecomp_host_engine_boot(&kSmwGameInfo, argv[1], rom,
                                        (uint32_t)rom_size);
  if (!machine) {
    fprintf(stderr, "SnesInit failed while booting the verified ROM\n");
    goto done;
  }
  SmwRendererInstallHooks();
  if (!SmwCoopInstallHooks() || !SmwCoopTestSelectTwoPlayers() ||
      !SmwCoopRollbackReady()) {
    fprintf(stderr, "could not initialize the native two-player rollback state\n");
    goto done;
  }
  SmwRendererResetScene();
  RtlEnableExtendedFrameTiming();
  (void)PpuSetPixelsRequested(false);

  /* Advance the actual generated game to a deterministic checkpoint. */
  for (uint32_t tick = 0; tick < CHECKPOINT_TICK; ++tick)
    if (!run_tick(tick, 0, 0)) goto done;

  snapshot_capacity = RtlRollbackSnapshotBound();
  snapshot = (uint8_t *)malloc(snapshot_capacity);
  if (!snapshot) {
    fprintf(stderr, "could not allocate %zu-byte rollback snapshot\n",
            snapshot_capacity);
    goto done;
  }
  snapshot_size = RtlRollbackSaveToMemory(snapshot, snapshot_capacity);
  if (!snapshot_size) {
    fprintf(stderr, "framework refused to serialize the rollback checkpoint\n");
    goto done;
  }

  /* Oracle: run a 16-frame two-player input history with all remote inputs. */
  if (!run_replay_window(0)) goto done;
  snes_state_digest_parts(&reference);

  /* Simulate prediction: three delayed remote packets are initially neutral. */
  if (!RtlRollbackLoadFromMemory(snapshot, snapshot_size)) {
    fprintf(stderr, "could not restore checkpoint for prediction branch\n");
    goto done;
  }
  if (!run_replay_window(1)) goto done;
  snes_state_digest_parts(&predicted);
  if (same_parts(&predicted, &reference)) {
    fprintf(stderr, "late remote inputs did not alter any generated-game digest partition\n");
    print_parts("reference", &reference);
    print_parts("predicted", &predicted);
    goto done;
  }

  /* Correction: restore the exact checkpoint and replay every frame with the
   * authoritative two-seat input history through the production iOS rollback
   * frame callback, including the generated SMW raster/IRQ pass. */
  if (!RtlRollbackLoadFromMemory(snapshot, snapshot_size)) {
    fprintf(stderr, "could not restore checkpoint for corrected replay\n");
    goto done;
  }
  if (!run_replay_window(0)) goto done;
  snes_state_digest_parts(&corrected);
  if (!same_parts(&reference, &corrected)) {
    uint32_t first = snes_state_digest_first_diff(&reference, &corrected);
    fprintf(stderr, "corrected replay diverged in %s partition\n",
            snes_state_digest_part_name(first));
    print_parts("reference", &reference);
    print_parts("corrected", &corrected);
    goto done;
  }

  /* Repeat the restore/replay cycle to catch stale globals or one-shot state
   * that can make the first correction pass while later rollbacks diverge. */
  if (!RtlRollbackLoadFromMemory(snapshot, snapshot_size)) {
    fprintf(stderr, "could not restore checkpoint for repeated replay\n");
    goto done;
  }
  if (!run_replay_window(0)) goto done;
  snes_state_digest_parts(&repeated);
  if (!same_parts(&reference, &repeated)) {
    uint32_t first = snes_state_digest_first_diff(&reference, &repeated);
    fprintf(stderr, "repeated corrected replay diverged in %s partition\n",
            snes_state_digest_part_name(first));
    print_parts("reference", &reference);
    print_parts("repeated", &repeated);
    goto done;
  }

  print_parts("reference", &reference);
  print_parts("predicted", &predicted);
  print_parts("corrected", &corrected);
  print_parts("repeated", &repeated);
  printf("ROM-backed generated-frame rollback replay: PASS "
         "(checkpoint=%u, replay_frames=%u, delayed_inputs=3, "
         "snapshot=%zu bytes, all seven digest partitions match twice)\n",
         CHECKPOINT_TICK, REPLAY_FRAME_COUNT, snapshot_size);
  result = 0;

done:
  free(snapshot);
  free(rom);
  return result;
}

#endif /* SMW_ROM_ROLLBACK_REPLAY_TEST */

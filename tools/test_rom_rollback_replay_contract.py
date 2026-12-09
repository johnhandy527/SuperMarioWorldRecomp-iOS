#!/usr/bin/env python3
"""Guard the opt-in generated-ROM rollback test and its local-only ROM flow."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    p = ROOT / path
    if not p.is_file():
        raise SystemExit(f"missing ROM replay test source: {path}")
    return p.read_text(encoding="utf-8")


def require(text, token, where):
    if token not in text:
        raise SystemExit(f"{where}: missing {token!r}")


def main():
    harness = read("src/rom_rollback_replay_test.c")
    ios = read("src/ios/smw_ios_game.c")
    coop = read("src/mods/coop/coop_runtime.c")
    main_source = read("src/main.c")
    cmake = read("CMakeLists.txt")
    runner = read("tools/run_rom_rollback_replay_test.py")

    require(harness, "snesrecomp_host_engine_boot(&kSmwGameInfo",
            "ROM test boot")
    require(harness, "snes_rom_identity_check_image",
            "ROM identity gate")
    require(harness, "SmwCoopTestSelectTwoPlayers()",
            "native two-player roster setup")
    require(harness, "RtlRollbackSaveToMemory",
            "framework rollback snapshot capture")
    require(harness, "RtlRollbackLoadFromMemory",
            "framework transactional rollback restore")
    require(harness, "smw_ios_rom_replay_test_frame",
            "production iOS rollback callback execution")
    require(harness, "REPLAY_FRAME_COUNT = 16",
            "multi-frame generated-game replay window")
    require(harness, "LATE_INPUT_A",
            "first delayed remote input prediction")
    require(harness, "LATE_INPUT_B",
            "second delayed remote input prediction")
    require(harness, "LATE_INPUT_C",
            "third delayed remote input prediction")
    require(harness, "LATE_INPUT_A = 3",
            "first delayed frame has a non-neutral authoritative input")
    require(harness, "LATE_INPUT_B = 6",
            "second delayed frame has a non-neutral authoritative input")
    require(harness, "!kPlayer2Inputs[LATE_INPUT_A]",
            "runtime guard rejects neutral first correction")
    require(harness, "!kPlayer2Inputs[LATE_INPUT_B]",
            "runtime guard rejects neutral second correction")
    require(harness, "!kPlayer2Inputs[LATE_INPUT_C]",
            "runtime guard rejects neutral third correction")
    require(harness, "run_replay_window(1)",
            "predicted remote-input replay")
    require(harness, "same_parts(&predicted, &reference)",
            "prediction must diverge across digest partitions")
    require(harness, "same_parts(&reference, &corrected)",
            "all-partition corrected-input comparison")
    require(harness, "same_parts(&reference, &repeated)",
            "repeat rollback/replay must remain deterministic")
    require(harness, "snes_state_digest_parts",
            "full generated-game digest capture")
    for partition in ("cpu", "wram", "apu", "ppu", "dma", "cart", "master"):
        require(harness, f"a->{partition} == b->{partition}",
                f"{partition.upper()} state-digest partition comparison")
    require(harness, "snes_state_digest_first_diff",
            "first divergent state-digest partition reporting")
    require(harness, "snes_state_digest_part_name",
            "named state-digest divergence reporting")
    require(harness, "#if defined(SMW_ROM_ROLLBACK_REPLAY_TEST)",
            "opt-in harness compilation")

    require(ios, "smw_ios_execute_rollback_frame",
            "shared production rollback frame helper")
    require(ios, "smw_ios_complete_raster_frame(true)",
            "real SMW raster/IRQ pass during replay")
    require(coop, "SmwCoopTestSelectTwoPlayers",
            "test-only native co-op roster selection")
    require(main_source, "smw_rom_rollback_replay_test_main",
            "test executable entry point")
    require(cmake, "src/rom_rollback_replay_test.c",
            "harness linked with generated title")
    require(cmake, "option(SMW_ROM_ROLLBACK_REPLAY_TEST",
            "opt-in CMake test build switch")
    require(cmake, "SMW_ROM_ROLLBACK_REPLAY_TEST=1",
            "test build compile definition")
    require(runner, "--define=-DSMW_ROM_ROLLBACK_REPLAY_TEST=1",
            "runner builds the opt-in executable")
    require(runner, "TemporaryDirectory",
            "runtime saves isolated from user data")

    print("ROM rollback replay contract: verified real ROM boot, two-player "
          "generated guest, multi-frame delayed-input prediction, snapshot "
          "restore, production replay callback, repeated replay and all "
          "seven state-digest partitions")


if __name__ == "__main__":
    main()

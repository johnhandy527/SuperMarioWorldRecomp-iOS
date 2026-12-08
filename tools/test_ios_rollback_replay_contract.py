#!/usr/bin/env python3
"""Pin the production SMW -> RtlRunFrame -> rollback replay call chain."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

def source(path):
    file = ROOT / path
    if not file.is_file():
        raise SystemExit(f"missing rollback integration source: {path}")
    return file.read_text(encoding="utf-8")

def require(text, fragment, where):
    if fragment not in text:
        raise SystemExit(f"{where}: missing required integration: {fragment}")

def main():
    ios = source("src/ios/smw_ios_game.c")
    title = source("src/smw_cpu_infra.c")
    frame = source("src/smw_rtl.c")
    rtl = source("snesrecomp/runner/src/common_rtl.c")
    rollback = source("snesrecomp/runner/src/netplay/snes_netplay_rb.c")

    # The rollback host must call the same SMW frame-admission API as live play,
    # then execute the shared raster/IRQ half with pixel output disabled.
    require(ios, "snes_netplay_rb_set_replay_frame(smw_ios_rollback_frame)",
            "iOS callback registration")
    require(ios, "SmwRunHostFrame(input_word)",
            "iOS rollback callback")
    require(ios, "smw_ios_complete_raster_frame(true)",
            "iOS rollback callback raster completion")
    require(ios, "PpuSetPixelsRequested(false)",
            "iOS rollback presentation suppression")
    require(ios, "SmwSetRollbackReplay(true)",
            "iOS rollback recorder suppression")
    require(ios, "SmwSetRollbackReplay(false)",
            "iOS rollback recorder guard reset")
    require(ios, "smw_falcon_presentation_prepare_ppu(g_ppu)",
            "shared iOS raster preparation")
    require(ios, "g_rtl_game_info->draw_ppu_frame()",
            "shared iOS generated raster callback")
    require(ios, "smw_ios_complete_raster_frame(false)",
            "live iOS raster completion")
    require(ios, "SmwRunHostFrame(network_word)",
            "live iOS netplay frame admission")
    require(ios, "SmwRunHostFrame(word)",
            "live iOS offline frame admission")

    # Pin the title's actual generated guest driver and simulation bracket.
    require(title, ".run_frame = &RunOneFrameOfGame",
            "SMW RtlGameInfo guest frame binding")
    require(title, ".draw_ppu_frame = &SmwDrawPpuFrame",
            "SMW RtlGameInfo raster binding")
    require(title, ".frame_end = SmwFrameEnd",
            "SMW replay-aware frame-end binding")
    require(title, "if(!s_smw_rollback_replay && !SnesReplaySessionBegin(inputs))",
            "SMW replay-safe frame begin")
    require(title, "if(!s_smw_rollback_replay) SnesReplaySessionEnd();",
            "SMW replay-safe frame end")
    require(frame, "SmwCoopSimulationBegin();",
            "generated SMW frame simulation begin")
    require(frame, "SmwCoopSimulationEnd();",
            "generated SMW frame simulation end")

    # Pin the framework bridge: callback input -> RtlRunFrame -> game driver;
    # rollback resimulation calls the registered callback, not a fake driver.
    require(title, "(void)RtlRunFrame(inputs);",
            "SMW frame-admission wrapper")
    require(title, "return s_smw_frame_admitted;",
            "SMW frame-admission result")
    require(title, "s_smw_frame_admitted = true;",
            "SMW frame-begin admission")
    require(title, "if(SmwCoopHostFrame(*inputs))",
            "SMW co-op input admission")
    require(rtl, "g_rtl_game_info->run_frame();",
            "RtlRunFrame generated guest dispatch")
    require(rollback, "s_replay_frame(rb_run_frame_inputs(), tick)",
            "rollback corrected-input callback dispatch")

    print("iOS rollback replay contract: corrected pad rows reach RtlRunFrame, "
          "RunOneFrameOfGame and the shared SMW raster/IRQ pass")

if __name__ == "__main__":
    main()

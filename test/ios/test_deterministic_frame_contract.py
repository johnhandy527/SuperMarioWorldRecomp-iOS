"""Deterministic iOS simulation-clock and suspension contract checks."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
GAME = ROOT / "src/ios/smw_ios_game.c"
VIEW = ROOT / "ios/App/SMWGameViewController.m"
HOST = ROOT / "snesrecomp/runner/src/ios/ios_host.c"
INPUT = ROOT / "src/ios/smw_ios_input.h"


class IOSFrameClockContractTests(unittest.TestCase):
    def test_live_and_rollback_share_the_same_raster_boundary(self):
        source = GAME.read_text(encoding="utf-8")
        self.assertIn("uint32_t simulation_tick;", source)
        self.assertIn("static void smw_ios_complete_raster_frame(uint32_t frame)", source)
        self.assertIn("smw_game_runtime_begin_sim_frame(frame);", source)
        self.assertIn("smw_game_runtime_end_sim_frame(NULL, frame);", source)
        self.assertIn("smw_game_runtime_after_frame();", source)
        self.assertIn("smw_ios_raster_pass(tick);", source)
        self.assertNotIn("(void)tick;", source)
        rollback = source.split("static void smw_ios_rollback_frame", 1)[1].split("#endif", 1)[0]
        self.assertNotIn("smw_game_runtime_end_sim_frame", rollback)
        self.assertNotIn("smw_game_runtime_after_frame", rollback)
        self.assertIn("smw_game_runtime_end_sim_frame(NULL, frame);", source)
        self.assertIn("smw_game_runtime_after_frame();", source)
        self.assertIn("frame = snes_netplay_sim_tick();", source)
        self.assertIn("smw_ios_complete_raster_frame(frame);", source)

    def test_stalled_frames_do_not_consume_a_tick(self):
        source = GAME.read_text(encoding="utf-8")
        admit = source.index("if (!snes_netplay_poll_admit())")
        stall = source.index("return SNES_IOS_FRAME_STALLED;", admit)
        complete = source.index("smw_ios_complete_raster_frame(frame);", admit)
        self.assertLess(stall, complete)
        offline = source.index("if (!SmwRunHostFrame(word))")
        offline_stall = source.index("return SNES_IOS_FRAME_STALLED;", offline)
        offline_complete = source.index("smw_ios_complete_raster_frame(frame);", offline)
        self.assertLess(offline_stall, offline_complete)
        self.assertIn("ctx->simulation_tick = frame + 1u;", source)

    def test_host_counts_only_advanced_frames_while_active(self):
        source = HOST.read_text(encoding="utf-8")
        self.assertIn("if (s->active)", source)
        self.assertIn("if (result == SNES_IOS_FRAME_ADVANCED) ++s->simulation_frames;", source)
        self.assertIn("if (s->active == active) return;", source)

    def test_suspension_stops_ticks_and_clears_held_inputs(self):
        source = VIEW.read_text(encoding="utf-8")
        suspend = source.split("- (void)hostDidSuspend", 1)[1].split("- (void)hostWillResume", 1)[0]
        resume = source.split("- (void)hostWillResume", 1)[1].split("- (void)setStatus", 1)[0]
        self.assertIn("snesrecomp_ios_host_set_active(&_host, 0)", suspend)
        self.assertIn("smw_ios_game_set_touch_input(0, 0)", suspend)
        self.assertIn("smw_ios_game_set_touch_input(1, 0)", suspend)
        self.assertIn("smw_ios_game_set_controller_input(player.unsignedIntValue, 0)", suspend)
        self.assertIn("snesrecomp_ios_host_set_active(&_host, 1)", resume)

    def test_native_input_routes_touch_and_controllers_to_both_seats(self):
        game = GAME.read_text(encoding="utf-8")
        view = VIEW.read_text(encoding="utf-8")
        self.assertIn("player1 |= g_smw_ios_touch_input[0] | g_smw_ios_controller_input[0];", game)
        self.assertIn("player2 |= g_smw_ios_touch_input[1] | g_smw_ios_controller_input[1];", game)
        self.assertIn("smw_ios_game_set_touch_input(self.touchPlayer, self.touchInput);", view)
        self.assertIn("smw_ios_game_set_controller_input(player, mask);", view)
        for bit in (0, 1, 2, 3, 8, 9, 10, 11):
            self.assertIn(f"mask |= 1u << {bit};", view)
        # Direction bits are named constants shared with the stick mapper;
        # pin their values in the header so the twelve-bit routing stays exact.
        input_header = INPUT.read_text(encoding="utf-8")
        for name, bit in (("UP", 4), ("DOWN", 5), ("LEFT", 6), ("RIGHT", 7)):
            self.assertIn(f"mask |= SMW_IOS_INPUT_{name};", view)
            self.assertIn(f"SMW_IOS_INPUT_{name} = 1u << {bit}", input_header)
        self.assertIn("mask = SmwIOSMergeStickDirections(mask,", view)

    def test_native_audio_handles_session_interruptions_and_route_changes(self):
        view = VIEW.read_text(encoding="utf-8")
        self.assertIn("AVAudioSourceNode", view)
        self.assertIn("RtlRenderAudio(g_smwAudioScratch", view)
        self.assertIn("AVAudioSessionInterruptionNotification", view)
        self.assertIn("AVAudioSessionRouteChangeNotification", view)
        self.assertIn("AVAudioSessionInterruptionOptionShouldResume", view)
        self.assertIn("restartAudioForCurrentRoute", view)
        self.assertIn("audioInterrupted", view)

    def test_metal_renderer_guards_device_texture_drawable_and_command_resources(self):
        renderer = (ROOT / "ios/Renderer/SMWMetalRenderer.m").read_text(encoding="utf-8")
        self.assertIn("if (!s_layer || !s_device || !s_layer.pixelFormat) return NO;", renderer)
        self.assertIn("if (!s_texture) return;", renderer)
        self.assertIn("if (!drawable || drawable.texture.width == 0 || drawable.texture.height == 0) return;", renderer)
        self.assertIn("if (!command) return;", renderer)
        self.assertIn("if (!encoder) return;", renderer)
        self.assertIn("MTLSamplerMinMagFilterNearest", renderer) if "MTLSamplerMinMagFilterNearest" in renderer else self.assertIn("filter::nearest", renderer)

    def test_display_callback_never_uses_elapsed_wall_time_as_gameplay_delta(self):
        source = VIEW.read_text(encoding="utf-8")
        display = source.split("- (void)displayFrame:", 1)[1].split("- (void)hostDidSuspend", 1)[0]
        self.assertIn("snesrecomp_ios_host_iterate(&_host)", display)
        self.assertNotIn("targetTimestamp", display)
        self.assertNotIn("timestamp -", display)
        self.assertNotIn("timeInterval", display)


if __name__ == "__main__":
    unittest.main()

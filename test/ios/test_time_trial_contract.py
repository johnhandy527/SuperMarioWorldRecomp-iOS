from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]


class TimeTrialIntegrationContract(unittest.TestCase):
    def test_runtime_uses_simulation_frames_not_wall_clock(self):
        source = (ROOT / "src/mods/time_trial/time_trial.c").read_text()
        self.assertIn("SmwTimeTrialBeginFrame", source)
        self.assertIn("start_frame", source)
        self.assertNotIn("clock_gettime", source)
        self.assertNotIn("SDL_GetTicks", source)
        self.assertNotIn("NSDate", source)

    def test_game_runtime_ticks_and_commits_the_mode(self):
        source = (ROOT / "src/smw_game_runtime.c").read_text()
        self.assertIn("SmwTimeTrialBeginFrame(frame", source)
        self.assertIn("SmwTimeTrialEndFrame()", source)
        self.assertIn("g_ram[0x13bf]", source)
        self.assertIn("g_ram[0x1493]", source)
        self.assertIn("g_ram[0x1434]", source)

    def test_native_app_exposes_mode_toggle_and_live_hud(self):
        host = (ROOT / "ios/App/SMWGameViewController.m").read_text()
        game = (ROOT / "src/ios/smw_ios_game.c").read_text()
        self.assertIn("Time Trial: OFF", host)
        self.assertIn("toggleTimeTrialMode", host)
        self.assertIn("updateTimeTrialLabel", host)
        self.assertIn("smw_ios_game_set_time_trial_enabled", game)
        self.assertIn("smw_ios_game_time_trial_status", game)
        self.assertIn("RtlSetSaveBaseRoot", host)
        self.assertIn("NSDocumentDirectory", host)

    def test_time_trial_is_compiled_into_game(self):
        cmake = (ROOT / "CMakeLists.txt").read_text()
        self.assertIn("src/mods/time_trial/time_trial.c", cmake)

    def test_best_replay_and_ghost_are_frame_driven_and_wired_to_ios(self):
        source = (ROOT / "src/mods/time_trial/time_trial.c").read_text()
        self.assertIn("SmwTimeTrialReplayRecordFrame", source)
        self.assertIn("SmwTimeTrialReplayNext", source)
        self.assertIn("SmwTimeTrialGhostPosition", source)
        self.assertIn("time-trial-replay-v1-", source)
        self.assertIn("replay_checksum", source)
        self.assertNotIn("clock_gettime", source)
        ios = (ROOT / "src/ios/smw_ios_game.c").read_text()
        self.assertIn("SmwTimeTrialReplayRecordFrame(player1, player2", ios)
        self.assertIn("SmwTimeTrialReplayNext(g_ram[0x13bf]", ios)
        host = (ROOT / "ios/App/SMWGameViewController.m").read_text()
        self.assertIn("PLAY BEST REPLAY", host)
        self.assertIn("GHOST ΔX", host)

    def test_in_house_staff_ghosts_are_recorded_from_real_runs_and_selectable(self):
        source = (ROOT / "src/mods/time_trial/time_trial.c").read_text()
        self.assertIn("SmwTimeTrialStaffGhostArm", source)
        self.assertIn("save_staff_replay", source)
        self.assertIn("time-trial-staff-v1-", source)
        self.assertIn("replay_checksum(samples, header.count)", source)
        self.assertIn("SmwTimeTrialStaffGhostPosition", source)
        ios = (ROOT / "src/ios/smw_ios_game.c").read_text()
        self.assertIn("SmwTimeTrialStaffGhostPosition", ios)
        self.assertIn("smw_ios_game_time_trial_select_staff_ghost", ios)
        host = (ROOT / "ios/App/SMWGameViewController.m").read_text()
        self.assertIn("RECORD IN-HOUSE STAFF GHOST", host)
        self.assertIn("SHOW STAFF GHOST", host)
        renderer = (ROOT / "ios/Renderer/SMWMetalRenderer.m").read_text()
        self.assertIn("s_staff_ghost_style", renderer)

    def test_saved_ghost_positions_render_as_translucent_characters(self):
        renderer = (ROOT / "ios/Renderer/SMWMetalRenderer.m").read_text()
        renderer_header = (ROOT / "ios/Renderer/SMWMetalRenderer.h").read_text()
        ios = (ROOT / "src/ios/smw_ios_game.c").read_text()
        self.assertIn("s_ghost_mask[32]", renderer)
        self.assertIn("SMWCompositeGhosts(pixels, width, height, pitch)", renderer)
        self.assertIn("const unsigned alpha = 112", renderer)
        self.assertIn("smw_ios_metal_renderer_set_ghosts", renderer_header)
        self.assertIn("SmwTimeTrialGhostPosition(SmwTimeTrialElapsedFrames()", ios)
        self.assertIn("smw_ios_metal_renderer_set_ghosts(gx1 - camera_x - 8", ios)


if __name__ == "__main__":
    unittest.main()

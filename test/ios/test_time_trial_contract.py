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


if __name__ == "__main__":
    unittest.main()

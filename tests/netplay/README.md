# Automated netplay stress and audio validation

The automated network shim and PCM capture tools are described here. Physical
devices are optional for correctness testing; deterministic two-peer processes
and loopback are the first-line validation path.

## Deterministic UDP impairment proxy

`udp_impairment_proxy.py` is a two-legged UDP proxy. Each peer sends to its
own proxy listen endpoint; datagrams are forwarded to the opposite configured
peer endpoint. All random decisions use the supplied seed.

Example with two local peer endpoints:

```sh
python3 tests/netplay/udp_impairment_proxy.py \
  --a-listen 127.0.0.1:19700 --a-target 127.0.0.1:9700 \
  --b-listen 127.0.0.1:19701 --b-target 127.0.0.1:9701 \
  --delay-ms 100 --jitter-ms 25 --loss 0.02 \
  --burst-loss 4 --burst-probability 0.01 \
  --reorder 0.02 --duplicate 0.005 --seed 1234
```

Both peers must be configured to send their UDP traffic to the corresponding
proxy listen endpoint. Use separate ports for the two legs. A zero-impairment
proxy is useful for exercising the same topology without faults.

The SNES framework's existing `tools/rb_loopback.sh` and
`tools/rb_sweep.sh` remain the authoritative game rollback harnesses. Their
built-in `RNET_SIM_LATENCY_MS`, `RNET_SIM_JITTER_MS`,
`RNET_SIM_LOSS_PCT`, and `RNET_SIM_SEED` controls should be used for the
framework's native loopback scenarios. The proxy is for integration tests
where the two peers can be pointed at separate proxy legs.

## Opt-in iOS PCM capture

Set the app launch environment variable `SMW_PCM_CAPTURE=1` to enable a
bounded, preallocated capture queue at the `RtlRenderAudio` output boundary.
The audio callback only copies interleaved signed-16 PCM into that queue; a
worker thread writes a stereo WAV file in the app Documents directory as
`smw-audio-capture.wav`. On audio shutdown, the app logs written frames,
dropped frames, and I/O errors. A capture with any drops or I/O errors is
invalid for equality comparison.

Compare a clean reference against a network-impaired capture:

```sh
python3 tests/netplay/compare_pcm_captures.py \
  artifacts/clean.wav artifacts/impaired.wav
```

The default comparison requires identical sample rate, channel count, sample
width, frame count, and PCM bytes. It does not claim that post-device output
is bit-identical across different hardware/resamplers; the capture is made
before AVAudioEngine's device mixer/resampler.

## Automated checks

```sh
python3 -m unittest discover -s tests/netplay -p 'test_*.py' -v
cc -std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror -pthread \
  -I ios/Audio ios/Audio/SMWPCMCaptureSink.c \
  tests/netplay/test_pcm_capture_sink.c -o /tmp/test_pcm_capture_sink
/tmp/test_pcm_capture_sink /tmp/smw-pcm.wav
```

GitHub Actions runs these portable checks. They validate the proxy, PCM sink,
and WAV comparator; they do not substitute for running the game executable.

## Real LAN integration check

The portable proxy tests run over local UDP sockets; they are not a real
two-host LAN session. For the iOS direct-IP integration check:

1. Build and install the same app revision on two iPads on the same Wi-Fi
   network. Load the same locally supplied ROM and select the same co-op
   roster/settings.
2. On iPad A, start Host Game. On iPad B, enter A's LAN IPv4 address and
   the configured TCP port, then Join Game.
3. Wait for the app to report the gameplay UDP session running; a successful
   TCP handshake alone is not a gameplay connection.
4. Play the same scripted co-op sequence for at least five minutes, then
   preserve both peer JSONL traces and compare confirmed-frame digests.
5. To capture audio, launch with `SMW_PCM_CAPTURE=1`. Retrieve
   `smw-audio-capture.wav` from the app Documents container (Simulator:
   `xcrun simctl get_app_container booted com.example.smwrecomp.ios data`;
   physical device: use Xcode Devices and Simulators to download the app
   container). Compare the clean and impaired captures with the comparator.

This LAN procedure still needs to be executed on two independent devices;
the hosted Linux CI runner does not have access to a user's Wi-Fi or iPads.

## Source-build and run the game rollback matrix

No prebuilt executable is needed. On a machine with the pinned submodule
available, CMake/Ninja and the framework build dependencies installed, run:

```sh
SMW_ROM_PATH=/absolute/path/to/your/original.sfc \
  bash tests/netplay/run_game_matrix.sh
```

The script source-builds the title with the pinned `snesrecomp/tools/build_game.py`
and then runs `rb_loopback.sh` plus the framework's full `rb_sweep.sh`
matrix. Tune runtime with `RB_LOOPBACK_SECS=45`, `RB_SWEEP_SECS=10`,
and `SMW_BUILD_JOBS=2`. The game executable is produced in the build
directory; it is not a checked-in or user-supplied Linux binary.

The build requires the user's own original ROM because the engine regenerates
the native program from that input. Keep it outside the repository and do not
upload it as a CI artifact. This hosted PR run therefore validates the portable
proxy and PCM sink, but does not claim a game-state rollback sweep.

## Game-state acceptance

For real game sessions, keep game/framework/submodule SHAs, ROM identity,
build identity, settings, and the impairment seed fixed. Use
`tools/rb_loopback.sh` and `tools/rb_sweep.sh` against a source-built game
executable. Compare matching confirmed-frame digests across peers and against
the clean reference input stream. Require zero state forks, no lost or
unreplayed corrections, and successful snapshot restore/replay. Preserve both
peer logs and the first divergence on failure.

The current direct-IP iOS transport is LAN-only. Internet relay remains a
separate blocked capability until a relay-capable transport is implemented
and configured. A proxy test or loopback run must not be reported as an
Internet relay test.

## Trace validator

The paired-peer trace validator checks session identity, complementary seat
ownership, and shared confirmed-frame digest equality. It is a trace checker,
not a simulator or emulator; a PASS applies only to the supplied telemetry.

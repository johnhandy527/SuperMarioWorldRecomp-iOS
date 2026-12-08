#!/usr/bin/env bash
# Source-build the pinned SMW title, then run the framework rollback loopback
# soak and full impairment sweep. No prebuilt game executable is accepted.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
ROM=${SMW_ROM_PATH:-}
if [[ -z "$ROM" || ! -f "$ROM" ]]; then
  echo "Set SMW_ROM_PATH to your own legally obtained original SMW ROM file." >&2
  exit 2
fi

ENGINE="$ROOT/snesrecomp"
if [[ ! -f "$ENGINE/tools/build_game.py" ]]; then
  echo "Pinned snesrecomp submodule is missing; initializing source dependencies." >&2
  git -C "$ROOT" submodule update --init --recursive
fi

BUILD_DIR=${SMW_NETPLAY_BUILD_DIR:-"$ROOT/../build-smw-netplay"}
CACHE_DIR=${SMW_NETPLAY_CACHE_DIR:-"$ROOT/../cache-smw-netplay"}
LOOPBACK_SECS=${RB_LOOPBACK_SECS:-45}
SWEEP_SECS=${RB_SWEEP_SECS:-10}
JOBS=${SMW_BUILD_JOBS:-2}

python3 "$ENGINE/tools/build_game.py" \
  --title "$ROOT" \
  --rom "$ROM" \
  --build-dir "$BUILD_DIR" \
  --cache "$CACHE_DIR" \
  --profile quick \
  --engine-path hle \
  --jobs "$JOBS"

EXE="$BUILD_DIR/SuperMarioWorldSNESRecomp"
if [[ ! -x "$EXE" ]]; then
  echo "Source build completed without the expected executable: $EXE" >&2
  exit 3
fi

mkdir -p "$BUILD_DIR/netplay-results"
export RB_LOOPBACK_OUT="$BUILD_DIR/netplay-results/loopback"
export RB_SWEEP_OUT="$BUILD_DIR/netplay-results/sweep"

echo "== Clean UDP loopback soak =="
"$ENGINE/tools/rb_loopback.sh" "$EXE" "$LOOPBACK_SECS" 45

echo "== Deterministic simulated-network sweep =="
"$ENGINE/tools/rb_sweep.sh" "$EXE" "$SWEEP_SECS"

echo "Results retained under: $BUILD_DIR/netplay-results"

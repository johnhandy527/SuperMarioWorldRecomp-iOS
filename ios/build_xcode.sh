#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$ROOT/build-ios}"
CONFIGURATION="${CONFIGURATION:-Debug}"
TARGET="SuperMarioWorldCoopIPad"

if [ ! -f "$ROOT/snesrecomp/cmake/SnesGame.cmake" ]; then
  echo "Missing snesrecomp submodule. Run: git submodule update --init --recursive" >&2
  exit 2
fi

cmake -S "$ROOT" -B "$BUILD_DIR" -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_BUILD_TYPE="$CONFIGURATION" \
  -DSNESRECOMP_SELECTED_EXECUTABLE=SuperMarioWorldCoopSNESRecomp \
  -DSNESRECOMP_ENABLE_LUA=OFF

cmake --build "$BUILD_DIR" --config "$CONFIGURATION" --target "$TARGET"

echo
echo "Built: $BUILD_DIR/$TARGET.xcodeproj"
echo "Open the project in Xcode, select your iPad and Personal Team, set a unique bundle ID,"
echo "then Run. Signing credentials and device installation are intentionally local."

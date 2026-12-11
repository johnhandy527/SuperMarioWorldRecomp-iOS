#!/usr/bin/env bash
# Build the ACTUAL generated-game iPadOS target with Xcode 27 on a Mac that
# already has the ROM-derived generated C tree (produced by
# snesrecomp/tools/regen_project.py --project-root . --stock against your
# verified ROM). This is the non-stub configuration: SNESRECOMP_SETUP_HOST=OFF.
set -euo pipefail

cd "$(dirname "$0")/.."
BUILD_DIR="${BUILD_DIR:-build-ios-generated}"
GEN_DIR="$PWD/$BUILD_DIR/generated"

echo "== Toolchain (Xcode 27 required) =="
xcodebuild -version
xcodebuild -version | grep -E '^Xcode 27\.' || {
  echo "error: select an Xcode 27 installation first, e.g.:" >&2
  echo "  sudo xcode-select -s /Applications/Xcode_27.app" >&2
  exit 1
}
xcrun --sdk iphoneos --show-sdk-version

if ! ls "$GEN_DIR"/*.c >/dev/null 2>&1; then
  echo "error: no generated C in $GEN_DIR" >&2
  echo "Generate it from your verified ROM first, e.g.:" >&2
  echo "  python3 snesrecomp/tools/regen_project.py --project-root . --stock" >&2
  echo "then point SNESRECOMP_GENERATED_DIR at that tree (edit GEN_DIR below or export BUILD_DIR)." >&2
  exit 1
fi

echo "== Configure (SETUP_HOST=OFF: actual generated game) =="
cmake -S . -B "$BUILD_DIR" -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
  -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_TESTING=OFF \
  -DSNESRECOMP_ROOT="$PWD/snesrecomp" \
  -DSNESRECOMP_SELECTED_EXECUTABLE=SuperMarioWorldSNESRecomp \
  -DSNESRECOMP_GENERATED_DIR="$GEN_DIR" \
  -DSNESRECOMP_SETUP_HOST=OFF \
  -DSNESRECOMP_BUILD_PROFILE=quick \
  -DSNESRECOMP_ENGINE_PATH=hle \
  -DFETCHCONTENT_BASE_DIR="$PWD/$BUILD_DIR/_deps"
xcodebuild -list -project "$BUILD_DIR/SuperMarioWorldSNESRecomp.xcodeproj"

echo "== Archive SMWRecompIOS (unsigned; sign/install via Xcode for device) =="
ARCHIVE_PATH="${ARCHIVE_PATH:-$PWD/$BUILD_DIR/SMWRecompIOS-Generated.xcarchive}"
xcodebuild \
  -project "$BUILD_DIR/SuperMarioWorldSNESRecomp.xcodeproj" \
  -scheme SMWRecompIOS \
  -configuration Release \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  -archivePath "$ARCHIVE_PATH" \
  CODE_SIGNING_ALLOWED=NO \
  SKIP_INSTALL=NO \
  archive
echo "Archive: $ARCHIVE_PATH"

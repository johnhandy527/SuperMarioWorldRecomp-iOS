#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$ROOT/build-ios}"
CACHE_DIR="${CACHE_DIR:-$HOME/Library/Caches/snesrecomp}"
CONFIGURATION="${CONFIGURATION:-Debug}"
BUNDLE_ID="${SMW_IOS_BUNDLE_IDENTIFIER:-com.example.smwrecomp.ios}"
TARGET="SuperMarioWorldCoopIPad"
PROJECT="$BUILD_DIR/$TARGET.xcodeproj"
GENERATED_DIR="$BUILD_DIR/generated"

if ! xcodebuild -version | grep -Eq '^Xcode 27([.]|$)'; then
  echo "This iPadOS build is pinned to the Xcode 27 toolchain. Selected Xcode:" >&2
  xcodebuild -version >&2
  exit 2
fi

if [ ! -f "$ROOT/snesrecomp/tools/build_game.py" ]; then
  echo "Missing snesrecomp submodule. Run: git submodule update --init --recursive" >&2
  exit 2
fi

# The generated AOT game code is intentionally not committed. Generate it
# from the user's verified stock ROM unless a current build-ios/generated tree
# already exists. The title recipe applies the committed co-op image overlay.
if [ -n "${ROM_PATH:-}" ]; then
  if [ ! -f "$ROM_PATH" ]; then
    echo "ROM_PATH does not exist: $ROM_PATH" >&2
    exit 2
  fi
  # build_game.py hashes the ROM and recipe inputs, reusing only matching
  # generated output and regenerating when the selected ROM/recipe changes.
  python3 "$ROOT/snesrecomp/tools/build_game.py" \
    --title "$ROOT" \
    --rom "$ROM_PATH" \
    --build-dir "$BUILD_DIR" \
    --cache "$CACHE_DIR" \
    --metadata title-coop.json \
    --generate-only
elif [ ! -f "$GENERATED_DIR/dispatch_v2.c" ]; then
  echo "Set ROM_PATH to your verified stock Super Mario World .sfc/.smc ROM." >&2
  echo "Alternatively, provide a current ROM-matched build-ios/generated directory." >&2
  exit 2
fi

if [ ! -f "$GENERATED_DIR/dispatch_v2.c" ]; then
  echo "Game code generation did not produce $GENERATED_DIR/dispatch_v2.c" >&2
  exit 2
fi

cmake -S "$ROOT" -B "$BUILD_DIR" -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_BUILD_TYPE="$CONFIGURATION" \
  -DSNESRECOMP_SELECTED_EXECUTABLE=SuperMarioWorldCoopSNESRecomp \
  -DSNESRECOMP_ENABLE_LUA=OFF \
  -DSNESRECOMP_GENERATED_DIR="$GENERATED_DIR" \
  -DSMW_IOS_BUNDLE_IDENTIFIER="$BUNDLE_ID"

if [ -n "${DEVICE_UDID:-}" ]; then
  case "$BUNDLE_ID" in
    com.example.*)
      echo "Set SMW_IOS_BUNDLE_IDENTIFIER to a unique bundle ID before installing." >&2
      exit 2
      ;;
  esac
  if [ -z "${DEVELOPMENT_TEAM:-}" ]; then
    echo "Set DEVELOPMENT_TEAM to the Team ID selected in Xcode before installing." >&2
    exit 2
  fi
  xcodebuild -project "$PROJECT" -scheme "$TARGET" \
    -configuration "$CONFIGURATION" \
    -destination "id:$DEVICE_UDID" \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
    PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" build
  APP_PATH="$BUILD_DIR/Build/Products/$CONFIGURATION-iphoneos/$TARGET.app"
  xcrun devicectl device install app --device "$DEVICE_UDID" "$APP_PATH"
  xcrun devicectl device process launch --device "$DEVICE_UDID" "$BUNDLE_ID"
else
  xcodebuild -project "$PROJECT" -scheme "$TARGET" \
    -configuration "$CONFIGURATION" -sdk iphoneos \
    -destination "generic/platform=iOS" \
    CODE_SIGNING_ALLOWED=NO build
  echo
  echo "Unsigned app bundle built. Set DEVICE_UDID and DEVELOPMENT_TEAM to sign, install and launch on your iPad."
fi

# Optional signed IPA export for development distribution. A free Apple
# Personal Team can be used for direct development installs; the resulting
# IPA is not an App Store/TestFlight distribution package.
if [ "${EXPORT_IPA:-0}" = "1" ]; then
  case "$BUNDLE_ID" in
    com.example.*)
      echo "Set SMW_IOS_BUNDLE_IDENTIFIER to a unique bundle ID before IPA export." >&2
      exit 2
      ;;
  esac
  if [ -z "${DEVELOPMENT_TEAM:-}" ]; then
    echo "Set DEVELOPMENT_TEAM to the Team ID selected in Xcode before IPA export." >&2
    exit 2
  fi
  ARCHIVE_PATH="${ARCHIVE_PATH:-$BUILD_DIR/$TARGET.xcarchive}"
  IPA_EXPORT_DIR="${IPA_EXPORT_DIR:-$BUILD_DIR/ipa}"
  EXPORT_OPTIONS="$BUILD_DIR/ExportOptions.plist"
  mkdir -p "$BUILD_DIR"
  cat > "$EXPORT_OPTIONS" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>development</string>
  <key>teamID</key><string>$DEVELOPMENT_TEAM</string>
  <key>signingStyle</key><string>automatic</string>
  <key>stripSwiftSymbols</key><true/>
  <key>thinning</key><string>&lt;none&gt;</string>
</dict>
</plist>
EOF
  xcodebuild -project "$PROJECT" -scheme "$TARGET" \
    -configuration "$CONFIGURATION" \
    -destination "generic/platform=iOS" \
    -archivePath "$ARCHIVE_PATH" \
    -allowProvisioningUpdates \
    DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
    PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" archive
  xcodebuild -exportArchive \
    -archivePath "$ARCHIVE_PATH" \
    -exportPath "$IPA_EXPORT_DIR" \
    -exportOptionsPlist "$EXPORT_OPTIONS" \
    -allowProvisioningUpdates
  echo "Development IPA exported under: $IPA_EXPORT_DIR"
fi

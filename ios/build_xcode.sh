#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$ROOT/build-ios}"
CONFIGURATION="${CONFIGURATION:-Debug}"
BUNDLE_ID="${SMW_IOS_BUNDLE_IDENTIFIER:-com.example.smwrecomp.ios}"
TARGET="SuperMarioWorldCoopIPad"
PROJECT="$BUILD_DIR/$TARGET.xcodeproj"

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
  -DSNESRECOMP_ENABLE_LUA=OFF \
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

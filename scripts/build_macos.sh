#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MACOS_DIR="$ROOT_DIR/platforms/macos"
DICT_SRC="$ROOT_DIR/data/compiled/system.zdict"
DICT_DST="$MACOS_DIR/Resources/system.zdict"
BUILD_DIR="$ROOT_DIR/build/macos"
TEST_DERIVED_DIR="/tmp/zhuo-macos-test-derived"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister"

RUN_TESTS=0
if [[ "${1:-}" == "--test" ]]; then
  RUN_TESTS=1
fi

cd "$ROOT_DIR"

if [[ ! -s "$DICT_SRC" ]]; then
  echo "[macos] system.zdict not found, running fetch_and_build_dict.sh..."
  "$ROOT_DIR/scripts/fetch_and_build_dict.sh"
fi

echo "[macos] building Rust release libzhuo_ffi..."
cargo build --release -p zhuo-ffi

echo "[macos] generating MenuIcon.pdf and AppIcon.icns..."
swift "$ROOT_DIR/scripts/generate_macos_assets.swift" \
  "$MACOS_DIR/Resources/MenuIcon.pdf" \
  "$MACOS_DIR/Resources/AppIcon.icns"

echo "[macos] staging system.zdict..."
cp "$DICT_SRC" "$DICT_DST"

echo "[macos] generating Xcode project with xcodegen..."
(cd "$MACOS_DIR" && xcodegen generate)

if [[ "$RUN_TESTS" -eq 1 ]]; then
  echo "[macos] running ZhuoInputTests..."
  xcodebuild test \
    -project "$MACOS_DIR/ZhuoInput.xcodeproj" \
    -scheme ZhuoInput \
    -configuration Debug \
    -derivedDataPath "$TEST_DERIVED_DIR" \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_REQUIRED=NO \
    ONLY_ACTIVE_ARCH=YES
  "$LSREGISTER" -u -R "$TEST_DERIVED_DIR/Build/Products/Debug/ZhuoInput.app" >/dev/null 2>&1 || true
fi

echo "[macos] building Release ZhuoInput.app..."
xcodebuild build \
  -project "$MACOS_DIR/ZhuoInput.xcodeproj" \
  -scheme ZhuoInput \
  -configuration Release \
  -derivedDataPath "$BUILD_DIR/DerivedData" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  ONLY_ACTIVE_ARCH=YES

APP_PATH="$BUILD_DIR/DerivedData/Build/Products/Release/ZhuoInput.app"
echo "[macos] verifying bundle Info.plist & signature..."
plutil -lint "$APP_PATH/Contents/Info.plist"
plutil -extract ComponentInputModeDict xml1 -o - "$APP_PATH/Contents/Info.plist" >/dev/null
test -f "$APP_PATH/Contents/Resources/zh-Hans.lproj/InfoPlist.strings"
xattr -cr "$APP_PATH"
codesign --force --deep --sign - "$APP_PATH"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"
"$LSREGISTER" -u -R "$APP_PATH" >/dev/null 2>&1 || true
ls -lh "$APP_PATH/Contents/Resources/system.zdict"

echo "[macos] DONE: $APP_PATH"

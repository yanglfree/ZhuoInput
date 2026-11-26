#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUTTER_DIR="$ROOT_DIR/platforms/flutter"

RUN_TESTS=0
SEED_ONLY=0
SKIP_ANDROID=0
SKIP_IOS=0

for arg in "$@"; do
  case "$arg" in
    --test) RUN_TESTS=1 ;;
    --seed-only) SEED_ONLY=1 ;;
    --skip-android) SKIP_ANDROID=1 ;;
    --skip-ios) SKIP_IOS=1 ;;
    -h|--help)
      echo "Usage: $0 [--test] [--seed-only] [--skip-ios] [--skip-android]"
      exit 0
      ;;
    *)
      echo "[flutter-build] Unknown flag: $arg" >&2
      exit 1
      ;;
  esac
done

FFI_ARGS=()
if [[ "$SEED_ONLY" == "1" ]]; then
  FFI_ARGS+=(--seed-only)
fi

"$ROOT_DIR/scripts/build_flutter_ffi.sh" ${FFI_ARGS[@]+"${FFI_ARGS[@]}"}

echo "[flutter-build] Running flutter pub get & analyze..."
(
  cd "$FLUTTER_DIR"
  flutter pub get
  flutter analyze
  dart format --output=none --set-exit-if-changed lib test
)

echo "[flutter-build] Verifying zero Color.withValues usage..."
if rg -n "withValues" "$FLUTTER_DIR/lib" "$FLUTTER_DIR/test"; then
  echo "[flutter-build] ERROR: Forbidden Color.withValues found!" >&2
  exit 1
fi

if [[ "$RUN_TESTS" == "1" ]]; then
  echo "[flutter-build] Running Flutter unit/widget/responsive tests..."
  (
    cd "$FLUTTER_DIR"
    ZHUO_FFI_DYLIB_PATH="$ROOT_DIR/target/release/libzhuo_ffi.dylib" flutter test
  )
fi

if [[ "$SKIP_IOS" == "0" ]]; then
  echo "[flutter-build] Building iOS Simulator Runner.app (with ZhuoKeyboardExtension)..."
  (
    cd "$FLUTTER_DIR"
    flutter build ios --simulator --no-codesign
  )
fi

if [[ "$SKIP_ANDROID" == "0" ]]; then
  echo "[flutter-build] Building Android debug APK (arm64-v8a + x86_64)..."
  (
    cd "$FLUTTER_DIR"
    flutter build apk --debug --target-platform=android-arm64,android-x64
  )
fi

echo "[flutter-build] DONE"

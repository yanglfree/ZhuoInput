#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUTTER_DIR="$ROOT_DIR/platforms/flutter"
ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-/Users/liang/Library/Android/sdk/ndk/28.2.13676358}"
MIN_IOS_DEPLOYMENT="15.0"

BUILD_HOST=1
BUILD_IOS=1
BUILD_ANDROID=1
SEED_ONLY=0

for arg in "$@"; do
  case "$arg" in
    --host-only)
      BUILD_IOS=0
      BUILD_ANDROID=0
      ;;
    --ios-only)
      BUILD_HOST=1
      BUILD_IOS=1
      BUILD_ANDROID=0
      ;;
    --android-only)
      BUILD_HOST=1
      BUILD_IOS=0
      BUILD_ANDROID=1
      ;;
    --seed-only)
      SEED_ONLY=1
      ;;
    -h|--help)
      echo "Usage: $0 [--host-only | --ios-only | --android-only] [--seed-only]"
      exit 0
      ;;
    *)
      echo "[flutter-ffi] Unknown flag: $arg" >&2
      exit 1
      ;;
  esac
done

ensure_target() {
  local target="$1"
  if ! rustup target list --installed | grep -qx "$target"; then
    echo "[flutter-ffi] Adding Rust target $target..."
    rustup target add "$target"
  fi
}

# 1. Stage seed & system dictionaries for Flutter assets and iOS Keyboard Extension
echo "[flutter-ffi] Building compact seed.zdict..."
mkdir -p "$ROOT_DIR/build/flutter" "$FLUTTER_DIR/assets/dict"
SEED_ZDICT="$ROOT_DIR/build/flutter/seed.zdict"
(
  cd "$ROOT_DIR"
  cargo run --release -p zhuo-cli -- build-dict \
    --out "$SEED_ZDICT" \
    --tsv "$ROOT_DIR/data/seed/seed_chars_words.tsv" \
    --bigrams "$ROOT_DIR/data/seed/bigrams.tsv" \
    --s2t-phrases "$ROOT_DIR/data/seed/s2t_phrases.tsv"
)
cp "$SEED_ZDICT" "$FLUTTER_DIR/assets/dict/seed.zdict"

SYS_SRC="$ROOT_DIR/data/compiled/system.zdict"
if [[ "$SEED_ONLY" == "0" && -f "$SYS_SRC" ]]; then
  cp "$SYS_SRC" "$FLUTTER_DIR/assets/dict/system.zdict"
else
  echo "[flutter-ffi] Using seed.zdict as fallback system.zdict"
  cp "$SEED_ZDICT" "$FLUTTER_DIR/assets/dict/system.zdict"
fi

HW_SRC="$ROOT_DIR/data/compiled/handwriting.zhand"
HW_DST="$FLUTTER_DIR/assets/dict/handwriting.zhand"
if [[ "$SEED_ONLY" == "0" && -f "$HW_SRC" ]]; then
  cp "$HW_SRC" "$HW_DST"
else
  echo "[flutter-ffi] Building compact seed handwriting.zhand..."
  (
    cd "$ROOT_DIR"
    cargo run --release -p zhuo-cli -- build-handwriting \
      --out "$HW_DST" \
      --makemeahanzi "$ROOT_DIR/data/seed/handwriting_seed.jsonl"
  )
fi

# 2. Host dylib (macOS) for `flutter test`
if [[ "$BUILD_HOST" == "1" ]]; then
  echo "[flutter-ffi] Building host release libzhuo_ffi..."
  (
    cd "$ROOT_DIR"
    cargo build --release -p zhuo-ffi
  )
fi

# 3. iOS static libraries + ZhuoFFI.xcframework + Xcode extension config
if [[ "$BUILD_IOS" == "1" ]]; then
  ensure_target "aarch64-apple-ios"
  ensure_target "aarch64-apple-ios-sim"
  ensure_target "x86_64-apple-ios"

  echo "[flutter-ffi] Building iOS static libraries (device + universal simulator)..."
  (
    cd "$ROOT_DIR"
    export IPHONEOS_DEPLOYMENT_TARGET="$MIN_IOS_DEPLOYMENT"
    cargo build --release --target aarch64-apple-ios -p zhuo-ffi
    cargo build --release --target aarch64-apple-ios-sim -p zhuo-ffi
    cargo build --release --target x86_64-apple-ios -p zhuo-ffi
  )

  SIM_FAT_DIR="$ROOT_DIR/build/flutter/sim"
  mkdir -p "$SIM_FAT_DIR"
  SIM_FAT_LIB="$SIM_FAT_DIR/libzhuo_ffi.a"
  lipo -create \
    "$ROOT_DIR/target/aarch64-apple-ios-sim/release/libzhuo_ffi.a" \
    "$ROOT_DIR/target/x86_64-apple-ios/release/libzhuo_ffi.a" \
    -output "$SIM_FAT_LIB"

  XCFRAMEWORK_OUT="$FLUTTER_DIR/ios/Frameworks/ZhuoFFI.xcframework"
  rm -rf "$XCFRAMEWORK_OUT"
  mkdir -p "$(dirname "$XCFRAMEWORK_OUT")"
  xcodebuild -create-xcframework \
    -library "$ROOT_DIR/target/aarch64-apple-ios/release/libzhuo_ffi.a" \
    -headers "$ROOT_DIR/crates/zhuo-ffi/include" \
    -library "$SIM_FAT_LIB" \
    -headers "$ROOT_DIR/crates/zhuo-ffi/include" \
    -output "$XCFRAMEWORK_OUT"

  mkdir -p "$FLUTTER_DIR/ios/ZhuoKeyboardExtension"
  cp "$SEED_ZDICT" "$FLUTTER_DIR/ios/ZhuoKeyboardExtension/seed.zdict"
  cp "$HW_DST" "$FLUTTER_DIR/ios/ZhuoKeyboardExtension/handwriting.zhand"

  if [[ -f "$ROOT_DIR/scripts/configure_ios_extension.rb" ]]; then
    echo "[flutter-ffi] Configuring Xcode project for ZhuoKeyboardExtension..."
    ruby "$ROOT_DIR/scripts/configure_ios_extension.rb"
  fi
fi

# 4. Android JNI shared libraries (arm64-v8a + x86_64) with 16 KB ELF page alignment
if [[ "$BUILD_ANDROID" == "1" ]]; then
  if [[ ! -d "$ANDROID_NDK_HOME" ]]; then
    echo "[flutter-ffi] ERROR: ANDROID_NDK_HOME not found at $ANDROID_NDK_HOME" >&2
    exit 1
  fi
  PREBUILT_DIR=""
  for host_tag in darwin-arm64 darwin-x86_64 linux-x86_64; do
    if [[ -d "$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$host_tag/bin" ]]; then
      PREBUILT_DIR="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$host_tag/bin"
      break
    fi
  done
  if [[ -z "$PREBUILT_DIR" ]]; then
    echo "[flutter-ffi] ERROR: Missing NDK LLVM prebuilt dir under $ANDROID_NDK_HOME" >&2
    exit 1
  fi

  ensure_target "aarch64-linux-android"
  ensure_target "x86_64-linux-android"

  ARM64_CC="$PREBUILT_DIR/aarch64-linux-android24-clang"
  X86_64_CC="$PREBUILT_DIR/x86_64-linux-android24-clang"
  LLVM_AR="$PREBUILT_DIR/llvm-ar"
  if [[ ! -x "$ARM64_CC" || ! -x "$X86_64_CC" || ! -x "$LLVM_AR" ]]; then
    echo "[flutter-ffi] ERROR: Missing NDK clang/llvm-ar binaries in $PREBUILT_DIR" >&2
    exit 1
  fi

  echo "[flutter-ffi] Building Android libzhuo_ffi.so (arm64-v8a & x86_64)..."
  (
    cd "$ROOT_DIR"
    export CC_aarch64_linux_android="$ARM64_CC"
    export AR_aarch64_linux_android="$LLVM_AR"
    export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$ARM64_CC"
    export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384 -C link-arg=-Wl,-soname,libzhuo_ffi.so"

    export CC_x86_64_linux_android="$X86_64_CC"
    export AR_x86_64_linux_android="$LLVM_AR"
    export CARGO_TARGET_X86_64_LINUX_ANDROID_LINKER="$X86_64_CC"
    export CARGO_TARGET_X86_64_LINUX_ANDROID_RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384 -C link-arg=-Wl,-soname,libzhuo_ffi.so"

    cargo build --release --target aarch64-linux-android -p zhuo-ffi
    cargo build --release --target x86_64-linux-android -p zhuo-ffi
  )

  JNI_ARM64="$FLUTTER_DIR/android/app/src/main/jniLibs/arm64-v8a"
  JNI_X86_64="$FLUTTER_DIR/android/app/src/main/jniLibs/x86_64"
  CPP_DIR="$FLUTTER_DIR/android/app/src/main/cpp"
  mkdir -p "$JNI_ARM64" "$JNI_X86_64" "$CPP_DIR"
  cp "$ROOT_DIR/target/aarch64-linux-android/release/libzhuo_ffi.so" "$JNI_ARM64/libzhuo_ffi.so"
  cp "$ROOT_DIR/target/x86_64-linux-android/release/libzhuo_ffi.so" "$JNI_X86_64/libzhuo_ffi.so"
  cp "$ROOT_DIR/crates/zhuo-ffi/include/zhuo_ffi.h" "$CPP_DIR/zhuo_ffi.h"
fi

echo "[flutter-ffi] DONE"

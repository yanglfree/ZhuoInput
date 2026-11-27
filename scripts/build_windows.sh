#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WIN_DIR="$ROOT_DIR/platforms/windows"
DICT_SRC="$ROOT_DIR/data/compiled/system.zdict"
XWIN_DIR="${ZHUO_XWIN_DIR:-$ROOT_DIR/build/xwin-sdk}"
BUILD_ROOT="$ROOT_DIR/build/windows"
DIST_DIR="$BUILD_ROOT/dist"
APP_VERSION="${ZHUO_VERSION:-0.2.1}"

RUN_TESTS=0
BUILD_ALL_ARCHS=1
for arg in "$@"; do
  case "$arg" in
    --test) RUN_TESTS=1 ;;
    --x64-only) BUILD_ALL_ARCHS=0 ;;
  esac
done

export PATH="/opt/homebrew/opt/llvm/bin:/opt/homebrew/opt/lld/bin:$PATH"

cd "$ROOT_DIR"

if [[ ! -s "$DICT_SRC" ]]; then
  echo "[windows] system.zdict not found, running fetch_and_build_dict.sh..."
  "$ROOT_DIR/scripts/fetch_and_build_dict.sh"
fi

echo "[windows] generating deterministic Windows icon..."
python3 "$ROOT_DIR/scripts/generate_windows_assets.py" "$WIN_DIR/resources/zhuo.ico"

# 1. Host tests on macOS linking portable Windows C++20 core + real libzhuo_ffi.a + system.zdict
if [[ "$RUN_TESTS" -eq 1 ]]; then
  echo "[windows] building host libzhuo_ffi.a and zhuo_win_host_tests..."
  cargo build --release -p zhuo-ffi
  cmake -S "$WIN_DIR" -B "$BUILD_ROOT/host-tests" -G Ninja \
    -DZHUO_WIN_BUILD_HOST_TESTS=ON \
    -DZHUO_BUILD_TIP=OFF \
    -DZHUO_BUILD_BROKER=OFF \
    -DZHUO_APP_VERSION="$APP_VERSION" \
    -DZHUO_FFI_LIB="$ROOT_DIR/target/release/libzhuo_ffi.a"
  cmake --build "$BUILD_ROOT/host-tests"
  "$BUILD_ROOT/host-tests/zhuo_win_host_tests" --dict "$DICT_SRC"
fi

# 2. Cross-compile Windows MSVC artifacts via Rust + clang-cl + lld-link + xwin
if [[ ! -d "$XWIN_DIR/crt" || ! -d "$XWIN_DIR/sdk" ]]; then
  echo "[windows] ERROR: Missing xwin SDK at $XWIN_DIR. Run: xwin --accept-license --arch x86_64,x86,aarch64 splat --output \"$XWIN_DIR\"" >&2
  exit 1
fi

for tool in clang-cl lld-link llvm-rc llvm-lib llvm-readobj cmake ninja makensis; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "[windows] ERROR: Required tool '$tool' not found in PATH" >&2
    exit 1
  fi
done

ensure_target() {
  local t="$1"
  if ! rustup target list --installed | grep -qx "$t"; then
    echo "[windows] adding Rust target $t..."
    rustup target add "$t"
  fi
}

echo "[windows] building Rust x86_64-pc-windows-msvc (zhuo-ffi + zhuo-cli)..."
ensure_target "x86_64-pc-windows-msvc"
RUSTFLAGS="-C target-feature=+crt-static -L native=$XWIN_DIR/crt/lib/x86_64 -L native=$XWIN_DIR/sdk/lib/ucrt/x86_64 -L native=$XWIN_DIR/sdk/lib/um/x86_64" \
CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_LINKER="lld-link" \
  cargo build --release --target x86_64-pc-windows-msvc -p zhuo-ffi -p zhuo-cli

echo "[windows] building x64 zhuo_tip64.dll, ZhuoBroker.exe, ZhuoWinTests.exe..."
cmake -S "$WIN_DIR" -B "$BUILD_ROOT/x64" -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$WIN_DIR/cmake/clang-cl-xwin.cmake" \
  -DCMAKE_BUILD_TYPE=Release \
  -DZHUO_WIN_ARCH=x64 \
  -DZHUO_APP_VERSION="$APP_VERSION" \
  -DZHUO_XWIN_DIR="$XWIN_DIR" \
  -DZHUO_BUILD_TIP=ON \
  -DZHUO_BUILD_BROKER=ON \
  -DZHUO_FFI_LIB="$ROOT_DIR/target/x86_64-pc-windows-msvc/release/zhuo_ffi.lib"
cmake --build "$BUILD_ROOT/x64"

if [[ "$BUILD_ALL_ARCHS" -eq 1 ]]; then
  echo "[windows] building x86 WoW64 zhuo_tip32.dll..."
  cmake -S "$WIN_DIR" -B "$BUILD_ROOT/x86" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$WIN_DIR/cmake/clang-cl-xwin.cmake" \
    -DCMAKE_BUILD_TYPE=Release \
    -DZHUO_WIN_ARCH=x86 \
    -DZHUO_XWIN_DIR="$XWIN_DIR" \
    -DZHUO_BUILD_TIP=ON \
    -DZHUO_BUILD_BROKER=OFF
  cmake --build "$BUILD_ROOT/x86"

  echo "[windows] building Rust aarch64-pc-windows-msvc (zhuo-ffi + zhuo-cli) & arm64 binaries..."
  ensure_target "aarch64-pc-windows-msvc"
  RUSTFLAGS="-C target-feature=+crt-static -L native=$XWIN_DIR/crt/lib/aarch64 -L native=$XWIN_DIR/sdk/lib/ucrt/aarch64 -L native=$XWIN_DIR/sdk/lib/um/aarch64" \
  CARGO_TARGET_AARCH64_PC_WINDOWS_MSVC_LINKER="lld-link" \
    cargo build --release --target aarch64-pc-windows-msvc -p zhuo-ffi -p zhuo-cli
  cmake -S "$WIN_DIR" -B "$BUILD_ROOT/arm64" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$WIN_DIR/cmake/clang-cl-xwin.cmake" \
    -DCMAKE_BUILD_TYPE=Release \
    -DZHUO_WIN_ARCH=arm64 \
    -DZHUO_APP_VERSION="$APP_VERSION" \
    -DZHUO_XWIN_DIR="$XWIN_DIR" \
    -DZHUO_BUILD_TIP=ON \
    -DZHUO_BUILD_BROKER=ON \
    -DZHUO_FFI_LIB="$ROOT_DIR/target/aarch64-pc-windows-msvc/release/zhuo_ffi.lib"
  cmake --build "$BUILD_ROOT/arm64"
fi

# 3. Verify PE headers, undecorated COM exports, and zero dynamic VCRUNTIME dependencies
verify_pe() {
  local bin="$1"
  local expected_arch="$2"
  local check_com_exports="$3"
  local info
  info="$(llvm-readobj --file-headers --coff-imports --coff-exports "$bin")"
  echo "$info" | grep -q "Machine: $expected_arch" || {
    echo "[windows] ERROR: $bin unexpected machine (expected $expected_arch)" >&2
    exit 1
  }
  if echo "$info" | grep -qiE "VCRUNTIME140|MSVCP140|UCRTBASE"; then
    echo "[windows] ERROR: $bin depends on dynamic MSVC/UCRT runtime!" >&2
    exit 1
  fi
  if [[ "$check_com_exports" == "1" ]]; then
    for sym in DllCanUnloadNow DllGetClassObject DllRegisterServer DllUnregisterServer; do
      echo "$info" | grep -q "Name: $sym" || {
        echo "[windows] ERROR: $bin missing COM export $sym" >&2
        exit 1
      }
    done
  fi
}

echo "[windows] verifying PE headers, static CRT, and COM exports..."
verify_pe "$BUILD_ROOT/x64/zhuo_tip64.dll" "IMAGE_FILE_MACHINE_AMD64" 1
verify_pe "$BUILD_ROOT/x64/ZhuoBroker.exe" "IMAGE_FILE_MACHINE_AMD64" 0
verify_pe "$BUILD_ROOT/x64/ZhuoWinTests.exe" "IMAGE_FILE_MACHINE_AMD64" 0
if [[ "$BUILD_ALL_ARCHS" -eq 1 ]]; then
  verify_pe "$BUILD_ROOT/x86/zhuo_tip32.dll" "IMAGE_FILE_MACHINE_I386" 1
  verify_pe "$BUILD_ROOT/arm64/zhuo_tip_arm64.dll" "IMAGE_FILE_MACHINE_ARM64" 1
  verify_pe "$BUILD_ROOT/arm64/ZhuoBroker.exe" "IMAGE_FILE_MACHINE_ARM64" 0
fi

# 4. Stage distribution directory and build NSIS installer
rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"
cp "$BUILD_ROOT/x64/ZhuoBroker.exe" "$DIST_DIR/"
cp "$BUILD_ROOT/x64/zhuo_tip64.dll" "$DIST_DIR/"
cp "$BUILD_ROOT/x64/ZhuoWinTests.exe" "$DIST_DIR/"
cp "$ROOT_DIR/target/x86_64-pc-windows-msvc/release/zhuo-cli.exe" "$DIST_DIR/"
cp "$DICT_SRC" "$DIST_DIR/system.zdict"
if [[ "$BUILD_ALL_ARCHS" -eq 1 ]]; then
  cp "$BUILD_ROOT/x86/zhuo_tip32.dll" "$DIST_DIR/"
  cp "$BUILD_ROOT/arm64/zhuo_tip_arm64.dll" "$DIST_DIR/"
  cp "$BUILD_ROOT/arm64/ZhuoBroker.exe" "$DIST_DIR/ZhuoBroker-arm64.exe"
  cp "$ROOT_DIR/target/aarch64-pc-windows-msvc/release/zhuo-cli.exe" "$DIST_DIR/zhuo-cli-arm64.exe"
fi

echo "[windows] packaging NSIS installer ZhuoInputSetup-x64.exe (v$APP_VERSION)..."
makensis -DAPP_VERSION="$APP_VERSION" -DWIN_ARCH=x64 -DDIST_DIR="$DIST_DIR" -DOUT_FILE="$DIST_DIR/ZhuoInputSetup-x64.exe" "$WIN_DIR/installer/ZhuoInput.nsi"

if [[ "$BUILD_ALL_ARCHS" -eq 1 ]]; then
  echo "[windows] packaging NSIS installer ZhuoInputSetup-arm64.exe (v$APP_VERSION)..."
  makensis -DAPP_VERSION="$APP_VERSION" -DWIN_ARCH=arm64 -DDIST_DIR="$DIST_DIR" -DOUT_FILE="$DIST_DIR/ZhuoInputSetup-arm64.exe" "$WIN_DIR/installer/ZhuoInput.nsi"
fi

ls -lh "$DIST_DIR"
echo "[windows] DONE: $DIST_DIR/ZhuoInputSetup-x64.exe"

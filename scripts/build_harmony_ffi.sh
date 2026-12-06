#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OHOS_TARGET="aarch64-unknown-linux-ohos"

OHOS_NDK_HOME="${OHOS_NDK_HOME:-/Users/liang/Library/Huawei/CommandLineTools/current/sdk/default/openharmony/native}"
if [[ ! -d "$OHOS_NDK_HOME/llvm/bin" ]]; then
  echo "[harmony-ffi] ERROR: OHOS NDK not found at $OHOS_NDK_HOME" >&2
  exit 1
fi

if ! rustup target list --installed | grep -qx "$OHOS_TARGET"; then
  if [[ "${ZHUO_OFFLINE:-0}" == "1" || "${CARGO_NET_OFFLINE:-false}" == "true" ]]; then
    echo "[harmony-ffi] ERROR: Rust target $OHOS_TARGET missing while offline." >&2
    exit 1
  fi
  echo "[harmony-ffi] Adding Rust target $OHOS_TARGET..."
  rustup target add "$OHOS_TARGET"
fi

LINKER_BIN="$OHOS_NDK_HOME/llvm/bin/aarch64-unknown-linux-ohos-clang"
AR_BIN="$OHOS_NDK_HOME/llvm/bin/llvm-ar"
if [[ ! -x "$LINKER_BIN" || ! -x "$AR_BIN" ]]; then
  echo "[harmony-ffi] ERROR: Missing NDK clang/llvm-ar under $OHOS_NDK_HOME/llvm/bin" >&2
  exit 1
fi

export CC_aarch64_unknown_linux_ohos="$LINKER_BIN"
export AR_aarch64_unknown_linux_ohos="$AR_BIN"
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_LINKER="$LINKER_BIN"
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_AR="$AR_BIN"

OFFLINE_FLAG=""
if [[ "${ZHUO_OFFLINE:-1}" == "1" || "${CARGO_NET_OFFLINE:-true}" == "true" ]]; then
  export CARGO_NET_OFFLINE=true
  OFFLINE_FLAG="--offline"
fi

echo "[harmony-ffi] Building release libzhuo_ffi.a for $OHOS_TARGET..."
(
  cd "$ROOT_DIR"
  cargo build --release $OFFLINE_FLAG --target "$OHOS_TARGET" -p zhuo-ffi
)

LIB_SRC="$ROOT_DIR/target/$OHOS_TARGET/release/libzhuo_ffi.a"
HDR_SRC="$ROOT_DIR/crates/zhuo-ffi/include/zhuo_ffi.h"
DICT_SRC="$ROOT_DIR/data/compiled/system.zdict"
HW_SRC="$ROOT_DIR/data/compiled/handwriting.zhand"

if [[ ! -f "$DICT_SRC" ]]; then
  echo "[harmony-ffi] ERROR: Missing compiled dictionary $DICT_SRC" >&2
  exit 1
fi

LIBS_DST="$ROOT_DIR/platforms/harmonyos/entry/src/main/cpp/libs/arm64-v8a"
HDR_DST="$ROOT_DIR/platforms/harmonyos/entry/src/main/cpp/zhuo_ffi.h"
RAW_DST="$ROOT_DIR/platforms/harmonyos/entry/src/main/resources/rawfile/system.zdict"
HW_DST="$ROOT_DIR/platforms/harmonyos/entry/src/main/resources/rawfile/handwriting.zhand"

mkdir -p "$LIBS_DST" "$(dirname "$RAW_DST")"
cp "$LIB_SRC" "$LIBS_DST/libzhuo_ffi.a"
cp "$HDR_SRC" "$HDR_DST"
cp "$DICT_SRC" "$RAW_DST"
if [[ -f "$HW_SRC" ]]; then
  cp "$HW_SRC" "$HW_DST"
fi

ls -lh "$LIBS_DST/libzhuo_ffi.a" "$HDR_DST" "$RAW_DST"
echo "[harmony-ffi] DONE"

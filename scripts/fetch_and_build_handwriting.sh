#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RAW_DIR="$ROOT_DIR/data/raw/handwriting"
COMPILED_OUT="$ROOT_DIR/data/compiled/handwriting.zhand"

mkdir -p "$RAW_DIR" "$ROOT_DIR/data/compiled"

fetch_if_missing() {
  local url="$1"
  local dest="$2"
  if [[ -s "$dest" ]]; then
    echo "[handwriting] cached: $dest"
    return 0
  fi
  if [[ "${ZHUO_OFFLINE:-0}" == "1" ]]; then
    echo "[handwriting] offline mode active, skipping download: $dest"
    return 1
  fi
  echo "[handwriting] downloading: $url"
  curl -fL --retry 3 --connect-timeout 15 --max-time 180 -o "${dest}.tmp" "$url"
  mv "${dest}.tmp" "$dest"
}

MAKEMEAHANZI_FILE="$RAW_DIR/makemeahanzi_graphics.txt"
ANIMCJK_HANS_FILE="$RAW_DIR/animcjk_zh_hans.txt"
ANIMCJK_HANT_FILE="$RAW_DIR/animcjk_zh_hant.txt"

HAVE_FULL=1
if ! fetch_if_missing \
  "https://raw.githubusercontent.com/skishore/makemeahanzi/master/graphics.txt" \
  "$MAKEMEAHANZI_FILE"; then
  HAVE_FULL=0
fi
fetch_if_missing \
  "https://raw.githubusercontent.com/parsimonhi/animCJK/master/graphicsZhHans.txt" \
  "$ANIMCJK_HANS_FILE" || true
fetch_if_missing \
  "https://raw.githubusercontent.com/parsimonhi/animCJK/master/graphicsZhHant.txt" \
  "$ANIMCJK_HANT_FILE" || true

ARGS=(--out "$COMPILED_OUT")
if [[ "$HAVE_FULL" == "1" && -s "$MAKEMEAHANZI_FILE" ]]; then
  ARGS+=(--makemeahanzi "$MAKEMEAHANZI_FILE")
  if [[ -s "$ANIMCJK_HANS_FILE" ]]; then
    ARGS+=(--animcjk-hans "$ANIMCJK_HANS_FILE")
  fi
  if [[ -s "$ANIMCJK_HANT_FILE" ]]; then
    ARGS+=(--animcjk-hant "$ANIMCJK_HANT_FILE")
  fi
else
  echo "[handwriting] using tracked seed dataset: data/seed/handwriting_seed.jsonl"
  ARGS+=(--makemeahanzi "$ROOT_DIR/data/seed/handwriting_seed.jsonl")
fi

if [[ -s "$ROOT_DIR/data/compiled/system.zdict" ]]; then
  ARGS+=(--dict "$ROOT_DIR/data/compiled/system.zdict")
fi
if [[ -s "$ROOT_DIR/data/raw/rime-ice/8105.dict.yaml" ]]; then
  ARGS+=(--rime-8105 "$ROOT_DIR/data/raw/rime-ice/8105.dict.yaml")
fi
if [[ -s "$ROOT_DIR/data/raw/opencc/STCharacters.txt" ]]; then
  ARGS+=(--opencc-chars "$ROOT_DIR/data/raw/opencc/STCharacters.txt")
fi
if [[ -s "$ROOT_DIR/data/seed/bigrams.tsv" ]]; then
  ARGS+=(--bigrams "$ROOT_DIR/data/seed/bigrams.tsv")
fi

(
  cd "$ROOT_DIR"
  cargo run --release -p zhuo-cli -- build-handwriting "${ARGS[@]}"
)

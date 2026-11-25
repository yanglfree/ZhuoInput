#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RAW_DIR="$ROOT_DIR/data/raw"
SEED_DIR="$ROOT_DIR/data/seed"
COMPILED_DIR="$ROOT_DIR/data/compiled"
DICT_OUT="$COMPILED_DIR/system.zdict"

mkdir -p "$RAW_DIR/rime-ice" "$RAW_DIR/opencc" "$COMPILED_DIR"

fetch_if_missing() {
  local url="$1"
  local dest="$2"
  if [[ -s "$dest" ]]; then
    echo "[dict] cached: $dest"
    return 0
  fi
  echo "[dict] downloading: $url"
  curl -fL --retry 3 --connect-timeout 10 --max-time 120 -o "${dest}.tmp" "$url"
  mv "${dest}.tmp" "$dest"
}

RIME_BASE="https://raw.githubusercontent.com/iDvel/rime-ice/main"
fetch_if_missing "$RIME_BASE/cn_dicts/8105.dict.yaml" "$RAW_DIR/rime-ice/8105.dict.yaml"
fetch_if_missing "$RIME_BASE/cn_dicts/base.dict.yaml" "$RAW_DIR/rime-ice/base.dict.yaml"
fetch_if_missing "$RIME_BASE/cn_dicts/others.dict.yaml" "$RAW_DIR/rime-ice/others.dict.yaml"

OPENCC_BASE="https://raw.githubusercontent.com/BYVoid/OpenCC/master/data/dictionary"
fetch_if_missing "$OPENCC_BASE/STCharacters.txt" "$RAW_DIR/opencc/STCharacters.txt"
fetch_if_missing "$OPENCC_BASE/STPhrases.txt" "$RAW_DIR/opencc/STPhrases.txt"

cd "$ROOT_DIR"
cargo run --release -p zhuo-cli -- build-dict \
  --out "$DICT_OUT" \
  --rime "$RAW_DIR/rime-ice/8105.dict.yaml" \
  --rime "$RAW_DIR/rime-ice/base.dict.yaml" \
  --rime "$RAW_DIR/rime-ice/others.dict.yaml" \
  --tsv "$SEED_DIR/seed_chars_words.tsv" \
  --bigrams "$SEED_DIR/bigrams.tsv" \
  --s2t-chars "$RAW_DIR/opencc/STCharacters.txt" \
  --s2t-phrases "$RAW_DIR/opencc/STPhrases.txt" \
  --s2t-phrases "$SEED_DIR/s2t_phrases.tsv"

echo "[dict] built: $DICT_OUT ($(du -h "$DICT_OUT" | awk '{print $1}'))"

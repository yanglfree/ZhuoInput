#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RAW_DIR="$ROOT_DIR/data/raw"
CORPUS_DIR="$RAW_DIR/corpora"
SEED_DIR="$ROOT_DIR/data/seed"
COMPILED_DIR="$ROOT_DIR/data/compiled"
DICT_OUT="$COMPILED_DIR/system.zdict"
BIGRAMS_CORPUS="$RAW_DIR/bigrams_corpus.tsv"
UNIGRAMS_CORPUS="$RAW_DIR/unigrams_corpus.tsv"

mkdir -p "$RAW_DIR/rime-ice" "$RAW_DIR/opencc" "$CORPUS_DIR" "$COMPILED_DIR"

fetch_if_missing() {
  local url="$1"
  local dest="$2"
  if [[ -s "$dest" ]]; then
    echo "[dict] cached: $dest"
    return 0
  fi
  if [[ "${ZHUO_OFFLINE:-0}" == "1" ]]; then
    echo "[dict] ERROR: offline mode active and missing required file: $dest" >&2
    return 1
  fi
  echo "[dict] downloading: $url"
  curl -fL --retry 3 --connect-timeout 15 --max-time 300 -o "${dest}.tmp" "$url"
  mv "${dest}.tmp" "$dest"
}

fetch_large_parallel() {
  local url="$1"
  local dest="$2"
  if [[ -s "$dest" ]]; then
    echo "[dict] cached: $dest"
    return 0
  fi
  if [[ "${ZHUO_OFFLINE:-0}" == "1" ]]; then
    echo "[dict] ERROR: offline mode active and missing required file: $dest" >&2
    return 1
  fi
  echo "[dict] downloading (parallel range): $url"
  if python3 - "$url" "${dest}.tmp" <<'PY'
import os
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor

url, tmp_path = sys.argv[1], sys.argv[2]
req = urllib.request.Request(url, headers={"Range": "bytes=0-0"})
with urllib.request.urlopen(req, timeout=20) as r:
    cdn_url = r.geturl()
    cr = r.headers.get("Content-Range", "")
    if "/" not in cr:
        raise RuntimeError(f"Server does not expose Content-Range: {cr!r}")
    total_size = int(cr.split("/")[-1])

chunk_size = 4 * 1024 * 1024
ranges = [(s, min(s + chunk_size - 1, total_size - 1)) for s in range(0, total_size, chunk_size)]

with open(tmp_path, "wb") as f:
    f.truncate(total_size)

def download_chunk(idx_range):
    s, e = idx_range
    for attempt in range(4):
        try:
            rq = urllib.request.Request(cdn_url, headers={"Range": f"bytes={s}-{e}"})
            with urllib.request.urlopen(rq, timeout=45) as resp:
                data = resp.read()
            if len(data) != (e - s + 1):
                raise RuntimeError(f"Short read {len(data)} != {e - s + 1}")
            with open(tmp_path, "r+b") as f:
                f.seek(s)
                f.write(data)
            return len(data)
        except Exception:
            if attempt == 3:
                raise

done = 0
with ThreadPoolExecutor(max_workers=16) as ex:
    for n in ex.map(download_chunk, ranges):
        done += n
if done != total_size:
    raise RuntimeError(f"Size mismatch {done} != {total_size}")
print(f"[dict] fetched {total_size / (1024 * 1024):.1f} MiB -> {tmp_path}")
PY
  then
    mv "${dest}.tmp" "$dest"
  else
    echo "[dict] parallel fetch failed, falling back to curl..."
    rm -f "${dest}.tmp"
    curl -fL --retry 3 --connect-timeout 15 --max-time 900 -o "${dest}.tmp" "$url"
    mv "${dest}.tmp" "$dest"
  fi
}

RIME_BASE="https://raw.githubusercontent.com/iDvel/rime-ice/main"
fetch_if_missing "$RIME_BASE/cn_dicts/8105.dict.yaml" "$RAW_DIR/rime-ice/8105.dict.yaml"
fetch_if_missing "$RIME_BASE/cn_dicts/base.dict.yaml" "$RAW_DIR/rime-ice/base.dict.yaml"
fetch_if_missing "$RIME_BASE/cn_dicts/others.dict.yaml" "$RAW_DIR/rime-ice/others.dict.yaml"

OPENCC_BASE="https://raw.githubusercontent.com/BYVoid/OpenCC/master/data/dictionary"
fetch_if_missing "$OPENCC_BASE/STCharacters.txt" "$RAW_DIR/opencc/STCharacters.txt"
fetch_if_missing "$OPENCC_BASE/STPhrases.txt" "$RAW_DIR/opencc/STPhrases.txt"

WIKI_JSON="$CORPUS_DIR/wikipedia-cn-20230720-filtered.json"
LCCC_GZ="$CORPUS_DIR/lccc_base_train.jsonl.gz"
LCCC_JSONL="$CORPUS_DIR/lccc_base_train.jsonl"
BAAI_PROG_JSONL="$CORPUS_DIR/baai_prog_zh.jsonl"
BAAI_NEWS_JSONL="$CORPUS_DIR/baai_news_zh.jsonl"
WANXIANG_DIR="$RAW_DIR/wanxiang"
WANXIANG_DICTS="$WANXIANG_DIR/dicts"
WANXIANG_ZIP="$WANXIANG_DIR/dicts.zip"
WANXIANG_GRAM="$WANXIANG_DIR/wanxiang-lts-zh-hans.gram"

mkdir -p "$WANXIANG_DIR"

fetch_large_parallel \
  "https://huggingface.co/datasets/pleisto/wikipedia-cn-20230720-filtered/resolve/main/wikipedia-cn-20230720-filtered.json" \
  "$WIKI_JSON"
fetch_large_parallel \
  "https://huggingface.co/datasets/silver/lccc/resolve/main/lccc_base_train.jsonl.gz" \
  "$LCCC_GZ"

if [[ ! -s "$LCCC_JSONL" ]]; then
  echo "[dict] decompressing $LCCC_GZ -> $LCCC_JSONL"
  gzip -dc "$LCCC_GZ" > "${LCCC_JSONL}.tmp"
  mv "${LCCC_JSONL}.tmp" "$LCCC_JSONL"
else
  echo "[dict] cached: $LCCC_JSONL"
fi

fetch_if_missing \
  "https://github.com/amzxyz/rime-wanxiang-data/releases/download/dict-nightly/dicts.zip" \
  "$WANXIANG_ZIP"
if [[ ! -s "$WANXIANG_DICTS/zi.dict.yaml" ]]; then
  unzip -oq "$WANXIANG_ZIP" -d "$WANXIANG_DIR"
fi
fetch_large_parallel \
  "https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram" \
  "$WANXIANG_GRAM"

cd "$ROOT_DIR"

# Stage 1: build base dictionary (without corpus bigrams) to segment the open corpora
BASE_DICT_TMP="$COMPILED_DIR/system_base.tmp.zdict"
cargo run --offline --release -p zhuo-cli -- build-dict \
  --out "$BASE_DICT_TMP" \
  --rime "$RAW_DIR/rime-ice/8105.dict.yaml" \
  --rime "$RAW_DIR/rime-ice/base.dict.yaml" \
  --rime "$RAW_DIR/rime-ice/others.dict.yaml" \
  --wanxiang-dir "$WANXIANG_DICTS" \
  --tsv "$SEED_DIR/seed_chars_words.tsv" \
  --bigrams "$SEED_DIR/bigrams.tsv" \
  --s2t-chars "$RAW_DIR/opencc/STCharacters.txt" \
  --s2t-phrases "$RAW_DIR/opencc/STPhrases.txt" \
  --s2t-phrases "$SEED_DIR/s2t_phrases.tsv"

# Stage 2: extract statistical PMI bigrams & calibrated unigrams from open corpora
CORPUS_ARGS=(--corpus "${WIKI_JSON}:1" --corpus "${LCCC_JSONL}:1")
if [[ -s "$BAAI_PROG_JSONL" ]]; then
  CORPUS_ARGS+=(--corpus "${BAAI_PROG_JSONL}:3")
fi
if [[ -s "$BAAI_NEWS_JSONL" ]]; then
  CORPUS_ARGS+=(--corpus "${BAAI_NEWS_JSONL}:3")
fi
GRAM_ARGS=()
if [[ -s "$WANXIANG_GRAM" ]]; then
  GRAM_ARGS+=(--wanxiang-gram "$WANXIANG_GRAM")
fi
if [[ -d "$WANXIANG_DICTS" ]]; then
  GRAM_ARGS+=(--wanxiang-dir "$WANXIANG_DICTS")
fi

if [[ ! -s "$BIGRAMS_CORPUS" || ! -s "$UNIGRAMS_CORPUS" || "${ZHUO_REBUILD_BIGRAMS:-0}" == "1" ]]; then
  cargo run --offline --release -p zhuo-cli -- build-bigrams \
    --dict "$BASE_DICT_TMP" \
    "${CORPUS_ARGS[@]}" \
    "${GRAM_ARGS[@]}" \
    --out "$BIGRAMS_CORPUS" \
    --out-unigrams "$UNIGRAMS_CORPUS" \
    --top 950000 \
    --min-count 5
else
  echo "[dict] cached: $BIGRAMS_CORPUS & $UNIGRAMS_CORPUS (set ZHUO_REBUILD_BIGRAMS=1 to regenerate)"
fi
rm -f "$BASE_DICT_TMP"

# Stage 3: compile final system.zdict merging calibrated unigrams, curated seed entries, and bigrams
cargo run --offline --release -p zhuo-cli -- build-dict \
  --out "$DICT_OUT" \
  --rime "$RAW_DIR/rime-ice/8105.dict.yaml" \
  --rime "$RAW_DIR/rime-ice/base.dict.yaml" \
  --rime "$RAW_DIR/rime-ice/others.dict.yaml" \
  --wanxiang-dir "$WANXIANG_DICTS" \
  --tsv "$SEED_DIR/seed_chars_words.tsv" \
  --corpus-unigrams "$UNIGRAMS_CORPUS" \
  --bigrams "$BIGRAMS_CORPUS" \
  --bigrams "$SEED_DIR/bigrams.tsv" \
  --s2t-chars "$RAW_DIR/opencc/STCharacters.txt" \
  --s2t-phrases "$RAW_DIR/opencc/STPhrases.txt" \
  --s2t-phrases "$SEED_DIR/s2t_phrases.tsv"

echo "[dict] built: $DICT_OUT ($(du -h "$DICT_OUT" | awk '{print $1}'))"

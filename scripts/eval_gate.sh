#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DICT_PATH="${ZHUO_EVAL_DICT:-$ROOT_DIR/data/compiled/system.zdict}"
BASELINE_JSON="${ZHUO_EVAL_BASELINE:-$ROOT_DIR/data/eval/baseline.json}"
LATEST_JSON="$ROOT_DIR/build/eval/latest.json"

cd "$ROOT_DIR"

if [[ ! -s "$DICT_PATH" ]]; then
  echo "[eval-gate] missing dictionary: $DICT_PATH" >&2
  exit 1
fi

mkdir -p "$ROOT_DIR/build/eval"

cargo run --release -p zhuo-cli -- eval \
  --dict "$DICT_PATH" \
  --corpus data/eval/dev.tsv \
  --corpus data/eval/test.tsv \
  --quiet-misses \
  --json "$LATEST_JSON"

if [[ "${1:-}" == "--update-baseline" ]]; then
  cp "$LATEST_JSON" "$BASELINE_JSON"
  echo "[eval-gate] updated baseline at $BASELINE_JSON"
  exit 0
fi

if [[ ! -f "$BASELINE_JSON" ]]; then
  echo "[eval-gate] missing baseline JSON: $BASELINE_JSON (run with --update-baseline to initialize)" >&2
  exit 1
fi

python3 - "$BASELINE_JSON" "$LATEST_JSON" <<'PY'
import json
import sys

baseline_path, latest_path = sys.argv[1], sys.argv[2]
with open(baseline_path, "r", encoding="utf-8") as f:
    base = json.load(f)
with open(latest_path, "r", encoding="utf-8") as f:
    cur = json.load(f)

cur_by_name = {c["corpus"]: c for c in cur["corpora"]}
failures = []

for b in base["corpora"]:
    name = b["corpus"]
    if name not in cur_by_name:
        failures.append(f"{name}: missing from latest eval output")
        continue
    c = cur_by_name[name]
    for metric in ("top1_pct", "top3_pct", "top5_pct"):
        delta = c[metric] - b[metric]
        if delta < -0.5:
            failures.append(
                f"{name} {metric} regressed: {b[metric]:.2f}% -> {c[metric]:.2f}% (delta {delta:+.2f}pp)"
            )
    if c["p99_us"] > 1000.0:
        failures.append(
            f"{name} latency P99 exceeded 1.0 ms: {c['p99_us']:.1f} us"
        )
    if c["english_interference_empty_pct"] > 0.0:
        failures.append(
            f"{name} empty-lexicon English interference must be 0%, got {c['english_interference_empty_pct']:.2f}%"
        )
    eng_delta = c["english_interference_200_pct"] - b["english_interference_200_pct"]
    if eng_delta > 0.5:
        failures.append(
            f"{name} 200-word English interference regressed: {b['english_interference_200_pct']:.2f}% -> {c['english_interference_200_pct']:.2f}% (delta {eng_delta:+.2f}pp)"
        )

if failures:
    print("[eval-gate] FAILED:", file=sys.stderr)
    for msg in failures:
        print(f"  - {msg}", file=sys.stderr)
    sys.exit(1)

print("[eval-gate] PASSED against baseline.")
for c in cur["corpora"]:
    print(
        f"  {c['corpus']}: Top-1={c['top1_pct']:.2f}% Top-3={c['top3_pct']:.2f}% Top-5={c['top5_pct']:.2f}% "
        f"P99={c['p99_us']:.1f}us Eng200={c['english_interference_200_pct']:.2f}%"
    )
PY

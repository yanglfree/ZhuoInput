#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DOWNLOADS_DIR="$ROOT_DIR/website/downloads"
BUCKET_NAME="${ZHUO_R2_BUCKET:-zhuoinput-releases}"
VERSION="${ZHUO_VERSION:-0.2.1}"
SKIP_UPLOAD=0
NO_PRUNE=0

for arg in "$@"; do
  case "$arg" in
    --skip-upload) SKIP_UPLOAD=1 ;;
    --no-prune) NO_PRUNE=1 ;;
    -h|--help)
      echo "Usage: $0 [--skip-upload] [--no-prune]"
      exit 0
      ;;
    *)
      echo "[cloudflare] Unknown flag: $arg" >&2
      exit 1
      ;;
  esac
done

cd "$ROOT_DIR"

if ! command -v wrangler >/dev/null 2>&1; then
  echo "[cloudflare] ERROR: wrangler CLI not found in PATH" >&2
  exit 1
fi

if [[ ! -f "$DOWNLOADS_DIR/SHA256SUMS.txt" ]]; then
  echo "[cloudflare] ERROR: Missing $DOWNLOADS_DIR/SHA256SUMS.txt. Run ./scripts/publish_release.py first." >&2
  exit 1
fi

echo "[cloudflare] Verifying website release consistency..."
python3 "$ROOT_DIR/scripts/check_website.py"

echo "[cloudflare] Verifying local installer checksums..."
(cd "$DOWNLOADS_DIR" && shasum -a 256 -c SHA256SUMS.txt)

# Manifest entries: filename<TAB>content-type
manifest_uploads() {
  python3 - "$ROOT_DIR" <<'PY'
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
releases = json.loads((root / "website/releases.json").read_text(encoding="utf-8"))
content_types = {
    "dmg": "application/x-apple-diskimage",
    "pkg": "application/octet-stream",
    "exe": "application/vnd.microsoft.portable-executable",
    "apk": "application/vnd.android.package-archive",
    "hap": "application/octet-stream",
    "zip": "application/zip",
}
seen = set()
for platform in releases.get("platforms", {}).values():
    for slot in ("primary", "secondary"):
        item = platform.get(slot)
        if not item or not item.get("filename"):
            continue
        name = item["filename"]
        if name in seen:
            continue
        seen.add(name)
        ctype = content_types.get(name.rsplit(".", 1)[-1].lower(), "application/octet-stream")
        print(f"{name}\t{ctype}")
PY
}

# Historical versions still inside the retention window (so their links keep working).
history_uploads() {
  python3 - "$ROOT_DIR" <<'PY'
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
history_path = root / "website/releases-history.json"
if not history_path.is_file():
    raise SystemExit(0)
history = json.loads(history_path.read_text(encoding="utf-8"))
keep = int(history.get("retention", 5))
entries = sorted(
    history.get("releases", []),
    key=lambda e: (tuple(int(p) for p in e["version"].split(".")), e.get("builtAt", "")),
    reverse=True,
)[:keep]
content_types = {
    "dmg": "application/x-apple-diskimage",
    "pkg": "application/octet-stream",
    "exe": "application/vnd.microsoft.portable-executable",
    "apk": "application/vnd.android.package-archive",
}
for entry in entries:
    for files in entry.get("platforms", {}).values():
        for item in files:
            name = item["filename"]
            ctype = content_types.get(name.rsplit(".", 1)[-1].lower(), "application/octet-stream")
            print(f"{name}\t{ctype}")
PY
}

if [[ "$SKIP_UPLOAD" -eq 0 ]]; then
  echo "[cloudflare] Ensuring R2 bucket '$BUCKET_NAME' exists..."
  # `wrangler r2 bucket list` is paginated (20 by default), so probe an object instead.
  if wrangler r2 object get "$BUCKET_NAME/downloads/SHA256SUMS.txt" --file /dev/null --remote >/dev/null 2>&1; then
    echo "[cloudflare] R2 bucket '$BUCKET_NAME' already exists."
  else
    create_log="$(mktemp)"
    if printf 'y\n' | wrangler r2 bucket create "$BUCKET_NAME" >"$create_log" 2>&1; then
      echo "[cloudflare] Created R2 bucket '$BUCKET_NAME'."
    elif grep -qi "already exists" "$create_log"; then
      echo "[cloudflare] R2 bucket '$BUCKET_NAME' already exists."
    else
      cat "$create_log" >&2
      rm -f "$create_log"
      exit 1
    fi
    rm -f "$create_log"
  fi

  upload_r2() {
    local file="$1"
    local ctype="$2"
    local path="$DOWNLOADS_DIR/$file"
    if [[ ! -f "$path" ]]; then
      echo "[cloudflare] ERROR: Missing release artifact $path" >&2
      exit 1
    fi
    # Immutable versioned files that are already online do not need re-uploading.
    if [[ "$file" != *"$VERSION"* ]] \
      && curl -fsI -o /dev/null "https://zhuoinput.youdroid.top/downloads/$file" 2>/dev/null; then
      echo "[cloudflare] $file already in R2, skipping upload"
      return 0
    fi
    echo "[cloudflare] Uploading $file to r2://$BUCKET_NAME/downloads/$file ..."
    wrangler r2 object put "$BUCKET_NAME/downloads/$file" \
      --file "$path" \
      --content-type "$ctype" \
      --content-disposition "attachment; filename=\"$file\"" \
      --cache-control "public, max-age=31536000, immutable" \
      --remote
  }

  while IFS=$'\t' read -r file ctype; do
    [[ -z "$file" ]] && continue
    upload_r2 "$file" "$ctype"
  done < <(manifest_uploads)

  while IFS=$'\t' read -r file ctype; do
    [[ -z "$file" ]] && continue
    upload_r2 "$file" "$ctype"
  done < <(history_uploads)

  echo "[cloudflare] Uploading SHA256SUMS.txt ..."
  wrangler r2 object put "$BUCKET_NAME/downloads/SHA256SUMS.txt" \
    --file "$DOWNLOADS_DIR/SHA256SUMS.txt" \
    --content-type "text/plain; charset=utf-8" \
    --content-disposition "inline; filename=\"SHA256SUMS.txt\"" \
    --cache-control "public, max-age=300" \
    --remote
fi

if [[ "$NO_PRUNE" -eq 0 ]]; then
  echo "[cloudflare] Pruning releases outside the download window..."
  python3 "$ROOT_DIR/scripts/prune_releases.py" --yes
fi

echo "[cloudflare] Re-syncing static pages and verifying consistency..."
python3 "$ROOT_DIR/scripts/sync_website_releases.py"
python3 "$ROOT_DIR/scripts/check_website.py"

echo "[cloudflare] Running wrangler deploy --dry-run..."
wrangler deploy --dry-run

echo "[cloudflare] Deploying Worker + Static Assets to Cloudflare..."
wrangler deploy

echo "[cloudflare] DONE: https://zhuoinput.youdroid.top/ (ime.youdroid.top -> 301 canonical)"

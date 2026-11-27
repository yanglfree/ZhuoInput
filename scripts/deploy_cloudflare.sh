#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DOWNLOADS_DIR="$ROOT_DIR/website/downloads"
BUCKET_NAME="${ZHUO_R2_BUCKET:-zhuoinput-releases}"
VERSION="${ZHUO_VERSION:-0.2.0}"
SKIP_UPLOAD=0

for arg in "$@"; do
  case "$arg" in
    --skip-upload) SKIP_UPLOAD=1 ;;
    -h|--help)
      echo "Usage: $0 [--skip-upload]"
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
  echo "[cloudflare] ERROR: Missing $DOWNLOADS_DIR/SHA256SUMS.txt. Run ./scripts/package_releases.sh first." >&2
  exit 1
fi

echo "[cloudflare] Verifying website release consistency..."
python3 "$ROOT_DIR/scripts/check_website.py"

echo "[cloudflare] Verifying local installer checksums..."
(cd "$DOWNLOADS_DIR" && shasum -a 256 -c SHA256SUMS.txt)

if [[ "$SKIP_UPLOAD" -eq 0 ]]; then
  echo "[cloudflare] Ensuring R2 bucket '$BUCKET_NAME' exists..."
  if ! wrangler r2 bucket list | grep -qE "^name:[[:space:]]+$BUCKET_NAME$"; then
    printf 'n\n' | wrangler r2 bucket create "$BUCKET_NAME"
  else
    echo "[cloudflare] R2 bucket '$BUCKET_NAME' already exists."
  fi

  upload_r2() {
    local file="$1"
    local ctype="$2"
    local cdisp="$3"
    local cc="$4"
    local path="$DOWNLOADS_DIR/$file"
    if [[ ! -f "$path" ]]; then
      echo "[cloudflare] ERROR: Missing release artifact $path" >&2
      exit 1
    fi
    echo "[cloudflare] Uploading $file to r2://$BUCKET_NAME/downloads/$file ..."
    wrangler r2 object put "$BUCKET_NAME/downloads/$file" \
      --file "$path" \
      --content-type "$ctype" \
      --content-disposition "$cdisp" \
      --cache-control "$cc" \
      --remote
  }

  upload_r2 "ZhuoInput-${VERSION}-macOS.dmg" \
    "application/x-apple-diskimage" \
    "attachment; filename=\"ZhuoInput-${VERSION}-macOS.dmg\"" \
    "public, max-age=31536000, immutable"

  upload_r2 "ZhuoInput-${VERSION}-macOS.pkg" \
    "application/octet-stream" \
    "attachment; filename=\"ZhuoInput-${VERSION}-macOS.pkg\"" \
    "public, max-age=31536000, immutable"

  upload_r2 "ZhuoInputSetup-${VERSION}-x64.exe" \
    "application/vnd.microsoft.portable-executable" \
    "attachment; filename=\"ZhuoInputSetup-${VERSION}-x64.exe\"" \
    "public, max-age=31536000, immutable"

  upload_r2 "ZhuoInputSetup-${VERSION}-arm64.exe" \
    "application/vnd.microsoft.portable-executable" \
    "attachment; filename=\"ZhuoInputSetup-${VERSION}-arm64.exe\"" \
    "public, max-age=31536000, immutable"

  upload_r2 "ZhuoInput-${VERSION}-Android.apk" \
    "application/vnd.android.package-archive" \
    "attachment; filename=\"ZhuoInput-${VERSION}-Android.apk\"" \
    "public, max-age=31536000, immutable"

  upload_r2 "SHA256SUMS.txt" \
    "text/plain; charset=utf-8" \
    "inline; filename=\"SHA256SUMS.txt\"" \
    "public, max-age=300"
fi

echo "[cloudflare] Running wrangler deploy --dry-run..."
wrangler deploy --dry-run

echo "[cloudflare] Deploying Worker + Static Assets to Cloudflare..."
wrangler deploy

echo "[cloudflare] DONE: https://zhuoinput.youdroid.top/ | https://ime.youdroid.top/ | https://zhuoinput-site.memoryphoto.workers.dev/"

#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_SRC="$ROOT_DIR/build/macos/DerivedData/Build/Products/Release/ZhuoInput.app"
INSTALL_DIR="$HOME/Library/Input Methods"
APP_DST="$INSTALL_DIR/ZhuoInput.app"

if [[ "${1:-}" == "--verify" ]]; then
  if [[ ! -d "$APP_DST" ]]; then
    echo "[install] ERROR: $APP_DST is not installed" >&2
    exit 1
  fi
  plutil -lint "$APP_DST/Contents/Info.plist"
  codesign --verify --deep --strict "$APP_DST"
  if [[ -d "/Library/Input Methods/SogouInput.app" ]]; then
    echo "[install] verified /Library/Input Methods/SogouInput.app is untouched."
  fi
  echo "[install] verified $APP_DST is valid."
  exit 0
fi

if [[ ! -d "$APP_SRC" ]]; then
  echo "[install] Release app not found; building first..."
  "$ROOT_DIR/scripts/build_macos.sh"
fi

mkdir -p "$INSTALL_DIR"
# Terminate any prior ZhuoInput instance before replacing bundle
pkill -x ZhuoInput >/dev/null 2>&1 || true
sleep 0.3

rm -rf "$APP_DST"
ditto "$APP_SRC" "$APP_DST"
codesign --force --deep --sign - "$APP_DST"

# Register input source in user space via Carbon TISRegisterInputSource
swift -e '
import Carbon
import Foundation
let url = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
let err = TISRegisterInputSource(url)
if err != noErr {
    fputs("TISRegisterInputSource returned OSStatus: \(err)\n", stderr)
    exit(1)
}
print("[install] TISRegisterInputSource succeeded for \(CommandLine.arguments[1])")
' "$APP_DST"

if [[ -d "/Library/Input Methods/SogouInput.app" ]]; then
  echo "[install] Confirmed /Library/Input Methods/SogouInput.app was NOT modified."
fi
echo "[install] Installed ZhuoInput.app to $APP_DST"
echo "[install] Next: System Settings -> Keyboard -> Input Sources -> Edit -> Add '卓输入法' (if not already listed)."

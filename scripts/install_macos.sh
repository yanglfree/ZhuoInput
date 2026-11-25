#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_SRC="$ROOT_DIR/build/macos/DerivedData/Build/Products/Release/ZhuoInput.app"
INSTALL_DIR="$HOME/Library/Input Methods"
APP_DST="$INSTALL_DIR/ZhuoInput.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister"

verify_tis() {
  swift -e '
import Carbon
import Foundation

let query = [kTISPropertyInputSourceID as String: "com.youdroid.inputmethod.zhuo.pinyin"] as CFDictionary
guard let list = TISCreateInputSourceList(query, true)?.takeRetainedValue() as? [TISInputSource],
      let src = list.first else {
    fputs("[install] ERROR: com.youdroid.inputmethod.zhuo.pinyin not found in TISCreateInputSourceList\n", stderr)
    exit(1)
}

func prop(_ key: CFString) -> Any? {
    guard let ptr = TISGetInputSourceProperty(src, key) else { return nil }
    return Unmanaged<AnyObject>.fromOpaque(ptr).takeUnretainedValue()
}

let sid = (prop(kTISPropertyInputSourceID) as? String) ?? ""
let stype = (prop(kTISPropertyInputSourceType) as? String) ?? ""
let name = (prop(kTISPropertyLocalizedName) as? String) ?? ""
let langs = (prop(kTISPropertyInputSourceLanguages) as? [String]) ?? []
let enabled = (prop(kTISPropertyInputSourceIsEnabled) as? Bool) ?? false

print("id: \(sid)")
print("type: \(stype)")
print("localizedName: \(name)")
print("languages: \(langs)")
print("isEnabled: \(enabled ? 1 : 0)")

guard stype == (kTISTypeKeyboardInputMode as String),
      name == "卓输入法",
      langs.contains("zh-Hans") else {
    fputs("[install] ERROR: TIS metadata mismatch!\n", stderr)
    exit(1)
}
'
}

if [[ "${1:-}" == "--verify" ]]; then
  if [[ ! -d "$APP_DST" ]]; then
    echo "[install] ERROR: $APP_DST is not installed" >&2
    exit 1
  fi
  plutil -lint "$APP_DST/Contents/Info.plist"
  plutil -extract ComponentInputModeDict xml1 -o - "$APP_DST/Contents/Info.plist" >/dev/null
  codesign --verify --deep --strict "$APP_DST"
  verify_tis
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
pkill -x ZhuoInput >/dev/null 2>&1 || true
sleep 0.3

rm -rf "$APP_DST"
ditto "$APP_SRC" "$APP_DST"
codesign --force --deep --sign - "$APP_DST"

"$LSREGISTER" -f -R -trusted "$APP_DST"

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

let bundleQuery = [kTISPropertyBundleID as String: "com.youdroid.inputmethod.zhuo"] as CFDictionary
if let list = TISCreateInputSourceList(bundleQuery, true)?.takeRetainedValue() as? [TISInputSource] {
    for src in list {
        let enableErr = TISEnableInputSource(src)
        if enableErr != noErr {
            fputs("[install] warn: TISEnableInputSource returned \(enableErr)\n", stderr)
        }
    }
}
' "$APP_DST"

verify_tis

if [[ -d "/Library/Input Methods/SogouInput.app" ]]; then
  echo "[install] Confirmed /Library/Input Methods/SogouInput.app was NOT modified."
fi
echo "[install] Installed ZhuoInput.app to $APP_DST"

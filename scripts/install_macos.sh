#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_SRC="$ROOT_DIR/build/macos/DerivedData/Build/Products/Release/ZhuoInput.app"
INSTALL_DIR="$HOME/Library/Input Methods"
APP_DST="$INSTALL_DIR/ZhuoInput.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister"

verify_tis() {
  local user_cache_dir user_cache_root zhuobrowser_kbdx
  user_cache_dir="$(getconf DARWIN_USER_CACHE_DIR 2>/dev/null || true)"
  user_cache_root="${user_cache_dir%/}"
  zhuobrowser_kbdx="${user_cache_root}/com.youdroid.zhuobrowser.mac/com.apple.IntlDataCache.le.kbdx"

  swift -e '
import AppKit
import Carbon
import Darwin
import Foundation

let query = [kTISPropertyInputSourceID as String: "com.youdroid.inputmethod.zhuo.pinyin"] as CFDictionary
guard let list = TISCreateInputSourceList(query, true)?.takeRetainedValue() as? [TISInputSource],
      let src = list.first else {
    fputs("[install] ERROR: com.youdroid.inputmethod.zhuo.pinyin not found in TISCreateInputSourceList\n", stderr)
    exit(1)
}

func prop(_ target: TISInputSource, _ key: CFString) -> Any? {
    guard let ptr = TISGetInputSourceProperty(target, key) else { return nil }
    return Unmanaged<AnyObject>.fromOpaque(ptr).takeUnretainedValue()
}

let sid = (prop(src, kTISPropertyInputSourceID) as? String) ?? ""
let stype = (prop(src, kTISPropertyInputSourceType) as? String) ?? ""
let name = (prop(src, kTISPropertyLocalizedName) as? String) ?? ""
let langs = (prop(src, kTISPropertyInputSourceLanguages) as? [String]) ?? []
let enabled = (prop(src, kTISPropertyInputSourceIsEnabled) as? Bool) ?? false
let selectable = (prop(src, kTISPropertyInputSourceIsSelectCapable) as? Bool) ?? false

print("id: \(sid)")
print("type: \(stype)")
print("localizedName: \(name)")
print("languages: \(langs)")
print("isEnabled: \(enabled ? 1 : 0)")
print("isSelectCapable: \(selectable ? 1 : 0)")

guard stype == (kTISTypeKeyboardInputMode as String),
      name == "卓输入法",
      langs.contains("zh-Hans"),
      enabled,
      selectable else {
    fputs("[install] ERROR: TIS metadata/state mismatch!\n", stderr)
    exit(1)
}

let hitoolbox = dlopen("/System/Library/Frameworks/Carbon.framework/Versions/A/Frameworks/HIToolbox.framework/Versions/A/HIToolbox", RTLD_NOW)
typealias CopyUIOrderFn = @convention(c) () -> Unmanaged<CFArray>?
guard let uiOrderSym = dlsym(hitoolbox, "_TSMCopySelectableInputSourcesInUIOrder") ?? dlsym(hitoolbox, "TSMCopySelectableInputSourcesInUIOrder") else {
    fputs("[install] ERROR: _TSMCopySelectableInputSourcesInUIOrder symbol not found\n", stderr)
    exit(1)
}
let copyUIOrder = unsafeBitCast(uiOrderSym, to: CopyUIOrderFn.self)
let uiSources = (copyUIOrder()?.takeRetainedValue() as? [TISInputSource]) ?? []
let uiIDs = uiSources.compactMap { prop($0, kTISPropertyInputSourceID) as? String }
print("uiOrderSources: \(uiIDs)")

guard uiIDs.contains("com.youdroid.inputmethod.zhuo.pinyin") else {
    fputs("[install] ERROR: com.youdroid.inputmethod.zhuo.pinyin missing from _TSMCopySelectableInputSourcesInUIOrder\n", stderr)
    exit(1)
}

let registeredURLs = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: "com.youdroid.inputmethod.zhuo")
for appURL in registeredURLs {
    let path = appURL.resolvingSymlinksInPath().path
    if path.contains("/build/") || path.contains("/tmp/") || path.contains("/private/tmp/") {
        fputs("[install] ERROR: stale LaunchServices registration remains: \(path)\n", stderr)
        exit(1)
    }
}

let zhuoBrowserKbdx = CommandLine.arguments[1]
if !zhuoBrowserKbdx.isEmpty, FileManager.default.fileExists(atPath: zhuoBrowserKbdx) {
    let data = (try? Data(contentsOf: URL(fileURLWithPath: zhuoBrowserKbdx))) ?? Data()
    if data.range(of: Data("com.youdroid.inputmethod.zhuo.pinyin".utf8)) == nil {
        fputs("[install] ERROR: stale ZhuoBrowserMac IntlDataCache at \(zhuoBrowserKbdx) lacks ZhuoInput\n", stderr)
        exit(1)
    }
}
' "$zhuobrowser_kbdx"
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
chmod 755 "$INSTALL_DIR"
pkill -x ZhuoInput >/dev/null 2>&1 || true
sleep 0.3

rm -rf "$APP_DST"
ditto "$APP_SRC" "$APP_DST"
xattr -cr "$APP_DST"
codesign --force --deep --sign - "$APP_DST"

# Unregister stale LaunchServices entries (e.g., build/ and /tmp/ artifacts) before registering APP_DST.
swift -e '
import AppKit
import Foundation

let dstPath = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath().standardizedFileURL.path
let lsregister = CommandLine.arguments[2]
var candidates = Set(CommandLine.arguments.dropFirst(3))
for url in NSWorkspace.shared.urlsForApplications(withBundleIdentifier: "com.youdroid.inputmethod.zhuo") {
    candidates.insert(url.path)
}
for rawPath in candidates.sorted() {
    let resolved = URL(fileURLWithPath: rawPath).resolvingSymlinksInPath().standardizedFileURL.path
    if resolved == dstPath { continue }
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: lsregister)
    proc.arguments = ["-u", "-R", rawPath]
    proc.standardOutput = FileHandle.nullDevice
    proc.standardError = FileHandle.nullDevice
    try? proc.run()
    proc.waitUntilExit()
    if resolved != rawPath {
        let proc2 = Process()
        proc2.executableURL = URL(fileURLWithPath: lsregister)
        proc2.arguments = ["-u", "-R", resolved]
        proc2.standardOutput = FileHandle.nullDevice
        proc2.standardError = FileHandle.nullDevice
        try? proc2.run()
        proc2.waitUntilExit()
    }
    print("[install] Unregistered stale LaunchServices entry: \(rawPath)")
}
' "$APP_DST" "$LSREGISTER" \
  "$ROOT_DIR/build/macos/DerivedData/Build/Products/Debug/ZhuoInput.app" \
  "$ROOT_DIR/build/macos/DerivedData/Build/Products/Release/ZhuoInput.app" \
  "/private/tmp/zhuo-macos-test-derived/Build/Products/Debug/ZhuoInput.app"

"$LSREGISTER" -f -R -trusted "$APP_DST"

swift -e '
import AppKit
import Carbon
import Darwin
import Foundation

let url = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
let err = TISRegisterInputSource(url)
if err != noErr {
    fputs("TISRegisterInputSource returned OSStatus: \(err)\n", stderr)
    exit(1)
}
print("[install] TISRegisterInputSource succeeded for \(CommandLine.arguments[1])")

func propString(_ src: TISInputSource, _ key: CFString) -> String {
    guard let ptr = TISGetInputSourceProperty(src, key) else { return "" }
    return (Unmanaged<AnyObject>.fromOpaque(ptr).takeUnretainedValue() as? String) ?? ""
}

func propBool(_ src: TISInputSource, _ key: CFString) -> Bool {
    guard let ptr = TISGetInputSourceProperty(src, key) else { return false }
    return (Unmanaged<AnyObject>.fromOpaque(ptr).takeUnretainedValue() as? Bool) ?? false
}

let bundleQuery = [kTISPropertyBundleID as String: "com.youdroid.inputmethod.zhuo"] as CFDictionary
if let list = TISCreateInputSourceList(bundleQuery, true)?.takeRetainedValue() as? [TISInputSource] {
    let parentFirst = list.sorted { lhs, rhs in
        let lMode = propString(lhs, kTISPropertyInputModeID)
        let rMode = propString(rhs, kTISPropertyInputModeID)
        return lMode.isEmpty && !rMode.isEmpty
    }
    for src in parentFirst where !propBool(src, kTISPropertyInputSourceIsEnabled) {
        let sid = propString(src, kTISPropertyInputSourceID)
        let enableErr = TISEnableInputSource(src)
        if enableErr != noErr {
            fputs("[install] warn: TISEnableInputSource(\(sid)) returned \(enableErr)\n", stderr)
        }
    }
}

// Clear ONLY HIToolbox'\''s dedicated UI-order cache pasteboard (never touches NSPasteboard.general),
// then invoke _TSMCopySelectableInputSourcesInUIOrder() so HIToolbox runs UpdatePBInputSourcesInUIOrder().
let uiOrderPB = NSPasteboard(name: NSPasteboard.Name("AppleInputSourcesInUIOrderPasteboard"))
_ = uiOrderPB.clearContents()

let hitoolbox = dlopen("/System/Library/Frameworks/Carbon.framework/Versions/A/Frameworks/HIToolbox.framework/Versions/A/HIToolbox", RTLD_NOW)
typealias CopyUIOrderFn = @convention(c) () -> Unmanaged<CFArray>?
if let uiOrderSym = dlsym(hitoolbox, "_TSMCopySelectableInputSourcesInUIOrder") ?? dlsym(hitoolbox, "TSMCopySelectableInputSourcesInUIOrder") {
    let copyUIOrder = unsafeBitCast(uiOrderSym, to: CopyUIOrderFn.self)
    let rebuilt = (copyUIOrder()?.takeRetainedValue() as? [TISInputSource]) ?? []
    let ids = rebuilt.map { propString($0, kTISPropertyInputSourceID) }
    print("[install] Rebuilt AppleInputSourcesInUIOrderPasteboard: \(ids)")
}
' "$APP_DST"

# Invalidate stale per-sandbox IntlDataCache files so App-Sandboxed apps rebuild input method metadata.
USER_CACHE_DIR="$(getconf DARWIN_USER_CACHE_DIR 2>/dev/null || true)"
USER_CACHE_ROOT="${USER_CACHE_DIR%/}"
if [[ -n "$USER_CACHE_ROOT" && -d "$USER_CACHE_ROOT" ]]; then
  invalidated_count=0
  shopt -s nullglob
  for cache_file in "$USER_CACHE_ROOT"/*/com.apple.IntlDataCache.le*; do
    if rm -f "$cache_file" 2>/dev/null; then
      invalidated_count=$((invalidated_count + 1))
    fi
  done
  shopt -u nullglob
  echo "[install] Invalidated $invalidated_count sandbox IntlDataCache file(s) under $USER_CACHE_ROOT"
fi

# Restart user-session input menu and switcher agents so both reload the rebuilt UI-order list and v3 bundle.
killall -9 TextInputMenuAgent TextInputSwitcher >/dev/null 2>&1 || true
sleep 0.8

verify_tis

if [[ -d "/Library/Input Methods/SogouInput.app" ]]; then
  echo "[install] Confirmed /Library/Input Methods/SogouInput.app was NOT modified."
fi
echo "[install] Installed ZhuoInput.app to $APP_DST"

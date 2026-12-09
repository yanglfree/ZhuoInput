#!/usr/bin/env zsh

# ZhuoInput (卓输入法) — local release runner, modelled on ZhuoBrowser/run_release.sh:
# zsh, fail-fast, dry-run, and a numbered pick when several targets are reachable.
#
# ZhuoInput is an input method, so "run" is not just opening a window:
#   macos  Release ZhuoInput.app -> ~/Library/Input Methods -> TIS register/enable -> switch to it
#   ohos   arm64 libzhuo_ffi.a + system.zdict -> HAP -> hdc install (enable it in Settings)
#   ios    ZhuoFFI xcframework + ZhuoKeyboardExtension -> Runner.app -> device/simulator
#
# Android is intentionally absent: the project builds and verifies iOS and
# HarmonyOS locally, and never compiles Android as a verification step.

set -euo pipefail

SCRIPT_DIR="${0:A:h}"
MACOS_APP="$SCRIPT_DIR/build/macos/DerivedData/Build/Products/Release/ZhuoInput.app"
INSTALLED_APP="$HOME/Library/Input Methods/ZhuoInput.app"
HARMONY_DIR="$SCRIPT_DIR/platforms/harmonyos"
FLUTTER_DIR="$SCRIPT_DIR/platforms/flutter"
IOS_BUNDLE_ID="com.youdroid.inputmethod.zhuo"

# HarmonyOS SDK environment, resolved the same way as ZhuoBrowser's runner so the
# DevEco CommandLineTools install works without an interactive shell update.
if [[ -z "${HOS_SDK_HOME:-}" || ! -d "$HOS_SDK_HOME" ]]; then
  if [[ -d "$HOME/Library/Huawei/CommandLineTools/current/sdk" ]]; then
    export HOS_SDK_HOME="$HOME/Library/Huawei/CommandLineTools/current/sdk"
  elif [[ -d "/Applications/DevEco-Studio.app/Contents/sdk" ]]; then
    export HOS_SDK_HOME="/Applications/DevEco-Studio.app/Contents/sdk"
  fi
fi
if [[ -n "${HOS_SDK_HOME:-}" ]]; then
  export DEVECO_SDK_HOME="$HOS_SDK_HOME"
  export OHOS_SDK_HOME="$HOS_SDK_HOME"
fi

if [[ -d "$HOME/Library/Huawei/CommandLineTools/current/bin" ]]; then
  export PATH="$HOME/Library/Huawei/CommandLineTools/current/bin:$PATH"
fi
if [[ -d "${HOS_SDK_HOME:-}/default/openharmony/toolchains" ]]; then
  export PATH="${HOS_SDK_HOME}/default/openharmony/toolchains:$PATH"
fi

DEVICE_TYPE=""
DEVICE_ID=""
SHOW_SIMULATOR=false
DRY_RUN=false
BUILD_APP=true
LAUNCH_APP=true
BUILD_MODE="release"

fail() {
  print -u2 -r -- "Error: $1"
  exit 1
}

usage() {
  cat <<'EOF'
Usage: ./run_release.sh [options] [macos|ohos|ios]

Build, install, and activate ZhuoInput on a connected device or on this Mac.

Targets:
  macos | mac      Release ZhuoInput.app -> ~/Library/Input Methods, then switch to it
  ohos  | harmony  arm64 HAP -> hdc install (enable the IME in Settings afterwards)
  ios              Runner.app + ZhuoKeyboardExtension -> physical device or simulator

Options:
  -d, --device <id>  Use a specific device id (hdc serial, Apple UDID, or "local").
  -s, --simulator    Include iOS simulators in the device scan.
      --debug        Harmony/iOS debug build (macOS always builds Release).
      --no-build     Skip building; install the existing artifact.
      --no-launch    Install only; do not switch input source / open the app.
      --dry-run      Validate tools and the selected target only.
  -h, --help         Show this help message.

Environment overrides:
  HDC_BIN            HarmonyOS hdc executable.
  HVIGORW_BIN        hvigorw executable.
  FLUTTER_BIN        flutter executable.
  XCRUN_BIN          xcrun executable.

Examples:
  ./run_release.sh                  # prompts when several targets are reachable
  ./run_release.sh macos
  ./run_release.sh ohos -d <hdc-id>
  ./run_release.sh ios -s --dry-run
  ./run_release.sh ios --debug -d <udid>

Notes:
  Android is not built here: local verification covers iOS and HarmonyOS only.
  Windows is built and installed on a Windows host:
    .\scripts\build_windows.ps1 -RunTests -BuildInstaller && .\scripts\install_windows.ps1
EOF
}

resolve_command() {
  local name="$1"
  shift
  local candidate
  for candidate in "$@"; do
    if [[ -n "$candidate" && -x "$candidate" ]]; then
      print -r -- "$candidate"
      return 0
    fi
  done
  if (( $+commands[$name] )); then
    command -v "$name"
    return 0
  fi
  return 1
}

resolve_hdc() {
  resolve_command hdc \
    "${HDC_BIN:-}" \
    "$HOME/Library/Huawei/CommandLineTools/current/sdk/default/openharmony/toolchains/hdc" \
    "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc" \
    "$HOME/Library/OpenHarmony/Sdk/15/toolchains/hdc" \
    "$HOME/Library/OpenHarmony/Sdk/13/toolchains/hdc"
}

resolve_hvigorw() {
  resolve_command hvigorw \
    "${HVIGORW_BIN:-}" \
    "${HVIGORW_HOME:-}/bin/hvigorw" \
    "${HVIGORW_HOME:-}/hvigorw" \
    "$HOME/Library/Huawei/CommandLineTools/current/hvigor/bin/hvigorw" \
    "$HOME/Library/Huawei/CommandLineTools/current/bin/hvigorw" \
    "/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw"
}

resolve_flutter() {
  resolve_command flutter \
    "${FLUTTER_BIN:-}" \
    "$HOME/flutter/bin/flutter" \
    "/opt/homebrew/bin/flutter" \
    "/usr/local/bin/flutter"
}

while (( $# > 0 )); do
  case "$1" in
    -d|--device)
      (( $# >= 2 )) || fail "Missing device id after $1."
      DEVICE_ID="$2"
      shift 2
      ;;
    -s|--simulator)
      SHOW_SIMULATOR=true
      shift
      ;;
    --debug)
      BUILD_MODE="debug"
      shift
      ;;
    --no-build)
      BUILD_APP=false
      shift
      ;;
    --no-launch)
      LAUNCH_APP=false
      shift
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    macos|mac)
      DEVICE_TYPE="macos"
      shift
      ;;
    ohos|harmony)
      DEVICE_TYPE="ohos"
      shift
      ;;
    ios)
      DEVICE_TYPE="ios"
      shift
      ;;
    android)
      fail "Android is not built locally (AGENTS.md: verify iOS and HarmonyOS only); use 'flutter run' for Android debugging."
      ;;
    windows)
      fail "Windows needs a Windows host: .\\scripts\\build_windows.ps1 -RunTests -BuildInstaller and .\\scripts\\install_windows.ps1."
      ;;
    *)
      fail "Unknown option: $1"
      ;;
  esac
done

prepare_harmony_env() {
  local hdc_bin="$1"
  local sdk_root="${hdc_bin:h:h:h:h}"
  if [[ -d "$sdk_root" ]]; then
    export DEVECO_SDK_HOME="$sdk_root"
  fi
  unset OHOS_SDK_HOME HOS_SDK_HOME
  export PATH="${hdc_bin:h}:$PATH"

  local plugin_nm=""
  local candidate
  for candidate in \
      "${HVIGORW_HOME:-}/hvigor-ohos-plugin/node_modules" \
      "$HOME/Library/Huawei/CommandLineTools/current/hvigor/hvigor-ohos-plugin/node_modules" \
      "/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor-ohos-plugin/node_modules"; do
    if [[ -n "$candidate" && -d "$candidate" ]]; then
      plugin_nm="$candidate"
      break
    fi
  done
  if [[ -n "$plugin_nm" ]]; then
    export NODE_PATH="$plugin_nm${NODE_PATH:+:$NODE_PATH}"
  fi
}

scan_devices() {
  local include_simulator="$1"
  local platform_filter="${2:-}"
  local hdc_bin="" xcrun_bin=""
  if [[ -z "$platform_filter" || "$platform_filter" == "ohos" ]]; then
    hdc_bin="$(resolve_hdc || true)"
  fi
  if [[ -z "$platform_filter" || "$platform_filter" == "ios" || "$platform_filter" == "ios_simulator" ]]; then
    xcrun_bin="${XCRUN_BIN:-xcrun}"
  fi

  python3 - "$include_simulator" "$hdc_bin" "$xcrun_bin" "$platform_filter" <<'PY'
import json
import platform
import subprocess
import sys

include_simulator = sys.argv[1] == "true"
hdc_bin = sys.argv[2]
xcrun_bin = sys.argv[3]
platform_filter = sys.argv[4] if len(sys.argv) > 4 else ""
candidates = []


def run(args, timeout):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=timeout)
    except Exception:
        return None


if hdc_bin and platform_filter in ("", "ohos"):
    listed = run([hdc_bin, "list", "targets", "-v"], 5)
    found = False
    if listed and listed.stdout:
        for line in listed.stdout.splitlines():
            line = line.strip()
            if not line or line.startswith("[Empty]"):
                continue
            parts = line.split()
            if len(parts) >= 3 and "Connected" in parts:
                found = True
                candidates.append(("ohos", parts[0], f"HarmonyOS ({parts[0]})", "Connected"))
    if not found:
        listed = run([hdc_bin, "list", "targets"], 5)
        if listed and listed.stdout:
            for line in listed.stdout.splitlines():
                line = line.strip()
                if not line or line.startswith("[Empty]"):
                    continue
                candidates.append(("ohos", line.split()[0], f"HarmonyOS ({line.split()[0]})", "hdc"))

if xcrun_bin and platform_filter in ("", "ios", "ios_simulator"):
    listed = run([xcrun_bin, "xcdevice", "list"], 8)
    if listed and listed.stdout.strip().startswith("["):
        try:
            devices = json.loads(listed.stdout)
        except json.JSONDecodeError:
            devices = []
        for dev in devices:
            plat = dev.get("platform", "")
            is_sim = bool(dev.get("simulator"))
            available = bool(dev.get("available"))
            dev_id = dev.get("identifier", "")
            name = dev.get("name", "iOS Device")
            model = dev.get("modelName") or dev.get("modelCode") or ""
            label = f"{name} ({model})" if model else name
            if plat == "com.apple.platform.iphoneos" and not is_sim and available and dev_id:
                candidates.append(("ios", dev_id, label, "Physical iOS"))
            elif plat == "com.apple.platform.iphonesimulator" and include_simulator and available and dev_id:
                candidates.append(("ios_simulator", dev_id, f"{name} (Simulator)", "iOS Simulator"))

if platform_filter in ("", "macos") and sys.platform == "darwin":
    candidates.append(("macos", "local", f"Local macOS ({platform.machine()})", "Local macOS"))

for plat, dev_id, name, detail in candidates:
    print(f"{plat}\t{dev_id}\t{name}\t{detail}")
PY
}

choose_device() {
  print -r -- "Scanning HarmonyOS / iOS / macOS targets..."
  local raw
  raw="$(scan_devices "$SHOW_SIMULATOR" "$DEVICE_TYPE")"

  local -a filtered=()
  local plat id name detail
  while IFS=$'\t' read -r plat id name detail; do
    [[ -n "${plat:-}" ]] || continue
    if [[ -n "$DEVICE_TYPE" ]]; then
      if [[ "$DEVICE_TYPE" == "ios" ]]; then
        [[ "$plat" == "ios" || "$plat" == "ios_simulator" ]] || continue
      else
        [[ "$plat" == "$DEVICE_TYPE" ]] || continue
      fi
    fi
    filtered+=("${plat}"$'\t'"${id}"$'\t'"${name}"$'\t'"${detail}")
  done <<< "$raw"

  if [[ -n "$DEVICE_ID" ]]; then
    local entry
    for entry in "${filtered[@]}"; do
      IFS=$'\t' read -r plat id name detail <<< "$entry"
      if [[ "$id" == "$DEVICE_ID" || "$name" == *"$DEVICE_ID"* ]]; then
        DEVICE_TYPE="$plat"
        DEVICE_ID="$id"
        print -r -- "Using $name [$plat] $id"
        return 0
      fi
    done
    if [[ -z "$DEVICE_TYPE" ]]; then
      if [[ "$DEVICE_ID" == *:* || "$DEVICE_ID" == 127.0.0.1* ]]; then
        DEVICE_TYPE="ohos"
      elif [[ "$DEVICE_ID" =~ ^[0-9A-Fa-f-]{36}$ ]]; then
        DEVICE_TYPE="ios_simulator"
      elif [[ "$DEVICE_ID" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}$ || "$DEVICE_ID" =~ ^[0-9A-Fa-f]{40}$ ]]; then
        DEVICE_TYPE="ios"
      elif [[ "$DEVICE_ID" == "local" || "$DEVICE_ID" == "mac" || "$DEVICE_ID" == "macos" ]]; then
        DEVICE_TYPE="macos"
      else
        DEVICE_TYPE="ohos"
      fi
    fi
    print -r -- "Using specified device $DEVICE_ID (platform $DEVICE_TYPE)"
    return 0
  fi

  local count="${#filtered[@]}"
  if (( count == 0 )); then
    fail "No reachable target found. Connect a device, or pass -d <id>. Use -s to include iOS simulators."
  fi
  if (( count == 1 )); then
    IFS=$'\t' read -r DEVICE_TYPE DEVICE_ID name detail <<< "${filtered[1]}"
    print -r -- "Using $name [$DEVICE_TYPE] $DEVICE_ID"
    return 0
  fi

  print -r -- "Multiple targets are reachable. Choose one:"
  local i=1
  local entry
  for entry in "${filtered[@]}"; do
    IFS=$'\t' read -r plat id name detail <<< "$entry"
    print -r -- "[$i] $name ($plat) $id"
    i=$((i + 1))
  done

  local choice
  printf 'Select 1-%d (or q to quit): ' "$count"
  if ! read -r choice; then
    fail "Stdin closed without a selection. Re-run with -d <id>."
  fi
  [[ "$choice" == [qQ] ]] && exit 0
  [[ "$choice" =~ ^[0-9]+$ ]] || fail "Invalid selection: $choice"
  (( choice >= 1 && choice <= count )) || fail "Invalid selection: $choice"
  IFS=$'\t' read -r DEVICE_TYPE DEVICE_ID name detail <<< "${filtered[choice]}"
  print -r -- "Using $name [$DEVICE_TYPE] $DEVICE_ID"
}

activate_macos_input_source() {
  swift - <<'SWIFT'
import Carbon
import Darwin
import Foundation

let target = "com.youdroid.inputmethod.zhuo.pinyin"

func flag(_ src: TISInputSource, _ key: CFString) -> Bool {
    guard let ptr = TISGetInputSourceProperty(src, key) else { return false }
    return (Unmanaged<AnyObject>.fromOpaque(ptr).takeUnretainedValue() as? Bool) ?? false
}

// install_macos.sh restarts TextInputMenuAgent, so the freshly registered source
// can take a moment to appear; poll briefly instead of racing it.
var source: TISInputSource?
for _ in 0..<10 {
    let query = [kTISPropertyInputSourceID as String: target] as CFDictionary
    if let list = TISCreateInputSourceList(query, true)?.takeRetainedValue() as? [TISInputSource],
       let first = list.first {
        source = first
        break
    }
    Thread.sleep(forTimeInterval: 0.3)
}

guard let src = source else {
    fputs("[run-release] 卓输入法尚未出现在 TIS 输入源列表中\n", stderr)
    exit(1)
}

if flag(src, kTISPropertyInputSourceIsSelected) {
    print("[run-release] 卓输入法已是当前输入法")
    exit(0)
}

if !flag(src, kTISPropertyInputSourceIsEnabled) {
    fputs("[run-release] 卓输入法已注册但未启用：系统设置 → 键盘 → 输入法 → 编辑 → 添加「卓输入法」\n", stderr)
    exit(1)
}

let err = TISSelectInputSource(src)
if err != noErr {
    fputs("[run-release] 切换输入法失败 (OSStatus \(err))：请用菜单栏输入法菜单手动选择\n", stderr)
    exit(1)
}

print("[run-release] 已切换到卓输入法")
SWIFT
}

run_macos() {
  print -r -- "macOS target: this Mac  Configuration: Release"
  if [[ "$DRY_RUN" == true ]]; then
    (( $+commands[swift] )) || fail "swift was not found; install the Xcode Command Line Tools."
    (( $+commands[xcodebuild] )) || fail "xcodebuild was not found; install Xcode."
    (( $+commands[xcodegen] )) || fail "xcodegen was not found; install it with: brew install xcodegen."
    [[ -x "$SCRIPT_DIR/scripts/build_macos.sh" ]] || fail "Missing scripts/build_macos.sh."
    [[ -x "$SCRIPT_DIR/scripts/install_macos.sh" ]] || fail "Missing scripts/install_macos.sh."
    if [[ ! -s "$SCRIPT_DIR/data/compiled/system.zdict" ]]; then
      print -r -- "Note: data/compiled/system.zdict is missing; build_macos.sh fetches and compiles it first."
    fi
    print -r -- "Environment validation completed."
    return 0
  fi

  if [[ "$BUILD_MODE" == "debug" ]]; then
    print -r -- "Note: macOS always builds Release here (install_macos.sh only consumes Release); --debug ignored."
  fi

  if [[ "$BUILD_APP" == true ]]; then
    print -r -- "Building Release ZhuoInput.app ..."
    "$SCRIPT_DIR/scripts/build_macos.sh"
  fi
  [[ -d "$MACOS_APP" ]] || fail "Release app not found: $MACOS_APP (re-run without --no-build)."

  print -r -- "Installing to ~/Library/Input Methods (never touches /Library/Input Methods) ..."
  "$SCRIPT_DIR/scripts/install_macos.sh"

  if [[ "$LAUNCH_APP" == true ]]; then
    if ! activate_macos_input_source; then
      print -r -- "Installed, but not switched. Pick 卓输入法 from the input menu to start the IME process."
    fi
  fi

  local version="?"
  if [[ -f "$INSTALLED_APP/Contents/Info.plist" ]]; then
    version="$(plutil -extract CFBundleShortVersionString raw "$INSTALLED_APP/Contents/Info.plist" 2>/dev/null || true)"
    version="${version:-?}"
  fi
  print -r -- "Done: 卓输入法 $version installed at $INSTALLED_APP"
}

run_harmony() {
  local hdc_bin hvigorw_bin
  hdc_bin="$(resolve_hdc || true)"
  hvigorw_bin="$(resolve_hvigorw || true)"
  [[ -n "$hdc_bin" ]] || fail "hdc was not found. Set HDC_BIN to the DevEco toolchains/hdc path."
  [[ -n "$hvigorw_bin" ]] || fail "hvigorw was not found. Set HVIGORW_BIN or install DevEco Studio / CommandLineTools."
  [[ -d "$HARMONY_DIR" ]] || fail "HarmonyOS project not found: $HARMONY_DIR"
  prepare_harmony_env "$hdc_bin"

  local bundle_name="com.youdroid.inputmethod.zhuo"
  local parsed
  parsed="$(sed -nE 's/.*"bundleName"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' "$HARMONY_DIR/AppScope/app.json5" | head -n 1 || true)"
  [[ -n "$parsed" ]] && bundle_name="$parsed"

  print -r -- "Using hvigorw: $hvigorw_bin"
  print -r -- "Using hdc:     $hdc_bin"
  print -r -- "HarmonyOS device: $DEVICE_ID  Bundle: $bundle_name  Mode: $BUILD_MODE"

  if [[ "$DRY_RUN" == true ]]; then
    [[ -x "$SCRIPT_DIR/scripts/build_harmony_ffi.sh" ]] || fail "Missing scripts/build_harmony_ffi.sh."
    print -r -- "Environment validation completed."
    return 0
  fi

  if [[ "$BUILD_APP" == true ]]; then
    print -r -- "Staging arm64 libzhuo_ffi.a + system.zdict ..."
    "$SCRIPT_DIR/scripts/build_harmony_ffi.sh"
    print -r -- "Building HAP (hvigorw assembleHap --no-daemon -p buildMode=$BUILD_MODE) ..."
    (
      cd "$HARMONY_DIR"
      "$hvigorw_bin" assembleHap --no-daemon -p "buildMode=$BUILD_MODE"
    )
  fi

  local -a haps=("$HARMONY_DIR"/entry/build/**/*.hap(Nom))
  local hap_file=""
  local candidate
  for candidate in "${haps[@]}"; do
    if [[ "$candidate" == *-signed.hap ]]; then
      hap_file="$candidate"
      break
    fi
  done
  if [[ -z "$hap_file" ]] && (( ${#haps[@]} > 0 )); then
    hap_file="${haps[1]}"
  fi
  [[ -n "$hap_file" && -f "$hap_file" ]] || fail "HAP not found under $HARMONY_DIR/entry/build (re-run without --no-build)."

  if [[ "$hap_file" != *-signed.hap ]]; then
    print -r -- "Warning: only an unsigned HAP is available; hdc will reject it."
    print -r -- "         Generate signing in DevEco Studio (File → Project Structure → Signing Configs), then re-run."
  fi

  print -r -- "Installing $hap_file ..."
  # hdc prints "[Fail]..." and still exits 0 for a missing/unreachable target, so
  # the exit status alone would report a false success.
  local install_log=""
  if ! install_log="$("$hdc_bin" -t "$DEVICE_ID" install -r "$hap_file" 2>&1)"; then
    print -u2 -r -- "$install_log"
    fail "hdc install failed. Sign the HAP in DevEco Studio, then re-run; see docs/platforms/harmonyos-imekit.md."
  fi
  print -r -- "$install_log"
  if [[ "$install_log" == *"[Fail]"* ]]; then
    fail "hdc install failed (device offline or HAP unsigned). Enable USB debugging, sign the HAP, then re-run."
  fi

  if [[ "$LAUNCH_APP" == true ]]; then
    # An IME extension has no launchable ability and HarmonyOS exposes no CLI to
    # enable one, so hand the last step to the user instead of pretending.
    print -r -- "Installed. Enable it on the device: 设置 → 系统 → 语言和输入法 → 输入法 → 卓输入法"
  fi
  print -r -- "Done."
}

run_ios() {
  local flutter_bin
  flutter_bin="$(resolve_flutter || true)"
  [[ -n "$flutter_bin" ]] || fail "flutter was not found. Set FLUTTER_BIN or add Flutter to PATH."
  [[ -d "$FLUTTER_DIR" ]] || fail "Flutter project not found: $FLUTTER_DIR"

  local is_sim=false
  [[ "$DEVICE_TYPE" == "ios_simulator" ]] && is_sim=true
  local configuration="Release"
  if [[ "$BUILD_MODE" == "debug" || "$is_sim" == true ]]; then
    configuration="Debug"
  fi

  print -r -- "iOS target: $DEVICE_ID  Simulator: $is_sim  Configuration: $configuration"
  if [[ "$DRY_RUN" == true ]]; then
    (( $+commands[xcrun] )) || fail "xcrun was not found; install Xcode."
    [[ -x "$SCRIPT_DIR/scripts/build_flutter_ffi.sh" ]] || fail "Missing scripts/build_flutter_ffi.sh."
    print -r -- "Environment validation completed."
    return 0
  fi

  if [[ "$BUILD_APP" == true ]]; then
    print -r -- "Staging ZhuoFFI.xcframework + ZhuoKeyboardExtension ..."
    "$SCRIPT_DIR/scripts/build_flutter_ffi.sh" --ios-only

    print -r -- "Building iOS $configuration ..."
    (
      cd "$FLUTTER_DIR"
      "$flutter_bin" pub get
      local -a build_args=(build ios)
      if [[ "$is_sim" == true ]]; then
        build_args+=(--simulator --no-codesign)
      fi
      if [[ "$configuration" == "Debug" ]]; then
        build_args+=(--debug)
      else
        build_args+=(--release)
      fi
      "$flutter_bin" "${build_args[@]}"
    )
  fi

  local app_bundle
  if [[ "$is_sim" == true ]]; then
    app_bundle="$FLUTTER_DIR/build/ios/iphonesimulator/Runner.app"
  else
    app_bundle="$FLUTTER_DIR/build/ios/iphoneos/Runner.app"
  fi
  [[ -d "$app_bundle" ]] || fail "Runner.app not found: $app_bundle (re-run without --no-build, and add -s when the target is a simulator)."

  print -r -- "Installing $app_bundle ..."
  if [[ "$is_sim" == true ]]; then
    xcrun simctl boot "$DEVICE_ID" >/dev/null 2>&1 || true
    xcrun simctl bootstatus "$DEVICE_ID" -b >/dev/null 2>&1 || true
    xcrun simctl install "$DEVICE_ID" "$app_bundle"
    if [[ "$LAUNCH_APP" == true ]]; then
      xcrun simctl launch "$DEVICE_ID" "$IOS_BUNDLE_ID" || true
    fi
  else
    xcrun devicectl device install app --device "$DEVICE_ID" "$app_bundle"
    if [[ "$LAUNCH_APP" == true ]]; then
      xcrun devicectl device process launch --device "$DEVICE_ID" "$IOS_BUNDLE_ID" || true
    fi
  fi

  if [[ "$LAUNCH_APP" == true ]]; then
    print -r -- "Installed. Enable the keyboard: 设置 → 通用 → 键盘 → 键盘 → 添加新键盘 → 中文 → 卓输入法"
  fi
  print -r -- "Done."
}

(( $+commands[python3] )) || fail "python3 is required to scan targets."

choose_device

case "$DEVICE_TYPE" in
  ohos|harmony) run_harmony ;;
  ios|ios_simulator) run_ios ;;
  macos) run_macos ;;
  *) fail "Unknown platform: $DEVICE_TYPE" ;;
esac

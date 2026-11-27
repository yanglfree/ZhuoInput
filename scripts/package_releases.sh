#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${ZHUO_VERSION:-0.2.1}"
SKIP_TESTS=0

for arg in "$@"; do
  case "$arg" in
    --skip-tests) SKIP_TESTS=1 ;;
    -h|--help)
      echo "Usage: $0 [--skip-tests]"
      exit 0
      ;;
    *)
      echo "[package-releases] Unknown flag: $arg" >&2
      exit 1
      ;;
  esac
done

RELEASE_DIR="$ROOT_DIR/build/releases"
WEBSITE_DIR="$ROOT_DIR/website"
DOWNLOADS_DIR="$WEBSITE_DIR/downloads"
mkdir -p "$RELEASE_DIR" "$DOWNLOADS_DIR"

cd "$ROOT_DIR"

if [[ "$SKIP_TESTS" -eq 0 ]]; then
  echo "[release] 1/5 Running Rust workspace test & clippy..."
  cargo test --workspace
  cargo clippy --workspace --all-targets -- -D warnings
fi

echo "[release] 2/5 Packaging macOS .pkg and .dmg..."
if [[ "$SKIP_TESTS" -eq 1 ]]; then
  ZHUO_VERSION="$VERSION" "$ROOT_DIR/scripts/package_macos.sh" --skip-tests
else
  ZHUO_VERSION="$VERSION" "$ROOT_DIR/scripts/package_macos.sh"
fi

echo "[release] 3/5 Building Windows x64 + ARM64 NSIS installers..."
if [[ "$SKIP_TESTS" -eq 1 ]]; then
  ZHUO_VERSION="$VERSION" "$ROOT_DIR/scripts/build_windows.sh"
else
  ZHUO_VERSION="$VERSION" "$ROOT_DIR/scripts/build_windows.sh" --test
fi
cp "$ROOT_DIR/build/windows/dist/ZhuoInputSetup-x64.exe" "$RELEASE_DIR/ZhuoInputSetup-${VERSION}-x64.exe"
cp "$ROOT_DIR/build/windows/dist/ZhuoInputSetup-arm64.exe" "$RELEASE_DIR/ZhuoInputSetup-${VERSION}-arm64.exe"

echo "[release] 4/5 Building Android Release APK (arm64-v8a + x86_64)..."
"$ROOT_DIR/scripts/build_flutter_ffi.sh"
(
  cd "$ROOT_DIR/platforms/flutter"
  flutter pub get
  flutter analyze
  dart format --output=none --set-exit-if-changed lib test
  if [[ "$SKIP_TESTS" -eq 0 ]]; then
    ZHUO_FFI_DYLIB_PATH="$ROOT_DIR/target/release/libzhuo_ffi.dylib" flutter test
  fi
  flutter build apk --release --target-platform=android-arm64,android-x64
)
cp "$ROOT_DIR/platforms/flutter/build/app/outputs/flutter-apk/app-release.apk" "$RELEASE_DIR/ZhuoInput-${VERSION}-Android.apk"

echo "[release] 5/5 Staging website/downloads & generating SHA256SUMS + releases manifest..."
MAC_DMG="ZhuoInput-${VERSION}-macOS.dmg"
MAC_PKG="ZhuoInput-${VERSION}-macOS.pkg"
WIN_X64="ZhuoInputSetup-${VERSION}-x64.exe"
WIN_ARM64="ZhuoInputSetup-${VERSION}-arm64.exe"
ANDROID_APK="ZhuoInput-${VERSION}-Android.apk"

rm -f "$DOWNLOADS_DIR"/*.dmg "$DOWNLOADS_DIR"/*.pkg "$DOWNLOADS_DIR"/*.exe "$DOWNLOADS_DIR"/*.apk
for f in "$MAC_DMG" "$MAC_PKG" "$WIN_X64" "$WIN_ARM64" "$ANDROID_APK"; do
  cp "$RELEASE_DIR/$f" "$DOWNLOADS_DIR/$f"
done

(
  cd "$DOWNLOADS_DIR"
  shasum -a 256 "$MAC_DMG" "$MAC_PKG" "$WIN_X64" "$WIN_ARM64" "$ANDROID_APK" > SHA256SUMS.txt
)

MAC_ARCH="$(lipo -archs "$ROOT_DIR/build/macos/DerivedData/Build/Products/Release/ZhuoInput.app/Contents/MacOS/ZhuoInput" | tr ' ' ',')"

python3 - "$VERSION" "$MAC_ARCH" "$DOWNLOADS_DIR" "$WEBSITE_DIR/releases.json" <<'PY'
import datetime, hashlib, json, os, sys

version, mac_arch, downloads_dir, json_out = sys.argv[1:5]
built_at = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

def file_meta(filename):
    path = os.path.join(downloads_dir, filename)
    size = os.path.getsize(path)
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    mb = size / (1024.0 * 1024.0)
    return {
        "filename": filename,
        "url": f"./downloads/{filename}",
        "sizeBytes": size,
        "sizeLabel": f"{mb:.1f} MB",
        "sha256": h.hexdigest(),
    }

mac_dmg = file_meta(f"ZhuoInput-{version}-macOS.dmg")
mac_pkg = file_meta(f"ZhuoInput-{version}-macOS.pkg")
win_x64 = file_meta(f"ZhuoInputSetup-{version}-x64.exe")
win_arm64 = file_meta(f"ZhuoInputSetup-{version}-arm64.exe")
android_apk = file_meta(f"ZhuoInput-{version}-Android.apk")

manifest = {
    "version": version,
    "builtAt": built_at,
    "bundleId": "com.youdroid.inputmethod.zhuo",
    "checksumsUrl": "./downloads/SHA256SUMS.txt",
    "platforms": {
        "macos": {
            "name": "macOS",
            "status": "available",
            "minOs": "macOS 14.0+",
            "arch": mac_arch,
            "mode": "direct",
            "primary": {
                "label": "下载 macOS 磁盘映像 (.dmg)",
                "shortLabel": "macOS .dmg",
                **mac_dmg,
            },
            "secondary": {
                "label": "下载用户安装器 (.pkg)",
                "shortLabel": "macOS .pkg",
                **mac_pkg,
            },
        },
        "windows": {
            "name": "Windows",
            "status": "available",
            "minOs": "Windows 10 / 11",
            "arch": "x64 + x86 WoW64 / ARM64",
            "mode": "direct",
            "primary": {
                "label": "下载 Windows 64 位安装包 (.exe)",
                "shortLabel": "Windows x64 .exe",
                "arch": "x64 (含 x86 WoW64)",
                **win_x64,
            },
            "secondary": {
                "label": "下载 Windows ARM64 安装包 (.exe)",
                "shortLabel": "Windows ARM64 .exe",
                "arch": "ARM64 (含 x86 WoW64)",
                **win_arm64,
            },
        },
        "android": {
            "name": "Android",
            "status": "available",
            "minOs": "Android 7.0+ (API 24)",
            "arch": "arm64-v8a + x86_64 (16KB 页对齐)",
            "mode": "direct",
            "primary": {
                "label": "下载 Android 安装包 (.apk)",
                "shortLabel": "Android .apk",
                **android_apk,
            },
        },
        "ios": {
            "name": "iOS / iPadOS",
            "status": "coming_soon",
            "minOs": "iOS 15.0+",
            "arch": "arm64 (无网络权限扩展)",
            "mode": "store",
            "storeName": "App Store",
            "storeUrl": None,
            "label": "App Store 即将上架",
        },
        "harmonyos": {
            "name": "HarmonyOS NEXT",
            "status": "coming_soon",
            "minOs": "HarmonyOS NEXT (API 12+)",
            "arch": "aarch64 Stage IMEKit",
            "mode": "store",
            "storeName": "华为应用市场 AppGallery",
            "storeUrl": None,
            "label": "华为应用市场即将上架",
        },
    },
}

with open(json_out, "w", encoding="utf-8") as f:
    json.dump(manifest, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY

# Record every platform into the release history (drives the "最近 5 个版本" window).
for platform in macos windows android; do
  python3 "$ROOT_DIR/scripts/publish_release.py" \
    --version "$VERSION" --platform "$platform" --record-only --no-sync
done

python3 "$ROOT_DIR/scripts/sync_website_releases.py"
python3 "$ROOT_DIR/scripts/check_website.py"

ls -lh "$DOWNLOADS_DIR"
cat "$DOWNLOADS_DIR/SHA256SUMS.txt"
echo "[release] DONE: all v$VERSION artifacts packaged into $DOWNLOADS_DIR"

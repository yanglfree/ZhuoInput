#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${ZHUO_VERSION:-0.2.0}"
RUN_TESTS=1
SKIP_BUILD=0

for arg in "$@"; do
  case "$arg" in
    --skip-tests) RUN_TESTS=0 ;;
    --skip-build) SKIP_BUILD=1 ;;
    -h|--help)
      echo "Usage: $0 [--skip-tests] [--skip-build]"
      exit 0
      ;;
    *)
      echo "[package-macos] Unknown arg: $arg" >&2
      exit 1
      ;;
  esac
done

APP_SRC="$ROOT_DIR/build/macos/DerivedData/Build/Products/Release/ZhuoInput.app"
RELEASE_DIR="$ROOT_DIR/build/releases"
WORK_DIR="$ROOT_DIR/build/macos/package"
PKG_ROOT="$WORK_DIR/pkg-root"
PKG_SCRIPTS="$WORK_DIR/pkg-scripts"
PKG_RESOURCES="$WORK_DIR/pkg-resources"
DMG_STAGE="$WORK_DIR/dmg-stage"
COMPONENT_PLIST="$WORK_DIR/component.plist"
COMPONENT_PKG="$WORK_DIR/ZhuoInput-component.pkg"
DIST_XML="$WORK_DIR/distribution.xml"
PKG_OUT="$RELEASE_DIR/ZhuoInput-${VERSION}-macOS.pkg"
DMG_OUT="$RELEASE_DIR/ZhuoInput-${VERSION}-macOS.dmg"

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  if [[ "$RUN_TESTS" -eq 1 ]]; then
    "$ROOT_DIR/scripts/build_macos.sh" --test
  else
    "$ROOT_DIR/scripts/build_macos.sh"
  fi
fi

if [[ ! -d "$APP_SRC" ]]; then
  echo "[package-macos] ERROR: Release app missing at $APP_SRC" >&2
  exit 1
fi

rm -rf "$WORK_DIR"
mkdir -p "$RELEASE_DIR" "$PKG_ROOT" "$PKG_SCRIPTS" "$PKG_RESOURCES" "$DMG_STAGE"

echo "[package-macos] staging clean ZhuoInput.app..."
ditto "$APP_SRC" "$PKG_ROOT/ZhuoInput.app"
xattr -cr "$PKG_ROOT/ZhuoInput.app"
codesign --force --deep --sign - "$PKG_ROOT/ZhuoInput.app"
codesign --verify --deep --strict "$PKG_ROOT/ZhuoInput.app"

# Disable bundle relocation so Installer.app never overwrites build directories.
pkgbuild --analyze --root "$PKG_ROOT" "$COMPONENT_PLIST" >/dev/null
python3 - "$COMPONENT_PLIST" <<'PY'
import plistlib, sys
path = sys.argv[1]
with open(path, "rb") as f:
    data = plistlib.load(f)
for item in data:
    if isinstance(item, dict) and "BundleIsRelocatable" in item:
        item["BundleIsRelocatable"] = False
with open(path, "wb") as f:
    plistlib.dump(data, f)
PY

cat > "$PKG_SCRIPTS/preinstall" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
pkill -x ZhuoInput >/dev/null 2>&1 || true
sleep 0.2
exit 0
SH

cat > "$PKG_SCRIPTS/postinstall" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

DEST_DIR="${2:-$HOME/Library/Input Methods}"
TARGET_APP="$DEST_DIR/ZhuoInput.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister"

if [[ ! -d "$TARGET_APP" ]]; then
  TARGET_APP="$HOME/Library/Input Methods/ZhuoInput.app"
fi

if [[ ! -d "$TARGET_APP" ]]; then
  echo "[postinstall] ERROR: ZhuoInput.app not found at $TARGET_APP" >&2
  exit 1
fi

xattr -cr "$TARGET_APP" || true
if [[ -x "$LSREGISTER" ]]; then
  "$LSREGISTER" -f -R -trusted "$TARGET_APP" >/dev/null 2>&1 || true
fi

if [[ -x "$TARGET_APP/Contents/MacOS/ZhuoInput" ]]; then
  "$TARGET_APP/Contents/MacOS/ZhuoInput" --register-input-source || true
fi

USER_CACHE_DIR="$(getconf DARWIN_USER_CACHE_DIR 2>/dev/null || true)"
USER_CACHE_ROOT="${USER_CACHE_DIR%/}"
if [[ -n "$USER_CACHE_ROOT" && -d "$USER_CACHE_ROOT" ]]; then
  shopt -s nullglob
  for cache_file in "$USER_CACHE_ROOT"/*/com.apple.IntlDataCache.le*; do
    rm -f "$cache_file" 2>/dev/null || true
  done
  shopt -u nullglob
fi

killall -9 TextInputMenuAgent TextInputSwitcher >/dev/null 2>&1 || true
exit 0
SH

chmod +x "$PKG_SCRIPTS/preinstall" "$PKG_SCRIPTS/postinstall"

echo "[package-macos] building component pkg..."
pkgbuild \
  --root "$PKG_ROOT" \
  --component-plist "$COMPONENT_PLIST" \
  --identifier "com.youdroid.inputmethod.zhuo.pkg" \
  --version "$VERSION" \
  --install-location "Library/Input Methods" \
  --scripts "$PKG_SCRIPTS" \
  "$COMPONENT_PKG" >/dev/null

cat > "$PKG_RESOURCES/welcome.html" <<HTML
<!DOCTYPE html>
<html lang="zh-CN">
<head><meta charset="utf-8"><style>
body { font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif; line-height: 1.6; color: #1d1d1f; padding: 12px 16px; }
h1 { font-size: 18px; margin-bottom: 8px; }
p { font-size: 13px; margin: 6px 0; }
code { background: rgba(0,0,0,0.06); padding: 1px 5px; border-radius: 4px; }
</style></head>
<body>
<h1>欢迎安装 卓输入法 (ZhuoInput ${VERSION})</h1>
<p>卓输入法是一款纯粹、极速、隐私优先的本地拼音输入法：无广告弹窗、无后台守护进程、无云端追踪，仅在用户主动启用截图功能时按需申请本地屏幕录制权限。</p>
<p>本安装包将把 <code>ZhuoInput.app</code> 安装到当前用户的 <code>~/Library/Input Methods/</code> 目录，并自动向系统注册输入法，绝不修改任何其他第三方输入法。</p>
</body>
</html>
HTML

cat > "$PKG_RESOURCES/conclusion.html" <<HTML
<!DOCTYPE html>
<html lang="zh-CN">
<head><meta charset="utf-8"><style>
body { font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif; line-height: 1.6; color: #1d1d1f; padding: 12px 16px; }
h1 { font-size: 18px; margin-bottom: 8px; }
ol { font-size: 13px; padding-left: 18px; }
li { margin: 6px 0; }
</style></head>
<body>
<h1>卓输入法 ${VERSION} 安装完成</h1>
<ol>
  <li>若菜单栏输入法列表尚未显示「卓输入法」，请打开 <strong>系统设置 → 键盘 → 输入法 → 编辑 → 添加</strong>，选择 <strong>简体中文 → 卓输入法</strong>。</li>
  <li>使用 <code>Shift</code> 单击切换中/英，<code>⌃⌥A</code> 触发本地仿微信截图。</li>
  <li>若从搜狗输入法迁移词库，可在官网查看一行 <code>zhuo-cli</code> 导入命令。</li>
</ol>
</body>
</html>
HTML

cat > "$DIST_XML" <<XML
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
  <title>卓输入法 (ZhuoInput ${VERSION})</title>
  <options customize="never" require-scripts="false" hostArchitectures="arm64,x86_64"/>
  <domains enable_anywhere="false" enable_currentUserHome="true" enable_localSystem="false"/>
  <volume-check>
    <allowed-os-versions>
      <os-version min="14.0"/>
    </allowed-os-versions>
  </volume-check>
  <welcome file="welcome.html"/>
  <conclusion file="conclusion.html"/>
  <choices-outline>
    <line choice="default">
      <line choice="com.youdroid.inputmethod.zhuo.pkg"/>
    </line>
  </choices-outline>
  <choice id="default"/>
  <choice id="com.youdroid.inputmethod.zhuo.pkg" visible="false">
    <pkg-ref id="com.youdroid.inputmethod.zhuo.pkg"/>
  </choice>
  <pkg-ref id="com.youdroid.inputmethod.zhuo.pkg" version="${VERSION}" onConclusion="none">ZhuoInput-component.pkg</pkg-ref>
</installer-gui-script>
XML

echo "[package-macos] building user-domain productbuild installer: $PKG_OUT"
rm -f "$PKG_OUT"
productbuild \
  --distribution "$DIST_XML" \
  --resources "$PKG_RESOURCES" \
  --package-path "$WORK_DIR" \
  "$PKG_OUT" >/dev/null

echo "[package-macos] staging DMG contents..."
cp "$PKG_OUT" "$DMG_STAGE/安装卓输入法.pkg"
ditto "$PKG_ROOT/ZhuoInput.app" "$DMG_STAGE/ZhuoInput.app"

cat > "$DMG_STAGE/一键安装或更新.command" <<'CMD'
#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_SRC="$SCRIPT_DIR/ZhuoInput.app"
INSTALL_DIR="$HOME/Library/Input Methods"
APP_DST="$INSTALL_DIR/ZhuoInput.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister"

if [[ ! -d "$APP_SRC" ]]; then
  echo "未在当前目录找到 ZhuoInput.app，请直接在磁盘映像内运行此脚本。"
  exit 1
fi

echo "正在安装 卓输入法 到 $APP_DST ..."
mkdir -p "$INSTALL_DIR"
pkill -x ZhuoInput >/dev/null 2>&1 || true
sleep 0.3
rm -rf "$APP_DST"
ditto "$APP_SRC" "$APP_DST"
xattr -cr "$APP_DST" || true
codesign --force --deep --sign - "$APP_DST" >/dev/null 2>&1 || true

if [[ -x "$LSREGISTER" ]]; then
  "$LSREGISTER" -f -R -trusted "$APP_DST" >/dev/null 2>&1 || true
fi

"$APP_DST/Contents/MacOS/ZhuoInput" --register-input-source || true

USER_CACHE_DIR="$(getconf DARWIN_USER_CACHE_DIR 2>/dev/null || true)"
USER_CACHE_ROOT="${USER_CACHE_DIR%/}"
if [[ -n "$USER_CACHE_ROOT" && -d "$USER_CACHE_ROOT" ]]; then
  shopt -s nullglob
  for cache_file in "$USER_CACHE_ROOT"/*/com.apple.IntlDataCache.le*; do
    rm -f "$cache_file" 2>/dev/null || true
  done
  shopt -u nullglob
fi

killall -9 TextInputMenuAgent TextInputSwitcher >/dev/null 2>&1 || true
echo "安装完成！如果顶部输入法菜单尚未出现，请在「系统设置 → 键盘 → 输入法 → 编辑 → 添加」中勾选「卓输入法」。"
CMD

cat > "$DMG_STAGE/卸载卓输入法.command" <<'CMD'
#!/usr/bin/env bash
set -euo pipefail

APP_DST="$HOME/Library/Input Methods/ZhuoInput.app"
pkill -x ZhuoInput >/dev/null 2>&1 || true
sleep 0.2
rm -rf "$APP_DST"
killall -9 TextInputMenuAgent TextInputSwitcher >/dev/null 2>&1 || true
echo "已卸载 $APP_DST（仅移除用户目录下的卓输入法，不影响系统其他输入法）。"
CMD

chmod +x "$DMG_STAGE/一键安装或更新.command" "$DMG_STAGE/卸载卓输入法.command"

cat > "$DMG_STAGE/安装说明.txt" <<TXT
卓输入法 (ZhuoInput ${VERSION}) — macOS 安装说明
==================================================

方式一（推荐）：双击「安装卓输入法.pkg」
- 按向导提示安装到当前用户目录 ~/Library/Input Methods/ZhuoInput.app。
- 若系统提示“无法验证开发者”（未公证签名），请右键点击「安装卓输入法.pkg」→ 选择「打开」，或在「系统设置 → 隐私与安全性」中点击「仍要打开」。

方式二：终端一键脚本
- 双击「一键安装或更新.command」自动复制到 ~/Library/Input Methods/ 并注册输入法。

启用输入法：
- 打开「系统设置 → 键盘 → 输入法 → 编辑 → +」，在「简体中文」下选择「卓输入法」。
- 如需卸载，可运行「卸载卓输入法.command」，绝不影响其他系统输入法。
TXT

echo "[package-macos] creating UDZO DMG: $DMG_OUT"
rm -f "$DMG_OUT"
hdiutil create \
  -volname "卓输入法 ZhuoInput ${VERSION}" \
  -srcfolder "$DMG_STAGE" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_OUT" >/dev/null

hdiutil verify "$DMG_OUT" >/dev/null
pkgutil --payload-files "$PKG_OUT" >/dev/null

ls -lh "$PKG_OUT" "$DMG_OUT"
echo "[package-macos] DONE"

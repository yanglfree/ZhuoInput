# 卓输入法 (ZhuoInput)

**卓输入法 (`com.youdroid.inputmethod.zhuo`)** 是一款纯粹、极速、隐私优先的全平台本地拼音输入法，致力于替代商业输入法（如搜狗输入法）中的广告弹窗、后台守护进程与云端追踪等臃肿功能，同时完整保留并打磨所有核心打字体验。

## 核心特性

- **全拼与整句解码**：基于 `rime-ice`（55 万+ 现代词库）与 `mmap` 零拷贝二进制词库（`.zdict` v1），结合有向无环图（DAG）音节切分与 Beam-Search Viterbi 整句模型，支持 `'` 分词、简拼/超级简拼（如 `nh`、`zhrmghg`）、渐进式分段锁词；完整音节不会被拆成「音节 + 猜测尾音」（`gang` 仍是 `刚`），首屏词语与单字混排，重复输入同一编码未选词时会自动降低原首候选。
- **双拼与模糊音**：内置全拼及 5 种双拼方案（小鹤、自然码、搜狗、微软、智能ABC），支持 12 组声/韵母模糊音，并在内核预置 9 键 T9 映射底座。
- **本地自学习与搜狗迁移**：纯 Rust 崩溃安全预写日志（`user_lexicon.wal` + `user_lexicon.zusr`），支持词频与近因加权、上下文 Bigram 学习、候选词删除屏蔽（`Ctrl/Cmd+Backspace`），以及搜狗 `.scel` 细胞词库、搜狗个人用户词库（`sgim_gd_usr.bin`，`SGPU` 容器）与 Rime `.dict.yaml` 一键导入。用户词库只保留可移植的汉字串，拼音一律由系统词库按「整词命中 → 最长词组匹配 → 单字读音」三级回填，避免依赖搜狗私有编码。
- **效率与开发者友好**：裸按 `Shift` 快速切换中/英（默认提交未上屏字母并显示浮动 HUD）、智能数字标点（`3.14` / `14:30` 在中文模式下保持半角）、分应用自动切换英文模式（Terminal / iTerm2 / xTerm / VSCode 等）、`v` 模式计算器与大写金额（`v(12+34)*5`、`v1234.56`）、动态日期时间宏（`rq`/`sj`/`xq`）、OpenCC 词组级简繁转换（`Ctrl+Shift+F`）、英文候选与联想（输入的英文直接进候选，选中一次即记住，之后 `wind` 可联想 `windows`）。
- **仿微信截图（可选）**：全局快捷键 `⌃⌥A`（可在偏好设置中修改），拖拽选区或单击高亮窗口，支持矩形 / 椭圆 / 箭头 / 画笔 / 马赛克 / 文字标注、撤销、移动缩放选区；`Enter` 复制到剪贴板、`⌘S` 保存 PNG、`Esc` 取消。截图只在本地处理，首次使用时才申请 macOS“屏幕录制”权限。
- **零臃肿与零多余权限**：无广告、无弹窗、无账号体系、无后台驻留守护进程、无需辅助功能权限；除用户主动启用的截图外不申请屏幕录制权限，且截图数据永不离开本机。

## 全平台架构与状态

```text
+------------------------------------------------------------------------------+
| macOS (IMK) | Windows (TSF) | HarmonyOS IMEKit | Flutter Mobile (iOS/Android)|
+------------------------------------------------------------------------------+
                         |  Zero-Alloc C-ABI (zhuo_ffi.h)
+------------------------------------------------------------------------------+
| crates/zhuo-ffi  ->  crates/zhuo-core (Decoder + InputSession)               |
|                      ├── crates/zhuo-pinyin (DAG/Shuangpin/Fuzzy/T9)         |
|                      └── crates/zhuo-dict (.zdict mmap + WAL + .scel/.bin)   |
+------------------------------------------------------------------------------+
```

| 平台 | 模块路径 | 当前状态 | 验证与说明 |
| :--- | :--- | :--- | :--- |
| **macOS** | `platforms/macos/` | **可用（生产就绪）** | `IMKServer` + 毛玻璃候选条 + SwiftUI 偏好设置 + 仿微信截图；`build_macos.sh --test` **34/34 XCTests** 通过，`vmmap` 物理足迹 **39.7 MB**，可安装到 `~/Library/Input Methods/ZhuoInput.app` |
| **HarmonyOS NEXT** | `platforms/harmonyos/` | **partial（可离线编译 HAP，待真机连接与签名）** | `./scripts/build_harmony_ffi.sh` + `hvigorw assembleHap --no-daemon` 离线编译通过（`45 MB` 未签名 HAP），6 维度 `harmony-review` **0 P0 / 0 P1**（见 [harmonyos-review.md](docs/platforms/harmonyos-review.md)）；`hdc list targets` 当前为空且无签名配置 |
| **Windows** | `platforms/windows/` | **已实现（三架构交叉编译 + 宿主 E2E 通过，待 Windows 真机 UI 回归）** | 完整双进程 TSF 客户端：`zhuo_tip64.dll` / `zhuo_tip32.dll` / `zhuo_tip_arm64.dll`（无状态 COM TIP + 防 Shift 卡键）+ `ZhuoBroker.exe`（AppContainer/LPAC SDDL 命名管道、Direct2D/DirectWrite 4 主题候选窗、状态 HUD、托盘菜单、7 页偏好设置、仿微信本地截图）+ NSIS 安装包 `ZhuoInputSetup-x64.exe`；`./scripts/build_windows.sh --test` 通过全部宿主 E2E 与 PE 静态 CRT/COM 导出校验（Cyclar `ZIME-10`） |
| **Flutter 移动端 (iOS / Android)** | `platforms/flutter/` | **已实现（Dart FFI + iOS Simulator E2E & Android APK 编译验证通过）** | 共享 `libzhuo_ffi` 零拷贝 `mmap` 词库 + 4 页响应式宿主 App（演练 / 拼音 / 智能与外观 / 词库，支持 26 键全拼/5 种双拼、9 键 T9 音节筛选栏、2D 展开候选面板、空格滑动光标与 4 套主题）+ 原生 iOS `ZhuoKeyboardExtension`（`UIInputViewController`，`RequestsOpenAccess = false`，App Group 共享）+ 原生 Android `ZhuoInputMethodService`（JNI C++ 16KB 页对齐桥接 + Canvas 键盘视图）；`./scripts/build_flutter.sh --test` **11/11 Flutter 单测/组件/响应式测试**、`Runner.app`（含 `.appex`）及 `sim-use` 模拟器实测与 `app-debug.apk` 双架构打包通过（Cyclar `ZIME-12`） |

> 详情分别参见 [macos-imk.md](docs/platforms/macos-imk.md)、[harmonyos-imekit.md](docs/platforms/harmonyos-imekit.md)、[windows-tsf.md](docs/platforms/windows-tsf.md)、[flutter-mobile.md](docs/platforms/flutter-mobile.md) 与 [eval.md](docs/eval.md)。

## 构建、测试与 run / 发布打包

### 一键运行到设备（run_release）

`run_release.sh` 沿用 ZhuoBrowser 本地运行器的约定（zsh、快速失败、`--dry-run`、多设备编号选择）：
编译 Release 产物 → 安装到目标设备 → 完成输入法启用/切换。

```bash
./run_release.sh                  # 仅一个目标时直接使用，多个目标时提示选择
./run_release.sh macos            # Release .app → ~/Library/Input Methods → 注册并切换到卓输入法
./run_release.sh ohos             # 交叉编译 arm64 FFI → HAP → hdc 安装
./run_release.sh ios              # Flutter Runner + 键盘扩展 → 真机安装并启动
./run_release.sh ios -s -d <udid> # 指定 iOS 模拟器（-s 才会扫描模拟器）
./run_release.sh --dry-run        # 只校验工具链与目标设备
```

- **macOS**：调用 `scripts/build_macos.sh` 与 `scripts/install_macos.sh`，只写 `~/Library/Input Methods`，**绝不触碰** `/Library/Input Methods/SogouInput.app`；完成后通过 TIS 切换到卓输入法（`--no-launch` 可跳过）。
- **HarmonyOS**：`scripts/build_harmony_ffi.sh` + `hvigorw assembleHap --no-daemon`；未配置签名时会明确报错并提示在 DevEco Studio 生成签名，输入法需在 **设置 → 系统 → 语言和输入法** 中启用。
- **iOS**：`scripts/build_flutter_ffi.sh --ios-only` + `flutter build ios`，真机用 `devicectl` 安装启动，键盘需在 **设置 → 通用 → 键盘 → 键盘** 中添加。
- **Android 不在此脚本内**：本仓库只在本机编译验证 iOS 与 HarmonyOS；Windows 端请在 Windows 主机使用 `scripts/build_windows.ps1` 与 `scripts/install_windows.ps1`。

### 官网落地页与全平台正式打包（v0.2.0）

```bash
# 一键运行测试/校验并打包 macOS (.dmg/.pkg)、Windows (x64/arm64 .exe) 与 Android (.apk)，
# 同步输出至 website/downloads/ 与 website/releases.json：
./scripts/package_releases.sh

# 本地预览官网落地页（含实时拼音沙盒与 5 大平台下载/缺省商店入口）：
make website-serve

# 部署官网静态资源至 Cloudflare Workers + Static Assets，并将安装包上传至 R2：
make deploy-cloudflare
```

- 官网静态页面位于 [`website/`](website/index.html)，iOS App Store 与华为应用市场缺省地址统一集中于 [`website/releases.json`](website/releases.json)。
- 线上访问入口：`https://zhuoinput.youdroid.top` / `https://ime.youdroid.top`（Worker `zhuoinput-site`，大体积安装包通过 [`cloudflare/worker.mjs`](cloudflare/worker.mjs) 流式代理 R2 桶 `zhuoinput-releases`）。
- macOS `.pkg` / `.dmg` 安装包仅写入当前用户目录 `~/Library/Input Methods/ZhuoInput.app`，绝不触碰任何第三方系统输入法。

## 构建、测试与安装（macOS）

```bash
# 1. 下载词库并编译 55w+ 词条 system.zdict
./scripts/fetch_and_build_dict.sh

# 1.5 从搜狗迁移个人词库与细胞词库（先退出卓输入法，避免其回写覆盖）
./target/release/zhuo-cli import-sogou-udict ~/sgim_gd_usr.bin \
    --dict data/compiled/system.zdict \
    --user-lexicon "$HOME/Library/Application Support/ZhuoInput"
./target/release/zhuo-cli import-scel 我的词库.scel \
    --user-lexicon "$HOME/Library/Application Support/ZhuoInput"

# 2. 运行 Rust 内核单测、Clippy 与准确率/延迟基准
cargo test --workspace
cargo clippy --workspace --all-targets -- -D warnings
cargo run --release -p zhuo-cli -- eval --dict data/compiled/system.zdict

# 3. 编译 macOS Release 应用并运行端到端 XCTest
./scripts/build_macos.sh --test

# 4. 安装到当前用户目录（绝不触碰系统 /Library/Input Methods/SogouInput.app）
./scripts/install_macos.sh
```

安装完成后，在 **系统设置 -> 键盘 -> 输入法 -> 编辑 -> 添加** 中选择 **卓输入法** 即可启用。

## 构建、测试与安装（Windows 10/11）

```bash
# macOS 交叉编译（需 clang-cl / lld-link / llvm-rc / xwin / makensis）并运行宿主端到端测试：
./scripts/build_windows.sh --test
# 产物位于 build/windows/dist/（含 ZhuoInputSetup-x64.exe、zhuo_tip64.dll、zhuo_tip32.dll、zhuo_tip_arm64.dll、ZhuoBroker.exe）
```

在原生 Windows PowerShell 上可直接运行：

```powershell
.\scripts\build_windows.ps1 -RunTests -BuildInstaller
.\scripts\install_windows.ps1
```

## 构建、测试与运行（Flutter 移动端：iOS / Android）

```bash
# 编译全端 FFI 产物、校验 Dart 格式与静态分析、运行 Flutter 测试、打包 iOS 模拟器与 Android APK：
./scripts/build_flutter.sh --test
```

> 详见 [flutter-mobile.md](docs/platforms/flutter-mobile.md)，包含真机签名说明（iOS App Group `group.com.youdroid.inputmethod.zhuo`）与系统键盘启用步骤。

## 截图（仿微信）

启用卓输入法后，在任意应用中按 **⌃⌥A** 即可进入截图：

1. 拖拽框选区域；鼠标悬停到窗口上会高亮，单击直接选中整个窗口。
2. 选区支持拖动移动、拖拽八向手柄缩放；选区上方实时显示 `宽 × 高`。
3. 工具栏提供矩形、椭圆、箭头、画笔、马赛克、文字六种标注，支持 8 种颜色、3 档线宽与 `⌘Z` 撤销。
4. `Enter` / 双击选区 / 工具栏勾选完成（默认复制到剪贴板），`⌘C` 复制、`⌘S` 另存为 PNG、`Esc` 取消。
5. 默认快捷键可在 **偏好设置 → 截图** 中重新录制；若被其他应用占用会给出提示。

> 截图需要 macOS“屏幕录制”权限（仅用于按下快捷键时截取屏幕，本地处理、不上传）。授权后如仍无法截图，请退出并重新打开输入法。首次启动后若输入法进程未运行，全局快捷键不会生效。

# Flutter 移动端客户端与双端系统输入法架构（iOS / Android）

## 1. 总体分层与定位

`platforms/flutter/` 为 **ZhuoInput（卓输入法 `com.youdroid.inputmethod.zhuo`）** 的移动端客户端工程，面向 **iOS（15.0+）** 与 **Android（API 24+）**，采用「**Flutter MVVM 宿主应用 + 零拷贝 `dart:ffi` 直连 Rust 内核 + 双端原生系统级 IME 扩展**」的混合架构：

```text
+-----------------------------------------------------------------------+
|  Flutter App Shell (`platforms/flutter/lib/`)                         |
|  - HomeShell (Phone NavigationBar / Tablet NavigationRail)            |
|  - 演练与启用 (`SandboxPage`): 内置全功能软键盘演练 + 系统键盘实测框     |
|  - 拼音方案 (`PinyinSettingsPage`): 全拼/5种双拼键位图 + 12组模糊音     |
|  - 智能与外观 (`SmartAppearancePage`): 4主题 + 高度缩放 + 智能引擎开关   |
|  - 词库与短语 (`LexiconPhrasesPage`): .scel/.yaml/.tsv 迁移 + 自定义短语|
+-----------------------------------------------------------------------+
             |  dart:ffi (Zero-Copy C-ABI)         |  MethodChannel
             v                                     v
+----------------------------------+   +--------------------------------+
|  Rust Kernel (`libzhuo_ffi`)     |   | System IME Extensions          |
|  - iOS: ZhuoFFI.xcframework      |   | - iOS: ZhuoKeyboardExtension   |
|  - Android: libzhuo_ffi.so       |   |   (UIInputViewController)      |
|    (16 KB ELF page-aligned)      |   | - Android: ZhuoInputMethodSvc  |
|  - Shared mmap `system.zdict`    |   |   (`zhuo_jni.cpp` + Kotlin UI) |
+----------------------------------+   +--------------------------------+
```

---

## 2. 核心设计要点

### 2.1 `dart:ffi` 零拷贝直连 Rust 内核
- Flutter UI 与演练软键盘通过 [`ZhuoFfiBindings`](../../platforms/flutter/lib/data/ffi/zhuo_ffi_bindings.dart) 与 [`EngineFfiService`](../../platforms/flutter/lib/data/services/engine_ffi_service.dart) 直接调用 `zhuo_ffi.h`，无需经过 MethodChannel 序列化往返，逐键解码延迟与桌面端一致保持在亚毫秒级。
- **iOS 符号保留**：`Runner` 链接 `ZhuoFFI.xcframework`（包含 `ios-arm64` 真机与 `ios-arm64_x86_64-simulator` 通用模拟器切片），通过 `ZhuoFfiKeepAlive.swift` 在 `AppDelegate` 中强引用全部 `zhuo_*` C 符号，确保 `DynamicLibrary.process()` 在 Debug/Profile/Release 下均可稳定解析。
- **Android 16 KB 页对齐**：`scripts/build_flutter_ffi.sh` 在编译 `aarch64-linux-android` 与 `x86_64-linux-android` 的 `libzhuo_ffi.so` 及 CMake 编译 `libzhuo_jni.so` 时统一传入 `-Wl,-z,max-page-size=16384`，满足 Android 15/16 设备 16 KB 内存页兼容要求。

### 2.2 双端系统输入法扩展与数据共享
- **Android (`ZhuoInputMethodService` + `zhuo_jni.cpp`)**：
  - 在 `AndroidManifest.xml` 中声明 `android.permission.BIND_INPUT_METHOD` 与 `res/xml/method.xml`。
  - 启动时将 `assets/flutter_assets/assets/dict/system.zdict`（先以内置 `seed.zdict` 瞬时启动，后台 64 KB 流式解压完整 42 MB 词库并校验 `"ZHDICT01"` 魔数头）及 `handwriting.zhand` 共享存放于 `filesDir/zhuo_ime/`。
  - Flutter 端修改设置或短语后通过 `ACTION_RELOAD_CONFIG` 广播通知服务热重载；支持 26 键、九宫格 T9（含左侧音节筛选栏）、搜狗式米字格手写（`HandwritingCanvasView.kt`）、123/符号、展开候选长按屏蔽与外接物理键盘按键透传。
- **iOS (`ZhuoKeyboardExtension` — `UIInputViewController`)**：
  - 由 `scripts/configure_ios_extension.rb` 自动配置独立 App Extension Target（`com.youdroid.inputmethod.zhuo.keyboard`），`RequestsOpenAccess = false`（零网络权限、纯本地运行）。
  - 通过 `ZhuoSharedPaths` 共享 `App Group (group.com.youdroid.inputmethod.zhuo)` 目录下的 `config.json`、`custom_phrases.tsv`、`user_lexicon.*`、`system.zdict`（无容器权限或未解压完成时自动回退随包 `seed.zdict`）与随包 `handwriting.zhand` 离线手写模型，并通过 Darwin 通知实时同步配置变更。
  - 完整适配 `setMarkedText`（含内核精确计算的 `preedit_caret_utf16`）、`needsInputModeSwitchKey` 地球切换键、系统暗黑模式及 26 键 / 九宫格 T9 / 米字格手写（`HandwritingCanvasView.swift`，支持叠写自动上屏与 iOS 26 透明区域命中微着 tint）/ 123 符号 / 展开候选网格。

### 2.3 触控软键盘与响应式适配
- **全功能触控键盘（`ZhuoSoftKeyboard`）**：
  - **26 键全拼/双拼**：支持单按 Shift 大写、双击 CapsLock 锁定、按住退格连续删除、空格左右滑动移动组词光标，并在开启小鹤/自然码/搜狗/微软/智能 ABC 双拼时自动显示键帽韵母提示。
  - **9 键九宫格 T9**：支持 `1` 键与专用「分词」键插入 `'` 分隔符，左侧可滚动音节筛选栏（`zhuo_session_get_t9_syllables_json` + `zhuo_session_filter_t9_syllable`），右侧集成退格/重输/分词/确定。
  - **搜狗式全离线手写输入（`HandwritingPad` + `crates/zhuo-handwriting`）**：米字格虚线参照、二次贝塞尔平滑笔迹（线宽/墨迹色可配置）、支持倒插笔与连笔、950 ms 叠写淡出并在起新笔时自动上屏首候选；左侧常用中文标点快捷栏，右侧支持「撤笔」「重写/。」与退格，候选栏展示汉字拼音标注，选词后自动衔接本地 Bigram + 用户词库字词联想。
  - **候选展开与长按删词**：候选栏支持横滑与翻页，点击展开按钮打开多列候选网格（`zhuo_session_peek_candidates`），长按任意候选可写入本地墓碑屏蔽。
- **多尺寸与无障碍适配**：通过 `KeyboardLayoutMetrics.fromConstraints` 根据父容器约束动态调整键高、列数与间距，在紧凑手机竖屏（360×780）、大屏手机（430×930）、矮屏横屏（844×390）、平板竖屏/横屏（768×1024 / 1024×768）以及 `1.5x` 字体缩放下均零溢出；平板宽屏（`>= 720dp`）自动切换为 `NavigationRail`。

---

## 3. 构建与验证命令

```bash
# 1. 编译移动端全平台 FFI 静态/动态库与词库产物
./scripts/build_flutter_ffi.sh

# 2. 一键运行 Flutter 静态分析、格式检查、单测/Widget/响应式测试，并构建 iOS Simulator & Android APK
./scripts/build_flutter.sh --test

# 3. 仅运行离线测试（快速循环）
make flutter-test
```

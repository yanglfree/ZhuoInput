# ZhuoInput 全平台演进路线图

## 1. 平台矩阵总览

| 平台 | 系统框架 | 进程与集成形态 | Rust 编译目标 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **macOS** | `InputMethodKit` + AppKit `NSPanel` + SwiftUI | 单进程 `ZhuoInput.app` (`~/Library/Input Methods`) | `aarch64-apple-darwin` / `x86_64-apple-darwin` | **Phase 1 生产落地** |
| **Windows** | `TSF` (`ITfTextInputProcessorEx`) + Direct2D | 双进程 `zhuo_tip*.dll` + `ZhuoBroker.exe` | `x86_64-pc-windows-msvc` / `aarch64` (+ `x86` WoW64 TIP) | **Phase 2 完整实现（已交叉编译 `x64`/`x86`/`ARM64` + 宿主 E2E 通过，待真机回归）** |
| **HarmonyOS NEXT** | `@kit.IMEKit` (`InputMethodExtensionAbility`) + ArkUI | Stage Extension + `libzhuo_napi.so` | `aarch64-unknown-linux-ohos` | **Phase 2 架构与脚手架就绪** |
| **iOS / iPadOS** | Flutter Host (`dart:ffi`) + `UIInputViewController` (`ZhuoKeyboardExtension`) | App Group 共享只读 `system.zdict` `mmap` | `aarch64-apple-ios` / `iphonesimulator` | **Phase 3 已落地（见 [flutter-mobile.md](flutter-mobile.md)）** |
| **Android** | Flutter Host (`dart:ffi`) + `InputMethodService` + `libzhuo_jni.so` + Canvas View | `libzhuo_jni.so` JNI 桥接 `libzhuo_ffi.so`（16KB 页对齐） | `aarch64-linux-android` / `x86_64-linux-android` | **Phase 3 已落地（见 [flutter-mobile.md](flutter-mobile.md)）** |
| **Linux** | Fcitx5 Addon / IBus Engine | C++ Fcitx5 插件直连 `libzhuo_ffi.so` | `x86_64-unknown-linux-gnu` / `aarch64` | **Phase 3 规划** |

## 2. 移动端（iOS / Android / HarmonyOS 触屏）关键共性设计
- **严格内存红线（iOS Keyboard Extension ~48MB 上限）**：
  - `system.zdict` 采用只读 `mmap`，内核仅把命中的页换入内存，常驻 RSS 增量控制在 `< 12 MB`。
- **触控纠错与 T9 九宫格**：
  - `zhuo-pinyin` 已内置 `t9_digits_to_dag` 九宫格映射底座；后续可在 `zhuo-core` 中叠加键盘邻键空间概率权重（Key-Proximity Error Model），无须重写解码器即可支持 26 键拇指纠错。
- **配置与用户词库跨端导入导出（隐私零云端）**：
  - 统一通过 `UserLexicon` 导出明文 TSV / 二进制快照 `.zusr` 供用户自行通过 iCloud Drive / 本地局域网迁移，不依赖任何中心化云账户。

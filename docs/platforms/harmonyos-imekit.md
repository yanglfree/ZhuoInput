# HarmonyOS NEXT Client Architecture (`@kit.IMEKit` + N-API)

## 1. 系统约束与总体架构
HarmonyOS NEXT（API 12+，当前工程 SDK API 24）基于 Stage 模型，输入法以 `InputMethodExtensionAbility` 独立扩展进程形态运行。ZhuoInput 在鸿蒙端同时面向 **MateBook / 2-in-1 桌面硬件键盘** 与 **手机/平板触屏软键盘（全键 + 九宫格预留）**：

```
+-------------------------------------------------------------------+
|  ArkTS UI & IME Layer (platforms/harmonyos/entry/src/main/ets/)   |
|  - InputMethodExtensionAbility (IME生命周期 + 硬键盘事件拦截)     |
|  - KeyboardControllerService / EngineBridgeService                |
|  - KeyboardViewModel -> CandidateBarComponent / SoftKeyboardPage  |
+-------------------------------------------------------------------+
                                  |  N-API (libzhuo_napi.so)
                                  v
+-------------------------------------------------------------------+
|  C++ N-API Bridge (entry/src/main/cpp/zhuo_napi.cpp)              |
|  - Calls zhuo_ffi.h (ZhuoEngine + ZhuoSession)                    |
|  - Loads rawfile/system.zdict or sandbox copy via mmap            |
+-------------------------------------------------------------------+
                                  |
                                  v
+-------------------------------------------------------------------+
|  Rust Static Lib (aarch64-unknown-linux-ohos / libzhuo_ffi.a)     |
+-------------------------------------------------------------------+
```

## 2. 双模态输入处理
1. **2-in-1 / 外接物理键盘模式**：
   - 通过 `inputMethodAbility.getKeyboardDelegate()` 注册 `keyDown` / `keyUp` 监听。
   - 拦截字母、数字、标点、`Shift` 裸按与候选控制键，通过 N-API 调用 `zhuo_session_process_key`。
   - 调用 `textInputClient.setPreviewText(preedit, { start, end })` 更新应用内预编辑文本与光标，在 `commitText` 时提交最终汉字，同时仅弹出精简悬浮候选条（不弹出占据半屏的触控虚拟键盘）。
2. **手机 / 平板触控软键盘模式**：
   - 通过 `inputMethodAbility.createPanel(ctx, { type: PanelType.SOFT_KEYBOARD })` 创建原生 ArkUI 键盘面板。
   - 支持全键 26 键与九宫格 T9（复用 `zhuo-pinyin` 的 `t9_digits_to_dag` 底座）。
   - 支持系统暗黑模式、横竖屏/折叠屏响应式高度适配及安全区避让。

## 3. 工程规范约束
- 所有 ArkTS 代码严格遵守 `harmony-develop` 规范（`Logger` 封装 HiLog、禁止 `any`/`ESObject`、禁止 `build()` 内计算、全量字符串通过 `$r('app.string.xxx')` 国际化），完成后通过 `harmony-review` 六维度零 P0/P1 审计。
- 构建命令统一使用：`hvigorw assembleHap`（禁止使用 `./hvigorw --mode module -p product=default assembleHap`）。

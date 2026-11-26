# Windows Client Architecture (Text Services Framework — TSF)

## 1. 双进程隔离架构
在 Windows 10/11 上，UWP、Edge 沙箱进程、MSI/AppContainer/LPAC 应用对注入进进程内的 COM DLL（TIP, Text Input Processor）施加了严格的沙箱限制（无法任意读写 `%APPDATA%` 词库文件、无法自由加载大体积只读映射、且系统同时存在 x64 / x86 WoW64 / ARM64 宿主进程）。

ZhuoInput Windows 端采用微软推荐的**双进程隔离架构**：

```text
+--------------------------------------+     Per-User SID Named Pipe      +----------------------------------------+
| Target App Process (Notepad/Edge/VS) | <==============================> | ZhuoBroker.exe (Per-User Singleton)    |
| - zhuo_tip64.dll / 32 / arm64        |   Binary Frame v1 (ZHBK, <=64KB)  | - Links zhuo_ffi.lib (/MT +crt-static) |
| - ITfTextInputProcessorEx            |   + HWND_MESSAGE async pull      | - mmap system.zdict + WAL UserLexicon  |
| - ITfKeyEventSink / Composition      |                                  | - Direct2D/DirectWrite Candidate + HUD |
| - DisplayAttribute & LangBarButton   |                                  | - 7-Tab Preferences + Screenshot       |
| - Zero UI, Zero Disk Write           |                                  | - AppContainer/LPAC SDDL ACL           |
+--------------------------------------+                                  +----------------------------------------+
```

## 2. 模块职责与文件布局
1. **可移植 Windows 核心层（`platforms/windows/src/core/`）**：
   - `ZhuoGuids.cpp`：CLSID / Profile GUID / DisplayAttribute GUID / LangBar GUID 与全部 TSF Category GUID 定义。
   - `ZhuoIpcCodec.cpp`：16 字节帧头（`ZHBK` magic + version + msg_type + payload_len + request_seq）二进制编解码与 UTF-8 ↔ UTF-16 安全转换。
   - `ZhuoKeyTranslator.cpp`：`TranslateWin32KeyEvent` 与 `TwoPhaseKeyCache`（实现 TSF `OnTestKeyDown`/`OnKeyDown` 两阶段缓存，并强制 `VK_SHIFT` / `VK_CAPITAL` 在 `OnTestKey*` 中永不吞键以防 Shift 卡键）。
   - `ZhuoWinConfig.cpp`：RFC-8259 JSON 配置（`%APPDATA%\ZhuoInput\config.json`）与自定义短语（`custom_phrases.tsv`）原子持久化。
   - `ZhuoBrokerSessionManager.cpp`：线程安全的 `ZhuoEngine` 与多会话状态编排，支持鼠标点击候选异步拉取、分页、模式切换、词库导入导出与 PID 断连清理。
   - `ZhuoCandidateLayout.cpp`：Per-Monitor DPI 布局、4 套皮肤调色板（含 Windows 深浅色自适应）与多显示器工作区边缘夹紧。
   - `ZhuoScreenshotCore.cpp`：选区几何、8 手柄缩放、6 种标注工具、撤销栈与快捷键校验/回退。

2. **`zhuo_tip*.dll`（进程内极薄 COM TIP，`platforms/windows/src/tip/`）**：
   - `TipDllMain.cpp` / `zhuo_tip.def` / `TipRegister.cpp`：`IClassFactory`、`DllRegisterServer`（HKLM 优先、权限不足回退 HKCU）、8 项 TSF Category（含 `IMMERSIVESUPPORT`、`SYSTRAYSUPPORT`、`COMLESS`）。
   - `ZhuoTextService.cpp` / `TipEditSession.cpp` / `TipDisplayAttribute.cpp` / `TipLangBarButton.cpp`：完整实现 `ITfTextInputProcessorEx`、`ITfThreadMgrEventSink`、`ITfKeyEventSink`、`ITfCompositionSink`、`ITfDisplayAttributeProvider`、`ITfLangBarItemButton`；通过 `HWND_MESSAGE`（`ChangeWindowMessageFilterEx` 放行）接收 Broker 鼠标选词通知；在 `GUID_COMPARTMENT_KEYBOARD_DISABLED` / `EMPTYCONTEXT` 下自动透传。
   - `TipBrokerClient.cpp`：连接 `\\.\pipe\ZhuoInputBrokerV1_<UserSID>`，在非 AppContainer 进程中节流自动拉起 `ZhuoBroker.exe --daemon`，Broker 不可达时自动降级为直通不阻塞宿主。

3. **`ZhuoBroker.exe`（后台服务与 UI，`platforms/windows/src/broker/`）**：
   - `BrokerPipeServer.cpp`：SADD/SDDL ACL 授权 `SYSTEM`、管理员、当前用户、`ALL APPLICATION PACKAGES (AC)`、`LPAC (S-1-15-2-2)` 及 Low Mandatory Integrity Label，禁用远程连接（`PIPE_REJECT_REMOTE_CLIENTS`）。
   - `CandidateWindow.cpp` / `StatusHudWindow.cpp`：Per-Monitor DPI-Aware V2 分层窗口（`UpdateLayeredWindow` + Direct2D/DirectWrite + Win11 `DWMWA_WINDOW_CORNER_PREFERENCE`），支持横排/竖排、鼠标悬停与点击上屏/翻页。
   - `TrayController.cpp`：系统托盘 `"中"`/`"En"` 动态徽标图标与右键菜单。
   - `PreferencesWindow.cpp`：7 页原生设置窗口（常规、拼音与双拼、智能输入、词库与迁移、自定义短语、外观与快捷键含 Direct2D 实时预览、截图快捷键录制）。
   - `ScreenshotOverlay.cpp`：全局热键（`RegisterHotKey` + 冲突回退）、虚拟屏懒加载截图、窗口悬停捕捉、6 种标注、剪贴板 `CF_DIBV5` + `"PNG"` 写入与 WIC PNG 导出，关闭后立即释放位图缓存。

## 3. 构建、验证与安装
- **macOS 交叉编译与宿主测试**（`clang-cl` + `lld-link` + `llvm-rc` + `xwin` + `makensis`）：
  ```bash
  ./scripts/build_windows.sh --test
  ```
  产出 `zhuo_win_host_tests`（针对真实 `libzhuo_ffi.a` + `data/compiled/system.zdict` 运行全套 Core/Broker E2E 测试）、`zhuo_tip64.dll`、`zhuo_tip32.dll`、`zhuo_tip_arm64.dll`、`ZhuoBroker.exe`、`ZhuoBroker-arm64.exe`、`ZhuoWinTests.exe`、`zhuo-cli.exe` 与 `ZhuoInputSetup-x64.exe`。
- **原生 Windows 构建与安装**：
  ```powershell
  .\scripts\build_windows.ps1 -RunTests -BuildInstaller
  .\scripts\install_windows.ps1
  ```

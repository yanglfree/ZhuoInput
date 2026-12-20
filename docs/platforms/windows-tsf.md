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
   - `ZhuoCandidateLayout.cpp`：Per-Monitor DPI 布局、4 套皮肤调色板（含 Windows 深浅色自适应）、多显示器工作区边缘夹紧，以及桌面浮动状态栏（`ComputeStatusBarLayout` / `HitTestStatusBarLayout` / `ClampStatusBarToWorkArea`）布局与命中测试。
   - `ZhuoUpdateCore.cpp`：SemVer 解析比较、`releases.json`（含平台 `primary`/`secondary` 与相对路径解析、HTTPS 白名单、64 位 SHA-256 归一化）解析器以及状态栏升级徽章与设置页文案格式化。

2. **`zhuo_tip*.dll`（进程内极薄 COM TIP，`platforms/windows/src/tip/`）**：
   - `TipDllMain.cpp` / `zhuo_tip.def` / `TipRegister.cpp`：`IClassFactory`、`DllRegisterServer`（HKLM 优先、权限不足回退 HKCU）、显式先调用 `ITfInputProcessorProfiles::Register` 后注册 Profile 并 `EnableLanguageProfile` / `EnableLanguageProfileByDefault`、8 项 TSF Category（含精确的 `GUID_TFCAT_TIPCAP_INPUTMODECOMPARTMENT {CCF05DD8-...}`、`IMMERSIVESUPPORT`、`SYSTRAYSUPPORT`、`COMLESS`）。
   - `ZhuoTextService.cpp` / `TipEditSession.cpp` / `TipDisplayAttribute.cpp` / `TipLangBarButton.cpp`：完整实现 `ITfTextInputProcessorEx`、`ITfThreadMgrEventSink`、`ITfKeyEventSink`、`ITfCompositionSink`、`ITfDisplayAttributeProvider`、`ITfLangBarItemButton`（含横/竖排、截图、导入词库与偏好设置菜单）、`ITfSource`（连接 `ITfLangBarItemSink`）与 `ITfCompartmentEventSink`（与 Windows 10/11 任务栏 `GUID_COMPARTMENT_KEYBOARD_OPENCLOSE` 双向同步）；采用 `TF_ES_ASYNCDONTCARE` 编辑会话、`ActivateEx` 主动同步当前焦点与 `ToUnicodeEx` 旧版 Win10 回退。
   - `TipBrokerClient.cpp`：连接 `\\.\pipe\ZhuoInputBrokerV1_<UserSID>`，在非 AppContainer 进程中节流自动拉起 `ZhuoBroker.exe --daemon` 并提供最长 2.4s 冷启动等待窗口，Broker 不可达时自动降级为直通不阻塞宿主。

3. **`ZhuoBroker.exe`（后台服务与 UI，`platforms/windows/src/broker/`）**：
   - `BrokerPipeServer.cpp`：SADD/SDDL ACL 授权 `SYSTEM`、管理员、当前用户、`ALL APPLICATION PACKAGES (AC)`、`LPAC (S-1-15-2-2)` 及 Low Mandatory Integrity Label，禁用远程连接（`PIPE_REJECT_REMOTE_CLIENTS`）。
   - `CandidateWindow.cpp` / `StatusHudWindow.cpp` / `FloatingStatusBarWindow.cpp`：Per-Monitor DPI-Aware V2 分层窗口（`UpdateLayeredWindow` + Direct2D/DirectWrite + 柔和阴影 + 矢量翻页/展开图标 + Win11 `DWMWA_WINDOW_CORNER_PREFERENCE`），支持横排/竖排候选、多页展开多行候选网格（`↓`/`Tab` 展开、`全部`/`单字` 过滤、5 行滚动视口、键盘网格导航）、切换卓输入法时自动弹出的仿搜狗可拖拽桌面浮动状态栏（`[ 卓 | 中/英 | 简/繁 | 。， | 截 | ⚙ | ↑ 升级 ]`，含矢量图标与悬停提示）。
   - `TrayController.cpp`：Direct2D 抗锯齿系统托盘 `"中"`/`"En"` 动态徽标图标、右键菜单及更新/状态栏快捷开关。
   - `PreferencesWindow.cpp`：7 页现代卡片式设置窗口（自绘侧边栏矢量图标 + 深浅色自适应 + 圆角分组卡片；常规页含桌面浮动状态栏、自动检测更新与升级控制、拼音与双拼、智能输入、词库与迁移、自定义短语两栏视图、外观与快捷键含 Direct2D 实时预览、截图圆角快捷键录制）。
   - `AutoUpdater.cpp`：基于 `WinHTTP` 的后台版本检查、下载与 Windows CNG `BCrypt` SHA-256 校验；安装器（`ZhuoInput.nsi`）首次安装时一次性提权注册 TSF、授予 AppContainer RX 与桌面用户 Modify ACL，并以非提权桌面 Token 启动 `ZhuoBroker.exe`；后续更新通过 `/S /UPDATE` 静默将宿主进程占用的 `zhuo_tip*.dll` 原子重命名为 `*.old` 让位并写入新版本、无感重启服务。
   - `ScreenshotOverlay.cpp`：全局热键（`RegisterHotKey` + 冲突回退）、虚拟屏懒加载截图、十字准线与窗口悬停捕捉、6 种矢量标注（圆头实心箭头、平滑画笔、连续马赛克、无边框内嵌文字）、8 色画板与 3 档线宽持久化、右键菜单、方向键微调、剪贴板 `CF_DIBV5` + `"PNG"` 写入与 WIC PNG 导出，关闭后立即释放位图缓存。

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

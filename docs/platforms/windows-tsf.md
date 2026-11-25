# Windows Client Architecture (Text Services Framework — TSF)

## 1. 为什么 Windows 必须采用「双进程架构」？
在 Windows 10/11 上，UWP、Edge 沙箱进程、MSI/AppContainer 应用对注入进进程内的 COM DLL（TIP, Text Input Processor）施加了极严格的沙箱限制（无法任意读写 `%APPDATA%` 词库文件、无法自由加载大体积只读映射、且系统可能同时存在 x64 / x86 WoW64 / ARM64EC 宿主进程）。

因此 ZhuoInput Windows 端采用微软官方推荐的**双进程隔离架构**：

```
+------------------------------------+       Named Pipe (AppContainer ACL)       +-----------------------------------+
| Target App Process (Word/Edge/VS)  | <=======================================> | ZhuoBroker.exe (Per-User Session) |
| - zhuo_tip.dll (x64/x86/ARM64EC)   |   Binary Frame: KeyEvent <-> KeyResult    | - Links libzhuo_ffi.dll           |
| - ITfTextInputProcessorEx          |                                           | - mmap system.zdict               |
| - ITfKeyEventSink / Composition    |                                           | - WAL user_lexicon                |
| - Zero UI, Zero Disk Write         |                                           | - Direct2D/DirectWrite Candidate  |
+------------------------------------+                                           +-----------------------------------+
```

## 2. 模块职责拆分
1. **`zhuo_tip.dll`（进程内极薄 COM TIP，对应 `platforms/windows/include/ZhuoTextService.h`）**：
   - 实现 `ITfTextInputProcessorEx`、`ITfThreadMgrEventSink`、`ITfKeyEventSink`、`ITfCompositionSink`、`ITfDisplayAttributeProvider`。
   - 仅负责拦截 `OnTestKeyDown` / `OnKeyDown` / `OnTestKeyUp` / `OnKeyUp`（支持裸 `VK_SHIFT` 中英切换），通过共享命名管道向 `ZhuoBroker.exe` 发送紧凑二进制包，并在取得编辑会话 (`ITfEditSession`) 后更新 Composition 串、光标位置与屏幕坐标 (`ITfContextView::GetTextExt`)。
   - **完全无状态、无文件写入、无 UI 创建**，可在 AppContainer 低完整性级别下稳定运行，且易于交叉编译为 `x64`、`x86 (WoW64)`、`ARM64` 三个位数变体。
2. **`ZhuoBroker.exe`（每用户后台输入法服务进程）**：
   - 唯一持有 `ZhuoEngine`（`mmap system.zdict` + `UserLexicon` WAL），所有客户端共享同一份只读物理内存页。
   - 负责绘制高 DPI Per-Monitor V2 的 Direct2D / DirectWrite 候选窗（支持毛玻璃 `DWMWA_SYSTEMBACKDROP_TYPE`）与设置界面（WinUI 3）。

## 3. 同步规划清单
- `platforms/windows/CMakeLists.txt`：构建模板。
- `platforms/windows/include/ZhuoGuids.h`：CLSID / Profile GUID / Language ID (`0x0804`) 契约。
- `platforms/windows/include/ZhuoBrokerProtocol.h`：IPC 帧协议与 UTF-16 约定。
- `platforms/windows/include/ZhuoTextService.h` & `src/ZhuoKeyTranslator.cpp`：Win32 `VK_*` -> `ZhuoKeyEvent` 映射实现。

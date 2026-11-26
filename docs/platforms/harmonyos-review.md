# 卓输入法 HarmonyOS NEXT 代码审查与构建验证报告

**结论**：`hvigorw assembleHap --no-daemon` 离线构建通过（产出 45 MB `entry-default-unsigned.hap`），**6 维度代码审查 0 P0 / 0 P1**；由于当前宿主机 `hdc list targets` 返回 `[Empty]` 且未配置签名证书，真机签名安装与输入端到端测试诚实标记为 `partial`。

---

## 1. 离线构建与原生交叉编译验证

| 验证项 | 命令与关键输出 | 状态 |
| :--- | :--- | :--- |
| Rust OHOS FFI 静态库 | `./scripts/build_harmony_ffi.sh`（`aarch64-unknown-linux-ohos`，`--offline`）：产出 `libzhuo_ffi.a` (`25M`)、`zhuo_ffi.h` (`3.1K`)、`system.zdict` (`42M`) | PASSED |
| HarmonyOS HAP 离线组装 | `hvigorw assembleHap --no-daemon`：`BUILD SUCCESSFUL in 7 s 240 ms`，ArkTS **0 Errors**，产出 `entry-default-unsigned.hap` (`45M`) | PASSED |
| 真机/模拟器连接检查 | `hdc list targets` 返回 `[Empty]`；`build-profile.json5` 无签名配置 | PARTIAL（待真机连接与签名） |

---

## 2. 六维度 HarmonyOS 代码审查 (`harmony-review`)

1. **架构分层与模块边界 — PASS (`0 P0`, `0 P1`)**
   - 严格遵循 `InputMethodExtensionAbility` → `KeyboardViewModel` → `KeyboardControllerService` / `DictionaryRepository` → `EngineBridgeService` → `zhuo_napi.cpp` (`libzhuo_ffi.a`) 单向依赖。
   - 扩展能力仅管理窗口生命周期与回调注册；词库流式准备、引擎初始化与软键盘 UI 完全解耦。
2. **ArkTS 类型安全与规范一致性 — PASS (`0 P0`, `0 P1`)**
   - 全工程零 `any`、零 `as unknown as`，显式声明所有接口字段与返回类型（`NativeKeyResult`、`EngineKeyOutcome`、`KeyboardUiState`、`CandidateItemModel`、`T9KeyDef`、`ArrowKeysMode`）。
   - `DictionaryRepository.ets` 与 N-API 封装全部采用显式 `BusinessError` / `Error` 结构化异常处理，无裸露可抛系统 API 调用。
3. **生命周期与资源释放 — PASS (`0 P0`, `0 P1`)**
   - `InputMethodExtensionAbility.onDestroy()` 完整执行 `ability.off('inputStart', this.onInputStart)`、`ability.off('inputStop', this.onInputStop)`、`delegate.off('keyDown', this.onKeyDown)`、`delegate.off('keyUp', this.onKeyUp)`、`controller.detachClient()`、`engineBridge.destroy()`（释放 N-API 全局 `g_session` / `g_engine`）及 `destroyPanel`。
   - 维护 `isDestroyed` 标志防止冷启动异步 `prepareSystemDict` 完成后向已销毁能力写入或泄露引擎实例。
4. **冷启动异步 I/O 与 UI 线程保护 — PASS (`0 P0`, `0 P1`)**
   - `DictionaryRepository.prepareSystemDict` 在 `onCreate` 中以 `256 KiB` 异步分块将 `rawfile/system.zdict` 流式拷贝到 `${filesDir}/system.zdict.tmp` 后 `fsync` 原子重命名，写入 `${filesDir}/system.zdict.meta`（`size:v1`）。
   - 热启动先校验文件存在、`size` 匹配与 `.meta` 版本，一致即零拷贝直接复用；冷拷贝期间 UI 通过 `KeyboardUiState.isDictReady` 显示 `$r('app.string.dict_loading')`（「词库加载中…」），不阻塞主线程与面板创建。
5. **ArkUI 状态管理与渲染性能 — PASS (`0 P0`, `0 P1`)**
   - `SoftKeyboardPage`、`CandidateBarComponent`、`KeyCapComponent` 采用 `@State` / `@Prop` 单向数据流，候选词 `ForEach` 使用稳定键 `${item.index}_${item.text}`，避免无谓整树重建。
   - 使用现代 `inputMethodEngine.InputClient`（`insertTextSync`、`setPreviewTextSync`）及 `defaultDisplay.densityPixels`，消除弃用 API (`TextInputClient` / `vp2px`)。
6. **国际化与原生安全 — PASS (`0 P0`, `0 P1`)**
   - 中英双语资源分离于 `AppScope/resources/{base,zh_CN}` 与 `entry/src/main/resources/{base,zh_CN}`，消除 `app_name` 冲突；`zhuo_napi.cpp` 所有指针解引用及回调参数均检查边界与空指针。

---

## 3. 遗留 P2 跟进项

- **P2-1（真机签名与 E2E，关联状态 `partial`）**：在具备 DevEco Studio 签名证书（`.p12` / `.cer` / `.p7b`）及 `hdc` 已配对设备后配置 `signingConfigs`，安装 `entry-default-signed.hap` 验证九宫格/全键盘输入、候选翻页、物理键盘 `InputClient.setPreviewTextSync` 上屏与冷/热启动耗时。
- **P2-2（设置页对齐）**：后续在鸿蒙端增加候选设置面板时暴露 `ArrowKeysMode` 切换开关。

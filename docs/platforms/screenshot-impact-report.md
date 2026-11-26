# 卓输入法 macOS 截图模块资源与权限影响评估报告

**评估结论**：保留内嵌截图模块，已完成权限按需延迟与 5K 离屏资源及时释放加固；未触发热键前不触达屏幕录制 TCC，冷启动空闲态物理内存足迹为 **39.7 MB**（`< 60 MB` 目标），10 次连续 5K (`5120×2880`) 选区会话关闭后内存增量 **< 10 MB**。

---

## 1. 架构与权限边界

1. **零新增后台常驻权限**：
   - 输入法主体无网络权限、无辅助功能（Accessibility）权限、无后台守护进程。
   - Carbon 全局热键（默认 `⌃⌥A`，可重录；仅默认值被占用时按序回退）注册于 `IMKServer` 主进程。
2. **屏幕录制权限严格按需（Lazy TCC）**：
   - 修复了先前 `ScreenshotCoordinator.permissionGranted` 初始化及 `start()` / 配置变更广播主动调用 `CGPreflightScreenCaptureAccess()` 的问题。
   - 当前仅在以下 3 种显式用户动作时检查或请求权限：
     1. 用户按下截图热键或菜单触发 `beginCapture()`；
     2. 用户打开「偏好设置 → 截图」页签（`.onAppear` 刷新展示状态）；
     3. 用户点击「重新检查权限」。
   - `hasCheckedPermission` 标志在未触发上述动作前始终为 `false`，由 XCTest `testLazyPermissionCheckDefersUntilCaptureOrSettings` 回归锁死。

---

## 2. 内存与对象生命周期加固

| 检查项 | 加固前问题 | WP9 加固方案 |
| :--- | :--- | :--- |
| 权限探测时机 | `ScreenshotCoordinator` 属性初始化、`start()` 及偏好保存时主动探测 | 初始化置 `false` + `hasCheckedPermission = false`，推迟到 `beginCapture()` 或截图设置页 `.onAppear` |
| 马赛克双份位图 | 打开遮罩时无条件立即生成整屏模糊位图 `pixelatedImage` | 改为惰性生成 `ensurePixelatedImage()`，仅在绘制/合成包含 `.mosaic` 标注时分配 |
| 5K 帧与图层释放 | `ScreenshotOverlayController.close()` 仅 `orderOut` + 清 `contentView`，未清空画布帧/图层并刷事务 | 新增 `ScreenshotCanvasView.releaseResources()` 清空 `captured`/`screenImage`/`cachedPixelatedImage`/`document`/`layer?.contents` 并关闭 `wantsLayer`；`close()` 后显式 `window.makeFirstResponder(nil)`、`window.close()` 与 `CATransaction.flush()`；`ScreenshotSession.show()` 建完 overlay 后立即清空 `captures` |
| 异常崩溃点审计 | `ScreenshotCanvasView.init(coder:)` 含 `fatalError` | 替换为 `return nil`；全局无未处理的 `try!` 与强解包 `!` |

---

## 3. 实测指标与验证结果

### 3.1 Release 安装态冷启动内存（实测 PID `55858`）

- 进程路径：`/Users/liang/Library/Input Methods/ZhuoInput.app/Contents/MacOS/ZhuoInput`
- `vmmap --summary` **Physical footprint**：**39.7 MB**（Peak **48.1 MB**，均显著低于 `< 60 MB` 验收阈值）
- `mapped file`（`system.zdict` 只读共享 `mmap` 页等）：虚拟 `91.2 MB` / 驻留 `43.7 MB`（零私有脏页：Dirty `0K`）
- `ps -o rss=`（含系统共享框架与 `mmap` 共享映射页）：`106,992 KB`

### 3.2 XCTest 全量与 5K 压力回归（`build_macos.sh --test`）

- 执行结果：**34/34 XCTests 全部通过**（0 失败，耗时 `3.513 s`），Release bundle `plutil -lint` 与 `codesign --verify --deep --strict` 通过。
- 关键用例覆盖：
  - `testLazyPermissionCheckDefersUntilCaptureOrSettings`：验证冷启动停止及保存无关配置前后 `hasCheckedPermission == false`，显式刷新后变为 `true`。
  - `testFiveKOverlaySingleAndRepeatedLifecycleReclaimsMemoryAndIsolatesKeys`：
    1. 单次 5K（`5120×2880` RGBA）画布构建、`Esc` 按键隔离验证（仅回调 overlay `delegate.cancelRequests == 1`，不触发文本输入会话）及 `releaseResources()` 后增量 `< 10 MB`；
    2. 连续 **10 次** 5K `ScreenshotSession` 打开与 `.cancelled` 关闭，RunLoop 回收 `0.5 s` 后 `phys_footprint` 净增量 **< 10 MB**。

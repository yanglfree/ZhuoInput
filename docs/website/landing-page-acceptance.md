# 官网落地页整改验收报告（ZIME-14）

- 验收对象：`main@cde3111`。相关提交：`6606d9b`（P0）、`4c745b0`（内容）、`cde3111`（工程），以及同期的 Windows 提交 `27de580`。
- 依据：[landing-page-review.md](landing-page-review.md) 中 W-01 ~ W-18 的验收标准。
- 方法：源码审查；`scripts/check_website.py`；`wrangler dev --local` 实测响应头、404 和缓存；`agent-browser` 在 1440×900 / 390×844、浅色/深色下截图并做交互验证；Lighthouse 12（移动端）。
- 日期：2026-11-27

## 结论

**有条件通过。** 18 项中 14 项通过、3 项部分通过、1 项未通过。另外有一项**新引入的 P0**（R-01）必须先处理，处理之前不建议对外部署。

| 结果 | 条目 |
|---|---|
| ✅ 通过 | W-01、W-02、W-03、W-05、W-06（站点部分）、W-07、W-10、W-11、W-12、W-13、W-14、W-15、W-17、W-18 |
| ⚠️ 部分通过 | W-04（被 R-01 抵消）、W-08（仍有 66 个 `<code>`）、W-09（截图带调试痕迹，Windows 缺失） |
| ❌ 未通过 | W-16（移动端页面反而变长） |

## 逐项结果

| ID | 结果 | 证据 |
|---|---|---|
| W-01 | ✅ | `releases.json` 中 iOS 和鸿蒙为 `status: coming_soon`、`storeUrl: null`；卡片是禁用按钮；`rg "缺省\|id6740000000\|detail\?id="` 无结果；`package_releases.sh` 的模板已同步 |
| W-02 | ✅ | 实测 `woaini` 的候选为「我爱你 / 我爱 / 我 / woaini」；未命中时只显示原文，并提示「示例词库未收录」；已实现翻页（「第 1/2 页」）；有组字提示；`app.js` 中已没有 `innerHTML` 和 `Function(` |
| W-03 | ✅ | 页面上已无 `99.06`；首屏改为 P50 / P99 / 内存，并有口径说明折叠块 |
| W-04 | ⚠️ | 「零后台」已改为「零推送」，Windows 的渲染宿主也如实说明了。但被 R-01 抵消 |
| W-05 | ✅ | 新增 `sync_website_releases.py` 和 `check_website.py`，并接入了 `package_releases.sh` 与 `deploy_cloudflare.sh`；`check_website.py` 输出 OK；禁用 JS 时体积显示正确（44.0 / 21.5 / 20.7 / 20.6 / 56.2 MB）；`releases-data.js` 和 `FALLBACK_RELEASES` 已删除 |
| W-06 | ✅（站点部分） | 页面不再自称「签名」；有安装信任提示；macOS 15 的放行路径、SmartScreen、「安装未知应用」三条指引都已就位。**上游问题仍在**：Android 正式包依然用 debug key 签名（`build.gradle.kts:47-49`），见 D-06 |
| W-07 | ✅ | 卡片和 Hero 副标题都写明「仅支持 Apple Silicon」 |
| W-08 | ⚠️ | 主文案已改为面向用户，技术细节收进了折叠块。但 `index.html` 里仍有 **66 个 `<code>`**，Hero 导语里也还有 `Shift` 代码胶囊。已并入 UI 计划的 B12 处理 |
| W-09 | ⚠️ | 新增 8 张实拍：macOS 候选条 4 张、偏好设置 1 张、手机 3 张。问题有三：(1) 手机截图里可以看到 `youdroid@example.com`、「内核就绪 (566119 词)」「内置软键盘演练」等调试界面；(2) 没有 Windows 截图，页面文字承认了这一点，但标题旁的英文小标题仍写着 `5 PLATFORMS`；(3) 截图构图粗糙。已并入 UI 计划 3.9 |
| W-10 | ✅ | GUI 优先；命令行放进 `<details>`，同时给出 Windows 和 macOS 路径；如实说明 GUI 不支持 `sgim_gd_usr.bin` |
| W-11 | ✅ | FAQ 8 条；卸载页签；`/privacy`、`/changelog`；反馈邮箱；页脚版权。小问题：页脚写了「MIT 协议」，`Cargo.toml` 中也声明了 `license = "MIT"`，但仓库根目录没有 `LICENSE` 文件，建议补上 |
| W-12 | ✅ | 已有 canonical、OG / Twitter 卡片、JSON-LD、`robots.txt`、`sitemap.xml`、`404.html`（实测返回 404 状态码）、`workers_dev: false`。Worker 的 301 逻辑审查无误；但本地 `wrangler dev` 会改写 Host 头，无法在本地复现，**部署后需执行** `curl -sI https://ime.youdroid.top/` 确认 |
| W-13 | ✅ | 实测所有资源都带 CSP / HSTS / nosniff / Referrer-Policy / Permissions-Policy；HTML 返回 `max-age=0`；`releases.json` 为 60 s；下载路由支持 `If-None-Match` 并返回 304；浏览器控制台无 CSP 违规。另见 R-03 |
| W-14 | ✅ | 有 `:focus-visible` 和跳转链接；Tab 组件补齐了 `role` / `aria-selected` / `tabindex`；切换按钮有 `aria-pressed`；HUD 改成了 `<button>`；平台图标换成 SVG。Lighthouse Accessibility **100** |
| W-15 | ✅ | `<head>` 中同步加载外链的 `theme-init.js`，与 CSP 兼容，深色模式刷新不闪白 |
| W-16 | ❌ | 校验表已收进折叠块，移动端加了锚点条。但页面高度**桌面全展开约 6.6k px，移动端约 11.8k px（约 14 屏）**，比整改前更长（新增了画廊、FAQ、卸载、技术细节等区块）。并入 UI 计划，目标为移动端 ≤ 7.6k px |
| W-17 | ✅ | 已改为「公开预览」 |
| W-18 | ✅ | `zhuo-cli` 从 Rust 表导出 `shuangpin.json`，前端读取该文件；5 套方案都有零声母规则。视觉噪音（每个键重复显示字母）并入 UI 计划 3.10 |

## 新发现的问题

| ID | 级别 | 问题 | 建议 |
|---|---|---|---|
| **R-01** | **P0** | 同期提交 `27de580` 给 Windows 加了**默认开启**的自动检查更新，会联网请求 `releases.json`，`privacy.html:65` 也写明了「默认开启」。但全站仍在宣传「**零联网**」：Hero 标签、`<meta description>`、`og:description`、JSON-LD `description`、对比表中的「100% 本地离线」。这是一条新的不实宣传，而且直接撞上产品的核心卖点 | 需要 youdroid 决策（D-07）：**A**. 更新检查改为默认关闭，由用户手动触发，保留「零联网」；**B**. 保持默认开启，全站改成「输入内容零联网」或「打字永不联网」（原则区标题已经是这个口径），并在 Windows 卡片和 FAQ 中说明更新检查的行为。推荐 **A**，与 AGENTS.md「no cloud telemetry」的产品定位最一致 |
| R-02 | P1 | `.section` 用了 `content-visibility: auto` 配 `contain-intrinsic-size: 1px 680px`。实际区块高度差异很大，从锚点导航跳到 `#faq`、`#guide` 时可能定位不准，滚动条也会跳动 | 去掉 `content-visibility`。页面很轻，它带来的收益可以忽略（静态服务下 Lighthouse Performance 为 98） |
| R-03 | P2 | `styles.css?v=0.2.0` 和 `app.js?v=0.2.0` 已经有版本参数，但仍返回 `max-age=0, must-revalidate`，每次访问都要重新验证 | Worker 中对带 `?v=` 的静态资源返回 `public, max-age=31536000, immutable` |
| R-04 | P2 | `app.js` 中存在一处 `\r\r\n` 混合换行（`renderKeyboard` 函数附近） | 统一为 LF |

## 性能说明

- `wrangler dev --local` 下 Lighthouse Performance 只有 66，其中约 6 s 是无法归因的主线程开销。
- 用静态服务对同一份文件做 A/B：原版、去掉噪点层、去掉噪点层和网格背景，三者 Performance 都是 **98**，TBT 0–10 ms。
- 结论：线上性能没有问题，66 分是本地 Worker 运行时造成的测量失真。部署后建议再用 PageSpeed Insights 复测一次。

## 下一步

1. youdroid 决策 D-07（R-01），然后修正文案或修改 Windows 默认配置。
2. 修复 R-02 ~ R-04；补上 `LICENSE` 文件。
3. W-08、W-09、W-16 的剩余部分并入 [landing-page-ui-redesign-plan.md](landing-page-ui-redesign-plan.md) 统一处理。
4. 部署后核对：`ime.youdroid.top` 是否 301 到 canonical 域名；PageSpeed Insights 复测。

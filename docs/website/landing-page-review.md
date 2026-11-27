# 官网落地页 Review 与整改交接文档

- 审查对象：`website/`（静态落地页）+ `cloudflare/worker.mjs` + `wrangler.jsonc` + `scripts/package_releases.sh`
- 线上入口：`https://zhuoinput.youdroid.top`、`https://ime.youdroid.top`（Worker `zhuoinput-site`）
- 审查基线：`main@95591b4`，2026-11-27
- 关联 Cyclar：`ZIME-13`（已完成的首版官网）；本次整改 Issue 见文末「需求跟踪」
- 读者：负责执行整改的 Agent。每个问题都附**证据 → 整改方案 → 验收标准**，可以按批次直接领取。

---

## 0. 结论

视觉基础不错：克制的宣纸灰 + 钴蓝配色、宋体标题、深浅色主题、桌面端布局都稳定，体积也很小（约 90 KB，未压缩）。问题集中在**可信度**和**转化**两方面：

1. **页面在关键处对用户说了不实或误导的话**：iOS/鸿蒙商店链接是占位符，「实时解码」沙盒会编造候选，Hero 指标用的是过拟合测试集，「零后台」和 Windows 开机自启 Broker 相互矛盾，「签名直装包」实际是 ad-hoc 签名。对一款主打「隐私、纯粹」的输入法来说，这类问题伤害最大，必须最先修。
2. **受众错位**：文案写给 Rust 工程师（mmap / DAG / WAL / C-ABI / 16KB 页对齐），而真正要转化的是想换掉搜狗的普通用户。页面上没有任何一张真实产品截图。
3. **工程层面**：数据源有三份且互相不一致，缺 SEO/分享元数据、安全响应头、canonical 域名、404 页，可访问性有明显缺口。

分级：**P0 = 上线即应修（可信度/正确性）**，**P1 = 显著影响转化或质量**，**P2 = 增强项**。

---

## 1. 执行约束（执行 Agent 必读）

- **技术栈**：保持原生 HTML/CSS/JS，不引入框架和前端构建工具链。允许在 `scripts/package_releases.sh` 的 Python 段里做生成/注入。
- **不得编造**：不得编造商店 URL、指标、截图或用户评价。所有数字必须能在 `docs/PRD.md`、`docs/eval.md`、`docs/platforms/screenshot-impact-report.md` 中找到出处。
- **文案语言**：页面正文用中文；代码、标识符、注释、commit message 用 English。
- **二进制**：`website/downloads/*.{dmg,pkg,exe,apk}` 已被 gitignore，不要提交。
- **部署**：生产部署须经 youdroid 明确授权。纯站点改动使用 `./scripts/deploy_cloudflare.sh --skip-upload`（脚本内部会先跑 `wrangler deploy --dry-run`）。
- **工作区**：开始前先跑 `git status`。`crates/zhuo-core/src/decoder.rs`、`crates/zhuo-dict/src/user_lexicon.rs`、`crates/zhuo-core/tests/tmp_yige.rs`、`run_release*` 是用户自己未提交的改动，**不要 stage**。
- **提交**：每批在 `main` 上单独 commit，只 stage 本批相关文件，不 push、不改写历史。
- **需要用户决策的事项**（第 4 节）在得到答复前，按「推荐默认」执行，并在 commit message / Cyclar 中注明。

---

## 2. 问题清单

### P0 — 可信度与正确性

#### W-01 iOS / HarmonyOS 占位商店链接直接暴露给用户

- **证据**
  - `website/index.html:302-310`：`https://apps.apple.com/cn/app/zhuoinput/id6740000000` 是虚构的 ID，可能 404，也可能指向别人的 App。
  - `website/index.html:332-340`：`appgallery.huawei.com/app/detail?id=com.youdroid.inputmethod.zhuo` 不符合 AppGallery 真实链接格式（`/app/C<appId>`）。
  - 状态胶囊和按钮副标题直接写着「缺省商店地址」「缺省商店链接」（`index.html:294,304,324,334`）；移动端分组标题、安装指引也一样（`252,514,515`）。
  - 下载区说明把内部开发备注带到了页面上：「可在 `website/releases.json` 随时替换」（`index.html:169`）。
  - 同一份占位数据重复出现在 `app.js:64-79`、`app.js:292-307`（Hero CTA）、`releases.json`，以及 `scripts/package_releases.sh` 的 manifest 模板里。
- **整改**
  1. manifest 增加 `status` 字段，取值 `"available" | "coming_soon"`。iOS 和鸿蒙设为 `coming_soon`，`storeUrl: null`。
  2. 卡片在 `coming_soon` 状态下：状态胶囊显示「即将上架」，主按钮改为禁用态的 `<button disabled>`（不能是 `<a>`），页脚去掉复制链接按钮，可以显示一句「上架后将在此提供商店入口」。
  3. 识别到 iOS/鸿蒙访客时，Hero CTA 改为「iOS 版即将上架 · 查看桌面端」并锚点到 `#download`，**不得**跳转外链。
  4. 删除所有面向用户的「缺省」字样和 `website/releases.json` 路径提示。
  5. `package_releases.sh` 的模板同步修改，否则下次打包会把问题带回来。
- **验收**：`rg -n "缺省|id6740000000|detail\?id=" website scripts/package_releases.sh` 无结果。手动在 `releases.json` 把 iOS 改成 `available` 并填入真实 URL 后，卡片能自动恢复成可点击状态。

#### W-02 「实时解码演练」沙盒编造候选

- **证据**：沙盒里的词库是 `app.js:364-445` 硬编码的约 15 个词条。实测输入 `woaini`，候选为 `1. woaini（英文原词） 2. woaini (卓解码)（演示候选）`，见 `app.js:582-585`。标题却写着「实时解码演练（可直接在下方输入拼音）」（`index.html:100`）。另外：
  - 候选提示写了「-/= 翻页」（`index.html:140`），但沙盒并没有实现翻页。
  - 访客本机开着中文输入法（比如搜狗）时，输入框收到的是组字后的汉字，沙盒没有处理 `compositionstart` 和 `isComposing`，表现混乱。
  - `renderSandbox` 用 `innerHTML` 拼接用户输入（`app.js:646`），存在 self-XSS。
- **整改（短期，本批必须做）**
  1. 标题改为「交互演示（内置示例词，完整词库请下载体验）」，去掉「实时解码」字样。
  2. 删除 `(卓解码)` 这个伪造候选。未命中时只显示原文，外加一条非候选提示：「示例词库未收录，试试下方快捷示例」。
  3. 示例词库扩充到约 40 条高频短语（如 `woaini`、`xiexie`、`zaoshanghao`、`mingtianjian`、`shurufa`、`womenyiqi` 等），并给每个前缀补上联想。
  4. 实现 `-` / `=` 翻页（每页 5 条），或者删掉这个提示，二选一。
  5. 监听 `compositionstart`。组字期间不处理输入，并在输入框下方显示「检测到系统输入法正在组字，请先切到英文状态再体验」。
  6. 候选渲染改用 `textContent` 和 DOM 节点，不再用 `innerHTML`。
- **长期**：见 W-19（WASM 真引擎）。
- **验收**：任意输入都不会出现伪造候选；文案里不再出现「实时解码」；开着中文输入法输入时有提示；`rg -n "innerHTML" website/app.js` 只剩不含用户输入的静态模板。

#### W-03 Hero 指标「黄金整句 Top-1 99.06%」有误导性

- **证据**：`index.html:83-86`。`docs/plans/completion-roadmap.md:56` 写明 golden 集只有「106 条，多为单词，疑似过拟合」；`docs/PRD.md:63` 显示更真实的 `dev.tsv` Top-1 为 69.87%，`test.tsv` 为 58.05%。
- **整改**：把这一格换掉。推荐换成「逐键 P99 < 1 ms」（`docs/PRD.md:64`：dev 0.716 ms / test 0.834 ms）或「5 种双拼 + 12 组模糊音」。四个指标统一加脚注，例如「macOS 14 / Apple Silicon 实测；内存为 `vmmap` 空闲态物理足迹」，并说明测量方法。如果 `docs/` 不公开，就在页内用 `<details>` 写清楚方法。
- **验收**：页面上不再出现 `99.06`；每个数字都有可追溯的出处或脚注。

#### W-04 「零后台」宣传与 Windows 开机自启 Broker 相互矛盾

- **证据**
  - 宣传侧：Hero 标签写「零广告 · 零联网 · 零后台」（`index.html:51`），导语写「彻底移除……后台守护进程」（`61`），对比表写「无独立守护广告进程」（`436`）。
  - 实际：`platforms/windows/installer/ZhuoInput.nsi:75` 写入 `HKCU\...\Run\ZhuoInputBroker = ZhuoBroker.exe --daemon`，开机自启；安装指引本身也写着「启动 `ZhuoBroker.exe` 守护渲染服务」（`index.html:506`）。
- **整改（推荐默认：改文案；若用户选择改产品，另开 Issue）**
  - 标签改为「零广告 · 零联网 · 零推送」。
  - 导语改为「没有弹窗、云端上报、更新服务和推送进程」。
  - Windows 卡片和指引如实说明：「Windows 需要一个本地渲染宿主 `ZhuoBroker`，用于在 Edge/UWP 沙箱中显示候选窗；它不联网，可在托盘退出」。
- **验收**：全站「零后台 / 守护进程」相关表述与各平台的实际行为一致。

#### W-05 静态 HTML 数值与真实产物不一致，且存在三份数据源

- **证据**
  - HTML 里写死的体积：DMG `26.6 MB`（实际 44.0）、PKG `26.6 MB`（实际 21.5）、APK `92.0 MB`（实际 56.2）、ARM64 `20.5 MB`（实际 20.6），见 `index.html:202,206,240,274`。JS 运行后会覆盖，但禁用 JS 的访客、爬虫和首帧看到的都是错的。
  - 数据源有三处：HTML 写死值、`app.js:4-81` 的 `FALLBACK_RELEASES`（体积是 `-- MB`），以及 `releases.json` 和 `releases-data.js`（后两者内容相同）。
  - 安装指引写死了文件名 `ZhuoInput-0.2.0-macOS.dmg` 等（`index.html:496,505,513`），`og:title` 也写死了 `v0.2.0`（`8`）。
- **整改**
  1. 以 `releases.json` 作为**唯一**数据源。
  2. 在 `package_releases.sh` 的 Python 段里增加一步：用 `releases.json` 回填 `index.html` 中带 `data-release="<path>"` 标记的元素文本和 `href`，例如 `data-release="platforms.macos.primary.sizeLabel"`，这样静态 HTML 本身就是正确的。
  3. 删除 `FALLBACK_RELEASES`。`releases-data.js` 只用于 `file://` 预览；如果改用 `make website-serve` 预览，可以一并删除，并去掉重复调用的 `applyReleases`。
  4. 新增 `scripts/check_website.py`（或 `.sh`）：校验 `index.html` 中的体积、哈希、文件名与 `releases.json` 和 `SHA256SUMS.txt` 一致，并在 `deploy_cloudflare.sh` 开头调用。
- **验收**：禁用 JS 后页面显示正确的体积和文件名；故意改错一个数值，检查脚本会失败。

#### W-06 安装信任链表述不实，首次打开指引缺失

- **证据**
  - 页面写「Windows 与 macOS 提供最新签名/打包直装包」（`index.html:169`）。实际 macOS 只做了 ad-hoc 签名（`scripts/package_macos.sh:56` `codesign --sign -`），没有公证；Windows 构建脚本里没有 Authenticode 签名步骤（`build_windows.sh` / `.ps1` 中找不到 `signtool`）。
  - Android Release 用的是 debug key 签名（`platforms/flutter/android/app/build.gradle.kts:47-49`）。
  - macOS 指引写「右键安装包 → 打开」（`index.html:498`）。macOS 15 Sequoia 起这条路径已失效，必须到「系统设置 → 隐私与安全性 → 仍要打开」；DMG 里的 `.command` 脚本同样会被隔离属性拦截。
- **整改（站点侧）**
  - 删掉「签名」二字，改为如实说明：「当前版本尚未经过 Apple 公证 / Windows 代码签名，首次打开需要手动放行」。
  - 每个平台都给出首次打开步骤：
    - macOS 14 / 15：系统设置 → 隐私与安全性 → 仍要打开；也可以提供 `xattr -dr com.apple.quarantine` 这一高级选项，放在 `<details>` 里。
    - Windows：SmartScreen 弹窗 → 「更多信息」→「仍要运行」。
    - Android：允许浏览器「安装未知应用」。
  - 在下载区放一个醒目的「如何验证安装包」小节，链到 SHA-256 表。
- **上游依赖（不属于站点范围，须报告给 youdroid）**
  - **Android debug key 签名是分发级 P0**：之后一旦换成正式 keystore，已安装用户只能卸载重装，本地自学习词库会丢失。建议在继续扩散下载前修复。
  - macOS 公证（Developer ID + `notarytool`）和 Windows Authenticode 建议纳入发布计划。
- **验收**：页面上的签名/公证表述与产物一致；三个平台的首次打开步骤都已在对应系统版本上核对过。

### P1 — 转化与质量

#### W-07 平台适配提示不足

- **证据**：macOS 产物只有 `arm64`（`lipo` 结果为 `arm64`），但卡片只用小号等宽字显示 `macOS 14.0+ · arm64`（`index.html:189`），Intel Mac 用户很可能下载后无法使用。`detectPlatform()` 在识别不出平台时默认返回 `macos`（`app.js:138`），Linux 访客会被直接推荐 `.dmg`。
- **整改**：macOS 卡片和 Hero 副标题明确写「仅支持 Apple Silicon（M1 及更新）· macOS 14+」。未知平台（含 Linux、ChromeOS）时，Hero CTA 改为「选择你的平台 ↓」并锚点到 `#download`，不触发直接下载。
- **验收**：用 Linux UA 打开时 Hero 不会直链下载；Intel 不支持的提示在首屏可见。

#### W-08 文案受众错位：工程术语过多

- **证据**：Hero 导语里有 `mmap`、`Shift` 等代码样式片段（`index.html:61`）；卡片和特性区大量出现 DAG、Beam-Search、WAL、C-ABI、N-API、16KB 页对齐、AppContainer、TSF、`zhuo_tip*.dll` 等（`196,230,268,298,328,383-408`）；还有无法核实的说法「微软推荐双进程 TSF 隔离架构」（`230`）。
- **整改**
  - 以用户收益为先。主卖点收敛为 3 个，每个配一张截图：
    1. **干净**：没有广告、弹窗、热词推送，不联网。
    2. **顺手**：搜狗的肌肉记忆都还在，包括 Shift 切换、双拼、模糊音、`v` 模式、日期宏；词库可以一键迁移。
    3. **快**：逐键响应低于 1 ms，内存占用约 40 MB。
  - 技术细节集中到页面底部的「技术细节 / 给开发者」`<details>` 区块，或单独页面。
  - 删除「微软推荐」等无法核实的说法。
  - 特性卡 06「四端同源」与全站「5 大平台」统一口径。
  - 对比表里「常驻 TaskManager」改为「常驻后台进程」；对竞品的描述保持客观，避免可被质疑的绝对化表述。
- **验收**：首屏和各下载卡片的主文案里不出现代码样式片段（`<code>` 只保留快捷键）；由一个不了解技术的读者通读一遍，能说清楚「为什么换」。

#### W-09 没有任何真实产品截图

- **证据**：全站只有一个模拟沙盒，没有 macOS 候选条、Windows 候选窗、Android/iOS 键盘、偏好设置、截图工具的实拍图。
- **整改**：新增「实拍」区块，或在卖点卡里嵌图。图片用 WebP/AVIF，带 `width`/`height`、`loading="lazy"` 和中文 `alt`，放在 `website/assets/screens/`。桌面端在本机构建后截取；移动端模拟器截图**必须用 `sim-use` CLI**（项目规则）；鸿蒙用 `hdc`。四种候选皮肤各配一张，与沙盒里的皮肤切换呼应。
- **验收**：每个平台至少 1 张实拍；单张不超过 200 KB；Lighthouse 不出现 CLS 告警。

#### W-10 词库迁移指引只给了源码 CLI，忽略已有的 GUI

- **证据**：指引要求运行 `./target/release/zhuo-cli ...` 并使用 macOS 路径（`index.html:520-527`）。但 macOS 安装包里不带 `zhuo-cli`，而 macOS 偏好设置里早就有「导入搜狗 .scel / Rime .yaml / .tsv 词库…」按钮（`platforms/macos/Sources/Preferences/PreferencesView.swift:254`）；Windows 安装包带了 `zhuo-cli.exe`，托盘里也有导入入口；Android 有「词库迁移中心」。
- **整改**：改为「按平台的 GUI 步骤」优先。CLI 放进 `<details>` 作为高级用法，同时给出 macOS 和 Windows 两套路径。另外要告诉用户去哪里找搜狗的个人词库文件；执行前请先在 `zhuo-cli` 源码和搜狗的默认目录中核实路径，**不要猜**。同时确认 GUI 是否支持 `sgim_gd_usr.bin`；如果不支持，如实写明。
- **验收**：普通用户不需要终端就能完成 `.scel` 导入；CLI 命令在两个平台上都能直接复制运行。

#### W-11 缺少关键信息块

- **整改**：新增以下内容。
  - **FAQ**（6–8 条）：安全吗、会上传数据吗；能和搜狗共存吗；怎么卸载；数据存在哪里、怎么备份；Intel Mac 能用吗；支持繁体、五笔吗（如实回答）；为什么没有签名/公证。
  - **卸载指南**：macOS 用 DMG 里的「卸载卓输入法.command」；Windows 走「设置 → 应用」；Android 和 iOS 走系统卸载。
  - **更新日志**：`/changelog` 页面或页内区块，数据来自 git tag 或手写 `CHANGELOG.md`。
  - **隐私政策** `/privacy`：上架 App Store 和 AppGallery 时本来就需要。内容要和「不收集任何数据」的承诺一致，包括说明官网本身的日志策略（Workers observability 会记录请求日志）。
  - **反馈渠道**：邮箱或 issue 链接，由用户决定。
  - **页脚**：版权声明、许可证/开源状态、隐私政策链接、联系方式。
- **验收**：上述页面和区块都已存在，并且在页脚可以找到入口。

#### W-12 SEO、分享元数据与域名规范

- **证据**：`<head>` 里没有 `canonical`、`og:image`、`og:url`、`og:site_name`、`twitter:card`、`apple-touch-icon`、`theme-color`，也没有 JSON-LD；站点没有 `robots.txt`、`sitemap.xml` 和 `404.html`（`wrangler.jsonc` 配置为 `not_found_handling: "none"`）。两个自定义域名加上 `workers_dev: true`，同一内容有 3 个主机名可访问。
- **整改**
  - 补齐上述 meta。`og:image` 用 1200×630 PNG 放在 `website/assets/og.png`，内容为品牌 + 候选窗实拍。
  - 加入 `SoftwareApplication` JSON-LD，包含 `operatingSystem`、`softwareVersion`、`offers.price=0` 等字段。
  - 新增 `robots.txt`、`sitemap.xml`、`404.html`，并把 `not_found_handling` 改为 `"404-page"`。
  - 在 Worker 中把非 canonical 主机 301 到 canonical 主机，保留 path 和 query；把 `workers_dev` 设为 `false`（推荐 canonical 见第 4 节 D-03）。
- **验收**：`curl -I https://<non-canonical>/` 返回 301；用分享调试工具看到的卡片带图片；不存在的路径返回带品牌样式的 404 页面，状态码为 404。

#### W-13 安全响应头、CSP 与缓存

- **证据**：静态资源没有任何安全响应头。沙盒计算器用 `Function()` 求值（`app.js:505-516`），这会妨碍启用严格 CSP。`releases.json`、`app.js`、`styles.css` 都没有版本号，发版后可能被缓存成旧版本。Worker 下载路由不处理 `If-None-Match`。
- **整改**
  1. 新增 `website/_headers`（Workers Static Assets 支持该文件。执行前请用 Cloudflare docs MCP 确认语法和限制）：
     - `Content-Security-Policy: default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'self'`
     - `Strict-Transport-Security`、`X-Content-Type-Options: nosniff`、`Referrer-Policy: strict-origin-when-cross-origin`、`Permissions-Policy`（全部禁用）
     - `/releases.json` 和 `/index.html` 设置短缓存或 `no-cache`。
  2. 用一个只支持 `+ - * / ( )` 和小数的递归下降解析器替换 `Function()`。
  3. 静态资源引用加版本参数，例如 `styles.css?v=0.2.0`，由 W-05 的注入步骤统一写入。
  4. Worker 的 `/downloads/*` 支持 `If-None-Match` 并返回 304。可选：对 `.txt` 也加 `X-Content-Type-Options`（已有）。
  5. W-15 的 `<head>` 内联主题脚本与 CSP 冲突，二选一：用 `script-src` 加 hash 放行，或改成外链的同步小脚本。
- **验收**：控制台没有 CSP 违规；securityheaders.com 达到 A 级；发版后不需要强刷就能看到新版本号。

#### W-14 可访问性

- **证据与整改**
  - 除了沙盒输入框，所有按钮和链接都没有焦点样式，CSS 里只有 `.sandbox-hidden-input:focus`。需要补全局 `:focus-visible` 样式。
  - Tab 组件（`index.html:465-471,486-491`）缺少 `role="tab"`、`aria-selected`、`aria-controls`，面板缺少 `role="tabpanel"`，也不支持方向键切换。需要补齐。
  - 主题和方向切换按钮（`102-112`）要加 `aria-pressed`。
  - 中/英切换 `hud-badge` 是一个可点击的 `<div>`（`114`），需改成 `<button>`。
  - 候选 `<li>` 只能用鼠标点击，需改成 `<button>` 或加上 `tabindex="0"` 和回车/空格键处理。
  - `#keyboard-stage` 带了 `aria-live`（`474`），每次切换方案都会把整张键盘朗读一遍，需移除。
  - 对比度不足：`--ink-faint #7c8393` 叠在 `#f7f6f2` 上约 3.6:1，却被用于 12px 文本（指标标签、哈希预览）。需要加深到至少 4.5:1。
  - 缺少「跳到主要内容」链接。
  - iOS 图标用的是 Apple 私有区字符 U+F8FF（`288`），在 Windows 和 Android 上会显示成方块；其他平台图标 `⌘ ⊞ ◈ ◎` 风格也不统一。统一换成 SVG 品牌图标，可通过 `better-icons` 取 Simple Icons，并保持单色以符合风格。
- **验收**：只用键盘能完成全部交互；axe 或 Lighthouse 可访问性评分 ≥ 95。

#### W-15 主题闪烁（FOUC）

- **证据**：主题初始化写在 `body` 末尾的 `app.js:115-121`，深色偏好的用户会先看到一帧浅色页面。系统主题在加载后变化时，页面也不会跟随。
- **整改**：在 `<head>` 中尽早设置 `data-theme`（注意与 W-13 的 CSP 配合）。没有手动保存过偏好时，监听 `matchMedia('(prefers-color-scheme: dark)')` 的 `change` 事件。
- **验收**：深色模式下刷新页面不闪白。

#### W-16 信息架构与移动端版面

- **证据**：下载区在桌面端约占 1.3 屏，完整的 SHA-256 表在 390 宽度下被挤成很窄的多行；移动端导航被直接隐藏，没有替代入口（`styles.css:1288`）；三列对比表在手机上挤成很窄的列。
- **整改**
  - 推荐区块顺序：Hero（价值主张 + CTA + 沙盒/截图）→ 三大卖点（配截图）→ 对比 → 下载 → 安装与迁移 → FAQ → 页脚。
  - SHA-256 完整表收进 `<details>`「校验与安装包信息」，卡片上只保留体积和复制哈希按钮。
  - 移动端把导航改成可横向滚动的锚点条，或者加一个简洁的菜单。
  - 对比表在 ≤560px 时改成「维度卡片」布局。
- **验收**：390×844 下整页高度比现在（约 12 屏）明显降低；没有横向溢出；导航在移动端可用。

#### W-17 文案一致性与发布口径

- **整改**：
  - 「v0.2.0 正式发布」在 iOS 和鸿蒙尚未上架、安装包未签名的情况下口径偏高，建议改为「v0.2.0 公开预览」（见 D-02）。
  - 统一产品名写法为「卓输入法（ZhuoInput）」，全角括号。
  - 版本号和文件名一律通过 W-05 注入，不再手写。

#### W-18 双拼键位图的数据来源与完整性

- **证据**：`app.js:825-851` 手写了 5 套映射，和 `crates/zhuo-pinyin` 里的权威表没有关联，存在漂移风险。图中没有展示零声母规则（a/o/e 开头的音节怎么打），而这恰恰是初学者最需要的。`;` 键显示为「—」，含义不明。
- **整改**：在 `zhuo-cli` 中加一个子命令（如 `export-shuangpin-json`），或写一个打包期脚本，从 Rust 表导出 `website/shuangpin.json`，前端改为读取该文件。每套方案下方补一行零声母规则说明。执行时逐套与 Rust 表核对，本次 review 只抽查了小鹤，未发现问题。
- **验收**：键位数据只有一个来源；5 套方案都展示零声母规则。

### P2 — 增强项

| ID | 事项 | 要点 |
|---|---|---|
| W-19 | WASM 真引擎沙盒 | 把 `zhuo-core` 编译为 `wasm32-unknown-unknown`，配一个约 3 万词条的迷你 `.zdict`（目标 ≤ 3 MB gzip），用户首次交互时才懒加载；完成后标题可以恢复为「实时解码」。 |
| W-20 | 稳定的「最新版」下载链接 | Worker 增加 `/download/latest/{macos-dmg,macos-pkg,win-x64,win-arm64,android}`，读取 R2 中的 `releases.json` 并 302 到当前版本，供 README、二维码、商店描述长期引用。 |
| W-21 | 校验文件签名 | 用 minisign 对 `SHA256SUMS.txt` 签名，页面展示公钥和验证命令。 |
| W-22 | 隐私友好的下载计数 | 可选。Worker 写入 Workers Analytics Engine，只记录文件名和日期，不记录 IP 和 UA；需与隐私政策同步（见 D-05）。 |
| W-23 | Windows 标题字体 | `Songti SC` 在 Windows 上会回退到 SimSun，大字号效果差。可以只给标题用一个 Noto Serif SC 子集化 webfont（fonttools subset，≤ 80 KB，`font-display: swap`），或在 Windows 上改用无衬线标题。 |
| W-24 | 英文版 | 可选。`/en/` 页面，或在页内切换中英文。 |

---

## 3. 执行批次

| 批次 | 内容 | 预计改动文件 |
|---|---|---|
| **A · 可信度（P0）** | W-01、W-02（短期部分）、W-03、W-04、W-05、W-06（站点部分） | `website/index.html`、`website/app.js`、`website/releases.json`、`website/releases-data.js`、`scripts/package_releases.sh`、`scripts/check_website.py`（新增）、`scripts/deploy_cloudflare.sh` |
| **B · 内容与转化（P1）** | W-07、W-08、W-09、W-10、W-11、W-16、W-17 | `website/*`、`website/assets/screens/*`、`website/privacy.html`、`website/changelog.html`（或页内区块） |
| **C · 工程质量（P1）** | W-12、W-13、W-14、W-15、W-18 | `website/_headers`、`website/robots.txt`、`website/sitemap.xml`、`website/404.html`、`cloudflare/worker.mjs`、`wrangler.jsonc`、`website/styles.css`、`website/app.js`、`crates/zhuo-cli`（W-18） |
| **D · 增强（P2）** | W-19 ~ W-24 | 按需 |

A 批完成后可以先请 youdroid 授权部署一次，及时止损；B 和 C 可以并行。

---

## 4. 需要 youdroid 决策的事项

| ID | 问题 | 推荐默认 |
|---|---|---|
| D-01 | W-04：「零后台」与 Windows Broker 自启的矛盾，是改文案，还是改产品（Broker 改为按需启动、空闲退出）？ | **先改文案**；改产品另开 Windows Issue |
| D-02 | 对外发布口径用「正式发布」还是「公开预览」？ | **公开预览**，等签名/公证和商店上架后再改为正式版 |
| D-03 | canonical 域名选哪个？ | **`zhuoinput.youdroid.top`**（品牌完整），`ime.youdroid.top` 301 过去，`workers_dev` 关闭 |
| D-04 | 反馈渠道与开源状态（邮箱 / GitHub Issues / ai-gateway feedback；是否开源、用什么许可证）？ | 待定，未定前页脚只放邮箱 |
| D-05 | 官网是否做下载统计（W-22）？ | **不做**，或仅做聚合计数，与「零遥测」品牌保持一致 |
| D-06 | Android 正式 keystore、macOS 公证、Windows Authenticode 何时排期？（W-06 上游依赖） | 建议优先处理 Android keystore |

---

## 5. 验证清单

```bash
# Local preview
make website-serve   # http://127.0.0.1:8788

# Consistency & leak checks (after W-01 / W-05)
rg -n "缺省|id6740000000|detail\?id=|99\.06|卓解码" website scripts/package_releases.sh
python3 scripts/check_website.py

# Visual regression (agent-browser): light/dark × desktop/mobile
agent-browser set viewport 1440 900 && agent-browser open http://127.0.0.1:8788/ && agent-browser screenshot --full desk.png
agent-browser set viewport 390 844 && agent-browser reload && agent-browser screenshot --full mobile.png
agent-browser set media dark && agent-browser reload && agent-browser screenshot dark.png
agent-browser eval "document.documentElement.scrollWidth === document.documentElement.clientWidth"

# No-JS render must still show correct sizes / filenames (W-05)
curl -s http://127.0.0.1:8788/ | rg -n "MB|ZhuoInput-"

# Deploy (only with explicit authorization)
./scripts/deploy_cloudflare.sh --skip-upload
curl -sI https://ime.youdroid.top/ | head -5          # expect 301 → canonical (W-12)
curl -sI https://zhuoinput.youdroid.top/ | rg -i "content-security-policy|strict-transport"
```

最后跑一次 Lighthouse（移动端）作为门槛：Performance ≥ 95、Accessibility ≥ 95、Best Practices ≥ 95、SEO ≥ 95。

---

## 6. 需求跟踪

- 本次整改属于官网产品需求变更（用户可见的文案、下载行为、新页面），按项目规则在 Cyclar 项目 `ZIME` 中跟踪（Issue 号见提交说明 / Cyclar 搜索「官网落地页整改」）。
- 执行 Agent 每完成一个批次，就更新该 Issue 的状态，并记录交付证据：commit hash、截图路径、Lighthouse 分数。
- 如果 D-01 选择改产品，或 D-06 涉及签名/公证改造，另开独立 Issue，不要混入本次站点整改。

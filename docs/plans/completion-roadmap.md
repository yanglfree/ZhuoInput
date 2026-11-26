# ZhuoInput 完成度提升执行计划（Agent Handoff）

> 本文档是**可直接分派给其他 Agent 执行**的工作计划。每个工作包（WP）自包含：背景、目标、改动范围、步骤、验收标准、验证命令与交付要求。执行 Agent 只需阅读本文件 + 仓库根目录 `AGENTS.md` 即可开工。
>
> 初版基线：2026-11-26 14:00，提交 `beceb19`。
> **复测更新：2026-11-26 18:00，提交 `00d380e`**（覆盖 `cf29653`…`00d380e` 共 6 个提交：英文候选与记忆、重输降频、首屏单字保底、拼音尾音/纠错修正、仿微信截图）。

---

## 0. 全局执行规则（所有 WP 必须遵守）

1. **先读** `AGENTS.md`、`docs/ARCHITECTURE.md`、`docs/PRD.md`，以及 WP 中列出的相关文件。
2. **工具链**：使用仓库锁定的 `rust-toolchain.toml`（`1.94.0`），不要切换到未锁定的 `stable`。
3. **通用质量门禁**（每个 WP 提交前必须全部通过）：

   ```bash
   cargo test --workspace
   cargo clippy --workspace --all-targets -- -D warnings
   cargo run --release -p zhuo-cli -- eval --dict data/compiled/system.zdict
   # If any Swift / FFI header / macOS resource changed:
   ./scripts/build_macos.sh --test
   ```

   - `data/compiled/system.zdict` 不入库；若本地缺失，先运行 `./scripts/fetch_and_build_dict.sh`。
   - `build_macos.sh` 会重新生成 `platforms/macos/Resources/MenuIcon.pdf` 造成无关 diff：提交前执行 `git checkout -- platforms/macos/Resources/MenuIcon.pdf`（WP8 会根治）。
4. **安全红线**：
   - 绝不修改、移动、删除 `/Library/Input Methods/SogouInput.app`。
   - 安装只允许 `./scripts/install_macos.sh`（用户目录）。
   - 不提交 `data/raw/`、`data/compiled/`、任何下载的原始语料。
   - 不执行 `git push`、`git rebase`、`git reset --hard`、`--force` 等历史改写操作。
5. **Git 提交**：开工前 `git status` 确认工作区；只暂存本 WP 相关文件；在 `main` 上以 Conventional Commits 风格提交（例：`feat(core): emit top-3 sentence candidates`）；一个 WP 可拆为多个原子提交。
6. **Cyclar 跟踪**：标注 `Cyclar: 需要` 的 WP 属于产品/需求层面变更，必须在 Cyclar 项目 `ZIME`（卓输入法 (ZhuoInput)）中创建或更新 Issue，开工时置为进行中，交付后记录结果并置为完成。标注 `Cyclar: 不需要` 的为纯技术改动。
7. **语言约定**：代码、注释、标识符、提交信息用 English；`docs/` 下中文语境文档正文用中文、代码块用 English。
8. **范围纪律**：只做本 WP 内的事。发现范围外问题，记录到交付报告的「后续建议」，不要顺手修改。
9. **交付报告**（每个 WP 完成后回复协调者，格式固定）：

   ```text
   WP: <id>
   Status: done | partial | blocked
   Commits: <hash> <subject> (one per line)
   Metrics: <before -> after for every acceptance metric>
   Verification: <commands run and their pass/fail>
   Cyclar: <issue id + state, or "n/a">
   Deviations: <any departure from this plan and why>
   Follow-ups: <out-of-scope findings>
   ```

---

## 1. 基线现状

| 项目 | 14:00 `beceb19` | **18:00 `00d380e`** | PRD 目标 |
| :--- | :--- | :--- | :--- |
| 系统词库词条 | 552,266 | 552,266 | ≥ 350,000 ✅ |
| 系统 bigram 条数 | 119 | **119（未变）** | —（实际决定整句质量） |
| 自带 golden 集 Top-1 / Top-3 | 99.06% / 99.06% | 99.06% / 99.06%（106 条，多为单词，疑似过拟合） | ≥ 90% / ≥ 96% |
| 盲测 30 句整句 Top-1 / Top-3 | 93.3% / 93.3% | **93.3% / 93.3%（未变）**，样本小，仅作信号 | ≥ 90% / ≥ 96% ❌ |
| 解码 P99（golden / 盲测） | 0.749 ms / 0.741 ms | **0.384 ms / 0.454 ms** | < 1.0 ms（目标 < 0.5 ms）✅ |
| Rust 单测 / macOS XCTest | 30 / 10 | **45 / 31**（其中截图 21） | — |
| Windows TSF | 仅 3 个头文件 + 48 行 KeyTranslator | 未变 | 可用脚手架 |
| HarmonyOS | UI + N-API 源码，无 `libzhuo_ffi.a`、无词库打包，不可运行 | 未变 | 可运行脚手架 |

> 注：解码 P99 由当前 `eval` 以「整串一次解码」口径测得；逐键口径由 WP0 补齐后再确认。

### 18:00 复测：近期改动对结论的影响

| 改动（提交） | 影响 | 对本计划的影响 |
| :--- | :--- | :--- |
| 英文候选与记忆（`4214040`）：ASCII 原词进候选，选中即记忆，前缀联想 `wind`→`windows` | 新功能，用户词库新增 `english` 表与 `CommitEnglish` WAL 操作 | WP0 评测需确认干净拼音不被英文挤掉首选；WP3 的压缩与持久化需覆盖新表 |
| 重输降频 + 首屏单字保底（`00d380e`） | 实际使用体验提升；golden/盲测 Top-1 不变 | WP2 组装候选时必须保留「首屏最后一位单字」与「降频」两条规则，并补测试 |
| 拼音尾音补全 / 完整音节不拆 / 纠错按 id 查表（`cf29653`、`c4dc87b`、`db6fbcd`） | 修复切分边界错误，P99 明显下降 | WP5 中 `lattice`/`typo` 已从 3/3 增至 6/5 个测试，目标数量相应下调 |
| 用户词库压缩改为按阈值（`WAL_COMPACT_THRESHOLD = 1000`），快照写入 `sync_all` | **部分**缓解持久化问题 | WP3 范围收窄：见下方根因更新 |
| 仿微信截图（`72a1f07`，约 3,000 行 Swift，常驻 IMK 进程，全局热键，首次使用申请屏幕录制） | 新增可选功能；PRD 隐私条款已同步修改 | 新增 WP9：评估截图对输入法进程内存/稳定性的影响 |

**结论**：近期改动改善了单字/英文/重输等交互细节和延迟，但**整句质量的两个根因（bigram 仅 119 条、整句只输出 Top-1）完全没变**，盲测指标不变；持久化问题部分缓解；Windows/HarmonyOS 状态不变。计划主线（WP0→WP1→WP2）优先级不变。

盲测中已知的典型错误（WP0 必须纳入回归集，WP1/WP2 必须修复）：

| 输入 | 期望 | 当前 Top-1 |
| :--- | :--- | :--- |
| `zhegewentiwomenxuyaozaitaolunyixia` | 这个问题我们需要再讨论一下 | 这个问题我们需要在讨论一下 |
| `zhegewentiyoudianfuza` | 这个问题有点复杂 | 这个问题优点复杂 |

已有 30 句盲测种子（已校正拼音，可直接并入 `dev.tsv`）：`data/eval/seed_blind.tsv`。

### 已知根因（供 WP1/WP2/WP3 参考）

- `crates/zhuo-core/src/decoder.rs`：整句打分 = unigram + 手调常量（`BEAM_WIDTH`、`SEGMENT_PENALTY_Q8`、`MULTI_CHAR_LEN_BONUS_Q8`、`COVERAGE_WEIGHT_PER_BYTE`、`FULL_SPAN_BONUS_Q8`）+ 几乎为空的 bigram 加成。
- `decoder.rs` 中仅当 `idx == 0 || used_typo` 才输出整句候选 → 第 2/3 名整句永不出现，Top-3 恒等于 Top-1。
- `crates/zhuo-dict/src/system_dict.rs::bigram_bonus`：bigram 以 `(hash_str(prev), hash_str(curr)) -> i16` 排序数组 + 二分查找存储，记录大小 `BIGRAM_RECORD_SIZE`，格式可直接承载数十万条。
- `crates/zhuo-core/src/session.rs::on_deactivate` **仍然**每次失焦无条件调用 `UserLexicon::compact()`（整表 JSON 序列化 + `sync_all` + rename）；macOS 端 `deactivateServer` / `commitComposition` / 鼠标点击都会触发 → 主线程同步 IO。（18:00 复测：未修复）
- `user_lexicon.rs`：`record_commit` / `record_english_commit` 在 `wal_records >= WAL_COMPACT_THRESHOLD`（1000）时**在提交热路径上同步**执行 `compact()`，每约 1000 次上屏出现一次可感知卡顿（规模随词库增长）。（18:00 新发现）
- `user_lexicon.rs`：`compact` 已对快照文件 `sync_all`（已修复），但未同步父目录；`append_wal` 仍只 `write_all`，无 `sync_data`。
- `session.rs::process_key`：`Left`/`Right` 被映射为候选高亮移动，preedit 光标恒在末尾。

---

## 2. 工作包总览与依赖

```mermaid
flowchart LR
    WP0["WP0 评测基线"] --> WP1["WP1 Bigram 语言模型"]
    WP0 --> WP2["WP2 整句 N-best 与调参结构"]
    WP1 --> WP2
    WP3["WP3 用户词库持久化"]
    WP4["WP4 Preedit 光标编辑"]
    WP2 --> WP5["WP5 测试覆盖补齐"]
    WP3 --> WP5
    WP4 --> WP5
    WP6["WP6 HarmonyOS 可运行"]
    WP7["WP7 Windows TSF MVP"]
    WP5 --> WP8["WP8 文档与构建卫生"]
    WP6 --> WP8
    WP9["WP9 截图影响评估"]
```

| WP | 优先级 | Cyclar | 可并行性 | 主要改动文件 |
| :--- | :--- | :--- | :--- | :--- |
| WP0 评测基线 | P0 | 不需要 | 最先执行 | `data/eval/`、`crates/zhuo-cli/src/main.rs` |
| WP1 Bigram 语言模型 | P0 | 需要 | 依赖 WP0 | `crates/zhuo-cli`、`crates/zhuo-dict/src/builder.rs`、`scripts/fetch_and_build_dict.sh` |
| WP2 整句 N-best | P0 | 需要 | 依赖 WP0、WP1（同改 decoder，必须串行） | `crates/zhuo-core/src/decoder.rs` |
| WP3 用户词库持久化 | P1 | 不需要 | 可与 WP1/WP2/WP4 并行 | `user_lexicon.rs`、`session.rs::on_deactivate` |
| WP4 Preedit 光标编辑 | P1 | 需要 | 可与 WP1/WP3 并行；与 WP2 不冲突 | `session.rs`、`config.rs`、macOS 偏好设置 |
| WP5 测试覆盖 | P1 | 不需要 | WP2/WP3/WP4 之后 | 各 crate `#[cfg(test)]`、`tests/` |
| WP6 HarmonyOS 可运行 | P2 | 需要 | 独立 | `platforms/harmonyos`、`scripts/` |
| WP7 Windows TSF MVP | P3 | 需要 | 独立，需 Windows 环境 | `platforms/windows` |
| WP8 文档与构建卫生 | P2 | 不需要 | 最后 | `README.md`、`docs/`、`scripts/generate_macos_assets.swift` |
| WP9 截图模块影响评估 | P2 | 不需要 | 独立，可随时分派 | `platforms/macos/Sources/Screenshot/` |

> 并行时若两个 WP 同时修改 `session.rs`（WP3 只改 `on_deactivate`，WP4 改按键处理），后完成者负责合并冲突并重新跑全量门禁。

---

## WP0 — 可信评测基线 (`done`: `b957597`)

**Cyclar：不需要（评测基础设施）**

### 目标
建立**未参与调参**的整句评测集与可比较的评测输出，作为后续所有算法改动的唯一裁判。

### 步骤
1. 新建 `data/eval/`：
   - `dev.tsv`：≥ 300 条，可用于调参。
   - `test.tsv`：≥ 500 条，**任何 WP 调参期间不得查看错例内容**，只看汇总指标。
   - 格式与 `data/seed/golden_sentences.tsv` 一致：`pinyin<TAB>expected`，`#` 开头为注释。
   - 内容配比：日常口语短句 40%、工作/技术语境 25%、新闻书面语 20%、含同音易混字（在/再、的/得/地、有点/优点、权利/权力 等）15%。句长 4–20 字为主。
   - 拼音必须由脚本从汉字生成后人工校对（推荐 `pypinyin` 生成 + 逐条抽查），禁止手打。生成脚本放 `scripts/eval/`，脚本依赖不进入 Rust workspace。
   - 第 1 节「已知典型错误」两条必须进入 `dev.tsv`。
   - 文本来源须为自写或明确可再分发的来源，在 `data/eval/README.md` 记录来源与许可。
2. 扩展 `zhuo-cli eval`：
   - `--corpus` 可重复传入；输出按文件分组的 Top-1 / Top-3 / Top-5、P50 / P95 / P99 延迟。
   - 新增 `--json <out.json>` 输出机器可读结果（含每条错例的 rank）。
   - 新增 `--max-misses <n>` 控制错例打印条数；`--quiet-misses` 用于 test 集。
   - 延迟测量须模拟**逐键解码**（对每个前缀调用一次 decode，统计每次击键的耗时），而非整串一次性解码；在输出中注明口径。
   - 新增「英文干扰率」指标：dev/test 中 Top-1 为 `RawAscii` 英文候选的比例（使用空用户词库时应为 0）；再用一个预置了 200 个常见英文词的临时用户词库跑一次，报告干扰率，防止英文记忆误伤中文首选。
3. 新增 `scripts/eval_gate.sh`：对 dev + test 运行 eval，把结果写入 `build/eval/latest.json`，并与 `data/eval/baseline.json` 比较；任一指标回退超过 0.5 个百分点或 P99 超过 1.0 ms 则非零退出。
4. 用当前 `main` 生成 `data/eval/baseline.json` 并提交。

### 验收标准
- `dev.tsv` ≥ 300 条、`test.tsv` ≥ 500 条，抽查 50 条拼音零错误。
- `./scripts/eval_gate.sh` 在当前 `main` 上通过（与自身基线比较）。
- 原有 `golden_sentences.tsv` 评测输出不变（向后兼容）。

---

## WP1 — Bigram 语言模型 (`done`: `7bdecf7`, Cyclar `ZIME-7`)

**Cyclar：需要**（Issue 标题建议：「整句解码引入大规模 bigram 语言模型，提升整句首选准确率」）

### 目标
把系统 bigram 从 119 条扩充到 20 万–50 万条，使 test 集 Top-1 ≥ 93%。

### 设计约束
- **不修改 `.zdict` v1 二进制格式**（bigram 段已是排序数组 + 二分查找，可承载）。若确需改格式，先停下并在交付报告中提出方案，不要自行升级版本。
- 语料只在本地参与构建，不入库；`scripts/fetch_and_build_dict.sh` 负责下载/缓存到 `data/raw/`。
- 语料许可必须允许「派生统计数据再分发」。候选（执行 Agent 需核实许可后选择并记录）：中文维基百科 dump（CC BY-SA）、其他明确开放许可的新闻/百科语料。在 `docs/data-sources.md` 记录：来源 URL、许可、版本日期、处理方式。
- 构建耗时可接受上限：本机 release 构建 ≤ 15 分钟；`system.zdict` 体积增量 ≤ 15 MB。

### 步骤
1. 新增 `zhuo-cli build-bigrams`：
   ```text
   zhuo-cli build-bigrams --dict <system.zdict> --corpus <file> [--corpus <file> ...] \
       --out <bigrams.tsv> [--top <n>] [--min-count <n>]
   ```
   - 用系统词库对语料做**最大概率分词**（基于 unigram 的 DP，复用 `SystemDict`，只保留词库内词）。
   - 统计相邻词对计数，计算 `bonus = clamp(scale * (log P(curr|prev) - log P(curr)), 0, i16::MAX)`（PMI 形式，只保留正向加成）；`scale` 与 unigram Q8 量纲对齐，写成具名常量并注释推导。
   - 按 `count` 与 PMI 联合剪枝至 `--top`（默认 300,000）。
   - 输出格式与 `data/seed/bigrams.tsv` 一致：`prev<TAB>curr<TAB>weight`。
   - 流式读取语料，内存峰值 ≤ 4 GB。
2. `scripts/fetch_and_build_dict.sh`：下载/缓存语料 → 运行 `build-bigrams` 生成 `data/raw/bigrams_corpus.tsv` → `build-dict` 同时传入 `--bigrams data/seed/bigrams.tsv --bigrams data/raw/bigrams_corpus.tsv`（手工种子优先：同键时取较大值，或在 builder 中明确合并策略并测试）。
3. 检查 `builder.rs` 中 bigram 合并与 `i16` 截断逻辑，补单测覆盖：重复键合并、溢出截断、空 prev。
4. 评估 hash 碰撞：统计 55 万词 `hash_str` 的碰撞数并写入交付报告；若碰撞词对影响 bigram 正确性（同 hash 不同词共享加成），记录到 Follow-ups，不在本 WP 改格式。
5. 只用 `dev.tsv` 调 `scale` / 剪枝阈值；最终跑一次 `test.tsv` 并报告。

### 验收标准
- `SystemDict bigrams` ≥ 200,000。
- `test.tsv` Top-1 ≥ 93%，且不低于基线；`golden_sentences.tsv` Top-1 ≥ 98%。
- 第 1 节两条典型错误至少一条 Top-1 修复（WP2 完成后两条均须进入 Top-3）。
- 逐键 P99 < 1.0 ms；`system.zdict` 体积增量 ≤ 15 MB。
- `./scripts/eval_gate.sh` 通过后，更新 `data/eval/baseline.json`。

---

## WP2 — 整句 N-best 候选与调参结构化 (`done`: `05f8168`, Cyclar `ZIME-8`)

**Cyclar：需要**（Issue 标题建议：「整句候选输出前 3 名，提供整句级备选」）

### 目标
让第 2、3 名不同整句出现在首页候选中，test 集 Top-3 ≥ 97%；同时把解码器魔数收敛为可测试的结构体。

### 步骤
1. 在 `decoder.rs` 新增 `pub struct DecoderTuning`（含现有全部常量 + 新增 `sentence_rank_penalty: [i32; 3]` 等），`impl Default` 取当前值；`LatticeDecoder::decode` 通过 `EngineConfig` 或独立参数获取（**不暴露到用户偏好 UI**，不进入持久化配置 JSON 的用户可见部分）。
2. `run_beam_viterbi` 保证返回最多 3 条**文本不同**的完整路径：必要时为终点位置保留更宽的 beam（例如终点 beam 宽度 = `BEAM_WIDTH * 2`），或在终点按文本去重前保留更多状态。
3. 候选组装规则（写入代码注释并测试）：
   - 排名 1：最佳整句（若段数 ≥ 2）或最佳全覆盖词组，二者按分数取高。
   - 第 2、3 名整句必须进入**首页**（`page_size` 默认值内），与全覆盖系统词组按分数交错，但不得挤掉全覆盖的用户词。
   - 单段路径（整句即一个词）不重复输出。
   - **保留 `00d380e` / `4214040` 已有的排序规则，不得回归**：首屏无单字时把最佳单字放在首屏最后一位（decoder 第 9 步）；重输降频把被放弃的首候选排到最佳剩余候选之后；英文候选的排位规则（拼音无解时置顶、记住的词置顶、否则紧随中文首选、干净拼音不受影响）。整句第 2、3 名插入后需重新应用这三条规则。
4. 性能：N-best 不得使逐键 P99 退化超过 0.1 ms。
5. 若 WP1 已合入，在 `dev.tsv` 上重新校准 `DecoderTuning` 默认值。

### 验收标准
- `test.tsv` Top-3 ≥ 97%，Top-1 不低于 WP1 结果。
- 新增单测：给定构造词库，断言输出 3 条不同整句且顺序符合规则；断言单段路径不重复；断言首屏单字保底、重输降频、英文候选排位三条规则在 N-best 下依然成立。
- macOS `ZhuoInputTests` 全通过（候选顺序变化导致的既有断言，需判断是测试过时还是回归，并在报告说明）。
- `./scripts/eval_gate.sh` 通过并更新基线。

---

## WP3 — 用户词库持久化：去主线程化与崩溃安全 (`done`: `b0a711f`)

**Cyclar：不需要（技术实现，不改变用户可见行为）**

### 目标
失焦/提交时不再同步重写整表；WAL 具备断电级持久性。

### 步骤
1. 已有 `WAL_COMPACT_THRESHOLD = 1000`（按条数）。补充按 WAL 字节数阈值（建议 1 MiB），并抽出 `maybe_compact()`：`session.rs::on_deactivate` 改调它（**当前仍无条件 `compact()`**）；`record_commit` / `record_english_commit` 内的阈值压缩不得在调用线程同步执行，改为触发第 2 步的后台压缩。
2. 压缩拆为两阶段：在读锁下序列化快照到内存 buffer → 释放锁后在后台线程写 `*.tmp`、`sync_all`、`rename`、同步父目录 → 短暂获取写锁截断已合并的 WAL 段（需处理压缩期间新增的 WAL 记录：推荐记录压缩开始时的 WAL 序号，只截断该序号之前的记录，或改为 WAL 分段轮转）。后台线程使用 `std::thread`，不引入异步运行时。
3. `append_wal`：写入后 `sync_data`。若基准显示逐次提交 `sync_data` 使提交路径 P99 > 2 ms，则改为「每次提交 `flush` + 最长 1 秒 / 每 32 条批量 `sync_data`」，并在文档注释中说明丢失窗口。
4. 进程退出路径（FFI `zhuo_engine_free` 或等价接口）执行一次同步压缩，保证干净退出时快照最新。
5. 修复 FFI 中 `user_lexicon.write().unwrap()`：锁中毒时返回失败而非 panic（虽有 `catch_unwind`，但中毒后会永久失败），可用 `into_inner` 恢复。

### 验收标准
- 新增基准/测试：20 万条用户词条（含 1 万条英文词）下，`on_deactivate` 耗时 < 2 ms（release）；连续 5,000 次 `record_commit` 的单次 P99.9 < 2 ms（证明阈值压缩已离开热路径）。
- 快照 / WAL 回放覆盖全部表：`words`、`bigrams`、`suppressed`、`english`。
- 崩溃安全测试：在压缩各阶段（写 tmp 后、rename 前、截断 WAL 前）模拟中断，重新打开后数据无丢失、无重复计数。
- 压缩期间并发 `record_commit` 的记录不丢失（测试覆盖）。
- 全量门禁通过；macOS 手动验证：快速切换多个输入框无卡顿。

---

## WP4 — Preedit 光标编辑 (`done`: `b8f17ea`, Cyclar `ZIME-9`)

**Cyclar：需要**（Issue 标题建议：「组词串支持左右移动光标并在光标处编辑」）

### 目标
对齐搜狗肌肉记忆：组词态可左右移动光标，在光标处插入/删除拼音。

### 行为规格
- 新增配置 `arrow_keys_mode: ArrowKeysMode { CandidateHighlight, PreeditCaret }`：
  - `CandidateHighlight`（**默认，保持现有行为**）：`Left`/`Right` 移动候选高亮。
  - `PreeditCaret`：`Left`/`Right` 按**音节边界**移动 preedit 光标（使用 `best_boundaries`）；`Up`/`Down`/`Tab` 移动候选高亮。
- 两种模式下均支持：`Option+Left/Right`（macOS）按单字符移动光标；`Home`/`End` 跳到组词串首尾（需在 `keymap.rs` 补键码）。
- 光标不在末尾时：
  - 输入字母插入到光标处并重新解码；`Backspace` 删除光标前一个字符；`Delete`（Forward Delete）删除光标后字符。
  - 解码仍基于整串；候选选中后，已锁定前缀逻辑不变，光标重置到末尾。
  - 已锁定的渐进前缀不可被光标进入（光标最左只能到未锁定部分起点）。
- `preedit_caret_utf16` 必须反映真实光标位置；macOS 端 `setMarkedText` 的 `selectionRange` 随之更新。

### 步骤
1. `config.rs` 加字段与 serde 默认值（旧配置文件兼容）；FFI 头文件 `zhuo_ffi.h` 若需新增枚举/字段，同步更新 Swift 桥接与 HarmonyOS `index.d.ts`。
2. `session.rs`：新增 `caret: usize`（raw_input 字节偏移，ASCII 安全），改造插入/删除/渲染。
3. macOS 偏好设置「外观与快捷键」页加入 Picker；`ZhuoEngineBridge` 透传。
4. 更新 `docs/PRD.md` 第 3 节交互规范。

### 验收标准
- Rust 单测覆盖：按音节移动、按字符移动、中间插入、中间删除、Forward Delete、锁定前缀边界、选词后光标复位、两种模式下方向键语义。
- XCTest 新增：`PreeditCaret` 模式下 marked text 的 selectionRange 正确。
- 默认模式下所有既有测试零修改通过。

---

## WP5 — 测试覆盖补齐 (`done`: `02e2358`, 121 Rust tests offline `< 20s`)

**Cyclar：不需要**

### 目标
Rust 单测从 45（18:00 复测；初版 30）提升到 ≥ 120，覆盖核心算法的边界与回归。

### 必须覆盖
- `zhuo-pinyin`：5 种双拼方案的**表驱动全音节测试**（每方案遍历全部合法音节，往返 编码→解码 一致）；12 组模糊音逐组测试；`'` 分隔、`v/ü` 归一、零声母（`an`、`ou`、`er`）；T9 映射。
- `zhuo-core`：v 模式（四则运算优先级、括号、除零、大写金额边界 `0`、`0.05`、`100000000.01`、超长数字）、宏（时区与跨日）、智能数字标点（`192.168.1.1`、`14:30`、`3.`后接字母）、分应用规则、简繁切换、Shift 三种 toggle 动作。
- `zhuo-dict`：`.zdict` 构建→加载往返、截断/损坏文件加载返回错误而非 panic、`.scel` 损坏输入、用户词库衰减与 MRU 排序、墓碑屏蔽后重新学习、英文词表（大小写跟随最近一次、前缀联想排序、屏蔽后联想移除、损坏 WAL 尾帧回放）。
- `zhuo-core` 补充：重输降频的 10 秒窗口边界（9.9 s / 10.1 s）、选中被降频词后解除、跨编码互不影响；首屏单字保底在 `page_size` 变化（5/7/9）下的位置。
- `zhuo-ffi`：空指针、非法 UTF-8、会话释放后调用（以 API 契约为准）。
- 可引入 `proptest` 作为 dev-dependency，对音节切分做「任意合法拼音串拼接后可完整切分」的属性测试。

### 验收标准
- `cargo test --workspace` 测试数 ≥ 120，全部通过，单次运行 < 60 s。
- 若测试暴露真实 bug：小修（< 20 行）可在本 WP 内修复并单独提交；更大的记录到 Follow-ups。

---

## WP6 — HarmonyOS 可运行 (`partial`: `6ddde1c`, `hvigorw assembleHap` 通过 & 0 P0/P1, Cyclar `ZIME-11`)

**Cyclar：需要**（Issue 标题建议：「HarmonyOS NEXT 输入法可安装运行（软键盘 + 2-in-1 硬键盘）」）

### 目标
产出可在真机/模拟器上安装、能打出中文的 HAP。

### 前置条件
需要本机已安装 DevEco Studio / OpenHarmony SDK（含 native NDK）与 `hvigorw`；需要 `hdc` 可连接设备。**若环境缺失，立即以 `blocked` 状态回报缺失项，不要尝试绕过。**

### 步骤
1. 新增 `scripts/build_harmony_ffi.sh`：
   - `rustup target add aarch64-unknown-linux-ohos`（以及模拟器需要的 `x86_64-unknown-linux-ohos`，如适用）。
   - 使用 OHOS NDK 的 clang 作为 linker（通过 `.cargo/config.toml` 的 target 段或环境变量配置，路径从 `OHOS_NDK_HOME` 读取，不硬编码用户路径）。
   - `cargo build --release -p zhuo-ffi --target <triple>`，复制 `libzhuo_ffi.a` 到 `platforms/harmonyos/entry/src/main/cpp/libs/<OHOS_ARCH>/`（该目录加入 `.gitignore`）。
2. 词库打包：构建时把 `system.zdict` 复制到 `entry/src/main/resources/rawfile/`（加入 `.gitignore`）；首次启动在 `InputMethodExtensionAbility` 中把 rawfile 流式拷贝到 `context.filesDir`（mmap 需要真实路径），按文件大小 + 版本号判断是否需要重新拷贝。拷贝在后台执行，期间键盘显示「词库加载中」状态而非崩溃。
3. 构建：`hvigorw assembleHap`（**禁止**使用 `./hvigorw --mode module -p product=default assembleHap`）。
4. 代码规范：ArkTS 遵循 `harmony-develop` Skill；完成后执行 `harmony-review` Skill，P0 = 0、P1 = 0。
5. 真机验证（`hdc install` 后）：软键盘全拼输入「今天天气真不错」并上屏；候选点选；中英切换；2-in-1 设备硬键盘输入（如有设备）。截图留证到交付报告。

### 验收标准
- `hvigorw assembleHap` 成功产出 HAP。
- `harmony-review` 报告 0 P0 / 0 P1。
- 真机至少完成软键盘整句输入上屏的端到端验证。

---

## WP7 — Windows TSF MVP (`partial`: 代码实现与三架构交叉编译 + 宿主 E2E 已完成, Cyclar `ZIME-10`)

**Cyclar：需要**（Issue 标题建议：「Windows TSF 输入法最小可用版本」）

### 目标
按 `docs/platforms/windows-tsf.md` 的双进程设计，实现可注册、可在记事本中输入中文的最小版本。

### 前置条件
需要 Windows 10/11 主机或 GitHub Actions `windows-latest` runner 完成最终真机/Win32 运行态回归；在 macOS 上可通过 `clang-cl` + `lld-link` + `xwin` + `makensis` 完成全架构交叉编译、PE/静态 CRT/COM 导出检查与 `zhuo_win_host_tests` E2E 测试。

### 分阶段
1. **M1 可编译**：补齐 `ZhuoTextService.cpp`（`ITfTextInputProcessorEx`、`ITfKeyEventSink`、`ITfCompositionSink`）、`DllMain`/`DllRegisterServer`、类工厂；`ZhuoBroker.exe` 命名管道服务端链接 `zhuo_ffi`；新增 `.github/workflows/windows.yml` 编译通过。
2. **M2 可输入**：按键经命名管道送 Broker，返回 preedit / commit；composition 显示与上屏；候选窗（`ITfCandidateListUIElement` 或自绘窗口二选一，记录理由）。
3. **M3 安全与稳定**：AppContainer（Edge/UWP）下管道 ACL 正确；Broker 崩溃时 TIP 降级为直通不阻塞宿主。

### 验收标准
- M1：CI 绿灯。M2：记事本中输入「你好世界」并上屏（录屏/截图）。M3：在 Edge 地址栏可输入。
- 每个里程碑单独提交并回报，不要求一次完成全部。

---

## WP8 — 文档与构建卫生 (`done`: WP8 提交)

**Cyclar：不需要**

### 步骤
1. `README.md` 增加「平台状态」表，如实标注 macOS（可用）、HarmonyOS、Windows 的实际状态（以 WP6/WP7 交付结果为准）；修正与实现不符的描述。
2. `docs/PRD.md` 第 4 节验收指标增加「当前实测值」列，数据取自 `data/eval/baseline.json`。
3. 让 `scripts/generate_macos_assets.swift` 生成**确定性**输出（固定 PDF 元数据如 CreationDate/ID），使 `build_macos.sh` 不再产生 `MenuIcon.pdf` 无关 diff；验证：连续两次构建后 `git status` 干净。
4. 新增 `docs/eval.md`：说明 dev/test 集用途、禁止针对 test 调参的规则、`eval_gate.sh` 用法。
5. 更新本计划文档：在各 WP 标题后标注完成状态与提交哈希。

### 验收标准
- 连续执行两次 `./scripts/build_macos.sh --test` 后 `git status --short` 为空（18:00 复测：`MenuIcon.pdf` 仍会产生 diff）。
- README / PRD 中所有指标与平台状态可在仓库内找到对应证据（18:00 复测：README 仍把 Windows/HarmonyOS 描述为「同步规划与脚手架」，未标注不可运行）。

---

## WP9 — 截图模块对输入法进程的影响评估与隔离 (`done`: `13d4cf0`)

**Cyclar：不需要（技术评估与稳定性加固，不改变功能范围）**

### 背景
`72a1f07` 在 IMK 输入法进程内新增约 3,000 行截图代码（`platforms/macos/Sources/Screenshot/`）：Carbon 全局热键、全屏 overlay、`ScreenCaptureKit`/CG 截屏、标注画布。输入法进程是所有 App 打字的关键路径，截图模块的崩溃、卡顿或内存驻留会直接变成「打字故障」；PRD 运行态 RSS 指标为 < 60 MB。

### 步骤
1. 测量并记录（Release 构建，安装后真实使用）：
   - 冷启动后空闲 RSS；连续打字 5 分钟后 RSS；完成 1 次 / 10 次 5K 屏截图并关闭后 RSS（检查截图位图是否释放）。
   - 截图 overlay 打开期间按键是否仍能正常输入（或明确定义为被截图独占）。
2. 确认截图相关对象全部懒加载：未按热键前不创建 overlay 窗口、不加载截图资源、不触发屏幕录制权限检查。
3. 审查截图路径中的强制解包、`fatalError`、未处理的 `throws`；任何失败须降级为关闭截图并提示，不得终止进程。
4. 若第 1 步任一指标超标（空闲 RSS ≥ 60 MB，或截图后 RSS 未在 5 s 内回落到截图前 +10 MB 以内），在交付报告中给出「拆分为独立辅助进程（XPC / 独立 helper app）」的方案与工作量评估，不在本 WP 内实施。

### 验收标准
- 交付报告包含上述 RSS 数据表与截图期间输入行为结论。
- 截图路径无可导致进程崩溃的强制解包 / `fatalError`；`ScreenshotTests` 与 `ZhuoInputTests` 全部通过。

---

## 3. 分派建议

| 批次 | 可同时分派 | 说明 |
| :--- | :--- | :--- |
| 第 1 批 | WP0、WP3、WP6、WP9 | 互不冲突；WP6 依赖本机 SDK |
| 第 2 批 | WP1、WP4 | WP0 完成后；WP4 与 WP3 都改 `session.rs`，注意合并 |
| 第 3 批 | WP2 | WP1 合入后 |
| 第 4 批 | WP5、WP7 | WP5 在 WP2/WP3/WP4 后；WP7 需要 Windows 环境 |
| 第 5 批 | WP8 | 收尾 |

**整体完成定义（Definition of Done）**：test 集 Top-1 ≥ 93%、Top-3 ≥ 97%；逐键 P99 < 1.0 ms；Rust 单测 ≥ 120；macOS 失焦与连续上屏无卡顿；空闲 RSS < 60 MB；HarmonyOS 可安装输入；README 平台状态真实；所有需求类 WP 在 Cyclar `ZIME` 中关闭。

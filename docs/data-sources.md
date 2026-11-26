# ZhuoInput 词库与语料数据来源说明

本文档记录 `scripts/fetch_and_build_dict.sh` 本地构建 `data/compiled/system.zdict` 时所使用外部数据源的来源、许可协议、版本日期与派生处理方式。所有原始下载数据均保存在 `data/raw/`（已加入 `.gitignore`，不提交至仓库）。

---

## 1. 词表与繁简转换词典

| 数据集 | 来源 URL | 许可协议 | 版本 / 日期 | 用途与处理方式 |
| :--- | :--- | :--- | :--- | :--- |
| **rime-ice (`8105`, `base`, `others`)** | `https://github.com/iDvel/rime-ice` | GPL-3.0 | `2026-08-16`（仓库 `main`） | 提取简体汉字与现代词汇拼音及基础词频，并以 `8105` 规范读音校验单字多音读法 |
| **rime-wanxiang-data (`zi`, `duoyin`, `jichu`)** | `https://github.com/amzxyz/rime-wanxiang-data/releases/download/dict-nightly/dicts.zip` | **CC-BY-4.0** | `dict-nightly`（2026-11） | 去声调归一化并经 `8105` 读音表过滤方言读音，补充高频 2 字基础词与 48 GB 平衡现代汉语单字先验权重 |
| **OpenCC (`STCharacters`, `STPhrases`)** | `https://github.com/BYVoid/OpenCC` | **Apache-2.0** | `master` | 简体到繁体字符与短语映射表，与 `data/seed/s2t_phrases.tsv` 合并写入 `.zdict` v1 |

---

## 2. 统计语言模型语料与语法模型

仅从允许「派生统计数据再分发」的开放许可语料提取**统计共现权重与 2-word 条件增益（Q8）**，原始文本不进入仓库或 `.zdict` 编译产物。

| 语料 / 模型 | 来源 URL | 许可协议 | 版本 / 日期 | 处理方式 |
| :--- | :--- | :--- | :--- | :--- |
| **wanxiang-lts-zh-hans.gram** | `https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram` | **CC-BY-4.0** | `LTS`（2026） | 本地解析 `Rime::Grammar/1.0` 双数组 Trie，辅助校准 1-word 与 2-word 搭配条件增益（不直接打包原始 Trie） |
| **BAAI IndustryCorpus Programming (zh)** | `https://huggingface.co/datasets/BAAI/IndustryCorpus_programming` | **Apache-2.0** | `2024`（`zh/rank_1008`） | 流式提取 `"text"` 字段中文语段，补充技术/工程/口语语境 unigram 与 bigram 统计（`weight=3`） |
| **BAAI IndustryCorpus News (zh)** | `https://huggingface.co/datasets/BAAI/IndustryCorpus_news` | **Apache-2.0** | `2024`（`zh/rank_1268`） | 流式提取 `"text"` 字段中文新闻语段，补充书面语与时政财经搭配（`weight=3`） |
| **LCCC-base (`lccc_base_train.jsonl.gz`)** | `https://huggingface.co/datasets/silver/lccc`（原始出处 `thu-coai/lccc`） | **MIT License** | `2020`（CDial-GPT） | 流式读取对话数组并合并字间空格，提取日常口语连续词对（`weight=2`） |
| **wikipedia-cn-20230720-filtered** | `https://huggingface.co/datasets/pleisto/wikipedia-cn-20230720-filtered` | **CC BY-SA 3.0** | `2023-07-20` | 流式提取 `"completion"` 正文与首尾字回退统计（`weight=1`） |

---

## 3. Bigram 构建、2-Word 上下文与 Hash 碰撞说明

1. **两阶段最大概率分词与 Unigram 校准**：`zhuo-cli build-bigrams` 在 `.zdict` 1–4 字词表上执行两遍最大概率 Viterbi 分词；统计与系统先验按 `0.85 : 0.15` 平滑融合生成 `data/raw/unigrams_corpus.tsv`，经 `DictBuilder::add_corpus_unigrams` 保持多音字同词读音比例并重校准 Q8 权重（静态 `seed_chars_words.tsv` 不覆盖已有单字校准权重）。
2. **有符号 Q8 Bigram 与 2-Word 条件上下文（保持 `.zdict` v1 格式不变）**：
   - **1-word Bigram**：基于平滑 PMI（`BIGRAM_LM_WEIGHT = 1.10`，`BIGRAM_COUNT_PRIOR = 12.0`）融合 `wanxiang.gram` 搭配确认，以及高频前置虚词（如 `把/$`）负向句尾惩罚。
   - **2-word 条件上下文**：对长度 `<= 4` 字的短前驱词对提取条件提升（`2:<prev2>|<prev1> -> curr`），在 `.zdict` v1 同一有序 bigram 表内区分「他|是/一个」「买|两/盒」「需要|再/讨论」等 1 字状态被抹平的上下文。
   - 联合剪枝保留 Top **950,000** 条输出至 `data/raw/bigrams_corpus.tsv`（约 11.4 MB，满足 `<= 15 MB` 增量预算）。`build-dict` 同时加载 `bigrams_corpus.tsv` 与 `data/seed/bigrams.tsv`（同键优先手工规则）。
3. **内存前缀索引**：`SystemDict` 加载时在内存中构建 256 KB 的 16-bit 前缀桶索引（`prev_hash >> 16`），将百万级有序 bigram 的二分查找收敛至约 15 条连续记录，保证逐键 P99 < 1.0 ms。
4. **`hash_str` 碰撞审计**：构建期间对系统词库全量唯一词执行 32-bit FNV-1a 碰撞审计（约 55 万唯一词中仅 ~30 个碰撞桶），详见 WP1 交付报告。

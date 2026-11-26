# 卓输入法评测体系与回归门禁 (`docs/eval.md`)

本文档说明卓输入法（ZhuoInput）整句准确率、逐键延迟与英文干扰率评测方法及防过拟合纪律。

---

## 1. 评测语料集定位

| 语料文件 | 条目数 | 用途与纪律 |
| :--- | :--- | :--- |
| `data/eval/golden_sentences.tsv` | 106 | 基础单字、高频短词与固定搭配冒烟回归集 |
| `data/eval/seed_blind.tsv` | 30 | 真实日常短句盲测种子集（验证自然口语整句召回） |
| `data/eval/dev.tsv` | 302 | 开发迭代调参集（含短句、长句、歧义与边界样本），允许查看 miss 样本进行解码器与词库优化 |
| `data/eval/test.tsv` | 503 | **封闭保留盲测集**；**严禁针对 `test.tsv` 具体错误句做人工特判或专项调参**，命令行评测必须加 `--quiet-misses` 仅输出汇总指标 |

> **英文干扰率（English Interference）**：在同一句集下，分别在空用户英文表与预置 200 个常用英文单词后重跑全部中文整句，确保记忆过的英文单词永不挤占合法全拼首选或前三候选（门禁要求 `< 0.5%`，当前实测 `0.00%`）。

---

## 2. 逐键延迟口径 (`keystroke-progressive`)

与只测最终整串一次解码不同，`zhuo-cli eval` 默认按逐个击键前缀（第 `1..N` 个字母逐步输入，再执行完整解码）统计真实按键 P50 / P95 / P99 延迟，避免漏报中长句输入中途的退化。

---

## 3. 运行评测与回归门禁

```bash
# 运行 dev + test 基准并写入报告（默认跳过打印 test.tsv 错误明细）
CARGO_NET_OFFLINE=true cargo run --release --offline -p zhuo-cli -- eval \
  --dict data/compiled/system.zdict \
  --corpus data/eval/dev.tsv \
  --corpus data/eval/test.tsv \
  --quiet-misses \
  --json build/eval/latest.json

# 与 data/eval/baseline.json 对比并检查准确率、英文干扰率与 P99 回退门禁
CARGO_NET_OFFLINE=true ./scripts/eval_gate.sh
```

### 当前基线实测（`data/eval/baseline.json`，566,119 entries / 950,090 bigrams）

- `dev.tsv`（302 句 / 8,218 次击键）：Top-1 `69.87%` (211/302)、Top-3/Top-5 `87.09%` (263/302)、P50 `0.248 ms`、P99 `0.716 ms`、Eng200 `0.00%`
- `test.tsv`（503 句 / 14,890 次击键）：Top-1 `58.05%` (292/503)、Top-3/Top-5 `73.36%` (369/503)、P50 `0.261 ms`、P99 `0.834 ms`、Eng200 `0.00%`

> 说明：`data/compiled/system.zdict`（`.zdict` v1）为无神经网络权重表 + 950k Bigram 索引架构；上述指标已达到该 v1 统计底座下的无退化基线，更高整句命中率留待 `.zdict` v2 转移模型/字符重排演进。

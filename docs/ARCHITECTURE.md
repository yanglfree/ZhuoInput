# ZhuoInput (卓输入法) — 全平台技术架构文档

## 1. 总体分层架构

```
+-----------------------------------------------------------------------------------+
|                        Platform Native Shells (UI + OS IME Glue)                  |
|  macOS (Swift 6)       |  Windows (C++20 TSF)        |  HarmonyOS (ArkTS + N-API) |
|  InputMethodKit        |  zhuo_tip.dll (COM TIP)     |  @kit.IMEKit Extension     |
|  NSPanel + SwiftUI     |  <-> Named Pipe <->         |  2-in-1 HW Key + Soft UI   |
|  (Single Process)      |  ZhuoBroker.exe (Core+UI)   |  ArkUI Panel               |
+-----------------------------------------------------------------------------------+
                                        |
                                        v  Zero-Alloc C-ABI (include/zhuo_ffi.h)
+-----------------------------------------------------------------------------------+
|                        crates/zhuo-ffi (Panic-Safe FFI Boundary)                  |
|  - Arc<ZhuoEngine> singleton (shared read-only mmap SystemDict + UserLexicon)     |
|  - Per-session scratch arena (precomputed UTF-8 strings + preedit_caret_utf16)    |
|  - JSON Control Plane (config, .scel/.yaml/.tsv import, dictionary stats)         |
+-----------------------------------------------------------------------------------+
                                        |
                                        v
+-----------------------------------------------------------------------------------+
|                      crates/zhuo-core (Pure-Rust IME State Machine)               |
|  - LatticeDecoder (Beam-Search Viterbi, Progressive Segment Lock, Tombstones)     |
|  - InputSession (Key routing, Bare Shift tap, Smart Punctuation, Per-app rules)   |
|  - VModeEvaluator (Arithmetic + RMB Uppercase + Date) & Dynamic Macros (rq/sj/xq) |
+-----------------------------------------------------------------------------------+
                     |                                           |
                     v                                           v
+---------------------------------------+   +---------------------------------------+
| crates/zhuo-pinyin                    |   | crates/zhuo-dict                      |
| - 413 Canonical Syllables & v/ü norm  |   | - .zdict v1 mmap Binary Format        |
| - 5 Shuangpin Schemas & 12 Fuzzy Pairs|   | - Exact, Initials & Bigram Indexes    |
| - Character-Offset Syllable DAG       |   | - WAL-Journaled UserLexicon (.wal)    |
| - T9 9-Key Mapping Helper             |   | - OpenCC s2t & Sogou .scel Parser     |
+---------------------------------------+   +---------------------------------------+
```

### 为什么选择 `Rust Core + Thin C-ABI + Native Shells`？
1. **消除系统级进程边界陷阱**：各操作系统 IME 宿主机制完全不同（macOS `IMKServer` 单进程、Windows `TSF` 注入受限 AppContainer、HarmonyOS `InputMethodExtensionAbility` 沙箱），跨平台 UI 框架无法接管宿主级候选窗与键盘事件；将 100% 算法与状态机下沉至 Rust 内核，各端仅需极薄原生壳。
2. **极致的内存与延迟**：系统词库编译为静态内存布局 `.zdict` v1 二进制文件，通过只读 `mmap` 加载（冷启动 `< 3ms`，iOS Extension `< 48MB` 限制亦可轻松满足，Windows 多进程共享物理页）。
3. **绝对并发与内存安全**：所有外部 FFI 边界用 `std::panic::catch_unwind` 包裹；热路径响应通过 per-session arena 返回生命周期稳定的 C 指针，无每键 `malloc/free` 碎片。

---

## 2. 二进制系统词库格式（`.zdict` v1）

`.zdict` 文件设计为小端序（Little-Endian）、对齐良好、支持零反序列化直接 `mmap` 检索：

```
+---------------------------------------------------------------+
| Header (64 bytes):                                            |
|   magic[8] = "ZHDICT01"                                       |
|   version: u32 = 1                                            |
|   flags: u32                                                  |
|   entry_count: u32                                            |
|   bigram_count: u32                                           |
|   initials_bucket_count: u32                                  |
|   s2t_char_count: u32                                         |
|   s2t_phrase_count: u32                                       |
|   crc32: u32 (covers payload after header)                    |
|   section offsets & byte lengths                              |
+---------------------------------------------------------------+
| Section 1: Single-Syllable Direct Offset Table ([u32; 512])   |
|   O(1) lookup for single-syllable entries (start, count)      |
+---------------------------------------------------------------+
| Section 2: Multi-Syllable Index                               |
|   Sorted by (first_syllable: u16, syl_len: u8, syl_hash: u32) |
|   -> (entry_start: u32, entry_count: u16)                     |
+---------------------------------------------------------------+
| Section 3: Entries Pool (Packed Fixed Header + UTF-8 Slice)   |
|   (text_offset: u32, text_len: u16, unigram_q8: i16,          |
|    syl_seq_offset: u32, syl_len: u8, flags: u8)               |
+---------------------------------------------------------------+
| Section 4: Initials Abbreviation Index                        |
|   Sorted (packed_initials: u64, entry_id: u32, weight_q8: i16)|
|   Up to 8 initials packed (5 bits/letter), top-K capped       |
+---------------------------------------------------------------+
| Section 5: Bigram Table                                       |
|   Sorted (prev_word_hash: u32, curr_word_hash: u32) -> i16    |
+---------------------------------------------------------------+
| Section 6: OpenCC s2t Char Map + Phrase Map + String Pool     |
+---------------------------------------------------------------+
```

- **单字/多音节词检索**：单音节查直接偏移表 $O(1)$；多音节先对完整音节序列哈希二分 $O(\log K)$ 命中精确词条。
- **简拼检索**：将声母字母打包为 64-bit 整数二分检索，命中高词频词组。
- **字符串去重存储**：所有词文本与音节数组紧凑存放在 UTF-8/u16 连续池中，`mmap` 后零堆分配。

---

## 3. 整句解码数学模型（DAG + Beam-Search Viterbi）

给定未锁定拼音串 $S$：
1. **构图（`zhuo-pinyin`）**：生成字符偏移有向无环图 $G=(V,E)$。边 $e=(i, j, \sigma, m)$ 表示子串 $S[i..j]$ 匹配音节 $\sigma$，匹配类型 $m \in \{\text{Exact}, \text{Fuzzy}, \text{Abbrev}, \text{Prefix}, \text{Typo}\}$。支持用户显式 `'` 分隔符。
   - **未完成音节补全**：位于末尾的拼音片段按前缀补全推导更长音节（`zhongg` → `zhong`+`guo`，`gongne` → `gong`+`neng`）。末尾的独立鼻音音节（`gongn`、`gongm`）虽然本身是合法音节（嗯/呣），实际输入中几乎总是下一音节的起点，因此同样生成补全边；否则 `gongn` 无法到达串尾，会被“智能纠错”整体改写为 `gong` 并给候选打上「纠错」标记。
   - 补全只作用于串尾，且整串输入本身就是音节时（`ji`）不做延伸；末尾重复按键（`tiann`、`enn`）视为粘连误触，仍交给纠错恢复。
2. **格子扩展（`LatticeDecoder`）**：从每个起点字节偏移 $u$ 枚举 1 到 6 个音节路径段，向系统词典、用户词典、自定义短语查询候选词 $w$。
3. **转移评分**：
   $$\text{Score}(w_t \mid w_{t-1}) = \text{Unigram}(w_t) + \lambda_{\text{bi}} \cdot \text{Bigram}(w_{t-1}, w_t) + \text{UserBoost}(w_t) - \text{SegmentPenalty} - \text{MatchPenalty}(m)$$
   - `SegmentPenalty` 鼓励长词合并（减少单字切分碎裂），使“今天天气真不错”优先于单字拼接。
   - `MatchPenalty` 对模糊音、简拼、不完整前缀施加适当惩罚，保证全拼精确匹配始终占优；把已经完整的音节再补成更长音节（`fan|ti` → `fan|tie`）只是猜测，惩罚更高，仍不得盖过输入的字面读法。
4. **Beam Pruning**：每个字节节点仅保留 Top `BEAM=8` 最优状态，整体复杂度接近输入长度的线性级（$O(N \cdot \text{BEAM})$），实测 20 音节整句解码 `< 300 µs`。

---

## 4. 用户自学习词库（WAL + Snapshot）

商业输入法常因多进程锁或异常退出损坏 SQLite 词库。ZhuoInput 采用纯 Rust **只追加预写日志（`user_lexicon.wal`）+ 原子快照（`user_lexicon.zusr`）**：
- 每次提交上屏只向内存哈希表更新计数与最近时间戳，并向 `.wal` 追加一条带 `CRC32` 的二进制记录（微秒级完成）。
- 启动时加载快照并重放 `.wal`，单条 CRC 校验失败仅截断损坏尾部，永不丢库。
- 当 `.wal` 超过阈值（如 2,000 条）或会话退场/退出时原子写入 `.zusr.tmp` 并 `rename` 替换。
- 支持 **Tombstone（墓碑屏蔽）**：当用户在候选栏按 `Ctrl/Cmd+Backspace` 删除误选词或系统生僻词时，写入删除标记并在解码阶段过滤。

---

## 5. 跨端零分配 C-ABI 协议（`zhuo_ffi.h`）

热路径函数：
```c
bool zhuo_session_process_key(
    ZhuoSession* session,
    const ZhuoKeyEvent* event,
    ZhuoKeyResult* out_result
);
```
- **Platform-agnostic `ZhuoKeyEvent`**：包含 `kind`（KeyDown / KeyUp / FlagsChanged）、归一化 `key_code`、ASCII `unicode`（0 表示非字符控制键）、`modifiers` 位掩码（Shift/Ctrl/Alt/Meta/CapsLock）、当前本地时间戳 `timestamp_ms`（供 `sj`/`rq`/`xq` 宏使用）。
- **Zero-alloc `ZhuoKeyResult`**：指针指向 `ZhuoSession` 内部连续 arena，有效期持续到下一次调用该 session。专门暴露 `preedit_caret_utf16`（macOS `IMKTextInput`、Windows `TSF`、HarmonyOS `IMEKit` 均使用 UTF-16 光标索引，在 Rust 内核一次性算好，彻底避免 Emoji/代理对或 CJK+ASCII 混排光标错位）。

use memmap2::Mmap;
use rustc_hash::{FxHashMap, FxHashSet};
use serde::{Deserialize, Serialize};
use std::borrow::Cow;
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs::{self, File};
use std::io::{BufRead, BufReader, BufWriter, Write};
use std::path::{Path, PathBuf};
use std::time::{Instant, SystemTime, UNIX_EPOCH};
use zhuo_core::{
    from_mobile_keycode, CandidateSource, EngineConfig, KeyEvent, KeyEventKind, LatticeDecoder,
    Modifiers, ZhuoEngineCore,
};
use zhuo_dict::{
    hash_str, parse_bigrams, parse_rime_yaml, parse_s2t_chars, parse_s2t_phrases,
    parse_scel_bytes, parse_sogou_userdict_words, parse_tsv_entries, DictBuilder, RawWordEntry,
    SystemDict, UserLexicon, DEFAULT_MAX_CHARS, DEFAULT_MIN_CHARS,
};
use zhuo_handwriting::{
    generate_ascii_and_punct_templates, parse_animcjk_jsonl, parse_makemeahanzi_jsonl,
    HandwritingBuilder, HandwritingEngine, HandwritingModel, RecognizeOptions, Stroke,
    FLAG_SIMPLIFIED, FLAG_TRADITIONAL,
};
use zhuo_pinyin::{export_shuangpin_layouts, lookup_syllable, SyllableId};

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    if args.is_empty() {
        print_usage();
        std::process::exit(1);
    }

    match args[0].as_str() {
        "build-dict" => cmd_build_dict(&args[1..]),
        "build-bigrams" => cmd_build_bigrams(&args[1..]),
        "build-handwriting" => cmd_build_handwriting(&args[1..]),
        "eval-handwriting" => cmd_eval_handwriting(&args[1..]),
        "import-scel" => cmd_import_scel(&args[1..]),
        "import-sogou-udict" => cmd_import_sogou_udict(&args[1..]),
        "export-shuangpin-json" => cmd_export_shuangpin_json(&args[1..]),
        "query" => cmd_query(&args[1..]),
        "eval" => cmd_eval(&args[1..]),
        "bench-ios" => cmd_bench_ios(&args[1..]),
        _ => {
            print_usage();
            std::process::exit(1);
        }
    }
}

fn print_usage() {
    eprintln!("Usage:");
    eprintln!("  zhuo-cli build-dict --out <system.zdict> [--rime <file> ...] [--tsv <file> ...] [--corpus-unigrams <file> ...] [--bigrams <file> ...] [--s2t-chars <file> ...] [--s2t-phrases <file> ...]");
    eprintln!("  zhuo-cli build-bigrams --dict <system.zdict> --corpus <file[:weight]> [--corpus <file[:weight]> ...] --out <bigrams.tsv> [--out-unigrams <unigrams.tsv>] [--top <n>] [--min-count <n>]");
    eprintln!("  zhuo-cli build-handwriting --out <handwriting.zhand> [--makemeahanzi <file>] [--animcjk-hans <file>] [--animcjk-hant <file>] [--dict <system.zdict>] [--rime-8105 <file>] [--opencc-chars <file>] [--bigrams <file>] [--no-ascii]");
    eprintln!("  zhuo-cli eval-handwriting --model <handwriting.zhand> [--raw <makemeahanzi_graphics.txt>]");
    eprintln!("  zhuo-cli import-scel <input.scel> [--out-tsv <out.tsv>] [--user-lexicon <dir>]");
    eprintln!("  zhuo-cli import-sogou-udict <input.bin> --dict <system.zdict> [--out-tsv <out.tsv>] [--user-lexicon <dir>] [--min-chars <n>] [--max-chars <n>] [--weight <n>]");
    eprintln!("  zhuo-cli export-shuangpin-json [--out <out.json>]");
    eprintln!("  zhuo-cli query --dict <system.zdict> [--user-lexicon <dir>] <pinyin>");
    eprintln!("  zhuo-cli eval --dict <system.zdict> [--corpus <file> ...] [--json <out.json>] [--max-misses <n>] [--quiet-misses]");
    eprintln!("  zhuo-cli bench-ios [--dict <system.zdict>] [--handwriting <handwriting.zhand>]");
}

fn parse_corpus_unigrams(text: &str) -> Vec<(String, f64)> {
    let mut out = Vec::new();
    for line in text.lines() {
        let s = line.trim();
        if s.is_empty() || s.starts_with('#') {
            continue;
        }
        let mut parts = s.split('\t');
        let Some(word) = parts.next() else {
            continue;
        };
        let Some(wt_str) = parts.next() else {
            continue;
        };
        if let Ok(wt) = wt_str.trim().parse::<f64>() {
            if !word.is_empty() && wt.is_finite() && wt > 0.0 {
                out.push((word.to_string(), wt));
            }
        }
    }
    out
}

fn strip_pinyin_tone(tok: &str) -> String {
    let mut out = String::with_capacity(tok.len());
    for ch in tok.chars() {
        let mapped = match ch {
            'ā' | 'á' | 'ǎ' | 'à' => 'a',
            'ē' | 'é' | 'ě' | 'è' => 'e',
            'ī' | 'í' | 'ǐ' | 'ì' => 'i',
            'ō' | 'ó' | 'ǒ' | 'ò' => 'o',
            'ū' | 'ú' | 'ǔ' | 'ù' => 'u',
            'ǖ' | 'ǘ' | 'ǚ' | 'ǜ' | 'ü' => 'v',
            'ń' | 'ň' | 'ǹ' => 'n',
            'ḿ' => 'm',
            _ => ch,
        };
        out.push(mapped);
    }
    if out.len() >= 2 && matches!(out.as_bytes()[0], b'j' | b'q' | b'x' | b'y') && out.as_bytes()[1] == b'v' {
        unsafe {
            out.as_bytes_mut()[1] = b'u';
        }
    }
    out
}

fn load_wanxiang_dicts(
    dir: &Path,
    valid_8105: &FxHashSet<(char, SyllableId)>,
) -> (Vec<RawWordEntry>, FxHashMap<String, f64>) {
    let mut summed: FxHashMap<(String, Vec<SyllableId>), f64> = FxHashMap::default();
    let mut unigram_weights: FxHashMap<String, f64> = FxHashMap::default();

    // Per-file (min_chars, max_chars, min_wt) rules for Wanxiang supplementary dictionaries:
    // - `zi`/`duoyin`: single characters and polyphonic phrases
    // - `jichu`: high-frequency 2/3/4-char modern vocabulary (keeps dictionary size & noise bounded)
    // - `mingren`/`yiren`: historical/modern public figures, entrepreneurs, authors, athletes,
    //   entertainers (3-5 char names included down to wt>=10; 2-char names require wt>=500 so rare
    //   2-char names do not pollute everyday 2-char words)
    struct WanxiangRule {
        min_chars: usize,
        max_chars: usize,
        min_wt: f64,
    }
    struct WanxiangFileSpec {
        file: &'static str,
        rules: &'static [WanxiangRule],
    }
    const SPECS: &[WanxiangFileSpec] = &[
        WanxiangFileSpec {
            file: "zi.dict.yaml",
            rules: &[WanxiangRule { min_chars: 1, max_chars: 1, min_wt: 1.0 }],
        },
        WanxiangFileSpec {
            file: "duoyin.dict.yaml",
            rules: &[WanxiangRule { min_chars: 1, max_chars: 8, min_wt: 1.0 }],
        },
        WanxiangFileSpec {
            file: "jichu.dict.yaml",
            rules: &[
                WanxiangRule { min_chars: 2, max_chars: 2, min_wt: 800.0 },
                WanxiangRule { min_chars: 3, max_chars: 3, min_wt: 800.0 },
                WanxiangRule { min_chars: 4, max_chars: 4, min_wt: 800.0 },
            ],
        },
        WanxiangFileSpec {
            file: "mingren.dict.yaml",
            rules: &[
                WanxiangRule { min_chars: 2, max_chars: 2, min_wt: 500.0 },
                WanxiangRule { min_chars: 3, max_chars: 5, min_wt: 10.0 },
            ],
        },
        WanxiangFileSpec {
            file: "yiren.dict.yaml",
            rules: &[
                WanxiangRule { min_chars: 2, max_chars: 2, min_wt: 500.0 },
                WanxiangRule { min_chars: 3, max_chars: 5, min_wt: 10.0 },
            ],
        },
    ];

    for spec in SPECS {
        let p = dir.join(spec.file);
        if !p.exists() {
            continue;
        }
        let text = fs::read_to_string(&p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let mut in_yaml = false;
        let mut seen_end = false;
        let mut loaded = 0usize;
        for (line_idx, raw_line) in text.lines().enumerate() {
            let line = raw_line.trim_end_matches(&['\r', '\n'][..]);
            let trimmed = line.trim();
            if trimmed.is_empty() || trimmed.starts_with('#') {
                continue;
            }
            if line_idx < 120 && !seen_end {
                if trimmed == "---" {
                    in_yaml = true;
                    continue;
                }
                if trimmed == "..." {
                    in_yaml = false;
                    seen_end = true;
                    continue;
                }
                if in_yaml {
                    continue;
                }
            }
            let mut cols = line.split('\t');
            let Some(word) = cols.next().map(str::trim) else {
                continue;
            };
            let Some(py_col) = cols.next().map(str::trim) else {
                continue;
            };
            let wt = cols
                .next()
                .and_then(|s| s.trim().parse::<f64>().ok())
                .unwrap_or(0.0);
            if word.is_empty() || py_col.is_empty() {
                continue;
            }
            let char_count = word.chars().count();
            let allowed = spec
                .rules
                .iter()
                .any(|r| (r.min_chars..=r.max_chars).contains(&char_count) && wt >= r.min_wt);
            if !allowed || !word.chars().all(is_cjk_ideograph) {
                continue;
            }
            let mut syls = Vec::with_capacity(char_count);
            let mut ok = true;
            for (ch, tok) in word.chars().zip(py_col.split_whitespace()) {
                let norm = strip_pinyin_tone(tok);
                let Some(sid) = lookup_syllable(&norm) else {
                    ok = false;
                    break;
                };
                if !valid_8105.is_empty() && !valid_8105.contains(&(ch, sid)) {
                    ok = false;
                    break;
                }
                syls.push(sid);
            }
            if !ok || syls.len() != char_count {
                continue;
            }
            loaded += 1;
            *summed.entry((word.to_string(), syls)).or_insert(0.0) += wt;
            *unigram_weights.entry(word.to_string()).or_insert(0.0) += wt;
        }
        println!(
            "[wanxiang] {} -> {} validated entries",
            p.display(),
            loaded
        );
    }

    let entries = summed
        .into_iter()
        .map(|((word, syllables), weight)| RawWordEntry {
            word,
            syllables,
            weight: weight.max(1.0),
        })
        .collect();
    (entries, unigram_weights)
}

fn cmd_build_dict(args: &[String]) {
    let mut out_path: Option<PathBuf> = None;
    let mut rime_files = Vec::new();
    let mut wanxiang_dirs = Vec::new();
    let mut tsv_files = Vec::new();
    let mut corpus_unigram_files = Vec::new();
    let mut bigram_files = Vec::new();
    let mut s2t_char_files = Vec::new();
    let mut s2t_phrase_files = Vec::new();

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--out" if i + 1 < args.len() => {
                out_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--rime" if i + 1 < args.len() => {
                rime_files.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--wanxiang-dir" if i + 1 < args.len() => {
                wanxiang_dirs.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--tsv" if i + 1 < args.len() => {
                tsv_files.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--corpus-unigrams" if i + 1 < args.len() => {
                corpus_unigram_files.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--bigrams" if i + 1 < args.len() => {
                bigram_files.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--s2t-chars" if i + 1 < args.len() => {
                s2t_char_files.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--s2t-phrases" if i + 1 < args.len() => {
                s2t_phrase_files.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            other => {
                eprintln!("Unknown argument: {other}");
                std::process::exit(1);
            }
        }
    }

    let out = out_path.expect("--out is required");
    let t0 = Instant::now();
    let mut builder = DictBuilder::new();
    let mut valid_8105: FxHashSet<(char, SyllableId)> = FxHashSet::default();

    for p in &rime_files {
        let text = fs::read_to_string(p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let entries = parse_rime_yaml(&text);
        if p.file_name().and_then(|s| s.to_str()) == Some("8105.dict.yaml") {
            for e in &entries {
                if e.syllables.len() == 1 && e.weight >= 20.0 {
                    if let Some(ch) = e.word.chars().next() {
                        valid_8105.insert((ch, e.syllables[0]));
                    }
                }
            }
        }
        println!("[build-dict] rime {} -> {} entries", p.display(), entries.len());
        builder.add_entries(entries);
    }

    for dir in &wanxiang_dirs {
        let (wx_entries, _) = load_wanxiang_dicts(dir, &valid_8105);
        builder.add_entries(wx_entries);
    }

    for p in &tsv_files {
        let text = fs::read_to_string(p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let entries = parse_tsv_entries(&text);
        println!("[build-dict] tsv {} -> {} curated entries", p.display(), entries.len());
        builder.add_curated_entries(entries);
    }

    for p in &corpus_unigram_files {
        let text = fs::read_to_string(p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let unigrams = parse_corpus_unigrams(&text);
        println!(
            "[build-dict] corpus unigrams {} -> {} words",
            p.display(),
            unigrams.len()
        );
        builder.add_corpus_unigrams(unigrams);
    }

    for p in &bigram_files {
        let text = fs::read_to_string(p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let bis = parse_bigrams(&text);
        println!("[build-dict] bigrams {} -> {} pairs", p.display(), bis.len());
        builder.add_bigrams(bis);
    }

    for p in &s2t_char_files {
        let text = fs::read_to_string(p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let chars = parse_s2t_chars(&text);
        println!("[build-dict] s2t chars {} -> {} pairs", p.display(), chars.len());
        builder.add_s2t_chars(chars);
    }

    for p in &s2t_phrase_files {
        let text = fs::read_to_string(p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let phrases = parse_s2t_phrases(&text);
        println!(
            "[build-dict] s2t phrases {} -> {} pairs",
            p.display(),
            phrases.len()
        );
        builder.add_s2t_phrases(phrases);
    }

    let dict = builder
        .write_to_file(&out)
        .unwrap_or_else(|e| panic!("write {}: {e}", out.display()));
    println!(
        "[build-dict] wrote {} entries, {} bigrams to {} in {:.2}s",
        dict.entry_count(),
        dict.bigram_count(),
        out.display(),
        t0.elapsed().as_secs_f64()
    );
}

/// Unigram quantization factor in `DictBuilder` (`ln(p) * 256.0`).
const UNIGRAM_Q8_PER_NAT: f64 = 256.0;
/// Interpolation weight of statistical bigram PMI relative to unigram Q8 log-probs.
const BIGRAM_LM_WEIGHT: f64 = 1.25;
/// Resulting Q8 multiplier applied to `PMI = ln(P(curr|prev) / P(curr))`.
const BIGRAM_PMI_SCALE_Q8: f64 = UNIGRAM_Q8_PER_NAT * BIGRAM_LM_WEIGHT;
/// Bayesian shrinkage prior preventing low-count pairs from receiving full PMI spikes.
const BIGRAM_COUNT_PRIOR: f64 = 12.0;
const BIGRAM_MAP_SOFT_CAP: usize = 25_000_000;
const TRIGRAM_MAP_SOFT_CAP: usize = 8_000_000;
/// Initial Pass-1 penalty applied to 1-char entries in `SegVocab` so `8105` marginal counts
/// do not split common 2-char words during initial corpus segmentation.
const PASS1_SINGLE_CHAR_PENALTY_Q8: i32 = 650;
/// Empirical corpus weight relative to balanced Wanxiang / system prior (`1 - alpha`).
const UNIGRAM_CORPUS_ALPHA_SINGLE: f64 = 0.50;
const UNIGRAM_CORPUS_ALPHA_MULTI: f64 = 0.65;
/// Only mine RimeGrammar 3-word combinations over words within `[-3200, 0]` log-prob.
const GRAM_TRIE_MIN_LOGP_Q8: i32 = -3200;

struct RimeGrammar {
    mmap: Mmap,
    da_offset: usize,
    da_size: usize,
}

impl RimeGrammar {
    fn open(path: &Path) -> Result<Self, String> {
        let f = File::open(path).map_err(|e| format!("open gram: {e}"))?;
        let mmap = unsafe { Mmap::map(&f).map_err(|e| format!("mmap gram: {e}"))? };
        if mmap.len() < 48 || !mmap.starts_with(b"Rime::Grammar/1.") {
            return Err("invalid Rime::Grammar header".to_string());
        }
        let da_size = u32::from_le_bytes([mmap[36], mmap[37], mmap[38], mmap[39]]) as usize;
        let off_ptr = i32::from_le_bytes([mmap[40], mmap[41], mmap[42], mmap[43]]);
        let da_offset = (40isize + off_ptr as isize) as usize;
        if da_offset + da_size * 4 > mmap.len() {
            return Err("truncated Rime::Grammar double array".to_string());
        }
        Ok(Self {
            mmap,
            da_offset,
            da_size,
        })
    }

    #[inline]
    fn da_unit(&self, pos: usize) -> u32 {
        let off = self.da_offset + pos * 4;
        u32::from_le_bytes([
            self.mmap[off],
            self.mmap[off + 1],
            self.mmap[off + 2],
            self.mmap[off + 3],
        ])
    }

    #[inline]
    fn step_gram(&self, node_pos: usize, b: u8) -> Option<usize> {
        let unit = self.da_unit(node_pos);
        let offset = ((unit >> 10) << ((unit & 0x200) >> 6)) as usize;
        let next_pos = node_pos ^ offset ^ (b as usize);
        if next_pos >= self.da_size {
            return None;
        }
        if (self.da_unit(next_pos) & 0x8000_00FF) != (b as u32) {
            return None;
        }
        Some(next_pos)
    }

    #[inline]
    fn leaf_nats(&self, node_pos: usize) -> Option<f64> {
        let unit = self.da_unit(node_pos);
        if ((unit >> 8) & 1) == 0 {
            return None;
        }
        let offset = ((unit >> 10) << ((unit & 0x200) >> 6)) as usize;
        let leaf_pos = node_pos ^ offset;
        if leaf_pos >= self.da_size {
            return None;
        }
        let raw_val = (self.da_unit(leaf_pos) & 0x7FFF_FFFF) as i32;
        Some((raw_val as f64) / 10000.0 - 14.0)
    }

    fn encode_into(text: &str, encode_buf: &mut Vec<u8>) {
        encode_buf.clear();
        for ch in text.chars() {
            let u = ch as u32;
            if u < 0x80 {
                encode_buf.push(if u == 0 { 0xE0 } else { u as u8 });
            } else if (0x4000..0xA000).contains(&u) {
                let hi = ((u >> 8) + 0x40) as u8;
                let lo = (u & 0xFF) as u8;
                if lo == 0 {
                    encode_buf.push(0xE1);
                    encode_buf.push(hi);
                } else {
                    encode_buf.push(hi);
                    encode_buf.push(lo);
                }
            } else {
                let n = if u < (1 << 7) {
                    1
                } else if u < (1 << 14) {
                    2
                } else if u < (1 << 21) {
                    3
                } else if u < (1 << 28) {
                    4
                } else {
                    5
                };
                encode_buf.push(0xE0 | n as u8);
                for k in (0..n).rev() {
                    encode_buf.push(0x80 | (((u >> (k * 7)) & 0x7F) as u8));
                }
            }
        }
    }

    fn query_nats(&self, text: &str, encode_buf: &mut Vec<u8>) -> Option<f64> {
        Self::encode_into(text, encode_buf);
        let mut node_pos = 0usize;
        for &b in encode_buf.iter() {
            node_pos = self.step_gram(node_pos, b)?;
        }
        self.leaf_nats(node_pos)
    }
}

struct GramTrieNode {
    children: Vec<(u8, u32)>,
    word_id: Option<u32>,
    min_chars: u8,
}

impl Default for GramTrieNode {
    fn default() -> Self {
        Self {
            children: Vec::new(),
            word_id: None,
            min_chars: u8::MAX,
        }
    }
}

fn build_gram_word_trie(vocab: &SegVocab) -> Vec<GramTrieNode> {
    let mut nodes = vec![GramTrieNode::default()];
    let mut enc = Vec::with_capacity(16);
    for (wid, word) in vocab.words.iter().enumerate() {
        let clen = vocab.char_lens[wid];
        if clen > 3 || vocab.is_reduplicated3[wid] || vocab.logp_q8[wid] < GRAM_TRIE_MIN_LOGP_Q8 {
            continue;
        }
        RimeGrammar::encode_into(word, &mut enc);
        let mut cur = 0usize;
        if clen < nodes[cur].min_chars {
            nodes[cur].min_chars = clen;
        }
        for &b in &enc {
            let next = if let Some(&(_, child_idx)) =
                nodes[cur].children.iter().find(|&&(cb, _)| cb == b)
            {
                child_idx as usize
            } else {
                let child_idx = nodes.len() as u32;
                nodes.push(GramTrieNode::default());
                nodes[cur].children.push((b, child_idx));
                child_idx as usize
            };
            cur = next;
            if clen < nodes[cur].min_chars {
                nodes[cur].min_chars = clen;
            }
        }
        nodes[cur].word_id = Some(wid as u32);
    }
    nodes
}

fn intersect_gram_word<F>(
    gram: &RimeGrammar,
    trie: &[GramTrieNode],
    trie_idx: usize,
    gram_pos: usize,
    max_rem_chars: u8,
    vocab_chars: &[u8],
    on_match: &mut F,
) where
    F: FnMut(u32, usize),
{
    let node = &trie[trie_idx];
    if node.min_chars > max_rem_chars {
        return;
    }
    if let Some(wid) = node.word_id {
        if vocab_chars[wid as usize] <= max_rem_chars {
            on_match(wid, gram_pos);
        }
    }
    for &(b, child_idx) in &node.children {
        if trie[child_idx as usize].min_chars > max_rem_chars {
            continue;
        }
        if let Some(next_gram) = gram.step_gram(gram_pos, b) {
            intersect_gram_word(
                gram,
                trie,
                child_idx as usize,
                next_gram,
                max_rem_chars,
                vocab_chars,
                on_match,
            );
        }
    }
}

#[derive(Deserialize)]
struct CorpusJsonRecord<'a> {
    #[serde(borrow)]
    text: Option<Cow<'a, str>>,
    #[serde(borrow)]
    completion: Option<Cow<'a, str>>,
}

#[derive(Default)]
struct TrieNode {
    children: Vec<(char, u32)>,
    word_id: Option<u32>,
}

struct SegVocab {
    words: Vec<String>,
    char_lens: Vec<u8>,
    sys_prior: Vec<f64>,
    logp_q8: Vec<i32>,
    first_char_wid: Vec<Option<u32>>,
    last_char_wid: Vec<Option<u32>>,
    is_reduplicated3: Vec<bool>,
    bos_id: u32,
    eos_id: u32,
    root_children: FxHashMap<char, u32>,
    nodes: Vec<TrieNode>,
}

fn is_cjk_ideograph(ch: char) -> bool {
    ('\u{4E00}'..='\u{9FFF}').contains(&ch)
}

fn build_seg_vocab_and_audit_hashes(dict: &SystemDict) -> SegVocab {
    let mut sum_prior_rel: FxHashMap<String, f64> = FxHashMap::default();
    let mut best_q8: FxHashMap<String, i16> = FxHashMap::default();
    let mut all_unique_words: HashSet<String> = HashSet::new();

    for eid in 0..dict.entry_count() {
        let Some(entry) = dict.get_entry(eid) else {
            continue;
        };
        all_unique_words.insert(entry.word.to_string());
        let char_count = entry.word.chars().count();
        if (1..=4).contains(&char_count) && entry.word.chars().all(is_cjk_ideograph) {
            let rel_w = (entry.unigram_q8 as f64 / UNIGRAM_Q8_PER_NAT).exp();
            *sum_prior_rel.entry(entry.word.to_string()).or_insert(0.0) += rel_w;
            best_q8
                .entry(entry.word.to_string())
                .and_modify(|cur| {
                    if entry.unigram_q8 > *cur {
                        *cur = entry.unigram_q8;
                    }
                })
                .or_insert(entry.unigram_q8);
        }
    }

    // Audit 32-bit FNV-1a hash collisions across all unique SystemDict words
    let mut hash_groups: FxHashMap<u32, Vec<&str>> = FxHashMap::default();
    for w in &all_unique_words {
        hash_groups.entry(hash_str(w)).or_default().push(w.as_str());
    }
    let collision_buckets = hash_groups.values().filter(|v| v.len() > 1).count();
    let extra_colliding_words: usize = hash_groups
        .values()
        .filter(|v| v.len() > 1)
        .map(|v| v.len() - 1)
        .sum();
    println!(
        "[build-bigrams] hash_str audit: {} unique words, {} collision buckets ({} extra words)",
        all_unique_words.len(),
        collision_buckets,
        extra_colliding_words
    );
    for group in hash_groups.values().filter(|v| v.len() > 1).take(5) {
        println!("  [hash collision sample] {:?}", group);
    }

    let z: f64 = best_q8
        .values()
        .map(|&q8| (q8 as f64 / UNIGRAM_Q8_PER_NAT).exp())
        .sum();
    let log_z = z.max(1.0).ln();

    let count = best_q8.len();
    let mut words = Vec::with_capacity(count);
    let mut char_lens = Vec::with_capacity(count);
    let mut sys_prior = Vec::with_capacity(count);
    let mut logp_q8 = Vec::with_capacity(count);
    let mut is_reduplicated3 = Vec::with_capacity(count);
    let mut root_children: FxHashMap<char, u32> = FxHashMap::default();
    let mut nodes: Vec<TrieNode> = Vec::with_capacity(count * 2);
    let mut single_char_wids: FxHashMap<char, u32> = FxHashMap::default();

    for (word, q8) in best_q8 {
        let wid = words.len() as u32;
        let clen = word.chars().count();
        let mut norm_logp = ((q8 as f64 / UNIGRAM_Q8_PER_NAT) - log_z) * UNIGRAM_Q8_PER_NAT;
        if clen == 1 {
            norm_logp -= PASS1_SINGLE_CHAR_PENALTY_Q8 as f64;
        }
        let redup = clen >= 3 && {
            let mut cs = word.chars();
            let first = cs.next();
            cs.all(|c| Some(c) == first)
        };
        let prior_w = sum_prior_rel.get(&word).copied().unwrap_or(1e-8);
        if clen == 1 {
            if let Some(ch) = word.chars().next() {
                single_char_wids.insert(ch, wid);
            }
        }
        words.push(word);
        char_lens.push(clen as u8);
        sys_prior.push(prior_w);
        logp_q8.push(norm_logp.round() as i32);
        is_reduplicated3.push(redup);

        let word_ref = &words[wid as usize];
        let mut chars = word_ref.chars();
        let Some(first) = chars.next() else {
            continue;
        };
        let mut cur_node = *root_children.entry(first).or_insert_with(|| {
            let idx = nodes.len() as u32;
            nodes.push(TrieNode::default());
            idx
        });
        for ch in chars {
            let next = if let Some(&existing) = nodes[cur_node as usize]
                .children
                .iter()
                .find(|&&(c, _)| c == ch)
                .map(|(_, idx)| idx)
            {
                existing
            } else {
                let idx = nodes.len() as u32;
                nodes.push(TrieNode::default());
                nodes[cur_node as usize].children.push((ch, idx));
                idx
            };
            cur_node = next;
        }
        nodes[cur_node as usize].word_id = Some(wid);
    }

    let mut first_char_wid = Vec::with_capacity(words.len());
    let mut last_char_wid = Vec::with_capacity(words.len());
    for word in &words {
        let fc = word.chars().next().and_then(|c| single_char_wids.get(&c).copied());
        let lc = word.chars().last().and_then(|c| single_char_wids.get(&c).copied());
        first_char_wid.push(fc);
        last_char_wid.push(lc);
    }

    let bos_id = words.len() as u32;
    let eos_id = bos_id + 1;
    SegVocab {
        words,
        char_lens,
        sys_prior,
        logp_q8,
        first_char_wid,
        last_char_wid,
        is_reduplicated3,
        bos_id,
        eos_id,
        root_children,
        nodes,
    }
}

struct SegScratch {
    chars: Vec<char>,
    dp_score: Vec<i32>,
    dp_prev: Vec<(usize, Option<u32>)>,
    tokens: Vec<Option<u32>>,
}

impl SegScratch {
    fn new() -> Self {
        Self {
            chars: Vec::with_capacity(256),
            dp_score: Vec::with_capacity(256),
            dp_prev: Vec::with_capacity(256),
            tokens: Vec::with_capacity(256),
        }
    }
}

struct PassCounts {
    unigram_counts: Vec<u64>,
    bigram_counts: FxHashMap<u64, u64>,
    trigram_counts: FxHashMap<u64, u64>,
    backoff_counts: FxHashMap<u64, u64>,
    wiki_unigram_counts: Vec<u64>,
    wiki_last_char_counts: Vec<u64>,
    wiki_first_char_counts: Vec<u64>,
    total_tokens: u64,
    wiki_tokens: u64,
    bos_total: u64,
    eos_total: u64,
}

impl PassCounts {
    fn new(vocab_len: usize) -> Self {
        Self {
            unigram_counts: vec![0u64; vocab_len],
            bigram_counts: FxHashMap::default(),
            trigram_counts: FxHashMap::default(),
            backoff_counts: FxHashMap::default(),
            wiki_unigram_counts: vec![0u64; vocab_len],
            wiki_last_char_counts: vec![0u64; vocab_len],
            wiki_first_char_counts: vec![0u64; vocab_len],
            total_tokens: 0,
            wiki_tokens: 0,
            bos_total: 0,
            eos_total: 0,
        }
    }
}

fn segment_and_count_clause(
    clause_chars: &[char],
    vocab: &SegVocab,
    scratch: &mut SegScratch,
    corpus_weight: u64,
    collect_bigrams: bool,
    counts: &mut PassCounts,
) {
    let m = clause_chars.len();
    if m < 2 {
        return;
    }
    scratch.dp_score.clear();
    scratch.dp_score.resize(m + 1, i32::MIN / 4);
    scratch.dp_prev.clear();
    scratch.dp_prev.resize(m + 1, (0, None));
    scratch.dp_score[0] = 0;

    for i in 0..m {
        let base = scratch.dp_score[i];
        if base <= i32::MIN / 8 {
            continue;
        }
        let Some(&first_node) = vocab.root_children.get(&clause_chars[i]) else {
            let fallback_score = base - 5000;
            if fallback_score > scratch.dp_score[i + 1] {
                scratch.dp_score[i + 1] = fallback_score;
                scratch.dp_prev[i + 1] = (i, None);
            }
            continue;
        };
        let mut node_idx = first_node;
        if let Some(wid) = vocab.nodes[node_idx as usize].word_id {
            let sc = base + vocab.logp_q8[wid as usize];
            if sc > scratch.dp_score[i + 1] {
                scratch.dp_score[i + 1] = sc;
                scratch.dp_prev[i + 1] = (i, Some(wid));
            }
        } else {
            let fallback_score = base - 5000;
            if fallback_score > scratch.dp_score[i + 1] {
                scratch.dp_score[i + 1] = fallback_score;
                scratch.dp_prev[i + 1] = (i, None);
            }
        }

        let max_end = (i + 4).min(m);
        for (j, &ch) in clause_chars.iter().enumerate().take(max_end).skip(i + 1) {
            let Some((_, next_idx)) = vocab.nodes[node_idx as usize]
                .children
                .iter()
                .copied()
                .find(|&(c, _)| c == ch)
            else {
                break;
            };
            node_idx = next_idx;
            if let Some(wid) = vocab.nodes[node_idx as usize].word_id {
                let sc = base + vocab.logp_q8[wid as usize];
                if sc > scratch.dp_score[j + 1] {
                    scratch.dp_score[j + 1] = sc;
                    scratch.dp_prev[j + 1] = (i, Some(wid));
                }
            }
        }
    }

    scratch.tokens.clear();
    let mut pos = m;
    while pos > 0 {
        let (prev_pos, wid) = scratch.dp_prev[pos];
        scratch.tokens.push(wid);
        pos = prev_pos;
    }
    scratch.tokens.reverse();

    let high_quality = corpus_weight >= 2;
    let mut prev2_id: Option<u32> = None;
    let mut prev_id: Option<u32> = None;
    let vocab_fits_21bit = vocab.words.len() < (1 << 21);
    for &opt_id in &scratch.tokens {
        if let Some(wid) = opt_id {
            let w_idx = wid as usize;
            counts.unigram_counts[w_idx] += corpus_weight;
            counts.total_tokens += corpus_weight;
            if collect_bigrams {
                if high_quality {
                    counts.wiki_unigram_counts[w_idx] += corpus_weight;
                    counts.wiki_tokens += corpus_weight;
                    if let Some(fc) = vocab.first_char_wid[w_idx] {
                        counts.wiki_first_char_counts[fc as usize] += corpus_weight;
                    }
                    if let Some(lc) = vocab.last_char_wid[w_idx] {
                        counts.wiki_last_char_counts[lc as usize] += corpus_weight;
                    }
                }
                if let Some(p) = prev_id {
                    let p_idx = p as usize;
                    if !vocab.is_reduplicated3[p_idx] && !vocab.is_reduplicated3[w_idx] {
                        let key = ((p as u64) << 32) | (wid as u64);
                        *counts.bigram_counts.entry(key).or_insert(0) += corpus_weight;
                        if vocab_fits_21bit {
                            if let Some(p2) = prev2_id {
                                let p2_idx = p2 as usize;
                                if vocab.char_lens[p2_idx] <= 2
                                    && vocab.char_lens[p_idx] <= 2
                                    && vocab.char_lens[p2_idx] + vocab.char_lens[p_idx] <= 4
                                    && !vocab.is_reduplicated3[p2_idx]
                                {
                                    let tkey = ((p2 as u64) << 42)
                                        | ((p as u64) << 21)
                                        | (wid as u64);
                                    *counts.trigram_counts.entry(tkey).or_insert(0) +=
                                        corpus_weight;
                                }
                            }
                        }
                        if high_quality {
                            if vocab.char_lens[p_idx] >= 2 {
                                if let Some(lc) = vocab.last_char_wid[p_idx] {
                                    let bkey = ((lc as u64) << 32) | (wid as u64);
                                    *counts.backoff_counts.entry(bkey).or_insert(0) += corpus_weight;
                                }
                            }
                            if vocab.char_lens[w_idx] >= 2 {
                                if let Some(fc) = vocab.first_char_wid[w_idx] {
                                    let bkey = ((p as u64) << 32) | (fc as u64);
                                    *counts.backoff_counts.entry(bkey).or_insert(0) += corpus_weight;
                                }
                            }
                        }
                    }
                }
            }
            prev2_id = prev_id;
            prev_id = Some(wid);
        } else {
            prev2_id = None;
            prev_id = None;
        }
    }

    if collect_bigrams && m >= 4 {
        if let Some(first_wid) = scratch.tokens.first().and_then(|o| *o) {
            if !vocab.is_reduplicated3[first_wid as usize] {
                let key = ((vocab.bos_id as u64) << 32) | (first_wid as u64);
                *counts.bigram_counts.entry(key).or_insert(0) += corpus_weight;
                counts.bos_total += corpus_weight;
            }
        }
        if let Some(last_wid) = scratch.tokens.last().and_then(|o| *o) {
            if !vocab.is_reduplicated3[last_wid as usize] {
                let key = ((last_wid as u64) << 32) | (vocab.eos_id as u64);
                *counts.bigram_counts.entry(key).or_insert(0) += corpus_weight;
                counts.eos_total += corpus_weight;
            }
        }
    }
}

fn process_cjk_text(
    text: &str,
    vocab: &SegVocab,
    scratch: &mut SegScratch,
    corpus_weight: u64,
    collect_bigrams: bool,
    counts: &mut PassCounts,
) {
    scratch.chars.clear();
    for ch in text.chars() {
        if is_cjk_ideograph(ch) {
            scratch.chars.push(ch);
        } else if ch == ' ' || ch == '\t' {
            // Strip inter-CJK whitespace (e.g. LCCC tokenized utterances) without breaking clauses
            continue;
        } else {
            if scratch.chars.len() >= 2 {
                let clause = std::mem::take(&mut scratch.chars);
                segment_and_count_clause(
                    &clause,
                    vocab,
                    scratch,
                    corpus_weight,
                    collect_bigrams,
                    counts,
                );
                scratch.chars = clause;
            }
            scratch.chars.clear();
        }
    }
    if scratch.chars.len() >= 2 {
        let clause = std::mem::take(&mut scratch.chars);
        segment_and_count_clause(
            &clause,
            vocab,
            scratch,
            corpus_weight,
            collect_bigrams,
            counts,
        );
        scratch.chars = clause;
    }
    scratch.chars.clear();

    if collect_bigrams && counts.bigram_counts.len() >= BIGRAM_MAP_SOFT_CAP {
        let before = counts.bigram_counts.len();
        let mut thresh = 3u64;
        while counts.bigram_counts.len() >= (BIGRAM_MAP_SOFT_CAP * 3) / 4 {
            counts.bigram_counts.retain(|_, c| *c >= thresh);
            thresh = thresh.saturating_mul(2);
        }
        println!(
            "[build-bigrams] pruned bigrams (min={}): {} -> {}",
            thresh / 2,
            before,
            counts.bigram_counts.len()
        );
    }
    if collect_bigrams && counts.trigram_counts.len() >= TRIGRAM_MAP_SOFT_CAP {
        let before = counts.trigram_counts.len();
        let mut thresh = 4u64;
        while counts.trigram_counts.len() >= (TRIGRAM_MAP_SOFT_CAP * 3) / 4 {
            counts.trigram_counts.retain(|_, c| *c >= thresh);
            thresh = thresh.saturating_mul(2);
        }
        println!(
            "[build-bigrams] pruned trigrams (min={}): {} -> {}",
            thresh / 2,
            before,
            counts.trigram_counts.len()
        );
    }
}

fn parse_corpus_spec(spec: &str) -> (PathBuf, u64) {
    if let Some((path, wt)) = spec.rsplit_once(':') {
        if !path.is_empty() {
            if let Ok(parsed) = wt.parse::<u64>() {
                if parsed >= 1 {
                    return (PathBuf::from(path), parsed);
                }
            }
        }
    }
    (PathBuf::from(spec), 1)
}

fn run_corpus_pass(
    corpus_specs: &[(PathBuf, u64)],
    vocab: &SegVocab,
    scratch: &mut SegScratch,
    collect_bigrams: bool,
    counts: &mut PassCounts,
) {
    let mut line = String::new();
    for (cpath, corpus_weight) in corpus_specs {
        let f = File::open(cpath).unwrap_or_else(|e| panic!("open {}: {e}", cpath.display()));
        let mut reader = BufReader::with_capacity(1024 * 1024, f);
        let mut lines_read = 0usize;
        loop {
            line.clear();
            let n = reader.read_line(&mut line).expect("read corpus line");
            if n == 0 {
                break;
            }
            lines_read += 1;
            let trimmed = line.trim();
            if trimmed.is_empty() {
                continue;
            }

            if trimmed.starts_with('[') {
                if let Ok(utterances) = serde_json::from_str::<Vec<String>>(trimmed) {
                    for u in &utterances {
                        process_cjk_text(
                            u,
                            vocab,
                            scratch,
                            *corpus_weight,
                            collect_bigrams,
                            counts,
                        );
                    }
                    continue;
                }
            } else if trimmed.starts_with('{') {
                if let Ok(rec) = serde_json::from_str::<CorpusJsonRecord<'_>>(trimmed) {
                    if let Some(t) = rec.text.as_deref().or(rec.completion.as_deref()) {
                        process_cjk_text(
                            t,
                            vocab,
                            scratch,
                            *corpus_weight,
                            collect_bigrams,
                            counts,
                        );
                        continue;
                    }
                }
            }

            process_cjk_text(
                trimmed,
                vocab,
                scratch,
                *corpus_weight,
                collect_bigrams,
                counts,
            );
        }
        println!(
            "[build-bigrams] {} {} (weight={}) -> {} lines, {} weighted tokens, {} bigrams",
            if collect_bigrams { "pass2" } else { "pass1" },
            cpath.display(),
            corpus_weight,
            lines_read,
            counts.total_tokens,
            counts.bigram_counts.len()
        );
    }
}

fn compute_blended_unigrams(
    vocab: &SegVocab,
    unigram_counts: &[u64],
    total_tokens: u64,
    wx_weights: Option<&FxHashMap<String, f64>>,
) -> Vec<f64> {
    let total_f = (total_tokens.max(1)) as f64;
    let mut n1 = 0u64;
    let mut n_multi = 0u64;
    let mut r1 = 0.0_f64;
    let mut r_multi = 0.0_f64;
    for (idx, (&cnt, &clen)) in unigram_counts.iter().zip(vocab.char_lens.iter()).enumerate() {
        let prior = wx_weights
            .and_then(|m| m.get(&vocab.words[idx]).copied())
            .unwrap_or_else(|| {
                if wx_weights.is_some() {
                    vocab.sys_prior[idx] * 0.1
                } else {
                    vocab.sys_prior[idx]
                }
            });
        if clen == 1 {
            n1 += cnt;
            r1 += prior;
        } else {
            n_multi += cnt;
            r_multi += prior;
        }
    }
    let frac1 = (n1 as f64) / total_f;
    let frac_multi = (n_multi as f64) / total_f;
    let r1_safe = r1.max(1e-12);
    let r_multi_safe = r_multi.max(1e-12);

    let mut probs = Vec::with_capacity(vocab.words.len());
    for (idx, (&cnt, &clen)) in unigram_counts.iter().zip(vocab.char_lens.iter()).enumerate() {
        let prior = wx_weights
            .and_then(|m| m.get(&vocab.words[idx]).copied())
            .unwrap_or_else(|| {
                if wx_weights.is_some() {
                    vocab.sys_prior[idx] * 0.1
                } else {
                    vocab.sys_prior[idx]
                }
            });
        let p_emp = (cnt as f64) / total_f;
        let p_prior = if clen == 1 {
            frac1 * (prior / r1_safe)
        } else {
            frac_multi * (prior / r_multi_safe)
        };
        let alpha = if clen == 1 {
            UNIGRAM_CORPUS_ALPHA_SINGLE
        } else {
            UNIGRAM_CORPUS_ALPHA_MULTI
        };
        let p_blend = alpha * p_emp + (1.0 - alpha) * p_prior;
        probs.push(p_blend.max(1e-12));
    }
    probs
}

fn cmd_build_bigrams(args: &[String]) {
    let mut dict_path: Option<PathBuf> = None;
    let mut corpus_specs: Vec<(PathBuf, u64)> = Vec::new();
    let mut out_path: Option<PathBuf> = None;
    let mut out_unigrams_path: Option<PathBuf> = None;
    let mut wanxiang_gram_path: Option<PathBuf> = None;
    let mut wanxiang_dir_path: Option<PathBuf> = None;
    let mut top_n: usize = 950_000;
    let mut min_count: u64 = 5;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--dict" if i + 1 < args.len() => {
                dict_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--corpus" if i + 1 < args.len() => {
                corpus_specs.push(parse_corpus_spec(&args[i + 1]));
                i += 2;
            }
            "--out" if i + 1 < args.len() => {
                out_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--out-unigrams" if i + 1 < args.len() => {
                out_unigrams_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--wanxiang-gram" if i + 1 < args.len() => {
                wanxiang_gram_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--wanxiang-dir" if i + 1 < args.len() => {
                wanxiang_dir_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--top" if i + 1 < args.len() => {
                top_n = args[i + 1].parse().expect("--top expects integer");
                i += 2;
            }
            "--min-count" if i + 1 < args.len() => {
                min_count = args[i + 1].parse().expect("--min-count expects integer");
                i += 2;
            }
            other => {
                eprintln!("Unknown build-bigrams argument: {other}");
                std::process::exit(1);
            }
        }
    }

    let dict_path = dict_path.expect("--dict is required");
    let out_path = out_path.expect("--out is required");
    if corpus_specs.is_empty() {
        eprintln!("At least one --corpus <file[:weight]> is required");
        std::process::exit(1);
    }

    let wx_weights = wanxiang_dir_path.as_deref().map(|dir| {
        let empty_filter = FxHashSet::default();
        let (_, weights) = load_wanxiang_dicts(dir, &empty_filter);
        println!("[build-bigrams] loaded {} balanced wanxiang unigram weights", weights.len());
        weights
    });

    let gram = wanxiang_gram_path.as_deref().map(|p| {
        let g = RimeGrammar::open(p).unwrap_or_else(|e| panic!("open {}: {e}", p.display()));
        println!("[build-bigrams] loaded Rime::Grammar {} ({} units)", p.display(), g.da_size);
        g
    });

    let t0 = Instant::now();
    let dict = SystemDict::open_mmap(&dict_path).expect("open system dict");
    let mut vocab = build_seg_vocab_and_audit_hashes(&dict);
    println!(
        "[build-bigrams] segmentation vocab: {} CJK words (1..=4 chars) in {:.2}s",
        vocab.words.len(),
        t0.elapsed().as_secs_f64()
    );

    let mut scratch = SegScratch::new();
    let mut pass1_counts = PassCounts::new(vocab.words.len());
    run_corpus_pass(&corpus_specs, &vocab, &mut scratch, false, &mut pass1_counts);

    let pass1_probs = compute_blended_unigrams(
        &vocab,
        &pass1_counts.unigram_counts,
        pass1_counts.total_tokens,
        wx_weights.as_ref(),
    );
    let max_p1 = pass1_probs.iter().copied().fold(1e-12_f64, f64::max);
    for (idx, p) in pass1_probs.iter().enumerate() {
        vocab.logp_q8[idx] = ((p / max_p1).ln() * UNIGRAM_Q8_PER_NAT).round() as i32;
    }

    let mut pass2_counts = PassCounts::new(vocab.words.len());
    run_corpus_pass(&corpus_specs, &vocab, &mut scratch, true, &mut pass2_counts);

    if let Some(unigrams_path) = out_unigrams_path {
        let final_probs = compute_blended_unigrams(
            &vocab,
            &pass2_counts.unigram_counts,
            pass2_counts.total_tokens,
            wx_weights.as_ref(),
        );
        if let Some(parent) = unigrams_path.parent() {
            fs::create_dir_all(parent).expect("create unigrams output parent");
        }
        let tmp_uni = unigrams_path.with_extension("tsv.tmp");
        {
            let f = File::create(&tmp_uni).expect("create unigrams output");
            let mut w = BufWriter::with_capacity(1024 * 1024, f);
            writeln!(w, "# ZhuoInput corpus-calibrated unigrams (word<TAB>weight)").unwrap();
            for (idx, word) in vocab.words.iter().enumerate() {
                let wt = (final_probs[idx] * 1e9).round().max(1.0);
                writeln!(w, "{word}\t{wt:.0}").unwrap();
            }
            w.flush().unwrap();
        }
        fs::rename(&tmp_uni, &unigrams_path).expect("rename unigrams output");
        println!(
            "[build-bigrams] wrote {} calibrated unigrams to {}",
            vocab.words.len(),
            unigrams_path.display()
        );
    }

    let total_f = (pass2_counts.total_tokens.max(1)) as f64;
    let mut word_keys: FxHashSet<u64> = FxHashSet::default();
    let mut one_word_map: FxHashMap<u64, (f64, i16)> = FxHashMap::default();
    let mut two_word_map: FxHashMap<u64, (f64, i16)> = FxHashMap::default();
    let mut eos_penalties: Vec<(f64, u32, u32, i16)> = Vec::new();
    let mut enc_buf = Vec::with_capacity(32);
    let mut query_buf = String::with_capacity(32);

    // 1. Word-level 1-word PMI bigrams (positive collocations + strong negative EOS penalties)
    for (&key, &cnt) in &pass2_counts.bigram_counts {
        if cnt < min_count {
            continue;
        }
        let prev_id = (key >> 32) as u32;
        let curr_id = (key & 0xFFFF_FFFF) as u32;
        let c_prev = if prev_id == vocab.bos_id {
            pass2_counts.bos_total as f64
        } else {
            pass2_counts.unigram_counts[prev_id as usize] as f64
        };
        let c_curr = if curr_id == vocab.eos_id {
            pass2_counts.eos_total as f64
        } else {
            pass2_counts.unigram_counts[curr_id as usize] as f64
        };
        if c_prev <= 0.0 || c_curr <= 0.0 {
            continue;
        }
        let c_pair = cnt as f64;
        let pmi = ((c_pair * total_f) / (c_prev * c_curr)).ln();

        // Strong negative EOS suppression for clause-openers like 把/被/将/和/与/向/从
        if curr_id == vocab.eos_id && prev_id != vocab.bos_id {
            if c_prev >= 2000.0 && pmi < -1.5 {
                let pen = (UNIGRAM_Q8_PER_NAT * 0.65 * pmi)
                    .round()
                    .clamp(-1200.0, 0.0) as i16;
                if pen <= -220 {
                    eos_penalties.push((c_prev * (-pmi) * 0.1, prev_id, curr_id, pen));
                }
            }
            continue;
        }

        // Only use RimeGrammar as a gentle tie-breaker when corpus PMI is already positive
        // (RimeGrammar stores joint log-probs, so adding it to negative-PMI pairs double-counts unigrams).
        let mut gram_boost_nats = 0.0_f64;
        if pmi > 0.15 {
            if let Some(ref g) = gram {
                if prev_id != vocab.bos_id && curr_id != vocab.eos_id {
                    query_buf.clear();
                    query_buf.push_str(&vocab.words[prev_id as usize]);
                    query_buf.push_str(&vocab.words[curr_id as usize]);
                    if query_buf.chars().count() <= 6 {
                        if let Some(nats) = g.query_nats(&query_buf, &mut enc_buf) {
                            let baseline =
                                -3.5 + 3.4 * ((query_buf.chars().count() as f64) - 2.0);
                            let net = nats - baseline;
                            if net > 0.5 {
                                gram_boost_nats = (0.12 * net).min(0.8);
                            }
                        }
                    }
                }
            }
        }

        let eff_pmi = pmi + gram_boost_nats;
        if eff_pmi <= 0.0 {
            continue;
        }
        let shrinkage = c_pair / (c_pair + BIGRAM_COUNT_PRIOR);
        let bonus = (BIGRAM_PMI_SCALE_Q8 * eff_pmi * shrinkage)
            .round()
            .clamp(1.0, i16::MAX as f64) as i16;
        let rank_score = c_pair * eff_pmi;
        word_keys.insert(key);
        one_word_map.insert(key, (rank_score, bonus));
    }

    // 2. Two-word left-context conditional lift (`2:prev2|prev1 -> curr`)
    let two_min_count = min_count.max(6);
    for (&tkey, &cnt3) in &pass2_counts.trigram_counts {
        if cnt3 < two_min_count {
            continue;
        }
        let p2 = ((tkey >> 42) & 0x1F_FFFF) as u32;
        let p1 = ((tkey >> 21) & 0x1F_FFFF) as u32;
        let curr = (tkey & 0x1F_FFFF) as u32;
        let c_p1 = pass2_counts.unigram_counts[p1 as usize] as f64;
        let c_p2_p1 = pass2_counts
            .bigram_counts
            .get(&(((p2 as u64) << 32) | (p1 as u64)))
            .copied()
            .unwrap_or(0) as f64;
        let c_p1_curr = pass2_counts
            .bigram_counts
            .get(&(((p1 as u64) << 32) | (curr as u64)))
            .copied()
            .unwrap_or(0) as f64;
        if c_p1 <= 0.0 || c_p2_p1 < 10.0 {
            continue;
        }
        let base_p = (c_p1_curr + 2.0) / (c_p1 + 200.0);
        let ctx_p = (cnt3 as f64) / (c_p2_p1 + 30.0);
        let mut lift = (ctx_p / base_p).ln();
        if let Some(ref g) = gram {
            query_buf.clear();
            query_buf.push_str(&vocab.words[p2 as usize]);
            query_buf.push_str(&vocab.words[p1 as usize]);
            query_buf.push_str(&vocab.words[curr as usize]);
            if query_buf.chars().count() <= 6 {
                if let Some(nats) = g.query_nats(&query_buf, &mut enc_buf) {
                    if nats > -3.0 {
                        lift += 0.18 * (nats + 3.0).min(8.0);
                    }
                }
            }
        }
        if lift <= 0.35 {
            continue;
        }
        let shrink = (cnt3 as f64) / ((cnt3 as f64) + BIGRAM_COUNT_PRIOR);
        let bonus = (UNIGRAM_Q8_PER_NAT * 0.85 * lift * shrink)
            .round()
            .clamp(120.0, 1400.0) as i16;
        let rank_score = (cnt3 as f64) * lift * 1.4;
        two_word_map.insert(tkey, (rank_score, bonus));
    }

    // 2b. Simultaneous Rime::Grammar/1.0 DoubleArray x GramWordTrie mining for 3-word context lift
    // (only stores conditional 3-word interaction lift `net3 - 0.65*net12 - 0.65*net23` so common
    // unigrams cannot double-count into 1-word transitions).
    if let Some(ref g) = gram {
        let g_t0 = Instant::now();
        let trie = build_gram_word_trie(&vocab);
        let mut first_states: Vec<(u32, usize)> = Vec::with_capacity(100_000);
        intersect_gram_word(g, &trie, 0, 0, 2, &vocab.char_lens, &mut |w1, gpos1| {
            first_states.push((w1, gpos1));
        });

        let mut gram_net2: FxHashMap<u64, f64> = FxHashMap::default();
        let mut second_states: Vec<(u32, u32, usize)> = Vec::with_capacity(120_000);
        for &(w1, gpos1) in &first_states {
            let c1 = vocab.char_lens[w1 as usize];
            let max_rem2 = 4u8.saturating_sub(c1);
            if max_rem2 == 0 {
                continue;
            }
            intersect_gram_word(g, &trie, 0, gpos1, max_rem2, &vocab.char_lens, &mut |w2, gpos2| {
                let c2 = vocab.char_lens[w2 as usize];
                let total_c = c1 + c2;
                if let Some(nats) = g.leaf_nats(gpos2) {
                    let baseline = -3.5 + 3.4 * ((total_c as f64) - 2.0);
                    let net_nats = nats - baseline;
                    if net_nats > 0.0 {
                        let key2 = ((w1 as u64) << 32) | (w2 as u64);
                        gram_net2.insert(key2, net_nats);
                    }
                }
                if c1 <= 2 && c2 <= 2 && total_c <= 4 {
                    second_states.push((w1, w2, gpos2));
                }
            });
        }

        let vocab_fits_21bit = vocab.words.len() < (1 << 21);
        let mut g3_hits = 0usize;
        if vocab_fits_21bit {
            for &(w1, w2, gpos2) in &second_states {
                let prefix_chars = vocab.char_lens[w1 as usize] + vocab.char_lens[w2 as usize];
                let max_rem3 = 6u8.saturating_sub(prefix_chars);
                if max_rem3 == 0 {
                    continue;
                }
                intersect_gram_word(g, &trie, 0, gpos2, max_rem3, &vocab.char_lens, &mut |w3, gpos3| {
                    let Some(nats3) = g.leaf_nats(gpos3) else {
                        return;
                    };
                    let total_c = prefix_chars + vocab.char_lens[w3 as usize];
                    let baseline = -3.5 + 3.4 * ((total_c as f64) - 2.0);
                    let net3 = nats3 - baseline;
                    let net12 = gram_net2
                        .get(&(((w1 as u64) << 32) | (w2 as u64)))
                        .copied()
                        .unwrap_or(0.0);
                    let net23 = gram_net2
                        .get(&(((w2 as u64) << 32) | (w3 as u64)))
                        .copied()
                        .unwrap_or(0.0);
                    let lift = net3 - 0.65 * net12.max(0.0) - 0.65 * net23.max(0.0);
                    if lift > 1.25 {
                        let g_bonus = (lift * 220.0).round().clamp(160.0, 1400.0) as i16;
                        let g_rank = lift * 4000.0;
                        let tkey = ((w1 as u64) << 42) | ((w2 as u64) << 21) | (w3 as u64);
                        two_word_map
                            .entry(tkey)
                            .and_modify(|cur| {
                                cur.0 += g_rank;
                                if g_bonus > cur.1 {
                                    cur.1 = g_bonus;
                                }
                            })
                            .or_insert((g_rank, g_bonus));
                        g3_hits += 1;
                    }
                });
            }
        }
        println!(
            "[build-bigrams] RimeGrammar trie-intersected {} w1 -> {} 3-word lift hits in {:.2}s",
            first_states.len(),
            g3_hits,
            g_t0.elapsed().as_secs_f64()
        );
    }

    let two_quota = top_n / 4;
    let one_quota = top_n.saturating_sub(two_quota);

    let mut one_scored: Vec<(f64, u32, u32, i16)> =
        Vec::with_capacity(one_word_map.len() + eos_penalties.len());
    for (rank, p, c, pen) in eos_penalties {
        one_scored.push((rank, p, c, pen));
    }
    for (key, (rank, bonus)) in one_word_map {
        one_scored.push((rank, (key >> 32) as u32, (key & 0xFFFF_FFFF) as u32, bonus));
    }

    let mut two_scored: Vec<(f64, u32, u32, u32, i16)> = Vec::with_capacity(two_word_map.len());
    for (tkey, (rank, bonus)) in two_word_map {
        let p2 = ((tkey >> 42) & 0x1F_FFFF) as u32;
        let p1 = ((tkey >> 21) & 0x1F_FFFF) as u32;
        let curr = (tkey & 0x1F_FFFF) as u32;
        two_scored.push((rank, p2, p1, curr, bonus));
    }

    // 3. Merge high-quality character-boundary backoff bigrams into one_scored when exact pair is absent
    let wiki_total_f = (pass2_counts.wiki_tokens.max(1)) as f64;
    let backoff_min_count = min_count.saturating_mul(2).max(10);
    for (&key, &cnt) in &pass2_counts.backoff_counts {
        if cnt < backoff_min_count || word_keys.contains(&key) {
            continue;
        }
        let prev_id = (key >> 32) as u32;
        let curr_id = (key & 0xFFFF_FFFF) as u32;
        let p_idx = prev_id as usize;
        let c_idx = curr_id as usize;
        let c_prev = if vocab.char_lens[p_idx] == 1 {
            pass2_counts.wiki_last_char_counts[p_idx].max(pass2_counts.wiki_unigram_counts[p_idx])
                as f64
        } else {
            pass2_counts.wiki_unigram_counts[p_idx] as f64
        };
        let c_curr = if vocab.char_lens[c_idx] == 1 {
            pass2_counts.wiki_first_char_counts[c_idx].max(pass2_counts.wiki_unigram_counts[c_idx])
                as f64
        } else {
            pass2_counts.wiki_unigram_counts[c_idx] as f64
        };
        if c_prev <= 0.0 || c_curr <= 0.0 {
            continue;
        }
        let c_pair = cnt as f64;
        let pmi = ((c_pair * wiki_total_f) / (c_prev * c_curr)).ln();
        if pmi <= 0.0 {
            continue;
        }
        let shrinkage = c_pair / (c_pair + BIGRAM_COUNT_PRIOR);
        let bonus = (BIGRAM_PMI_SCALE_Q8 * 0.65 * pmi * shrinkage)
            .round()
            .clamp(1.0, i16::MAX as f64) as i16;
        let rank_score = 0.65 * c_pair * pmi;
        one_scored.push((rank_score, prev_id, curr_id, bonus));
    }

    one_scored.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap_or(std::cmp::Ordering::Equal));
    two_scored.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap_or(std::cmp::Ordering::Equal));
    if two_scored.len() > two_quota {
        two_scored.truncate(two_quota);
    }
    let effective_one_quota = top_n.saturating_sub(two_scored.len()).max(one_quota).min(top_n);
    if one_scored.len() > effective_one_quota {
        one_scored.truncate(effective_one_quota);
    }

    if let Some(parent) = out_path.parent() {
        fs::create_dir_all(parent).expect("create bigrams output parent");
    }
    let token_str = |id: u32| -> &str {
        if id == vocab.bos_id {
            "^"
        } else if id == vocab.eos_id {
            "$"
        } else {
            vocab.words[id as usize].as_str()
        }
    };
    let tmp_out = out_path.with_extension("tsv.tmp");
    let written = one_scored.len() + two_scored.len();
    {
        let f = File::create(&tmp_out).expect("create bigrams output");
        let mut w = BufWriter::with_capacity(1024 * 1024, f);
        writeln!(w, "# ZhuoInput corpus PMI bigrams (prev<TAB>curr<TAB>bonus_q8)").unwrap();
        for &(_, prev_id, curr_id, bonus) in &one_scored {
            writeln!(w, "{}\t{}\t{}", token_str(prev_id), token_str(curr_id), bonus).unwrap();
        }
        for &(_, p2, p1, curr, bonus) in &two_scored {
            writeln!(
                w,
                "2:{}|{}\t{}\t{}",
                vocab.words[p2 as usize], vocab.words[p1 as usize], vocab.words[curr as usize], bonus
            )
            .unwrap();
        }
        w.flush().unwrap();
    }
    fs::rename(&tmp_out, &out_path).expect("rename bigrams output");

    println!(
        "[build-bigrams] wrote {} bigrams (1-word={}, 2-word={}) to {} in {:.2}s",
        written,
        one_scored.len(),
        two_scored.len(),
        out_path.display(),
        t0.elapsed().as_secs_f64()
    );
}

fn cmd_import_scel(args: &[String]) {
    let mut input: Option<PathBuf> = None;
    let mut out_tsv: Option<PathBuf> = None;
    let mut user_dir: Option<PathBuf> = None;
    let mut i = 0;
    while i < args.len() {
        let flag = args[i].as_str();
        let next = args.get(i + 1);
        match (flag, next) {
            ("--out-tsv", Some(v)) => {
                out_tsv = Some(PathBuf::from(v));
                i += 2;
            }
            ("--user-lexicon", Some(v)) => {
                user_dir = Some(PathBuf::from(v));
                i += 2;
            }
            (f, _) if f.starts_with("--") => {
                eprintln!("{f} requires a value");
                std::process::exit(1);
            }
            (f, _) => {
                input = Some(PathBuf::from(f));
                i += 1;
            }
        }
    }

    let input = input.expect("import-scel requires <input.scel>");
    let bytes = fs::read(&input).expect("failed to read .scel");
    let imported = parse_scel_bytes(&bytes).expect("failed to parse .scel");
    println!(
        "Title: {} | Category: {} | Entries: {}",
        imported.title,
        imported.category,
        imported.entries.len()
    );

    if let Some(path) = out_tsv {
        let mut out = String::new();
        for e in &imported.entries {
            let py: Vec<&str> = e.syllables.iter().map(|s| s.text()).collect();
            out.push_str(&format!("{}\t{}\t{}\n", e.word, py.join(" "), e.weight as u64));
        }
        fs::write(&path, out).expect("failed to write tsv");
    }

    if let Some(dir) = user_dir {
        let rows: Vec<(String, Vec<SyllableId>, u32)> = imported
            .entries
            .iter()
            .map(|e| (e.word.clone(), e.syllables.clone(), e.weight.round() as u32))
            .collect();
        let mut lex = UserLexicon::open_or_create(&dir).expect("open user lexicon");
        let imported_count = lex.import_entries(&rows, now_ms());
        lex.compact().expect("compact user lexicon");
        println!(
            "[import-scel] imported {imported_count} entries into {}",
            dir.display()
        );
    }
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn cmd_import_sogou_udict(args: &[String]) {
    let mut input: Option<PathBuf> = None;
    let mut dict_path: Option<PathBuf> = None;
    let mut out_tsv: Option<PathBuf> = None;
    let mut user_dir: Option<PathBuf> = None;
    let mut min_chars = DEFAULT_MIN_CHARS;
    let mut max_chars = DEFAULT_MAX_CHARS;
    let mut weight: u32 = 10;

    let mut i = 0;
    while i < args.len() {
        let flag = args[i].as_str();
        let next = args.get(i + 1);
        match (flag, next) {
            ("--dict", Some(v)) => {
                dict_path = Some(PathBuf::from(v));
                i += 2;
            }
            ("--out-tsv", Some(v)) => {
                out_tsv = Some(PathBuf::from(v));
                i += 2;
            }
            ("--user-lexicon", Some(v)) => {
                user_dir = Some(PathBuf::from(v));
                i += 2;
            }
            ("--min-chars", Some(v)) => {
                min_chars = v.parse().expect("--min-chars expects an integer");
                i += 2;
            }
            ("--max-chars", Some(v)) => {
                max_chars = v.parse().expect("--max-chars expects an integer");
                i += 2;
            }
            ("--weight", Some(v)) => {
                weight = v.parse().expect("--weight expects an integer");
                i += 2;
            }
            (f, _) if f.starts_with("--") => {
                eprintln!("{f} requires a value");
                std::process::exit(1);
            }
            (f, _) => {
                input = Some(PathBuf::from(f));
                i += 1;
            }
        }
    }

    let input = input.expect("import-sogou-udict requires <input.bin>");
    let dict_path = dict_path.expect("--dict <system.zdict> is required");
    let bytes = fs::read(&input).expect("failed to read Sogou user dictionary");
    let parsed = parse_sogou_userdict_words(&bytes, min_chars, max_chars)
        .expect("failed to parse Sogou user dictionary");
    let system = SystemDict::open_mmap(&dict_path).expect("open system dict");

    let (resolved, exact_hits) = resolve_word_pinyin(&system, &parsed.words);
    let mut rows: Vec<(String, Vec<SyllableId>, u32)> = Vec::with_capacity(parsed.words.len());
    let mut skipped = 0usize;
    for (word, syls) in parsed.words.iter().zip(resolved) {
        match syls {
            Some(s) if s.len() == word.chars().count() => rows.push((word.clone(), s, weight)),
            _ => skipped += 1,
        }
    }

    println!(
        "[import-sogou-udict] {} | source matches: {} | unique words: {} | exact pinyin: {} | segmented pinyin: {} | skipped: {}",
        parsed_file_label(&input),
        parsed.raw_matches,
        parsed.words.len(),
        exact_hits,
        rows.len().saturating_sub(exact_hits),
        skipped
    );

    if let Some(path) = out_tsv {
        let mut tsv = String::from("# ZhuoInput Sogou user dictionary dump (word\tpinyin\tweight)\n");
        for (word, syls, w) in &rows {
            let py: Vec<&str> = syls.iter().map(|s| s.text()).collect();
            tsv.push_str(&format!("{word}\t{}\t{w}\n", py.join(" ")));
        }
        fs::write(&path, tsv).expect("failed to write tsv");
        println!("[import-sogou-udict] wrote TSV to {}", path.display());
    }

    if let Some(dir) = user_dir {
        let mut lex = UserLexicon::open_or_create(&dir).expect("open user lexicon");
        let imported = lex.import_entries(&rows, now_ms());
        lex.compact().expect("compact user lexicon");
        println!(
            "[import-sogou-udict] imported {imported} entries into {}",
            dir.display()
        );
    }
}

fn parsed_file_label(path: &Path) -> String {
    path.file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("dictionary")
        .to_string()
}

const MAX_SEGMENT_CHARS: usize = 4;

/// Re-derive canonical pinyin for `words` from the system dictionary.
///
/// Whole-word hits win. Otherwise the word is segmented by longest match against
/// system words of 2..=`MAX_SEGMENT_CHARS` characters, and single characters
/// fall back to their most frequent reading. Returns per-word syllables plus the
/// number of whole-word hits.
fn resolve_word_pinyin(
    system: &SystemDict,
    words: &[String],
) -> (Vec<Option<Vec<SyllableId>>>, usize) {
    let wanted: HashSet<&str> = words.iter().map(String::as_str).collect();

    let mut exact: HashMap<String, (i16, Vec<SyllableId>)> = HashMap::new();
    for entry_id in 0..system.entry_count() {
        let Some(entry) = system.get_entry(entry_id) else {
            continue;
        };
        if !wanted.contains(entry.word) {
            continue;
        }
        let better = exact
            .get(entry.word)
            .is_none_or(|(q8, _)| entry.unigram_q8 > *q8);
        if better {
            exact.insert(entry.word.to_string(), (entry.unigram_q8, entry.syllables()));
        }
    }

    let unresolved: Vec<&String> = words
        .iter()
        .filter(|w| !exact.contains_key(w.as_str()))
        .collect();
    let mut segments: HashSet<String> = HashSet::new();
    let mut needed_chars: HashSet<char> = HashSet::new();
    for word in &unresolved {
        let chars: Vec<char> = word.chars().collect();
        needed_chars.extend(chars.iter().copied());
        for start in 0..chars.len() {
            for take in 2..=MAX_SEGMENT_CHARS.min(chars.len() - start) {
                segments.insert(chars[start..start + take].iter().collect());
            }
        }
    }

    let mut seg_map: HashMap<String, (i16, Vec<SyllableId>)> = HashMap::new();
    let mut char_map: HashMap<char, (i16, Vec<SyllableId>)> = HashMap::new();
    for entry_id in 0..system.entry_count() {
        let Some(entry) = system.get_entry(entry_id) else {
            continue;
        };
        let mut chars = entry.word.chars();
        let (Some(c), None) = (chars.next(), chars.next()) else {
            if segments.contains(entry.word) {
                let better = seg_map
                    .get(entry.word)
                    .is_none_or(|(q8, _)| entry.unigram_q8 > *q8);
                if better {
                    seg_map.insert(entry.word.to_string(), (entry.unigram_q8, entry.syllables()));
                }
            }
            continue;
        };
        if needed_chars.contains(&c) {
            let better = char_map.get(&c).is_none_or(|(q8, _)| entry.unigram_q8 > *q8);
            if better {
                char_map.insert(c, (entry.unigram_q8, entry.syllables()));
            }
        }
    }

    let mut out = Vec::with_capacity(words.len());
    let mut exact_hits = 0usize;
    for word in words {
        if let Some((_, syls)) = exact.get(word) {
            exact_hits += 1;
            out.push(Some(syls.clone()));
            continue;
        }
        let chars: Vec<char> = word.chars().collect();
        let mut syls: Vec<SyllableId> = Vec::with_capacity(chars.len());
        let mut idx = 0usize;
        let mut ok = true;
        while idx < chars.len() {
            let remaining = chars.len() - idx;
            let mut matched = false;
            for take in (2..=MAX_SEGMENT_CHARS.min(remaining)).rev() {
                let key: String = chars[idx..idx + take].iter().collect();
                if let Some((_, s)) = seg_map.get(&key) {
                    if s.len() == take {
                        syls.extend_from_slice(s);
                        idx += take;
                        matched = true;
                        break;
                    }
                }
            }
            if matched {
                continue;
            }
            match char_map.get(&chars[idx]) {
                Some((_, s)) if s.len() == 1 => {
                    syls.push(s[0]);
                    idx += 1;
                }
                _ => {
                    ok = false;
                    break;
                }
            }
        }
        out.push(if ok && !syls.is_empty() { Some(syls) } else { None });
    }
    (out, exact_hits)
}

fn cmd_query(args: &[String]) {
    let mut dict_path: Option<PathBuf> = None;
    let mut user_dir: Option<PathBuf> = None;
    let mut query = None;
    let mut i = 0;
    while i < args.len() {
        if args[i] == "--dict" && i + 1 < args.len() {
            dict_path = Some(PathBuf::from(&args[i + 1]));
            i += 2;
        } else if args[i] == "--user-lexicon" && i + 1 < args.len() {
            user_dir = Some(PathBuf::from(&args[i + 1]));
            i += 2;
        } else {
            query = Some(args[i].clone());
            i += 1;
        }
    }
    let dict = SystemDict::open_mmap(dict_path.expect("--dict required")).expect("open dict");
    let user = match user_dir {
        Some(dir) => UserLexicon::open_or_create(dir).expect("open user lexicon"),
        None => UserLexicon::in_memory(),
    };
    let cfg = EngineConfig::default();
    let q = query.expect("pinyin required");
    let out = LatticeDecoder::decode(&q, None, &dict, &user, &cfg, 1_764_050_000_000, 480, false);
    for (idx, c) in out.candidates.iter().take(10).enumerate() {
        println!("{}. {} [{}]", idx + 1, c.text, c.comment);
    }
}

#[derive(Serialize)]
struct EvalMissRecord {
    pinyin: String,
    expected: String,
    got: String,
    rank: Option<usize>,
}

#[derive(Serialize)]
struct EvalCorpusReport {
    corpus: String,
    cases: usize,
    keystrokes: usize,
    top1_hits: usize,
    top3_hits: usize,
    top5_hits: usize,
    top1_pct: f64,
    top3_pct: f64,
    top5_pct: f64,
    p50_us: f64,
    p95_us: f64,
    p99_us: f64,
    english_interference_empty_pct: f64,
    english_interference_200_pct: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    misses: Option<Vec<EvalMissRecord>>,
}

#[derive(Serialize)]
struct EvalJsonOutput {
    system_entries: u32,
    system_bigrams: u32,
    latency_methodology: &'static str,
    corpora: Vec<EvalCorpusReport>,
}

const COMMON_200_ENGLISH_WORDS: [&str; 200] = [
    "he", "me", "an", "in", "on", "we", "do", "go", "no", "so",
    "to", "by", "my", "up", "as", "at", "is", "it", "of", "or",
    "be", "if", "man", "men", "pan", "pen", "pin", "fan", "sun", "win",
    "wan", "can", "dan", "han", "lan", "min", "ran", "ren", "san", "sen",
    "tan", "ten", "wen", "yan", "ban", "bin", "bun", "din", "don", "dun",
    "fun", "gan", "gen", "gin", "gun", "hen", "jin", "ken", "kin", "len",
    "lin", "lun", "nan", "non", "nun", "pun", "run", "sin", "son", "tin",
    "ton", "van", "zen", "zone", "window", "windows", "hello", "world", "github", "python",
    "rust", "swift", "linux", "macos", "docker", "server", "client", "config", "debug", "build",
    "release", "version", "update", "status", "error", "index", "cache", "token", "query", "table",
    "field", "value", "input", "output", "format", "string", "number", "array", "object", "struct",
    "module", "import", "export", "commit", "branch", "merge", "issue", "review", "report", "memory",
    "thread", "async", "await", "stream", "buffer", "socket", "packet", "header", "footer", "button",
    "dialog", "screen", "cursor", "layout", "render", "widget", "theme", "color", "image", "audio",
    "video", "search", "filter", "sorted", "random", "secure", "policy", "access", "admin", "login",
    "logout", "signup", "profile", "option", "select", "delete", "create", "remove", "rename", "backup",
    "restore", "verify", "launch", "reboot", "desktop", "mobile", "tablet", "laptop", "kernel", "driver",
    "engine", "plugin", "script", "binary", "static", "shared", "global", "public", "private", "helper",
    "worker", "logger", "metric", "budget", "target", "device", "record", "result", "detail", "summary",
    "manual", "notice", "folder", "upload", "domain", "studio", "vscode", "xcode", "chrome", "safari",
];

fn percentile(sorted: &[f64], pct: usize) -> f64 {
    if sorted.is_empty() {
        return 0.0;
    }
    let idx = ((sorted.len().saturating_sub(1)) * pct) / 100;
    sorted[idx]
}

fn load_eval_cases(path: &Path) -> Vec<(String, String)> {
    let text = fs::read_to_string(path).unwrap_or_else(|e| {
        if path == Path::new("data/seed/golden_sentences.tsv") {
            fs::read_to_string(
                Path::new(env!("CARGO_MANIFEST_DIR")).join("../../data/seed/golden_sentences.tsv"),
            )
            .expect("missing golden corpus")
        } else {
            panic!("failed to read corpus {}: {e}", path.display());
        }
    });
    let mut cases = Vec::new();
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if let Some((py, exp)) = trimmed.split_once('\t') {
            let py = py.trim();
            let exp = exp.trim();
            if !py.is_empty() && !exp.is_empty() {
                cases.push((py.to_string(), exp.to_string()));
            }
        }
    }
    cases
}

fn cmd_eval(args: &[String]) {
    let mut dict_path: Option<PathBuf> = None;
    let mut corpus_paths: Vec<PathBuf> = Vec::new();
    let mut json_out: Option<PathBuf> = None;
    let mut max_misses: usize = 15;
    let mut quiet_misses = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--dict" if i + 1 < args.len() => {
                dict_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--corpus" if i + 1 < args.len() => {
                corpus_paths.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--json" if i + 1 < args.len() => {
                json_out = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--max-misses" if i + 1 < args.len() => {
                max_misses = args[i + 1].parse().expect("--max-misses expects integer");
                i += 2;
            }
            "--quiet-misses" => {
                quiet_misses = true;
                i += 1;
            }
            other => {
                eprintln!("Unknown eval argument: {other}");
                std::process::exit(1);
            }
        }
    }

    if corpus_paths.is_empty() {
        corpus_paths.push(PathBuf::from("data/seed/golden_sentences.tsv"));
    }

    let dpath = dict_path.expect("--dict required");
    let dict = SystemDict::open_mmap(&dpath).expect("open dict");
    let empty_user = UserLexicon::in_memory();
    let mut eng200_user = UserLexicon::in_memory();
    for (idx, word) in COMMON_200_ENGLISH_WORDS.iter().enumerate() {
        eng200_user.record_english_commit(word, 1_764_040_000_000 + (idx as u64) * 100);
    }
    let cfg = EngineConfig::default();

    println!("=== ZhuoInput Dictionary & Decoder Evaluation ===");
    println!("SystemDict entries : {}", dict.entry_count());
    println!("SystemDict bigrams : {}", dict.bigram_count());
    println!("Latency method     : keystroke-progressive (per-prefix decode)");

    let mut reports = Vec::with_capacity(corpus_paths.len());
    for corpus_path in &corpus_paths {
        let cases = load_eval_cases(corpus_path);
        let total = cases.len().max(1);
        let mut top1 = 0usize;
        let mut top3 = 0usize;
        let mut top5 = 0usize;
        let mut eng_empty_hits = 0usize;
        let mut eng_200_hits = 0usize;
        let mut misses: Vec<EvalMissRecord> = Vec::new();

        for (py, exp) in &cases {
            let out = LatticeDecoder::decode(
                py,
                None,
                &dict,
                &empty_user,
                &cfg,
                1_764_050_000_000,
                480,
                false,
            );
            if out
                .candidates
                .first()
                .is_some_and(|c| c.source == CandidateSource::RawAscii)
            {
                eng_empty_hits += 1;
            }
            let pos = out.candidates.iter().position(|c| c.text == *exp);
            match pos {
                Some(0) => {
                    top1 += 1;
                    top3 += 1;
                    top5 += 1;
                }
                Some(p) if p < 3 => {
                    top3 += 1;
                    top5 += 1;
                }
                Some(p) if p < 5 => {
                    top5 += 1;
                }
                _ => {}
            }
            if pos != Some(0) && !quiet_misses {
                let got = out
                    .candidates
                    .first()
                    .map(|c| c.text.as_str())
                    .unwrap_or("<none>")
                    .to_string();
                misses.push(EvalMissRecord {
                    pinyin: py.clone(),
                    expected: exp.clone(),
                    got,
                    rank: pos.map(|p| p + 1),
                });
            }

            let out200 = LatticeDecoder::decode(
                py,
                None,
                &dict,
                &eng200_user,
                &cfg,
                1_764_050_000_000,
                480,
                false,
            );
            if out200
                .candidates
                .first()
                .is_some_and(|c| c.source == CandidateSource::RawAscii)
            {
                eng_200_hits += 1;
            }
        }

        // Warmup before keystroke-progressive latency timing
        for (py, _) in cases.iter().take(20) {
            for end in 1..=py.len() {
                if py.is_char_boundary(end) {
                    let _ = LatticeDecoder::decode(
                        &py[..end],
                        None,
                        &dict,
                        &empty_user,
                        &cfg,
                        1_764_050_000_000,
                        480,
                        false,
                    );
                }
            }
        }

        let mut samples_us = Vec::with_capacity(cases.len() * 24);
        for (py, _) in &cases {
            for end in 1..=py.len() {
                if !py.is_char_boundary(end) {
                    continue;
                }
                let prefix = &py[..end];
                let t0 = Instant::now();
                let _ = LatticeDecoder::decode(
                    prefix,
                    None,
                    &dict,
                    &empty_user,
                    &cfg,
                    1_764_050_000_000,
                    480,
                    false,
                );
                samples_us.push(t0.elapsed().as_nanos() as f64 / 1000.0);
            }
        }
        samples_us.sort_by(|a, b| a.partial_cmp(b).unwrap());
        let p50 = percentile(&samples_us, 50);
        let p95 = percentile(&samples_us, 95);
        let p99 = percentile(&samples_us, 99);

        let top1_pct = (top1 as f64 / total as f64) * 100.0;
        let top3_pct = (top3 as f64 / total as f64) * 100.0;
        let top5_pct = (top5 as f64 / total as f64) * 100.0;
        let eng_empty_pct = (eng_empty_hits as f64 / total as f64) * 100.0;
        let eng_200_pct = (eng_200_hits as f64 / total as f64) * 100.0;

        println!("\n--- Corpus: {} ---", corpus_path.display());
        println!("Cases              : {} (keystrokes: {})", cases.len(), samples_us.len());
        println!("Top-1 accuracy     : {top1}/{total} ({top1_pct:.2}%)");
        println!("Top-3 accuracy     : {top3}/{total} ({top3_pct:.2}%)");
        println!("Top-5 accuracy     : {top5}/{total} ({top5_pct:.2}%)");
        println!("Latency P50        : {p50:.1} us ({:.3} ms)", p50 / 1000.0);
        println!("Latency P95        : {p95:.1} us ({:.3} ms)", p95 / 1000.0);
        println!("Latency P99        : {p99:.1} us ({:.3} ms)", p99 / 1000.0);
        println!(
            "English interfer.  : empty={eng_empty_hits}/{total} ({eng_empty_pct:.2}%), 200-words={eng_200_hits}/{total} ({eng_200_pct:.2}%)"
        );

        if !quiet_misses && !misses.is_empty() && max_misses > 0 {
            println!("Misses (non-Top-1, {} total):", misses.len());
            for m in misses.iter().take(max_misses) {
                println!(
                    "  - {} => expected '{}', got '{}' (rank={:?})",
                    m.pinyin, m.expected, m.got, m.rank
                );
            }
        }

        reports.push(EvalCorpusReport {
            corpus: corpus_path.display().to_string(),
            cases: cases.len(),
            keystrokes: samples_us.len(),
            top1_hits: top1,
            top3_hits: top3,
            top5_hits: top5,
            top1_pct,
            top3_pct,
            top5_pct,
            p50_us: p50,
            p95_us: p95,
            p99_us: p99,
            english_interference_empty_pct: eng_empty_pct,
            english_interference_200_pct: eng_200_pct,
            misses: if quiet_misses { None } else { Some(misses) },
        });
    }

    if let Some(out_path) = json_out {
        if let Some(parent) = out_path.parent() {
            fs::create_dir_all(parent).expect("create json output parent dir");
        }
        let payload = EvalJsonOutput {
            system_entries: dict.entry_count(),
            system_bigrams: dict.bigram_count(),
            latency_methodology: "keystroke-progressive",
            corpora: reports,
        };
        let text = serde_json::to_string_pretty(&payload).expect("serialize eval json");
        fs::write(&out_path, text).expect("write eval json");
        println!("\n[eval] wrote JSON report to {}", out_path.display());
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ShuangpinExportJson {
    schemas: std::collections::BTreeMap<String, zhuo_pinyin::ShuangpinSchemaLayout>,
}

fn cmd_export_shuangpin_json(args: &[String]) {
    let mut out_path: Option<PathBuf> = None;
    let mut i = 0;
    while i < args.len() {
        let flag = args[i].as_str();
        let next = args.get(i + 1);
        match (flag, next) {
            ("--out", Some(v)) => {
                out_path = Some(PathBuf::from(v));
                i += 2;
            }
            (f, _) => {
                eprintln!("Unknown or incomplete flag for export-shuangpin-json: {f}");
                std::process::exit(1);
            }
        }
    }

    let mut schemas = std::collections::BTreeMap::new();
    for layout in export_shuangpin_layouts() {
        schemas.insert(layout.id.clone(), layout);
    }
    let payload = ShuangpinExportJson { schemas };
    let json = serde_json::to_string_pretty(&payload).expect("serialize shuangpin layouts");

    if let Some(path) = out_path {
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).expect("create parent dir");
        }
        fs::write(&path, format!("{json}\n")).expect("write shuangpin json");
        println!(
            "[export-shuangpin-json] wrote {} schemas to {}",
            payload.schemas.len(),
            path.display()
        );
    } else {
        println!("{json}");
    }
}

fn cmd_build_handwriting(args: &[String]) {
    let mut out_path: Option<PathBuf> = None;
    let mut makemeahanzi_paths = Vec::new();
    let mut animcjk_hans_paths = Vec::new();
    let mut animcjk_hant_paths = Vec::new();
    let mut dict_path: Option<PathBuf> = None;
    let mut rime_8105_path: Option<PathBuf> = None;
    let mut opencc_chars_path: Option<PathBuf> = None;
    let mut bigrams_paths = Vec::new();
    let mut include_ascii = true;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--out" if i + 1 < args.len() => {
                out_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--makemeahanzi" if i + 1 < args.len() => {
                makemeahanzi_paths.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--animcjk-hans" if i + 1 < args.len() => {
                animcjk_hans_paths.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--animcjk-hant" if i + 1 < args.len() => {
                animcjk_hant_paths.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--dict" if i + 1 < args.len() => {
                dict_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--rime-8105" if i + 1 < args.len() => {
                rime_8105_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--opencc-chars" if i + 1 < args.len() => {
                opencc_chars_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--bigrams" if i + 1 < args.len() => {
                bigrams_paths.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--include-ascii" => {
                include_ascii = true;
                i += 1;
            }
            "--no-ascii" => {
                include_ascii = false;
                i += 1;
            }
            other => {
                eprintln!("Unknown argument for build-handwriting: {other}");
                std::process::exit(1);
            }
        }
    }

    let out = out_path.expect("--out is required");
    let t0 = Instant::now();
    let mut builder = HandwritingBuilder::new();

    for p in &makemeahanzi_paths {
        let text = fs::read_to_string(p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let parsed = parse_makemeahanzi_jsonl(&text);
        println!("[build-handwriting] makemeahanzi {} -> {} templates", p.display(), parsed.len());
        builder.add_templates(parsed);
    }
    for p in &animcjk_hans_paths {
        let text = fs::read_to_string(p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let parsed = parse_animcjk_jsonl(&text, FLAG_SIMPLIFIED);
        println!("[build-handwriting] animcjk-hans {} -> {} templates", p.display(), parsed.len());
        builder.add_templates(parsed);
    }
    for p in &animcjk_hant_paths {
        let text = fs::read_to_string(p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let parsed = parse_animcjk_jsonl(&text, FLAG_TRADITIONAL);
        println!("[build-handwriting] animcjk-hant {} -> {} templates", p.display(), parsed.len());
        builder.add_templates(parsed);
    }

    if include_ascii {
        let ascii = generate_ascii_and_punct_templates();
        println!("[build-handwriting] ascii+punct -> {} templates", ascii.len());
        builder.add_templates(ascii);
    }

    if let Some(dp) = &dict_path {
        let dict = SystemDict::open_mmap(dp).unwrap_or_else(|e| panic!("open {}: {e}", dp.display()));
        builder.load_metadata_from_system_dict(&dict);
        println!("[build-handwriting] loaded metadata from {} ({} entries)", dp.display(), dict.entry_count());
    }
    if let Some(rp) = &rime_8105_path {
        let text = fs::read_to_string(rp).unwrap_or_else(|e| panic!("read {}: {e}", rp.display()));
        builder.load_rime_8105(&text);
        println!("[build-handwriting] loaded 8105 simplified metadata from {}", rp.display());
    }
    if let Some(op) = &opencc_chars_path {
        let text = fs::read_to_string(op).unwrap_or_else(|e| panic!("read {}: {e}", op.display()));
        builder.load_opencc_s2t_chars(&text);
        println!("[build-handwriting] loaded OpenCC chars from {}", op.display());
    }
    for bp in &bigrams_paths {
        let text = fs::read_to_string(bp).unwrap_or_else(|e| panic!("read {}: {e}", bp.display()));
        builder.load_bigrams_tsv(&text);
        println!("[build-handwriting] loaded bigrams from {}", bp.display());
    }

    let engine = builder
        .write_to_file(&out)
        .unwrap_or_else(|e| panic!("write {}: {e}", out.display()));
    let size_bytes = fs::metadata(&out).map(|m| m.len()).unwrap_or(0);
    println!(
        "[build-handwriting] wrote {} templates ({:.2} MiB) to {} in {:.2}s",
        engine.template_count(),
        size_bytes as f64 / (1024.0 * 1024.0),
        out.display(),
        t0.elapsed().as_secs_f64()
    );
}

fn eval_lcg_next(state: &mut u64) -> f32 {
    *state = state
        .wrapping_mul(6364136223846793005)
        .wrapping_add(1442695040888963407);
    let bits = ((*state >> 32) as u32) as f32 / (u32::MAX as f32);
    bits * 2.0 - 1.0
}

fn cmd_eval_handwriting(args: &[String]) {
    let mut model_path: Option<PathBuf> = None;
    let mut raw_path: Option<PathBuf> = None;
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--model" if i + 1 < args.len() => {
                model_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--raw" if i + 1 < args.len() => {
                raw_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            other => {
                eprintln!("Unknown argument for eval-handwriting: {other}");
                std::process::exit(1);
            }
        }
    }

    let mp = model_path.expect("--model is required");
    let size_bytes = fs::metadata(&mp).map(|m| m.len()).unwrap_or(0);
    let engine = HandwritingEngine::open_mmap(&mp)
        .unwrap_or_else(|e| panic!("open {}: {e}", mp.display()));
    println!(
        "[eval-handwriting] model={} templates={} size={:.2} MiB",
        mp.display(),
        engine.template_count(),
        size_bytes as f64 / (1024.0 * 1024.0)
    );

    // Collect canonical test chars from raw dataset if provided, else reconstruct from model records.
    let mut cjk_samples: Vec<(char, Vec<Stroke>)> = Vec::new();
    if let Some(rp) = raw_path {
        let text = fs::read_to_string(&rp).unwrap_or_else(|e| panic!("read {}: {e}", rp.display()));
        for item in parse_makemeahanzi_jsonl(&text) {
            if ('\u{4E00}'..='\u{9FFF}').contains(&item.ch) {
                cjk_samples.push((item.ch, item.strokes));
            }
        }
    } else {
        let m = engine.model();
        // Sort by frequency descending to pick the top 1,000 common CJK characters.
        let mut by_freq: Vec<(i16, usize)> = Vec::new();
        let mut seen_ch: FxHashSet<char> = FxHashSet::default();
        for idx in 0..m.template_count() {
            let rec = m.get_record(idx).unwrap();
            let Some(ch) = char::from_u32(rec.codepoint) else {
                continue;
            };
            if ('\u{4E00}'..='\u{9FFF}').contains(&ch) && seen_ch.insert(ch) {
                by_freq.push((rec.freq_q8, idx));
            }
        }
        by_freq.sort_by(|a, b| b.0.cmp(&a.0));
        for &(_, idx) in by_freq.iter().take(1000) {
            let rec = m.get_record(idx).unwrap();
            let ch = char::from_u32(rec.codepoint).unwrap();
            let mut strokes = Vec::with_capacity(rec.stroke_count as usize);
            for si in 0..(rec.stroke_count as usize) {
                let raw = m.get_stroke_bytes(rec.stroke_offset + si as u32);
                let mut pts = Vec::with_capacity(5);
                for k in 0..5 {
                    pts.push((raw[k * 2] as f32, raw[k * 2 + 1] as f32));
                }
                strokes.push(pts);
            }
            cjk_samples.push((ch, strokes));
        }
    }
    if cjk_samples.len() > 1000 {
        cjk_samples.truncate(1000);
    }

    let opts = RecognizeOptions::default();
    let mut rng: u64 = 0x5A48_554F_4841_4E44;
    let mut latencies_us: Vec<u128> = Vec::new();

    let run_suite = |name: &str, samples: &[(char, Vec<Stroke>)], latencies: &mut Vec<u128>| {
        let mut top1 = 0usize;
        let mut top3 = 0usize;
        let mut top5 = 0usize;
        let mut misses: Vec<(char, Vec<String>)> = Vec::new();
        for (ch, strokes) in samples {
            let t0 = Instant::now();
            let cands = engine.recognize(strokes, opts);
            latencies.push(t0.elapsed().as_micros());
            let target = ch.to_string();
            let rank = cands.iter().position(|c| c.text == target);
            match rank {
                Some(0) => {
                    top1 += 1;
                    top3 += 1;
                    top5 += 1;
                }
                Some(r) if r < 3 => {
                    top3 += 1;
                    top5 += 1;
                }
                Some(r) if r < 5 => {
                    top5 += 1;
                }
                _ => {
                    if misses.len() < 8 {
                        misses.push((*ch, cands.iter().take(5).map(|c| c.text.clone()).collect()));
                    }
                }
            }
        }
        let n = samples.len().max(1) as f64;
        println!(
            "  [{name:<24}] n={:<4} Top-1={:5.2}%  Top-3={:5.2}%  Top-5={:5.2}%",
            samples.len(),
            top1 as f64 * 100.0 / n,
            top3 as f64 * 100.0 / n,
            top5 as f64 * 100.0 / n
        );
        for (ch, got) in misses {
            println!("      miss '{ch}' -> got {got:?}");
        }
    };

    // Suite 1: Clean canonical
    run_suite("1. Clean CJK", &cjk_samples, &mut latencies_us);

    // Suite 2: Jittered + aspect-perturbed (simulating finger writing)
    let jittered: Vec<(char, Vec<Stroke>)> = cjk_samples
        .iter()
        .map(|(ch, strokes)| {
            let sx = 1.0 + 0.14 * eval_lcg_next(&mut rng);
            let sy = 1.0 + 0.14 * eval_lcg_next(&mut rng);
            let tx = 8.0 * eval_lcg_next(&mut rng);
            let ty = 8.0 * eval_lcg_next(&mut rng);
            let jstrokes = strokes
                .iter()
                .map(|s| {
                    s.iter()
                        .map(|&(x, y)| {
                            (
                                x * sx + tx + 3.5 * eval_lcg_next(&mut rng),
                                y * sy + ty + 3.5 * eval_lcg_next(&mut rng),
                            )
                        })
                        .collect()
                })
                .collect();
            (*ch, jstrokes)
        })
        .collect();
    run_suite("2. Jittered+Scaled CJK", &jittered, &mut latencies_us);

    // Suite 3: Shuffled/reversed stroke order (倒插笔) on >= 2-stroke chars
    let shuffled: Vec<(char, Vec<Stroke>)> = cjk_samples
        .iter()
        .filter(|(_, s)| s.len() >= 2)
        .map(|(ch, strokes)| {
            let mut copy = strokes.clone();
            if copy.len() == 2 {
                copy.swap(0, 1);
            } else {
                // Deterministic Fisher-Yates shuffle + occasional swap
                for idx in (1..copy.len()).rev() {
                    let j = (((rng >> 16) as usize) ^ idx) % (idx + 1);
                    let _ = eval_lcg_next(&mut rng);
                    copy.swap(idx, j);
                }
            }
            (*ch, copy)
        })
        .collect();
    run_suite("3. Shuffled Order (倒插笔)", &shuffled, &mut latencies_us);

    // Suite 4: Merged consecutive strokes (连笔) on >= 3-stroke chars
    let merged: Vec<(char, Vec<Stroke>)> = cjk_samples
        .iter()
        .filter(|(_, s)| s.len() >= 3)
        .map(|(ch, strokes)| {
            let mut out = Vec::with_capacity(strokes.len() - 1);
            let merge_at = strokes.len() / 2 - 1;
            let mut i = 0;
            while i < strokes.len() {
                if i == merge_at && i + 1 < strokes.len() {
                    let mut comb = strokes[i].clone();
                    comb.extend_from_slice(&strokes[i + 1]);
                    out.push(comb);
                    i += 2;
                } else {
                    out.push(strokes[i].clone());
                    i += 1;
                }
            }
            (*ch, out)
        })
        .collect();
    run_suite("4. Merged Strokes (连笔)", &merged, &mut latencies_us);

    // Suite 5: ASCII 0-9, A-Z, a-z
    let ascii_samples: Vec<(char, Vec<Stroke>)> = generate_ascii_and_punct_templates()
        .into_iter()
        .filter(|t| t.ch.is_ascii_alphanumeric())
        .map(|t| (t.ch, t.strokes))
        .collect();
    run_suite("5. ASCII 0-9/A-Z/a-z", &ascii_samples, &mut latencies_us);

    latencies_us.sort_unstable();
    let p50 = latencies_us[latencies_us.len() / 2] as f64 / 1000.0;
    let p99 = latencies_us[(latencies_us.len() * 99) / 100] as f64 / 1000.0;
    println!("[eval-handwriting] latency: P50={p50:.3} ms  P99={p99:.3} ms (samples={})", latencies_us.len());
}

fn percentile_f64(sorted: &[f64], pct: usize) -> f64 {
    if sorted.is_empty() {
        return 0.0;
    }
    let idx = ((sorted.len() - 1) * pct) / 100;
    sorted[idx]
}

fn cmd_bench_ios(args: &[String]) {
    let mut dict_path = PathBuf::from("data/compiled/system.zdict");
    let mut hw_path = PathBuf::from("data/compiled/handwriting.zhand");
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--dict" if i + 1 < args.len() => {
                dict_path = PathBuf::from(&args[i + 1]);
                i += 2;
            }
            "--handwriting" if i + 1 < args.len() => {
                hw_path = PathBuf::from(&args[i + 1]);
                i += 2;
            }
            other => {
                eprintln!("Unknown argument for bench-ios: {other}");
                std::process::exit(1);
            }
        }
    }

    println!("=== ZhuoInput iOS Hot-Path Benchmark ===");

    // 1. Mmap open benchmarks (zero-fault vs verified)
    let t0 = Instant::now();
    let sys_mmap = SystemDict::open_mmap(&dict_path).expect("open system dict");
    let dict_open_ms = t0.elapsed().as_secs_f64() * 1000.0;

    let t0 = Instant::now();
    let _sys_verified = SystemDict::open_mmap_verified(&dict_path).expect("open verified dict");
    let dict_verified_ms = t0.elapsed().as_secs_f64() * 1000.0;
    println!(
        "SystemDict open_mmap       : {:.3} ms (verified CRC32: {:.3} ms, entries={})",
        dict_open_ms,
        dict_verified_ms,
        sys_mmap.entry_count()
    );

    let t0 = Instant::now();
    let _hw_mmap = HandwritingModel::open_mmap(&hw_path).expect("open handwriting model");
    let hw_open_ms = t0.elapsed().as_secs_f64() * 1000.0;

    let t0 = Instant::now();
    let _hw_verified =
        HandwritingModel::open_mmap_verified(&hw_path).expect("open verified handwriting model");
    let hw_verified_ms = t0.elapsed().as_secs_f64() * 1000.0;
    println!(
        "HandwritingModel open_mmap : {:.3} ms (verified CRC32: {:.3} ms, templates={})",
        hw_open_ms,
        hw_verified_ms,
        _hw_mmap.template_count()
    );

    // 2. Engine startup + typing + WAL flush benchmarks
    let tmp_dir = std::env::temp_dir().join(format!("zhuo_bench_ios_{}", std::process::id()));
    let _ = fs::remove_dir_all(&tmp_dir);
    fs::create_dir_all(&tmp_dir).unwrap();

    let t0 = Instant::now();
    let core = std::sync::Arc::new(
        ZhuoEngineCore::open_from_paths(&dict_path, &tmp_dir).expect("open engine core"),
    );
    core.load_handwriting_model(&hw_path)
        .expect("load handwriting model");
    let core_open_ms = t0.elapsed().as_secs_f64() * 1000.0;
    let t0 = Instant::now();
    core.load_handwriting_model(&hw_path)
        .expect("cached reload handwriting model");
    let hw_reload_us = t0.elapsed().as_nanos() as f64 / 1000.0;
    println!(
        "EngineCore open_from_paths : {:.3} ms (cached hw reload: {:.2} us)",
        core_open_ms, hw_reload_us
    );

    let mut sess = core.create_session();
    let mut key_us = Vec::with_capacity(512);
    let mut flush_us = Vec::with_capacity(64);
    let sentences = [
        "nihaoshijie",
        "jintiantianqizhenhao",
        "zhuoshurufa",
        "womendouzaixuepinyin",
        "renwuyijingwancheng",
    ];
    for round in 0..10u64 {
        for s in &sentences {
            for ch in s.bytes() {
                let t = Instant::now();
                let _ = sess.process_key(KeyEvent {
                    kind: KeyEventKind::KeyDown,
                    key: from_mobile_keycode(0, ch as u32),
                    unicode: Some(ch as char),
                    modifiers: Modifiers::empty(),
                    timestamp_ms: 1_764_050_000_000 + round * 1000,
                    tz_offset_minutes: 480,
                });
                key_us.push(t.elapsed().as_nanos() as f64 / 1000.0);
            }
            let _ = sess.select_candidate_in_page(0);
            let tf = Instant::now();
            core.flush_wal().expect("flush wal");
            flush_us.push(tf.elapsed().as_nanos() as f64 / 1000.0);
        }
    }
    key_us.sort_by(|a, b| a.partial_cmp(b).unwrap());
    flush_us.sort_by(|a, b| a.partial_cmp(b).unwrap());
    println!(
        "26-key process_key (n={:<3}) : P50={:.1} us  P95={:.1} us  P99={:.1} us",
        key_us.len(),
        percentile_f64(&key_us, 50),
        percentile_f64(&key_us, 95),
        percentile_f64(&key_us, 99),
    );
    println!(
        "Engine flush_wal   (n={:<3}) : P50={:.1} us  P99={:.1} us",
        flush_us.len(),
        percentile_f64(&flush_us, 50),
        percentile_f64(&flush_us, 99),
    );

    // 3. T9 typing + t9_syllables + peek
    sess.set_t9_mode(true);
    let mut t9_us = Vec::with_capacity(128);
    let mut t9_syl_us = Vec::with_capacity(128);
    for _ in 0..15 {
        sess.reset_composition();
        for ch in b"64426744543" {
            let t = Instant::now();
            let _ = sess.process_key(KeyEvent {
                kind: KeyEventKind::KeyDown,
                key: from_mobile_keycode(0, *ch as u32),
                unicode: Some(*ch as char),
                modifiers: Modifiers::empty(),
                timestamp_ms: 1_764_050_010_000,
                tz_offset_minutes: 480,
            });
            t9_us.push(t.elapsed().as_nanos() as f64 / 1000.0);
            let ts = Instant::now();
            let _ = sess.t9_syllables();
            t9_syl_us.push(ts.elapsed().as_nanos() as f64 / 1000.0);
        }
    }
    t9_us.sort_by(|a, b| a.partial_cmp(b).unwrap());
    t9_syl_us.sort_by(|a, b| a.partial_cmp(b).unwrap());
    println!(
        "T9 process_key     (n={:<3}) : P50={:.1} us  P99={:.1} us",
        t9_us.len(),
        percentile_f64(&t9_us, 50),
        percentile_f64(&t9_us, 99),
    );
    println!(
        "T9 t9_syllables    (n={:<3}) : P50={:.1} us  P99={:.1} us",
        t9_syl_us.len(),
        percentile_f64(&t9_syl_us, 50),
        percentile_f64(&t9_syl_us, 99),
    );

    // 4. Handwriting cold + steady-state
    let hw_engine = HandwritingEngine::open_mmap(&hw_path).expect("open hw engine");
    let m = hw_engine.model();
    let mut hw_samples: Vec<Vec<Stroke>> = Vec::with_capacity(200);
    for idx in 0..m.template_count() {
        let rec = m.get_record(idx).unwrap();
        if (4..=14).contains(&rec.stroke_count) {
            let mut strokes = Vec::with_capacity(rec.stroke_count as usize);
            for si in 0..(rec.stroke_count as usize) {
                let raw = m.get_stroke_bytes(rec.stroke_offset + si as u32);
                let mut pts = Vec::with_capacity(5);
                for k in 0..5 {
                    pts.push((raw[k * 2] as f32, raw[k * 2 + 1] as f32));
                }
                strokes.push(pts);
            }
            hw_samples.push(strokes);
            if hw_samples.len() >= 200 {
                break;
            }
        }
    }
    let opts = RecognizeOptions::default();
    let t_cold = Instant::now();
    let _ = hw_engine.recognize(&hw_samples[0], opts);
    let hw_cold_ms = t_cold.elapsed().as_secs_f64() * 1000.0;

    let mut hw_us = Vec::with_capacity(hw_samples.len());
    for s in &hw_samples {
        let t = Instant::now();
        let _ = hw_engine.recognize(s, opts);
        hw_us.push(t.elapsed().as_nanos() as f64 / 1000.0);
    }
    hw_us.sort_by(|a, b| a.partial_cmp(b).unwrap());
    println!(
        "Handwriting first  (cold)  : {:.3} ms",
        hw_cold_ms
    );
    println!(
        "Handwriting warm   (n={:<3}) : P50={:.3} ms  P99={:.3} ms",
        hw_us.len(),
        percentile_f64(&hw_us, 50) / 1000.0,
        percentile_f64(&hw_us, 99) / 1000.0,
    );

    drop(sess);
    let _ = core.shutdown();
    let _ = fs::remove_dir_all(&tmp_dir);
}

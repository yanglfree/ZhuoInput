use crate::error::DictError;
use crate::format::{get_u32, get_u64, hash_str, put_u32, put_u64};
use crate::importers::{parse_custom_phrases, CustomPhrase};
use crate::system_dict::SyllableStep;
use rustc_hash::{FxHashMap, FxHashSet};
use serde::{Deserialize, Serialize};
use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread::{self, JoinHandle};
use zhuo_pinyin::{lookup_syllable, SyllableId};

const USER_MAGIC: [u8; 8] = *b"ZHUSER01";
const WAL_MAGIC: [u8; 4] = *b"ZWAL";
const WAL_COMPACT_THRESHOLD: usize = 1000;
const WAL_COMPACT_BYTES_THRESHOLD: u64 = 1024 * 1024;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UserWordEntry {
    pub word: String,
    pub syllable_key: String,
    pub count: u32,
    pub last_ts_ms: u64,
    #[serde(skip)]
    pub last_seq: u64,
}

/// A committed ASCII word (English/jargon/identifier) kept for quick recall.
///
/// English words carry no pinyin syllables, so they live in their own map instead of `by_syl`;
/// they are only ever surfaced for ASCII input, never as Chinese candidates.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EnglishWordEntry {
    pub word: String,
    pub count: u32,
    pub last_ts_ms: u64,
    #[serde(skip)]
    pub last_seq: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct UserLexiconStats {
    pub unique_words: usize,
    pub total_commits: u64,
    pub bigram_count: usize,
    pub suppressed_count: usize,
    pub custom_phrases: usize,
    pub wal_records: usize,
}

#[derive(Debug, Clone)]
pub struct UserLookupHit {
    pub word: String,
    pub syllables: Vec<SyllableId>,
    pub boost: i16,
    /// True when the user actually committed this word (`last_ts_ms > 0`); false for unused imports.
    pub is_used: bool,
    /// True when this is the most recently committed word for the queried key (`last_ts_ms > 0`).
    pub is_key_mru: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
enum WalOp {
    CommitWord {
        word: String,
        syllable_key: String,
        ts_ms: u64,
    },
    CommitBigram {
        prev: String,
        curr: String,
        ts_ms: u64,
    },
    /// A committed ASCII word (no syllables), e.g. `windows`.
    CommitEnglish {
        word: String,
        ts_ms: u64,
    },
    SuppressWord {
        word: String,
    },
    ClearSuppress {
        word: String,
    },
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct WalRecord {
    seq: u64,
    op: WalOp,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
struct UserSnapshot {
    words: Vec<UserWordEntry>,
    bigrams: Vec<(String, String, u32, u64)>,
    suppressed: Vec<String>,
    /// Added later: older snapshots simply have no English words.
    #[serde(default)]
    english: Vec<EnglishWordEntry>,
    #[serde(default)]
    last_op_seq: u64,
}

type InitialIndexEntry = (String, String, u32, u64, u64);

#[inline]
fn bigram_hash_key(prev_hash: u32, curr_hash: u32) -> u64 {
    ((prev_hash as u64) << 32) | (curr_hash as u64)
}

struct ResetFlag(Arc<AtomicBool>);

impl Drop for ResetFlag {
    fn drop(&mut self) {
        self.0.store(false, Ordering::Release);
    }
}

#[derive(Debug)]
pub struct UserLexicon {
    dir: Option<PathBuf>,
    by_syl: FxHashMap<String, Vec<UserWordEntry>>,
    /// Maps initial string (len >= 1) -> `(word, syl_key, count, last_ts_ms, last_seq)`.
    by_initials: FxHashMap<String, Vec<InitialIndexEntry>>,
    bigrams: FxHashMap<(String, String), (u32, u64)>,
    bigrams_by_hash: FxHashMap<u64, (u32, u64)>,
    suppressed: FxHashSet<String>,
    /// Committed ASCII words keyed by lowercase form (see [`EnglishWordEntry`]).
    english: FxHashMap<String, EnglishWordEntry>,
    custom_phrases: FxHashMap<String, Vec<CustomPhrase>>,
    wal_records: usize,
    wal_bytes: u64,
    wal_seq: u64,
    last_snapshot_seq: u64,
    wal_file: Option<File>,
    unsynced_wal_ops: usize,
    compacting: Arc<AtomicBool>,
    compact_thread: Option<JoinHandle<()>>,
    total_commits: u64,
    commit_seq: u64,
}

impl Drop for UserLexicon {
    fn drop(&mut self) {
        if let Some(handle) = self.compact_thread.take() {
            let _ = handle.join();
        }
        if let Some(mut f) = self.wal_file.take() {
            let _ = f.flush();
            if self.unsynced_wal_ops > 0 {
                let _ = f.sync_data();
            }
        }
    }
}

impl Default for UserLexicon {
    fn default() -> Self {
        Self::in_memory()
    }
}

impl UserLexicon {
    pub fn in_memory() -> Self {
        Self {
            dir: None,
            by_syl: FxHashMap::default(),
            by_initials: FxHashMap::default(),
            bigrams: FxHashMap::default(),
            bigrams_by_hash: FxHashMap::default(),
            suppressed: FxHashSet::default(),
            english: FxHashMap::default(),
            custom_phrases: FxHashMap::default(),
            wal_records: 0,
            wal_bytes: 0,
            wal_seq: 0,
            last_snapshot_seq: 0,
            wal_file: None,
            unsynced_wal_ops: 0,
            compacting: Arc::new(AtomicBool::new(false)),
            compact_thread: None,
            total_commits: 0,
            commit_seq: 0,
        }
    }

    pub fn open_or_create<P: AsRef<Path>>(dir: P) -> Result<Self, DictError> {
        let dir_path = dir.as_ref().to_path_buf();
        fs::create_dir_all(&dir_path)?;
        let mut lex = Self::in_memory();
        lex.dir = Some(dir_path.clone());

        let _ = fs::remove_file(dir_path.join("user_lexicon.zusr.tmp"));

        let snap_path = dir_path.join("user_lexicon.zusr");
        if snap_path.exists() {
            lex.load_snapshot(&snap_path)?;
        }

        let compact_wal_path = dir_path.join("user_lexicon.wal.compact");
        if compact_wal_path.exists() {
            lex.replay_wal(&compact_wal_path, lex.last_snapshot_seq)?;
        }

        let wal_path = dir_path.join("user_lexicon.wal");
        if wal_path.exists() {
            let min_seq = lex.last_snapshot_seq.max(lex.wal_seq);
            lex.replay_wal(&wal_path, min_seq)?;
            lex.wal_bytes = fs::metadata(&wal_path).map(|m| m.len()).unwrap_or(0);
        }

        let custom_path = dir_path.join("custom_phrases.tsv");
        if custom_path.exists() {
            if let Ok(text) = fs::read_to_string(&custom_path) {
                lex.set_custom_phrases(parse_custom_phrases(&text));
            }
        }

        Ok(lex)
    }

    pub fn set_custom_phrases(&mut self, phrases: Vec<CustomPhrase>) {
        self.custom_phrases.clear();
        for p in phrases {
            self.custom_phrases
                .entry(p.code.clone())
                .or_default()
                .push(p);
        }
        for list in self.custom_phrases.values_mut() {
            list.sort_by_key(|p| p.rank);
        }
    }

    pub fn lookup_custom_phrases(&self, code: &str) -> &[CustomPhrase] {
        self.custom_phrases
            .get(code)
            .map(Vec::as_slice)
            .unwrap_or(&[])
    }

    pub fn all_custom_phrases(&self) -> Vec<CustomPhrase> {
        let mut all = Vec::new();
        for list in self.custom_phrases.values() {
            all.extend(list.iter().cloned());
        }
        all.sort_by(|a, b| a.code.cmp(&b.code).then_with(|| a.rank.cmp(&b.rank)));
        all
    }

    pub fn is_suppressed(&self, word: &str) -> bool {
        self.suppressed.contains(word)
    }

    pub fn record_commit(&mut self, word: &str, syllables: &[SyllableId], prev_word: Option<&str>, ts_ms: u64) {
        if word.is_empty() || syllables.is_empty() {
            return;
        }
        let syl_key = syllables_to_key(syllables);
        self.apply_commit_word(word.to_string(), syl_key.clone(), ts_ms);
        let _ = self.append_wal(&WalOp::CommitWord {
            word: word.to_string(),
            syllable_key: syl_key,
            ts_ms,
        });

        if let Some(prev) = prev_word {
            if !prev.is_empty() {
                self.apply_commit_bigram(prev.to_string(), word.to_string(), ts_ms);
                let _ = self.append_wal(&WalOp::CommitBigram {
                    prev: prev.to_string(),
                    curr: word.to_string(),
                    ts_ms,
                });
            }
        }

        let _ = self.maybe_compact();
    }

    /// Remember a committed ASCII word (`windows`, `ZhuoInput`, `wifi`, ...) so that the next
    /// composition can offer it as the first candidate, and longer words can complete shorter
    /// prefixes (`wind` -> `windows`).
    ///
    /// Only pure ASCII letters are accepted: digits/punctuation are handled by smart punctuation
    /// and should never turn into candidates.
    pub fn record_english_commit(&mut self, word: &str, ts_ms: u64) {
        if !is_english_word(word) {
            return;
        }
        let key = word.to_ascii_lowercase();
        self.apply_commit_english(word.to_string(), key, ts_ms);
        let _ = self.append_wal(&WalOp::CommitEnglish {
            word: word.to_string(),
            ts_ms,
        });
        let _ = self.maybe_compact();
    }

    pub fn suppress_word(&mut self, word: &str) {
        if word.is_empty() {
            return;
        }
        self.apply_suppress(word);
        let _ = self.append_wal(&WalOp::SuppressWord {
            word: word.to_string(),
        });
    }

    pub fn record_bigram_only(&mut self, prev: &str, curr: &str, ts_ms: u64) {
        if prev.is_empty() || curr.is_empty() {
            return;
        }
        self.apply_commit_bigram(prev.to_string(), curr.to_string(), ts_ms);
        let _ = self.append_wal(&WalOp::CommitBigram {
            prev: prev.to_string(),
            curr: curr.to_string(),
            ts_ms,
        });
        let _ = self.maybe_compact();
    }

    pub fn predict_next_words(&self, prev: &str, limit: usize) -> Vec<String> {
        if prev.is_empty() || limit == 0 || self.bigrams.is_empty() {
            return Vec::new();
        }
        let mut hits: Vec<(&str, u32, u64)> = self
            .bigrams
            .iter()
            .filter_map(|((p, curr), &(count, ts_ms))| {
                if p == prev && !curr.is_empty() && !self.suppressed.contains(curr) {
                    Some((curr.as_str(), count, ts_ms))
                } else {
                    None
                }
            })
            .collect();
        hits.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| b.2.cmp(&a.2)).then_with(|| a.0.cmp(b.0)));
        hits.into_iter().take(limit).map(|(w, _, _)| w.to_string()).collect()
    }

    /// Merge imported entries (Sogou/Rime/dict files) into the user lexicon.
    ///
    /// Imports are a *vocabulary prior*, not usage: they keep the strongest weight seen (so
    /// importing the same file twice is idempotent) and carry no timestamp, which keeps imported
    /// words from borrowing the recency/MRU boost reserved for words the user actually chose.
    /// `ts_ms` is kept in the signature for callers/tests but no longer treated as usage time.
    pub fn import_entries(&mut self, entries: &[(String, Vec<SyllableId>, u32)], _ts_ms: u64) -> usize {
        let mut count = 0;
        for (word, syls, freq) in entries {
            if word.is_empty() || syls.is_empty() {
                continue;
            }
            let key = syllables_to_key(syls);
            let boost = (*freq).clamp(1, 100);
            self.suppressed.remove(word);
            let list = self.by_syl.entry(key.clone()).or_default();
            if let Some(existing) = list.iter_mut().find(|e| e.word == *word) {
                // Importing the same dictionary twice must not double its weight: keep the
                // strongest prior instead of stacking, so re-imports are idempotent.
                existing.count = existing.count.max(boost);
            } else {
                // Imports are a vocabulary prior, not usage: no timestamp means no recency/MRU
                // boost, so a freshly imported dictionary cannot shadow common words.
                list.push(UserWordEntry {
                    word: word.clone(),
                    syllable_key: key.clone(),
                    count: boost,
                    last_ts_ms: 0,
                    last_seq: 0,
                });
            }
            self.index_initials(word, &key, boost, 0, 0, true);
            count += 1;
        }
        let _ = self.compact();
        count
    }

    pub fn lookup_exact(&self, syllables: &[SyllableId], now_ms: u64) -> Vec<(String, i16)> {
        self.lookup_exact_detailed(syllables, now_ms)
            .into_iter()
            .map(|h| (h.word, h.boost))
            .collect()
    }

    pub fn lookup_exact_detailed(&self, syllables: &[SyllableId], now_ms: u64) -> Vec<UserLookupHit> {
        if syllables.is_empty() || self.by_syl.is_empty() {
            return Vec::new();
        }
        let key = syllables_to_key(syllables);
        let Some(entries) = self.by_syl.get(&key) else {
            return Vec::new();
        };
        let mut best0: Option<(usize, u64, u64)> = None;
        let mut best1: Option<(usize, u64, u64)> = None;
        for (idx, e) in entries.iter().enumerate() {
            if e.last_ts_ms == 0 || self.suppressed.contains(&e.word) {
                continue;
            }
            let ord = (e.last_seq, e.last_ts_ms);
            if best0.is_none_or(|(_, s, t)| ord > (s, t)) {
                best1 = best0;
                best0 = Some((idx, e.last_seq, e.last_ts_ms));
            } else if best1.is_none_or(|(_, s, t)| ord > (s, t)) {
                best1 = Some((idx, e.last_seq, e.last_ts_ms));
            }
        }
        let top0_idx = best0.map(|(i, _, _)| i);
        let top1_idx = best1.map(|(i, _, _)| i);

        let mut out: Vec<UserLookupHit> = entries
            .iter()
            .enumerate()
            .filter(|(_, e)| !self.suppressed.contains(&e.word))
            .map(|(idx, e)| {
                let key_mru_rank = if top0_idx == Some(idx) {
                    Some(0)
                } else if top1_idx == Some(idx) {
                    Some(1)
                } else {
                    None
                };
                let boost = compute_user_boost_ranked(
                    e.count,
                    e.last_ts_ms,
                    e.last_seq,
                    self.commit_seq,
                    key_mru_rank,
                    now_ms,
                );
                UserLookupHit {
                    word: e.word.clone(),
                    syllables: syllables.to_vec(),
                    boost,
                    is_used: e.last_ts_ms > 0,
                    is_key_mru: key_mru_rank == Some(0),
                }
            })
            .collect();
        out.sort_by(|a, b| b.boost.cmp(&a.boost));
        out
    }

    pub fn lookup_initials(&self, initials: &[u8], now_ms: u64, limit: usize) -> Vec<(String, i16)> {
        self.lookup_initials_detailed(initials, now_ms, limit)
            .into_iter()
            .map(|h| (h.word, h.boost))
            .collect()
    }

    pub fn lookup_initials_detailed(
        &self,
        initials: &[u8],
        now_ms: u64,
        limit: usize,
    ) -> Vec<UserLookupHit> {
        if self.by_initials.is_empty() || limit == 0 {
            return Vec::new();
        }
        let Ok(ikey) = std::str::from_utf8(initials) else {
            return Vec::new();
        };
        let Some(entries) = self.by_initials.get(ikey) else {
            return Vec::new();
        };
        let mut best0: Option<(usize, u64, u64)> = None;
        let mut best1: Option<(usize, u64, u64)> = None;
        for (idx, (w, _, _, ts, seq)) in entries.iter().enumerate() {
            if *ts == 0 || self.suppressed.contains(w) {
                continue;
            }
            let ord = (*seq, *ts);
            if best0.is_none_or(|(_, s, t)| ord > (s, t)) {
                best1 = best0;
                best0 = Some((idx, *seq, *ts));
            } else if best1.is_none_or(|(_, s, t)| ord > (s, t)) {
                best1 = Some((idx, *seq, *ts));
            }
        }
        let top0_idx = best0.map(|(i, _, _)| i);
        let top1_idx = best1.map(|(i, _, _)| i);

        let mut out: Vec<UserLookupHit> = entries
            .iter()
            .enumerate()
            .filter(|(_, (w, _, _, _, _))| !self.suppressed.contains(w))
            .map(|(idx, (w, sk, cnt, ts, seq))| {
                let key_mru_rank = if top0_idx == Some(idx) {
                    Some(0)
                } else if top1_idx == Some(idx) {
                    Some(1)
                } else {
                    None
                };
                let boost = compute_user_boost_ranked(
                    *cnt,
                    *ts,
                    *seq,
                    self.commit_seq,
                    key_mru_rank,
                    now_ms,
                );
                UserLookupHit {
                    word: w.clone(),
                    syllables: parse_syllable_key(sk),
                    boost,
                    is_used: *ts > 0,
                    is_key_mru: key_mru_rank == Some(0),
                }
            })
            .collect();
        out.sort_by(|a, b| b.boost.cmp(&a.boost));
        out.truncate(limit);
        out
    }

    /// Pattern lookup over user-learned / imported words using `SyllableStep` constraints
    /// (`Exact` / `Mask`). Queries only the matching initial-letter buckets in `by_initials`, so
    /// lookup remains O(matched buckets) even with large imported lexicons.
    pub fn lookup_syllable_pattern(
        &self,
        steps: &[SyllableStep],
        now_ms: u64,
        limit: usize,
    ) -> Vec<UserLookupHit> {
        if self.by_initials.is_empty() || steps.len() < 2 || limit == 0 {
            return Vec::new();
        }
        let mut step_letters: Vec<Vec<u8>> = Vec::with_capacity(steps.len());
        let mut combos = 1usize;
        for step in steps {
            let letters = match step {
                SyllableStep::Exact(sid) => vec![sid.initial_letter()],
                SyllableStep::Mask(mask) => mask.initial_letters(),
            };
            if letters.is_empty() {
                return Vec::new();
            }
            combos = combos.saturating_mul(letters.len());
            step_letters.push(letters);
        }
        if combos > 64 {
            return Vec::new();
        }

        let mut bucket_keys: Vec<String> = Vec::with_capacity(combos);
        let mut cur = Vec::with_capacity(steps.len());
        fn collect_keys(
            idx: usize,
            step_letters: &[Vec<u8>],
            cur: &mut Vec<u8>,
            out: &mut Vec<String>,
        ) {
            if idx == step_letters.len() {
                if let Ok(s) = std::str::from_utf8(cur) {
                    out.push(s.to_string());
                }
                return;
            }
            for &ch in &step_letters[idx] {
                cur.push(ch);
                collect_keys(idx + 1, step_letters, cur, out);
                cur.pop();
            }
        }
        collect_keys(0, &step_letters, &mut cur, &mut bucket_keys);

        let mut out: Vec<UserLookupHit> = Vec::new();
        for ikey in &bucket_keys {
            let Some(entries) = self.by_initials.get(ikey.as_str()) else {
                continue;
            };
            for (w, sk, cnt, ts, seq) in entries {
                if self.suppressed.contains(w) {
                    continue;
                }
                let syls = parse_syllable_key(sk);
                if syls.len() != steps.len()
                    || !steps.iter().zip(syls.iter()).all(|(st, &s)| st.matches(s))
                {
                    continue;
                }
                let boost = compute_user_boost(*cnt, *ts, *seq, self.commit_seq, now_ms);
                out.push(UserLookupHit {
                    word: w.clone(),
                    syllables: syls,
                    boost,
                    is_used: *ts > 0,
                    is_key_mru: false,
                });
            }
        }
        out.sort_by(|a, b| b.boost.cmp(&a.boost).then_with(|| a.word.cmp(&b.word)));
        out.truncate(limit);
        out
    }

    /// Exact remembered ASCII word (case-insensitive), with its ranking boost.
    pub fn lookup_english_exact(&self, word: &str, now_ms: u64) -> Option<(String, i16)> {
        if !is_english_word(word) {
            return None;
        }
        let key = word.to_ascii_lowercase();
        let entry = self.english.get(&key)?;
        if self.suppressed.contains(&entry.word) {
            return None;
        }
        Some((
            entry.word.clone(),
            compute_user_boost(
                entry.count,
                entry.last_ts_ms,
                entry.last_seq,
                self.commit_seq,
                now_ms,
            ),
        ))
    }

    /// Remembered ASCII words that extend `prefix` (e.g. `wind` -> `windows`), best first.
    pub fn lookup_english_prefix(&self, prefix: &str, now_ms: u64, limit: usize) -> Vec<(String, i16)> {
        if !is_english_word(prefix) {
            return Vec::new();
        }
        let key = prefix.to_ascii_lowercase();
        let mut out: Vec<(String, i16)> = self
            .english
            .iter()
            .filter(|(k, e)| k.len() > key.len() && k.starts_with(&key) && !self.suppressed.contains(&e.word))
            .map(|(_, e)| {
                (
                    e.word.clone(),
                    compute_user_boost(
                        e.count,
                        e.last_ts_ms,
                        e.last_seq,
                        self.commit_seq,
                        now_ms,
                    ),
                )
            })
            .collect();
        out.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
        out.truncate(limit);
        out
    }

    pub fn bigram_bonus(&self, prev: &str, curr: &str, now_ms: u64) -> i16 {
        if prev.is_empty() || curr.is_empty() || self.bigrams.is_empty() {
            return 0;
        }
        if let Some(&(cnt, ts)) = self.bigrams.get(&(prev.to_string(), curr.to_string())) {
            return compute_user_boost(cnt, ts, 0, 10, now_ms).min(1800);
        }
        0
    }

    #[inline]
    pub fn bigram_bonus_hashed(&self, prev_hash: u32, curr_hash: u32, now_ms: u64) -> i16 {
        if self.bigrams_by_hash.is_empty() || prev_hash == 0 || curr_hash == 0 {
            return 0;
        }
        let key = bigram_hash_key(prev_hash, curr_hash);
        if let Some(&(cnt, ts)) = self.bigrams_by_hash.get(&key) {
            return compute_user_boost(cnt, ts, 0, 10, now_ms).min(1800);
        }
        0
    }

    pub fn stats(&self) -> UserLexiconStats {
        let unique_words = self.by_syl.values().map(Vec::len).sum();
        let custom_phrases = self.custom_phrases.values().map(Vec::len).sum();
        UserLexiconStats {
            unique_words,
            total_commits: self.total_commits,
            bigram_count: self.bigrams.len(),
            suppressed_count: self.suppressed.len(),
            custom_phrases,
            wal_records: self.wal_records,
        }
    }

    pub fn export_tsv(&self) -> String {
        let mut out = String::from("# ZhuoInput User Lexicon Export\n");
        let mut rows: Vec<&UserWordEntry> = self.by_syl.values().flatten().collect();
        rows.sort_by(|a, b| b.count.cmp(&a.count).then_with(|| a.word.cmp(&b.word)));
        for r in rows {
            if !self.suppressed.contains(&r.word) {
                out.push_str(&format!("{}\t{}\t{}\n", r.word, r.syllable_key, r.count));
            }
        }
        out
    }

    pub fn reset(&mut self) -> Result<(), DictError> {
        if let Some(handle) = self.compact_thread.take() {
            let _ = handle.join();
        }
        self.wal_file = None;
        self.by_syl.clear();
        self.by_initials.clear();
        self.bigrams.clear();
        self.bigrams_by_hash.clear();
        self.suppressed.clear();
        self.english.clear();
        self.wal_records = 0;
        self.wal_bytes = 0;
        self.wal_seq = 0;
        self.last_snapshot_seq = 0;
        self.unsynced_wal_ops = 0;
        self.total_commits = 0;
        self.commit_seq = 0;
        if let Some(dir) = &self.dir {
            let _ = fs::remove_file(dir.join("user_lexicon.wal"));
            let _ = fs::remove_file(dir.join("user_lexicon.wal.compact"));
            let _ = fs::remove_file(dir.join("user_lexicon.zusr.tmp"));
            let _ = fs::remove_file(dir.join("user_lexicon.zusr"));
        }
        Ok(())
    }

    /// Trigger off-main-thread WAL compaction if record count (`>= 1000`) or WAL byte size
    /// (`>= 1 MiB`) crossed threshold.
    ///
    /// Returns quickly on the calling thread (`< 0.1 ms` WAL rotation) and spawns a background
    /// `std::thread` that merges the base snapshot and rotated `.wal.compact` without holding any
    /// lock on live `UserLexicon` state.
    pub fn maybe_compact(&mut self) -> Result<bool, DictError> {
        let Some(dir) = self.dir.clone() else {
            return Ok(false);
        };
        if self.wal_records < WAL_COMPACT_THRESHOLD && self.wal_bytes < WAL_COMPACT_BYTES_THRESHOLD {
            return Ok(false);
        }
        if self
            .compacting
            .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
            .is_err()
        {
            return Ok(false);
        }

        if let Some(handle) = self.compact_thread.take() {
            let _ = handle.join();
        }

        // Flush and close live WAL before rotating it to `.wal.compact` off the calling thread
        if let Some(mut f) = self.wal_file.take() {
            let _ = f.flush();
        }
        self.unsynced_wal_ops = 0;

        let wal_path = dir.join("user_lexicon.wal");
        let compact_wal_path = dir.join("user_lexicon.wal.compact");
        if !wal_path.exists() {
            self.wal_records = 0;
            self.wal_bytes = 0;
            self.compacting.store(false, Ordering::Release);
            return Ok(false);
        }
        if compact_wal_path.exists() {
            // Merge into existing unlinked compact WAL by appending via synchronous fallback
            self.compacting.store(false, Ordering::Release);
            self.compact()?;
            return Ok(true);
        }
        if let Err(err) = fs::rename(&wal_path, &compact_wal_path) {
            self.compacting.store(false, Ordering::Release);
            return Err(err.into());
        }
        self.wal_records = 0;
        self.wal_bytes = 0;
        let cutoff_seq = self.wal_seq;
        let flag = Arc::clone(&self.compacting);

        let handle = thread::spawn(move || {
            let _reset = ResetFlag(flag);
            let _ = run_background_compaction(&dir, &compact_wal_path, cutoff_seq);
        });
        self.compact_thread = Some(handle);
        Ok(true)
    }

    /// Flush any pending buffered WAL bytes to the OS kernel page cache without synchronous
    /// `fsync`, and trigger off-thread compaction if thresholds were crossed.
    pub fn flush_wal(&mut self) -> Result<(), DictError> {
        if let Some(ref mut f) = self.wal_file {
            f.flush()?;
        }
        let _ = self.maybe_compact()?;
        Ok(())
    }

    /// Synchronously flush any active background compaction and persist remaining WAL entries.
    pub fn shutdown_compact(&mut self) -> Result<(), DictError> {
        if let Some(handle) = self.compact_thread.take() {
            let _ = handle.join();
        }
        if self.wal_records > 0
            || self.wal_bytes > 0
            || self
                .dir
                .as_ref()
                .is_some_and(|d| d.join("user_lexicon.wal.compact").exists())
        {
            self.compact()?;
        } else if let Some(mut f) = self.wal_file.take() {
            let _ = f.flush();
            if self.unsynced_wal_ops > 0 {
                let _ = f.sync_data();
                self.unsynced_wal_ops = 0;
            }
        }
        Ok(())
    }

    pub fn compact(&mut self) -> Result<(), DictError> {
        if let Some(handle) = self.compact_thread.take() {
            let _ = handle.join();
        }
        let Some(dir) = self.dir.clone() else {
            return Ok(());
        };
        if let Some(mut f) = self.wal_file.take() {
            let _ = f.flush();
        }
        self.unsynced_wal_ops = 0;

        let snap = self.to_snapshot(self.wal_seq);
        write_snapshot_atomic(&dir, &snap)?;
        self.last_snapshot_seq = self.wal_seq;

        let compact_wal = dir.join("user_lexicon.wal.compact");
        if compact_wal.exists() {
            let _ = fs::remove_file(&compact_wal);
        }
        let wal = dir.join("user_lexicon.wal");
        if wal.exists() {
            let _ = fs::remove_file(&wal);
        }
        self.wal_records = 0;
        self.wal_bytes = 0;
        Ok(())
    }

    fn to_snapshot(&self, last_op_seq: u64) -> UserSnapshot {
        UserSnapshot {
            words: self.by_syl.values().flatten().cloned().collect(),
            bigrams: self
                .bigrams
                .iter()
                .map(|((p, c), (cnt, ts))| (p.clone(), c.clone(), *cnt, *ts))
                .collect(),
            suppressed: self.suppressed.iter().cloned().collect(),
            english: self.english.values().cloned().collect(),
            last_op_seq,
        }
    }

    fn load_snapshot(&mut self, path: &Path) -> Result<(), DictError> {
        let buf = fs::read(path)?;
        if buf.len() < 16 || buf[0..8] != USER_MAGIC {
            return Err(DictError::InvalidFormat);
        }
        let crc = get_u32(&buf, 12);
        let payload = &buf[16..];
        if crc32fast::hash(payload) != crc {
            return Err(DictError::ChecksumMismatch);
        }
        let mut snap: UserSnapshot =
            serde_json::from_slice(payload).map_err(|_| DictError::InvalidFormat)?;
        self.last_snapshot_seq = snap.last_op_seq;
        self.wal_seq = self.wal_seq.max(snap.last_op_seq);
        let mut burst_buckets: FxHashMap<u64, usize> = FxHashMap::default();
        for w in &snap.words {
            if w.last_ts_ms > 0 {
                *burst_buckets.entry(w.last_ts_ms / 10_000).or_default() += 1;
            }
        }
        for w in &mut snap.words {
            if w.last_ts_ms > 0
                && burst_buckets
                    .get(&(w.last_ts_ms / 10_000))
                    .copied()
                    .unwrap_or(0)
                    >= 100
            {
                w.last_ts_ms = 0;
                w.count = w.count.min(100);
            }
        }
        snap.words.sort_by_key(|w| w.last_ts_ms);
        for mut w in snap.words {
            if w.last_ts_ms > 0 {
                self.commit_seq = self.commit_seq.saturating_add(1);
                w.last_seq = self.commit_seq;
            } else {
                w.last_seq = 0;
            }
            self.total_commits += w.count as u64;
            self.index_initials(
                &w.word,
                &w.syllable_key,
                w.count,
                w.last_ts_ms,
                w.last_seq,
                false,
            );
            self.by_syl.entry(w.syllable_key.clone()).or_default().push(w);
        }
        for (p, c, cnt, ts) in snap.bigrams {
            let hkey = bigram_hash_key(hash_str(&p), hash_str(&c));
            self.bigrams.insert((p, c), (cnt, ts));
            self.bigrams_by_hash.insert(hkey, (cnt, ts));
        }
        for s in snap.suppressed {
            self.suppressed.insert(s);
        }
        snap.english.sort_by_key(|e| e.last_ts_ms);
        for mut e in snap.english {
            self.commit_seq = self.commit_seq.saturating_add(1);
            e.last_seq = self.commit_seq;
            self.total_commits += e.count as u64;
            self.english.insert(e.word.to_ascii_lowercase(), e);
        }
        Ok(())
    }

    fn replay_wal(&mut self, path: &Path, skip_up_to_seq: u64) -> Result<(), DictError> {
        let buf = fs::read(path)?;
        let mut pos = 0usize;
        while pos + 12 <= buf.len() {
            if buf[pos..pos + 4] != WAL_MAGIC {
                break;
            }
            let len = get_u32(&buf, pos + 4) as usize;
            let crc = get_u32(&buf, pos + 8);
            pos += 12;
            if pos + len > buf.len() {
                // Truncated tail after crash: stop cleanly
                break;
            }
            let payload = &buf[pos..pos + len];
            pos += len;
            if crc32fast::hash(payload) != crc {
                break;
            }
            let decoded = serde_json::from_slice::<WalRecord>(payload).or_else(|_| {
                serde_json::from_slice::<WalOp>(payload).map(|op| WalRecord { seq: 0, op })
            });
            if let Ok(rec) = decoded {
                if rec.seq != 0 && rec.seq <= skip_up_to_seq {
                    continue;
                }
                if rec.seq > self.wal_seq {
                    self.wal_seq = rec.seq;
                }
                match rec.op {
                    WalOp::CommitWord {
                        word,
                        syllable_key,
                        ts_ms,
                    } => self.apply_commit_word(word, syllable_key, ts_ms),
                    WalOp::CommitBigram { prev, curr, ts_ms } => {
                        self.apply_commit_bigram(prev, curr, ts_ms)
                    }
                    WalOp::CommitEnglish { word, ts_ms } => {
                        self.apply_commit_english(word.clone(), word.to_ascii_lowercase(), ts_ms)
                    }
                    WalOp::SuppressWord { word } => self.apply_suppress(&word),
                    WalOp::ClearSuppress { word } => {
                        self.suppressed.remove(&word);
                    }
                }
                self.wal_records += 1;
            }
        }
        Ok(())
    }

    /// Append one WAL frame to `user_lexicon.wal` and flush to the OS kernel page cache.
    ///
    /// No synchronous `fsync`/`sync_data` is issued on the keystroke commit path so single commits
    /// keep P99.9 < 2 ms without NVMe flush stalls: process crashes remain safe against the OS
    /// page cache, `shutdown_compact` / `Drop` flush `sync_data()` on exit, and background
    /// compaction issues `sync_all()` + parent directory `sync_all()` off the main thread.
    fn append_wal(&mut self, op: &WalOp) -> Result<(), DictError> {
        let Some(dir) = &self.dir else {
            return Ok(());
        };
        self.wal_seq = self.wal_seq.saturating_add(1);
        let rec = WalRecord {
            seq: self.wal_seq,
            op: op.clone(),
        };
        let Ok(payload) = serde_json::to_vec(&rec) else {
            return Ok(());
        };
        let crc = crc32fast::hash(&payload);
        let mut frame = vec![0u8; 12 + payload.len()];
        frame[0..4].copy_from_slice(&WAL_MAGIC);
        put_u32(&mut frame, 4, payload.len() as u32);
        put_u32(&mut frame, 8, crc);
        frame[12..].copy_from_slice(&payload);

        if self.wal_file.is_none() {
            let wal_path = dir.join("user_lexicon.wal");
            let file = OpenOptions::new().create(true).append(true).open(wal_path)?;
            self.wal_file = Some(file);
        }
        let file = self.wal_file.as_mut().expect("wal_file opened");
        file.write_all(&frame)?;
        file.flush()?;
        self.wal_records += 1;
        self.wal_bytes = self.wal_bytes.saturating_add(frame.len() as u64);
        self.unsynced_wal_ops += 1;
        Ok(())
    }

    fn apply_commit_word(&mut self, word: String, syl_key: String, ts_ms: u64) {
        self.suppressed.remove(&word);
        self.total_commits += 1;
        self.commit_seq = self.commit_seq.saturating_add(1);
        let seq = self.commit_seq;
        let list = self.by_syl.entry(syl_key.clone()).or_default();
        if let Some(existing) = list.iter_mut().find(|e| e.word == word) {
            existing.count = existing.count.saturating_add(1);
            existing.last_ts_ms = ts_ms;
            existing.last_seq = seq;
        } else {
            list.push(UserWordEntry {
                word: word.clone(),
                syllable_key: syl_key.clone(),
                count: 1,
                last_ts_ms: ts_ms,
                last_seq: seq,
            });
        }
        self.index_initials(&word, &syl_key, 1, ts_ms, seq, false);
    }

    fn apply_commit_english(&mut self, word: String, key: String, ts_ms: u64) {
        self.suppressed.remove(&word);
        self.total_commits += 1;
        self.commit_seq = self.commit_seq.saturating_add(1);
        let seq = self.commit_seq;
        let entry = self.english.entry(key).or_insert_with(|| EnglishWordEntry {
            word: word.clone(),
            count: 0,
            last_ts_ms: ts_ms,
            last_seq: seq,
        });
        entry.word = word;
        entry.count = entry.count.saturating_add(1);
        entry.last_ts_ms = ts_ms;
        entry.last_seq = seq;
    }

    fn apply_commit_bigram(&mut self, prev: String, curr: String, ts_ms: u64) {
        let hkey = bigram_hash_key(hash_str(&prev), hash_str(&curr));
        self.bigrams
            .entry((prev, curr))
            .and_modify(|(cnt, ts)| {
                *cnt = cnt.saturating_add(1);
                *ts = ts_ms;
            })
            .or_insert((1, ts_ms));
        self.bigrams_by_hash
            .entry(hkey)
            .and_modify(|(cnt, ts)| {
                *cnt = cnt.saturating_add(1);
                *ts = ts_ms;
            })
            .or_insert((1, ts_ms));
    }

    fn apply_suppress(&mut self, word: &str) {
        self.suppressed.insert(word.to_string());
        let key = word.to_ascii_lowercase();
        self.english.remove(&key);
        for list in self.by_syl.values_mut() {
            list.retain(|e| e.word != word);
        }
        for list in self.by_initials.values_mut() {
            list.retain(|(w, _, _, _, _)| w != word);
        }
    }

    fn index_initials(
        &mut self,
        word: &str,
        syl_key: &str,
        count: u32,
        ts_ms: u64,
        seq: u64,
        replace_max: bool,
    ) {
        let ikey = syllable_key_to_initials(syl_key);
        if ikey.is_empty() {
            return;
        }
        let list = self.by_initials.entry(ikey).or_default();
        if let Some(item) = list
            .iter_mut()
            .find(|(w, sk, _, _, _)| w == word && sk == syl_key)
        {
            item.2 = if replace_max {
                item.2.max(count)
            } else {
                item.2.saturating_add(count)
            };
            item.3 = item.3.max(ts_ms);
            item.4 = item.4.max(seq);
        } else {
            list.push((word.to_string(), syl_key.to_string(), count, ts_ms, seq));
        }
    }
}

fn write_snapshot_atomic(dir: &Path, snap: &UserSnapshot) -> Result<(), DictError> {
    let json = serde_json::to_vec(snap).map_err(|_| DictError::InvalidFormat)?;
    let crc = crc32fast::hash(&json);
    let mut buf = vec![0u8; 16 + json.len()];
    buf[0..8].copy_from_slice(&USER_MAGIC);
    put_u32(&mut buf, 8, 1);
    put_u32(&mut buf, 12, crc);
    buf[16..].copy_from_slice(&json);

    let tmp = dir.join("user_lexicon.zusr.tmp");
    let target = dir.join("user_lexicon.zusr");
    {
        let mut f = File::create(&tmp)?;
        f.write_all(&buf)?;
        f.sync_all()?;
    }
    fs::rename(&tmp, &target)?;
    if let Ok(dir_handle) = File::open(dir) {
        let _ = dir_handle.sync_all();
    }
    Ok(())
}

fn run_background_compaction(
    dir: &Path,
    compact_wal_path: &Path,
    cutoff_seq: u64,
) -> Result<(), DictError> {
    let mut temp = UserLexicon::in_memory();
    let snap_path = dir.join("user_lexicon.zusr");
    if snap_path.exists() {
        temp.load_snapshot(&snap_path)?;
    }
    if compact_wal_path.exists() {
        temp.replay_wal(compact_wal_path, temp.last_snapshot_seq)?;
    }
    let final_seq = cutoff_seq.max(temp.wal_seq);
    let snap = temp.to_snapshot(final_seq);
    write_snapshot_atomic(dir, &snap)?;
    if compact_wal_path.exists() {
        let _ = fs::remove_file(compact_wal_path);
    }
    Ok(())
}

/// ASCII words we are willing to remember: letters only, 2-32 chars (`windows`, `ZhuoInput`).
pub fn is_english_word(word: &str) -> bool {
    (2..=32).contains(&word.len()) && word.bytes().all(|b| b.is_ascii_alphabetic())
}

pub fn syllables_to_key(syls: &[SyllableId]) -> String {
    let mut s = String::with_capacity(syls.len() * 5);
    for (i, &id) in syls.iter().enumerate() {
        if i > 0 {
            s.push(' ');
        }
        s.push_str(id.text());
    }
    s
}

pub fn parse_syllable_key(key: &str) -> Vec<SyllableId> {
    key.split_whitespace().filter_map(lookup_syllable).collect()
}

fn syllable_key_to_initials(syl_key: &str) -> String {
    let mut out = String::new();
    for tok in syl_key.split_whitespace() {
        if let Some(ch) = tok.bytes().next() {
            out.push(ch as char);
        }
    }
    out
}

fn compute_user_boost(
    count: u32,
    last_ts_ms: u64,
    last_seq: u64,
    current_seq: u64,
    now_ms: u64,
) -> i16 {
    compute_user_boost_ranked(count, last_ts_ms, last_seq, current_seq, None, now_ms)
}

fn compute_user_boost_ranked(
    count: u32,
    last_ts_ms: u64,
    last_seq: u64,
    current_seq: u64,
    key_mru_rank: Option<usize>,
    now_ms: u64,
) -> i16 {
    let freq_part = ((count as f64) + 1.0).ln() * 180.0;
    // `last_ts_ms == 0` means "never used by the user" (bulk dictionary imports): such an entry
    // carries a vocabulary prior only and must not borrow the recency/MRU boost.
    let (mru_part, recency_part) = if last_ts_ms == 0 {
        (0.0, 0.0)
    } else {
        let age_ms = now_ms.saturating_sub(last_ts_ms) as f64;
        let age_minutes = age_ms / 60_000.0;
        let age_hours = age_ms / 3_600_000.0;

        // Per-key MRU keeps the most recently selected word for *this* syllable/initials key on
        // top even after unrelated words advance the global `commit_seq`, while decaying smoothly
        // over ~24 hours so long-term frequency naturally reasserts itself over days.
        let key_mru = match key_mru_rank {
            Some(0) => 2600.0 * (-age_hours / 24.0).exp(),
            Some(1) => 260.0 * (-age_hours / 12.0).exp(),
            _ => 0.0,
        };

        let seq_gap = current_seq.saturating_sub(last_seq);
        let global_mru = match seq_gap {
            0 => 300.0,
            1 => 150.0,
            2..=4 => 60.0,
            _ => 0.0,
        } * (-age_minutes / 45.0).exp();

        (
            key_mru + global_mru,
            720.0 * (-age_hours / 48.0).exp() + 450.0 * (-age_minutes / 30.0).exp(),
        )
    };
    (freq_part + mru_part + recency_part + 220.0)
        .round()
        .clamp(100.0, 5200.0) as i16
}

// Unused import suppression check for get_u64/put_u64
#[allow(dead_code)]
fn _keep_u64_helpers(b: &mut [u8]) -> u64 {
    put_u64(b, 0, 1);
    get_u64(b, 0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wal_persistence_and_tombstone_suppression() {
        let dir = std::env::temp_dir().join(format!("zhuo_wal_test_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);

        let syls = vec![
            lookup_syllable("zhuo").unwrap(),
            lookup_syllable("shu").unwrap(),
            lookup_syllable("ru").unwrap(),
            lookup_syllable("fa").unwrap(),
        ];

        {
            let mut lex = UserLexicon::open_or_create(&dir).unwrap();
            lex.record_commit("卓输入法", &syls, Some("使用"), 1_000_000);
            lex.record_commit("卓输入法", &syls, Some("使用"), 1_001_000);
            let res = lex.lookup_exact(&syls, 1_002_000);
            assert_eq!(res[0].0, "卓输入法");
            assert!(lex.bigram_bonus("使用", "卓输入法", 1_002_000) > 0);
        }

        // Reopen from WAL alone (no compact called yet)
        {
            let mut lex = UserLexicon::open_or_create(&dir).unwrap();
            let res = lex.lookup_exact(&syls, 1_005_000);
            assert_eq!(res[0].0, "卓输入法");
            let init_res = lex.lookup_initials(b"zsrf", 1_005_000, 5);
            assert_eq!(init_res[0].0, "卓输入法");

            lex.suppress_word("卓输入法");
            assert!(lex.is_suppressed("卓输入法"));
            assert!(lex.lookup_exact(&syls, 1_005_000).is_empty());
        }

        // Compact and reopen
        {
            let mut lex = UserLexicon::open_or_create(&dir).unwrap();
            assert!(lex.is_suppressed("卓输入法"));
            lex.compact().unwrap();
        }
        {
            let lex = UserLexicon::open_or_create(&dir).unwrap();
            assert!(lex.is_suppressed("卓输入法"));
        }

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn mru_promotes_recently_selected_word_over_higher_count() {
        let mut lex = UserLexicon::in_memory();
        let le_syl = vec![lookup_syllable("le").unwrap()];
        let lai_syl = vec![lookup_syllable("lai").unwrap()];

        for i in 0..5 {
            lex.record_commit("来", &lai_syl, None, 1_000_000 + i * 1000);
        }
        lex.record_commit("了", &le_syl, None, 1_010_000);

        let now = 1_011_000;
        let l_init = lex.lookup_initials(b"l", now, 10);
        assert!(l_init.len() >= 2);
        assert_eq!(l_init[0].0, "了");
        assert_eq!(l_init[1].0, "来");

        // Selecting 来 next promotes 来 back to #1 immediately.
        lex.record_commit("来", &lai_syl, None, 1_012_000);
        let l_init2 = lex.lookup_initials(b"l", 1_013_000, 10);
        assert_eq!(l_init2[0].0, "来");
        assert_eq!(l_init2[1].0, "了");
    }

    #[test]
    fn imports_are_a_prior_not_usage() {
        let mut lex = UserLexicon::in_memory();
        let syls = vec![lookup_syllable("ni").unwrap(), lookup_syllable("hao").unwrap()];
        let rows = vec![("尼豪".to_string(), syls.clone(), 100u32)];

        lex.import_entries(&rows, 1_000_000);
        let after_first = lex.lookup_exact(&syls, 1_001_000)[0].1;
        // Re-importing the same dictionary is idempotent: no stacked weight.
        lex.import_entries(&rows, 2_000_000);
        assert_eq!(lex.lookup_exact(&syls, 2_001_000)[0].1, after_first);

        // Imports carry no usage timestamp, so a single real selection outranks them immediately.
        lex.record_commit("尼豪", &syls, None, 5_000_000);
        assert!(lex.lookup_exact(&syls, 5_000_001)[0].1 > after_first);
    }

    #[test]
    fn english_words_roundtrip_through_wal_and_snapshot() {
        let dir = std::env::temp_dir().join(format!("zhuo_english_test_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);

        {
            let mut lex = UserLexicon::open_or_create(&dir).unwrap();
            lex.record_english_commit("windows", 1_000_000);
            lex.record_english_commit("Window", 1_001_000);
            lex.record_english_commit("windows", 1_002_000);
            // Not an ASCII word: ignored.
            lex.record_english_commit("hi5", 1_003_000);
            lex.record_english_commit("a", 1_004_000);

            let (word, boost) = lex.lookup_english_exact("WINDOWS", 1_005_000).unwrap();
            assert_eq!(word, "windows");
            assert!(boost > 0);
            assert!(lex.lookup_english_exact("hi5", 1_005_000).is_none());
            assert!(lex.lookup_english_exact("a", 1_005_000).is_none());

            // Casing follows the latest commit of that word.
            assert_eq!(
                lex.lookup_english_exact("window", 1_005_000).map(|(w, _)| w),
                Some("Window".to_string())
            );

            let completions = lex.lookup_english_prefix("wind", 1_005_000, 5);
            assert_eq!(completions.first().map(|(w, _)| w.as_str()), Some("windows"));
        }

        // WAL-only reopen keeps the memory.
        {
            let lex = UserLexicon::open_or_create(&dir).unwrap();
            assert!(lex.lookup_english_exact("windows", 1_005_000).is_some());
        }

        // Compaction writes it into the snapshot and clears the WAL.
        {
            let mut lex = UserLexicon::open_or_create(&dir).unwrap();
            lex.compact().unwrap();
            assert_eq!(lex.wal_records, 0);
        }
        {
            let lex = UserLexicon::open_or_create(&dir).unwrap();
            assert!(lex.lookup_english_exact("windows", 1_005_000).is_some());
            // `windows` and `Window` both extend `win`, best (#3 commits vs #1) first.
            let completions = lex.lookup_english_prefix("win", 1_005_000, 5);
            assert_eq!(
                completions.iter().map(|(w, _)| w.as_str()).collect::<Vec<_>>(),
                vec!["windows", "Window"]
            );
        }

        // Suppression removes the remembered word.
        {
            let mut lex = UserLexicon::open_or_create(&dir).unwrap();
            lex.suppress_word("windows");
            assert!(lex.lookup_english_exact("windows", 1_005_000).is_none());
            assert_eq!(
                lex.lookup_english_prefix("win", 1_005_000, 5)
                    .iter()
                    .map(|(w, _)| w.as_str())
                    .collect::<Vec<_>>(),
                vec!["Window"]
            );
        }

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn background_compaction_four_tables_and_concurrent_commits() {
        let dir = std::env::temp_dir().join(format!("zhuo_bg_compact_test_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);

        let ni = vec![lookup_syllable("ni").unwrap()];
        let hao = vec![lookup_syllable("hao").unwrap()];
        let zhuo = vec![lookup_syllable("zhuo").unwrap()];

        {
            let mut lex = UserLexicon::open_or_create(&dir).unwrap();
            // Record enough ops to cross WAL_COMPACT_THRESHOLD (1000) across all 4 tables.
            // Each commit with prev_word adds 2 WAL records (CommitWord + CommitBigram).
            for i in 0..450u64 {
                lex.record_commit("你好", &hao, Some("你"), 1_000_000 + i);
            }
            for i in 0..80u64 {
                lex.record_english_commit("ZhuoInput", 2_000_000 + i);
            }
            lex.record_commit("阻遏", &zhuo, None, 2_100_000);
            lex.suppress_word("阻遏");

            // At least one background compaction should have triggered; now immediately append
            // 200+ more commits while background compaction may still be running on `.wal.compact`.
            for i in 0..120u64 {
                lex.record_commit("卓", &zhuo, Some("你好"), 3_000_000 + i);
                lex.record_english_commit("macOS", 3_001_000 + i);
            }
            lex.record_commit("你", &ni, None, 3_500_000);

            lex.shutdown_compact().unwrap();
            assert!(!dir.join("user_lexicon.wal.compact").exists());
            assert!(!dir.join("user_lexicon.zusr.tmp").exists());
        }

        // Reopen and verify all 4 tables (words, bigrams, suppressed, english) preserved accurately.
        {
            let lex = UserLexicon::open_or_create(&dir).unwrap();
            assert!(lex
                .lookup_exact(&hao, 4_000_000)
                .iter()
                .any(|(w, _)| w == "你好"));
            assert!(lex
                .lookup_exact(&zhuo, 4_000_000)
                .iter()
                .any(|(w, _)| w == "卓"));
            assert!(lex
                .lookup_exact(&ni, 4_000_000)
                .iter()
                .any(|(w, _)| w == "你"));
            assert!(lex.bigram_bonus("你", "你好", 4_000_000) > 0);
            assert!(lex.bigram_bonus("你好", "卓", 4_000_000) > 0);
            assert!(lex.is_suppressed("阻遏"));
            assert!(lex
                .lookup_exact(&zhuo, 4_000_000)
                .iter()
                .all(|(w, _)| w != "阻遏"));
            assert_eq!(
                lex.lookup_english_exact("zhuoinput", 4_000_000)
                    .map(|(w, _)| w),
                Some("ZhuoInput".to_string())
            );
            assert_eq!(
                lex.lookup_english_exact("macos", 4_000_000)
                    .map(|(w, _)| w),
                Some("macOS".to_string())
            );
            let stats = lex.stats();
            // 450 + 80 + 1 ("阻遏", purged from `by_syl` when suppressed) + 120*2 + 1 = 771
            assert_eq!(stats.total_commits, 771);
            assert_eq!(stats.suppressed_count, 1);
            assert_eq!(stats.bigram_count, 2);
        }

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn crash_recovery_stages_tmp_compact_wal_and_truncated_tail() {
        let dir = std::env::temp_dir().join(format!("zhuo_crash_stage_test_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);

        let zhuo = vec![lookup_syllable("zhuo").unwrap()];

        // Stage A: leftover `.zusr.tmp` garbage before rename must be ignored and cleaned up.
        {
            let mut lex = UserLexicon::open_or_create(&dir).unwrap();
            lex.record_commit("卓", &zhuo, None, 1_000_000);
            lex.shutdown_compact().unwrap();
            fs::write(dir.join("user_lexicon.zusr.tmp"), b"corrupt_tmp_bytes").unwrap();
        }
        {
            let lex = UserLexicon::open_or_create(&dir).unwrap();
            assert!(!dir.join("user_lexicon.zusr.tmp").exists());
            assert_eq!(lex.stats().total_commits, 1);
        }

        // Stage B: crash after `.zusr` rename (last_op_seq = k) BEFORE unlinking `.wal.compact`,
        // plus newer records in `.wal` (seq > k): reopen must NOT double-count seq <= k and MUST keep seq > k.
        {
            let mut lex = UserLexicon::open_or_create(&dir).unwrap();
            lex.record_commit("卓", &zhuo, None, 1_001_000);
            lex.record_commit("卓", &zhuo, None, 1_002_000);
            if let Some(mut f) = lex.wal_file.take() {
                let _ = f.flush();
            }
            // Copy WAL (`seq = 1, 2`) to `.wal.compact` simulating rotated WAL prior to compaction.
            let wal_bytes = fs::read(dir.join("user_lexicon.wal")).unwrap();
            fs::write(dir.join("user_lexicon.wal.compact"), &wal_bytes).unwrap();
            fs::remove_file(dir.join("user_lexicon.wal")).unwrap();

            // Write snapshot containing the snapshot state + compact wal (`last_op_seq = 2`),
            // while leaving `.wal.compact` intact to simulate crash right before `remove_file`.
            let snap = lex.to_snapshot(lex.wal_seq);
            write_snapshot_atomic(&dir, &snap).unwrap();
            lex.wal_records = 0;
            lex.wal_bytes = 0;

            // Append one more commit (`seq = 3`) in fresh `.wal`.
            lex.record_commit("琢", &zhuo, None, 1_003_000);
            if let Some(mut f) = lex.wal_file.take() {
                let _ = f.flush();
            }
        }
        {
            let lex = UserLexicon::open_or_create(&dir).unwrap();
            // Total commits must be 4 (1 from Stage A + 2 from Stage B before crash + 1 in `.wal`),
            // NOT 6 (would be 6 if `.wal.compact` was double-applied).
            assert_eq!(lex.stats().total_commits, 4);
            assert!(lex
                .lookup_exact(&zhuo, 1_004_000)
                .iter()
                .any(|(w, _)| w == "琢"));
        }

        // Stage C: truncated partial tail frame in `.wal` must recover all prior valid frames.
        {
            let wal_path = dir.join("user_lexicon.wal");
            let mut f = OpenOptions::new().create(true).append(true).open(&wal_path).unwrap();
            f.write_all(&WAL_MAGIC).unwrap();
            f.write_all(&[0x40, 0x00, 0x00, 0x00, 0x12, 0x34]).unwrap(); // truncated header/payload
            f.flush().unwrap();
        }
        {
            let lex = UserLexicon::open_or_create(&dir).unwrap();
            assert_eq!(lex.stats().total_commits, 4);
        }

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn tombstone_can_be_cleared_when_relearned() {
        let mut lex = UserLexicon::in_memory();
        let syls = vec![lookup_syllable("zhuo").unwrap()];
        lex.record_commit("卓", &syls, None, 1_000_000);
        lex.suppress_word("卓");
        assert!(lex.is_suppressed("卓"));
        assert!(lex.lookup_exact(&syls, 1_001_000).is_empty());

        lex.record_commit("卓", &syls, None, 1_002_000);
        assert!(!lex.is_suppressed("卓"));
        assert_eq!(lex.lookup_exact(&syls, 1_002_000)[0].0, "卓");
    }

    #[test]
    fn time_decay_prefers_fresh_word_over_stale_commits() {
        let mut lex = UserLexicon::in_memory();
        let syls = vec![lookup_syllable("ce").unwrap()];
        for i in 0..20 {
            lex.record_commit("侧", &syls, None, 1_000_000 + i);
        }
        // 30 days later, user commits "测" once: recency + MRU outranks stale 30-day commits
        let now = 1_000_000 + 30 * 86_400_000;
        lex.record_commit("测", &syls, None, now);
        let res = lex.lookup_exact(&syls, now + 1_000);
        assert_eq!(res[0].0, "测");
    }

    #[test]
    fn english_suppress_clears_exact_and_prefix_and_persists() {
        let dir = std::env::temp_dir().join(format!("zhuo_eng_suppress_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        {
            let mut lex = UserLexicon::open_or_create(&dir).unwrap();
            lex.record_english_commit("Claude", 1_000_000);
            lex.suppress_word("Claude");
            assert!(lex.lookup_english_exact("claude", 1_001_000).is_none());
            assert!(lex.lookup_english_prefix("cla", 1_001_000, 5).is_empty());
        }
        {
            let lex = UserLexicon::open_or_create(&dir).unwrap();
            assert!(lex.is_suppressed("Claude"));
            assert!(lex.lookup_english_exact("claude", 1_002_000).is_none());
        }
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn per_key_mru_survives_unrelated_commits_and_returns_syllables() {
        let mut lex = UserLexicon::in_memory();
        let ce = lookup_syllable("ce").unwrap();
        let shi = lookup_syllable("shi").unwrap();
        let ni = lookup_syllable("ni").unwrap();
        let ceshi = vec![ce, shi];

        // High-count peer committed 100 times earlier.
        for i in 0..100u64 {
            lex.record_commit("测试", &ceshi, None, 1_000_000 + i);
        }
        // User deliberately chooses lower-count homophone once.
        lex.record_commit("侧视", &ceshi, None, 1_010_000);

        // Many unrelated commits push global `seq_gap` well past 5.
        for i in 0..20u64 {
            lex.record_commit("你", &[ni], None, 1_011_000 + i * 100);
        }

        let now = 1_015_000;
        let exact = lex.lookup_exact_detailed(&ceshi, now);
        assert_eq!(exact[0].word, "侧视");
        assert!(exact[0].is_used);
        assert!(exact[0].is_key_mru);
        assert_eq!(exact[0].syllables, ceshi);
        assert_eq!(exact[1].word, "测试");
        assert!(!exact[1].is_key_mru);
        assert!(exact[0].boost > exact[1].boost + 1200);

        let init = lex.lookup_initials_detailed(b"cs", now, 8);
        assert_eq!(init[0].word, "侧视");
        assert_eq!(init[0].syllables, ceshi);

        // Selecting `测试` again immediately promotes it back to #1.
        lex.record_commit("测试", &ceshi, None, 1_020_000);
        let exact_after = lex.lookup_exact_detailed(&ceshi, 1_021_000);
        assert_eq!(exact_after[0].word, "测试");
        assert!(exact_after[0].is_key_mru);
    }

    #[test]
    fn hashed_bigram_bonus_and_flush_wal_persist_across_reopen() {
        let dir = std::env::temp_dir().join(format!("zhuo_user_hash_wal_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();

        let ni = lookup_syllable("ni").unwrap();
        let hao = lookup_syllable("hao").unwrap();
        let now = 1_764_050_000_000;

        {
            let mut lex = UserLexicon::open_or_create(&dir).unwrap();
            lex.record_commit("你好", &[ni, hao], Some("今天"), now);
            lex.flush_wal().unwrap();
            let direct = lex.bigram_bonus("今天", "你好", now);
            let hashed = lex.bigram_bonus_hashed(hash_str("今天"), hash_str("你好"), now);
            assert!(direct > 0);
            assert_eq!(hashed, direct);
            assert_eq!(lex.bigram_bonus_hashed(0, hash_str("你好"), now), 0);
        }

        // Reopen without calling compact(): WAL replay must restore both word & hashed bigram.
        {
            let mut lex = UserLexicon::open_or_create(&dir).unwrap();
            assert_eq!(
                lex.bigram_bonus_hashed(hash_str("今天"), hash_str("你好"), now),
                lex.bigram_bonus("今天", "你好", now)
            );
            assert!(lex.bigram_bonus_hashed(hash_str("今天"), hash_str("你好"), now) > 0);

            // Compact snapshot and reload to verify load_snapshot populates bigrams_by_hash.
            lex.compact().unwrap();
        }

        {
            let mut lex = UserLexicon::open_or_create(&dir).unwrap();
            assert_eq!(
                lex.bigram_bonus_hashed(hash_str("今天"), hash_str("你好"), now),
                lex.bigram_bonus("今天", "你好", now)
            );
            assert!(lex.bigram_bonus_hashed(hash_str("今天"), hash_str("你好"), now) > 0);

            lex.reset().unwrap();
            assert_eq!(lex.bigram_bonus_hashed(hash_str("今天"), hash_str("你好"), now), 0);
        }

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn load_snapshot_normalizes_legacy_bulk_import_timestamp_bursts() {
        let dir = std::env::temp_dir().join(format!("zhuo_user_burst_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();

        let burst_ts = 1_795_662_867_760u64;
        let genuine_ts = 1_797_416_106_628u64;
        let mut words = Vec::with_capacity(105);
        for i in 0..104u32 {
            words.push(UserWordEntry {
                word: format!("导入词{i}"),
                syllable_key: "ji an".to_string(),
                count: 200,
                last_ts_ms: burst_ts + (i as u64 % 500),
                last_seq: 0,
            });
        }
        words.push(UserWordEntry {
            word: "检查".to_string(),
            syllable_key: "jian cha".to_string(),
            count: 28,
            last_ts_ms: genuine_ts,
            last_seq: 0,
        });

        let snap = UserSnapshot {
            words,
            bigrams: Vec::new(),
            suppressed: Vec::new(),
            english: Vec::new(),
            last_op_seq: 0,
        };
        write_snapshot_atomic(&dir, &snap).unwrap();

        let lex = UserLexicon::open_or_create(&dir).unwrap();
        let jian = [lookup_syllable("ji").unwrap(), lookup_syllable("an").unwrap()];
        let jiancha = [lookup_syllable("jian").unwrap(), lookup_syllable("cha").unwrap()];

        let imported_hits = lex.lookup_exact_detailed(&jian, genuine_ts + 1000);
        assert_eq!(imported_hits.len(), 104);
        assert!(imported_hits.iter().all(|h| !h.is_used && !h.is_key_mru));

        let genuine_hits = lex.lookup_exact_detailed(&jiancha, genuine_ts + 1000);
        assert_eq!(genuine_hits.len(), 1);
        assert_eq!(genuine_hits[0].word, "检查");
        assert!(genuine_hits[0].is_used);
        assert!(genuine_hits[0].is_key_mru);

        let _ = fs::remove_dir_all(&dir);
    }
}

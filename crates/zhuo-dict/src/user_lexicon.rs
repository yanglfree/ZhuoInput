use crate::error::DictError;
use crate::format::{get_u32, get_u64, put_u32, put_u64};
use crate::importers::{parse_custom_phrases, CustomPhrase};
use rustc_hash::{FxHashMap, FxHashSet};
use serde::{Deserialize, Serialize};
use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use zhuo_pinyin::{lookup_syllable, SyllableId};

const USER_MAGIC: [u8; 8] = *b"ZHUSER01";
const WAL_MAGIC: [u8; 4] = *b"ZWAL";
const WAL_COMPACT_THRESHOLD: usize = 1000;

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

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
struct UserSnapshot {
    words: Vec<UserWordEntry>,
    bigrams: Vec<(String, String, u32, u64)>,
    suppressed: Vec<String>,
    /// Added later: older snapshots simply have no English words.
    #[serde(default)]
    english: Vec<EnglishWordEntry>,
}

type InitialIndexEntry = (String, String, u32, u64, u64);

#[derive(Debug)]
pub struct UserLexicon {
    dir: Option<PathBuf>,
    by_syl: FxHashMap<String, Vec<UserWordEntry>>,
    /// Maps initial string (len >= 1) -> `(word, syl_key, count, last_ts_ms, last_seq)`.
    by_initials: FxHashMap<String, Vec<InitialIndexEntry>>,
    bigrams: FxHashMap<(String, String), (u32, u64)>,
    suppressed: FxHashSet<String>,
    /// Committed ASCII words keyed by lowercase form (see [`EnglishWordEntry`]).
    english: FxHashMap<String, EnglishWordEntry>,
    custom_phrases: FxHashMap<String, Vec<CustomPhrase>>,
    wal_records: usize,
    total_commits: u64,
    commit_seq: u64,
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
            suppressed: FxHashSet::default(),
            english: FxHashMap::default(),
            custom_phrases: FxHashMap::default(),
            wal_records: 0,
            total_commits: 0,
            commit_seq: 0,
        }
    }

    pub fn open_or_create<P: AsRef<Path>>(dir: P) -> Result<Self, DictError> {
        let dir_path = dir.as_ref().to_path_buf();
        fs::create_dir_all(&dir_path)?;
        let mut lex = Self {
            dir: Some(dir_path.clone()),
            ..Self::in_memory()
        };

        let snap_path = dir_path.join("user_lexicon.zusr");
        if snap_path.exists() {
            lex.load_snapshot(&snap_path)?;
        }

        let wal_path = dir_path.join("user_lexicon.wal");
        if wal_path.exists() {
            lex.replay_wal(&wal_path)?;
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

        if self.wal_records >= WAL_COMPACT_THRESHOLD {
            let _ = self.compact();
        }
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
        if self.wal_records >= WAL_COMPACT_THRESHOLD {
            let _ = self.compact();
        }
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

    pub fn import_entries(&mut self, entries: &[(String, Vec<SyllableId>, u32)], ts_ms: u64) -> usize {
        let mut count = 0;
        for (word, syls, freq) in entries {
            if word.is_empty() || syls.is_empty() {
                continue;
            }
            let key = syllables_to_key(syls);
            let boost = (*freq).clamp(1, 100);
            self.suppressed.remove(word);
            self.commit_seq = self.commit_seq.saturating_add(1);
            let seq = self.commit_seq;
            let list = self.by_syl.entry(key.clone()).or_default();
            if let Some(existing) = list.iter_mut().find(|e| e.word == *word) {
                existing.count = existing.count.saturating_add(boost);
                existing.last_ts_ms = existing.last_ts_ms.max(ts_ms);
                existing.last_seq = seq;
            } else {
                list.push(UserWordEntry {
                    word: word.clone(),
                    syllable_key: key.clone(),
                    count: boost,
                    last_ts_ms: ts_ms,
                    last_seq: seq,
                });
            }
            self.index_initials(word, &key, boost, ts_ms, seq);
            count += 1;
        }
        let _ = self.compact();
        count
    }

    pub fn lookup_exact(&self, syllables: &[SyllableId], now_ms: u64) -> Vec<(String, i16)> {
        if syllables.is_empty() || self.by_syl.is_empty() {
            return Vec::new();
        }
        let key = syllables_to_key(syllables);
        let Some(entries) = self.by_syl.get(&key) else {
            return Vec::new();
        };
        let mut out: Vec<(String, i16)> = entries
            .iter()
            .filter(|e| !self.suppressed.contains(&e.word))
            .map(|e| {
                (
                    e.word.clone(),
                    compute_user_boost(e.count, e.last_ts_ms, e.last_seq, self.commit_seq, now_ms),
                )
            })
            .collect();
        out.sort_by(|a, b| b.1.cmp(&a.1));
        out
    }

    pub fn lookup_initials(&self, initials: &[u8], now_ms: u64, limit: usize) -> Vec<(String, i16)> {
        if self.by_initials.is_empty() {
            return Vec::new();
        }
        let Ok(ikey) = std::str::from_utf8(initials) else {
            return Vec::new();
        };
        let Some(entries) = self.by_initials.get(ikey) else {
            return Vec::new();
        };
        let mut out: Vec<(String, i16)> = entries
            .iter()
            .filter(|(w, _, _, _, _)| !self.suppressed.contains(w))
            .map(|(w, _, cnt, ts, seq)| {
                (
                    w.clone(),
                    compute_user_boost(*cnt, *ts, *seq, self.commit_seq, now_ms),
                )
            })
            .collect();
        out.sort_by(|a, b| b.1.cmp(&a.1));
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
        if let Some(&(cnt, ts)) = self.bigrams.get(&(prev.to_string(), curr.to_string())) {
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
        self.by_syl.clear();
        self.by_initials.clear();
        self.bigrams.clear();
        self.suppressed.clear();
        self.english.clear();
        self.wal_records = 0;
        self.total_commits = 0;
        self.commit_seq = 0;
        if let Some(dir) = &self.dir {
            let _ = fs::remove_file(dir.join("user_lexicon.wal"));
            let _ = fs::remove_file(dir.join("user_lexicon.zusr"));
        }
        Ok(())
    }

    pub fn compact(&mut self) -> Result<(), DictError> {
        let Some(dir) = &self.dir else {
            return Ok(());
        };
        let snap = UserSnapshot {
            words: self.by_syl.values().flatten().cloned().collect(),
            bigrams: self
                .bigrams
                .iter()
                .map(|((p, c), (cnt, ts))| (p.clone(), c.clone(), *cnt, *ts))
                .collect(),
            suppressed: self.suppressed.iter().cloned().collect(),
            english: self.english.values().cloned().collect(),
        };
        let json = serde_json::to_vec(&snap).map_err(|_| DictError::InvalidFormat)?;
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

        let wal = dir.join("user_lexicon.wal");
        if wal.exists() {
            fs::write(&wal, b"")?;
        }
        self.wal_records = 0;
        Ok(())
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
        snap.words.sort_by_key(|w| w.last_ts_ms);
        for mut w in snap.words {
            self.commit_seq = self.commit_seq.saturating_add(1);
            w.last_seq = self.commit_seq;
            self.total_commits += w.count as u64;
            self.index_initials(&w.word, &w.syllable_key, w.count, w.last_ts_ms, w.last_seq);
            self.by_syl.entry(w.syllable_key.clone()).or_default().push(w);
        }
        for (p, c, cnt, ts) in snap.bigrams {
            self.bigrams.insert((p, c), (cnt, ts));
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

    fn replay_wal(&mut self, path: &Path) -> Result<(), DictError> {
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
            if let Ok(op) = serde_json::from_slice::<WalOp>(payload) {
                match op {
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

    fn append_wal(&mut self, op: &WalOp) -> Result<(), DictError> {
        let Some(dir) = &self.dir else {
            return Ok(());
        };
        let Ok(payload) = serde_json::to_vec(op) else {
            return Ok(());
        };
        let crc = crc32fast::hash(&payload);
        let mut frame = vec![0u8; 12 + payload.len()];
        frame[0..4].copy_from_slice(&WAL_MAGIC);
        put_u32(&mut frame, 4, payload.len() as u32);
        put_u32(&mut frame, 8, crc);
        frame[12..].copy_from_slice(&payload);

        let wal_path = dir.join("user_lexicon.wal");
        let mut file = OpenOptions::new().create(true).append(true).open(wal_path)?;
        file.write_all(&frame)?;
        self.wal_records += 1;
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
        self.index_initials(&word, &syl_key, 1, ts_ms, seq);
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
        self.bigrams
            .entry((prev, curr))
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

    fn index_initials(&mut self, word: &str, syl_key: &str, count: u32, ts_ms: u64, seq: u64) {
        let ikey = syllable_key_to_initials(syl_key);
        if ikey.is_empty() {
            return;
        }
        let list = self.by_initials.entry(ikey).or_default();
        if let Some(item) = list
            .iter_mut()
            .find(|(w, sk, _, _, _)| w == word && sk == syl_key)
        {
            item.2 = item.2.saturating_add(count);
            item.3 = item.3.max(ts_ms);
            item.4 = item.4.max(seq);
        } else {
            list.push((word.to_string(), syl_key.to_string(), count, ts_ms, seq));
        }
    }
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
    let freq_part = ((count as f64) + 1.0).ln() * 180.0;
    let age_ms = now_ms.saturating_sub(last_ts_ms) as f64;
    let age_minutes = age_ms / 60_000.0;
    let age_hours = age_ms / 3_600_000.0;
    let seq_gap = current_seq.saturating_sub(last_seq);
    let mru_base = match seq_gap {
        0 => 1800.0,
        1 => 950.0,
        2 => 550.0,
        3..=5 => 250.0,
        _ => 0.0,
    };
    let seq_part = mru_base * (-age_minutes / 45.0).exp();
    let recency_part = 720.0 * (-age_hours / 48.0).exp() + 450.0 * (-age_minutes / 30.0).exp();
    (freq_part + seq_part + recency_part + 220.0)
        .round()
        .clamp(100.0, 3200.0) as i16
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
}

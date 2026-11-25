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
}

#[derive(Debug)]
pub struct UserLexicon {
    dir: Option<PathBuf>,
    by_syl: FxHashMap<String, Vec<UserWordEntry>>,
    by_initials: FxHashMap<String, Vec<(String, String, u32, u64)>>,
    bigrams: FxHashMap<(String, String), (u32, u64)>,
    suppressed: FxHashSet<String>,
    custom_phrases: FxHashMap<String, Vec<CustomPhrase>>,
    wal_records: usize,
    total_commits: u64,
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
            custom_phrases: FxHashMap::default(),
            wal_records: 0,
            total_commits: 0,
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
            let list = self.by_syl.entry(key.clone()).or_default();
            if let Some(existing) = list.iter_mut().find(|e| e.word == *word) {
                existing.count = existing.count.saturating_add(boost);
                existing.last_ts_ms = existing.last_ts_ms.max(ts_ms);
            } else {
                list.push(UserWordEntry {
                    word: word.clone(),
                    syllable_key: key.clone(),
                    count: boost,
                    last_ts_ms: ts_ms,
                });
                self.index_initials(word, &key, boost, ts_ms);
            }
            count += 1;
        }
        let _ = self.compact();
        count
    }

    pub fn lookup_exact(&self, syllables: &[SyllableId], now_ms: u64) -> Vec<(String, i16)> {
        if syllables.is_empty() {
            return Vec::new();
        }
        let key = syllables_to_key(syllables);
        let Some(entries) = self.by_syl.get(&key) else {
            return Vec::new();
        };
        let mut out: Vec<(String, i16)> = entries
            .iter()
            .filter(|e| !self.suppressed.contains(&e.word))
            .map(|e| (e.word.clone(), compute_user_boost(e.count, e.last_ts_ms, now_ms)))
            .collect();
        out.sort_by(|a, b| b.1.cmp(&a.1));
        out
    }

    pub fn lookup_initials(&self, initials: &[u8], now_ms: u64, limit: usize) -> Vec<(String, i16)> {
        let Ok(ikey) = std::str::from_utf8(initials) else {
            return Vec::new();
        };
        let Some(entries) = self.by_initials.get(ikey) else {
            return Vec::new();
        };
        let mut out: Vec<(String, i16)> = entries
            .iter()
            .filter(|(w, _, _, _)| !self.suppressed.contains(w))
            .map(|(w, _, cnt, ts)| (w.clone(), compute_user_boost(*cnt, *ts, now_ms)))
            .collect();
        out.sort_by(|a, b| b.1.cmp(&a.1));
        out.truncate(limit);
        out
    }

    pub fn bigram_bonus(&self, prev: &str, curr: &str, now_ms: u64) -> i16 {
        if let Some(&(cnt, ts)) = self.bigrams.get(&(prev.to_string(), curr.to_string())) {
            return compute_user_boost(cnt, ts, now_ms).min(1800);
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
        self.wal_records = 0;
        self.total_commits = 0;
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
        let snap: UserSnapshot =
            serde_json::from_slice(payload).map_err(|_| DictError::InvalidFormat)?;
        for w in snap.words {
            self.total_commits += w.count as u64;
            self.index_initials(&w.word, &w.syllable_key, w.count, w.last_ts_ms);
            self.by_syl.entry(w.syllable_key.clone()).or_default().push(w);
        }
        for (p, c, cnt, ts) in snap.bigrams {
            self.bigrams.insert((p, c), (cnt, ts));
        }
        for s in snap.suppressed {
            self.suppressed.insert(s);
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
        let list = self.by_syl.entry(syl_key.clone()).or_default();
        if let Some(existing) = list.iter_mut().find(|e| e.word == word) {
            existing.count = existing.count.saturating_add(1);
            existing.last_ts_ms = ts_ms;
        } else {
            list.push(UserWordEntry {
                word: word.clone(),
                syllable_key: syl_key.clone(),
                count: 1,
                last_ts_ms: ts_ms,
            });
        }
        self.index_initials(&word, &syl_key, 1, ts_ms);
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
        for list in self.by_syl.values_mut() {
            list.retain(|e| e.word != word);
        }
        for list in self.by_initials.values_mut() {
            list.retain(|(w, _, _, _)| w != word);
        }
    }

    fn index_initials(&mut self, word: &str, syl_key: &str, count: u32, ts_ms: u64) {
        let ikey = syllable_key_to_initials(syl_key);
        if ikey.len() < 2 {
            return;
        }
        let list = self.by_initials.entry(ikey).or_default();
        if let Some(item) = list.iter_mut().find(|(w, sk, _, _)| w == word && sk == syl_key) {
            item.2 = item.2.saturating_add(count);
            item.3 = item.3.max(ts_ms);
        } else {
            list.push((word.to_string(), syl_key.to_string(), count, ts_ms));
        }
    }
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

fn compute_user_boost(count: u32, last_ts_ms: u64, now_ms: u64) -> i16 {
    let freq_part = ((count as f64) + 1.0).ln() * 480.0;
    let age_hours = now_ms.saturating_sub(last_ts_ms) as f64 / 3_600_000.0;
    let recency_part = 520.0 * (-age_hours / 72.0).exp();
    (freq_part + recency_part + 220.0).round().clamp(100.0, 2600.0) as i16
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
}

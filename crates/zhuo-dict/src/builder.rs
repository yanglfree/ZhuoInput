use crate::error::DictError;
use crate::format::{
    hash_str, pack_initials, put_i16, put_u16, put_u32, put_u64, ZdictHeader, BIGRAM_RECORD_SIZE,
    ENTRY_RECORD_SIZE, INITIALS_RECORD_SIZE, S2T_CHAR_RECORD_SIZE, S2T_PHRASE_RECORD_SIZE,
    SINGLE_SYL_SLOTS, TRIE_NODE_SIZE, ZDICT_HEADER_SIZE, ZDICT_VERSION,
};
use crate::system_dict::SystemDict;
use rustc_hash::FxHashMap;
use std::collections::VecDeque;
use std::fs::File;
use std::io::Write;
use std::path::Path;
use zhuo_pinyin::SyllableId;

#[derive(Debug, Clone)]
pub struct RawWordEntry {
    pub word: String,
    pub syllables: Vec<SyllableId>,
    pub weight: f64,
}

#[derive(Debug, Default)]
pub struct DictBuilder {
    entries: Vec<RawWordEntry>,
    curated_entries: Vec<RawWordEntry>,
    corpus_unigrams: FxHashMap<String, f64>,
    bigrams: Vec<(String, String, f64)>,
    s2t_chars: FxHashMap<char, char>,
    s2t_phrases: FxHashMap<String, String>,
}

impl DictBuilder {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn add_entries<I: IntoIterator<Item = RawWordEntry>>(&mut self, iter: I) {
        self.entries.extend(iter);
    }

    pub fn add_curated_entries<I: IntoIterator<Item = RawWordEntry>>(&mut self, iter: I) {
        self.curated_entries.extend(iter);
    }

    pub fn add_corpus_unigrams<I: IntoIterator<Item = (String, f64)>>(&mut self, iter: I) {
        for (word, weight) in iter {
            if word.is_empty() || !weight.is_finite() || weight <= 0.0 {
                continue;
            }
            self.corpus_unigrams
                .entry(word)
                .and_modify(|cur| {
                    if weight > *cur {
                        *cur = weight;
                    }
                })
                .or_insert(weight);
        }
    }

    pub fn add_bigrams<I: IntoIterator<Item = (String, String, f64)>>(&mut self, iter: I) {
        self.bigrams.extend(iter);
    }

    pub fn add_s2t_chars<I: IntoIterator<Item = (char, char)>>(&mut self, iter: I) {
        for (s, t) in iter {
            self.s2t_chars.insert(s, t);
        }
    }

    pub fn add_s2t_phrases<I: IntoIterator<Item = (String, String)>>(&mut self, iter: I) {
        for (s, t) in iter {
            self.s2t_phrases.insert(s, t);
        }
    }

    pub fn build_bytes(self) -> Result<Vec<u8>, DictError> {
        // 1. Deduplicate (word, syllables) keeping max weight
        let mut dedup: FxHashMap<(String, Vec<SyllableId>), f64> =
            FxHashMap::with_capacity_and_hasher(
                self.entries.len() + self.curated_entries.len(),
                Default::default(),
            );
        for e in self.entries {
            if e.word.is_empty() || e.syllables.is_empty() || e.syllables.len() > 16 {
                continue;
            }
            let key = (e.word, e.syllables);
            let w = e.weight.max(1.0);
            dedup
                .entry(key)
                .and_modify(|cur| {
                    if w > *cur {
                        *cur = w;
                    }
                })
                .or_insert(w);
        }

        // Recalibrate base weights from corpus unigrams when provided, preserving
        // polyphonic reading ratios per word (e.g. `的 de/di`).
        if !self.corpus_unigrams.is_empty() {
            let mut word_base_sum: FxHashMap<String, f64> =
                FxHashMap::with_capacity_and_hasher(dedup.len(), Default::default());
            let mut uncalibrated_max = 1.0_f64;
            for ((word, _), &w) in &dedup {
                uncalibrated_max = uncalibrated_max.max(w);
                *word_base_sum.entry(word.clone()).or_insert(0.0) += w;
            }
            let max_corpus = self
                .corpus_unigrams
                .values()
                .copied()
                .fold(1.0_f64, f64::max);
            let uncalibrated_scale = (max_corpus / uncalibrated_max) * 0.08;
            for ((word, syls), w) in &mut dedup {
                // Only replace 1..=2 syllable weights from corpus unigrams; 3+ syllable entries
                // keep their curated dictionary balance so corpus segmentation never inverts
                // compositional pairs like `他是一个` vs `它是一个`.
                if syls.len() <= 2 {
                    if let Some(&target_w) = self.corpus_unigrams.get(word) {
                        let base_sum = word_base_sum.get(word).copied().unwrap_or(0.0);
                        if base_sum > 0.0 {
                            *w = (target_w * (*w / base_sum)).max(1.0);
                        } else {
                            *w = target_w.max(1.0);
                        }
                        continue;
                    }
                }
                *w = (*w * uncalibrated_scale).max(1.0);
            }
        }

        if !self.curated_entries.is_empty() {
            let recalibrated_max = dedup.values().copied().fold(1.0_f64, f64::max);
            let curated_max = self
                .curated_entries
                .iter()
                .map(|e| e.weight.max(1.0))
                .fold(1.0_f64, f64::max);
            let has_corpus = !self.corpus_unigrams.is_empty();
            let curated_scale = if !has_corpus {
                1.0
            } else {
                (recalibrated_max / curated_max) * 0.02
            };
            for e in self.curated_entries {
                if e.word.is_empty() || e.syllables.is_empty() || e.syllables.len() > 16 {
                    continue;
                }
                let is_single = e.syllables.len() == 1;
                let key = (e.word, e.syllables);
                // Never override corpus-calibrated 1-char weights with static seed weights.
                if has_corpus && is_single && dedup.contains_key(&key) {
                    continue;
                }
                let w = (e.weight.max(1.0) * curated_scale).max(1.0);
                dedup
                    .entry(key)
                    .and_modify(|cur| {
                        if w > *cur {
                            *cur = w;
                        }
                    })
                    .or_insert(w);
            }
        }

        let max_weight = dedup
            .values()
            .copied()
            .fold(1.0_f64, f64::max)
            .max(100.0);

        struct CompiledItem {
            word: String,
            syllables: Vec<SyllableId>,
            unigram_q8: i16,
        }

        let mut items: Vec<CompiledItem> = Vec::with_capacity(dedup.len());
        for ((word, syllables), w) in dedup {
            // Quantize log-probability relative to max_weight in Q8 scale:
            // Range roughly [-4500, 0]
            let ratio = (w / max_weight).clamp(1e-8, 1.0);
            let logp = ratio.ln() * 256.0;
            let unigram_q8 = logp.round().clamp(-30000.0, 0.0) as i16;
            items.push(CompiledItem {
                word,
                syllables,
                unigram_q8,
            });
        }

        // 2. Sort items:
        //    - Single-syllable items first, ordered by (syllables[0], -unigram_q8, word)
        //    - Multi-syllable items next, ordered lexicographically by (syllables, -unigram_q8, word)
        //      so each exact syllable sequence forms one contiguous slice directly indexed by the
        //      v2 SyllableTrie in strictly ascending child `syl_id` order.
        items.sort_by(|a, b| {
            let a_single = a.syllables.len() == 1;
            let b_single = b.syllables.len() == 1;
            match (a_single, b_single) {
                (true, false) => std::cmp::Ordering::Less,
                (false, true) => std::cmp::Ordering::Greater,
                (true, true) => (a.syllables[0].0, std::cmp::Reverse(a.unigram_q8), &a.word)
                    .cmp(&(b.syllables[0].0, std::cmp::Reverse(b.unigram_q8), &b.word)),
                (false, false) => a
                    .syllables
                    .cmp(&b.syllables)
                    .then_with(|| b.unigram_q8.cmp(&a.unigram_q8))
                    .then_with(|| a.word.cmp(&b.word)),
            }
        });

        // 3. Build single_syl_table & compact v2 SyllableTrie (replaces v1 multi_buckets)
        let mut single_slots = vec![(0u32, 0u32); SINGLE_SYL_SLOTS];

        let mut i = 0usize;
        while i < items.len() && items[i].syllables.len() == 1 {
            let sid = items[i].syllables[0].0 as usize;
            let start = i as u32;
            while i < items.len()
                && items[i].syllables.len() == 1
                && items[i].syllables[0].0 as usize == sid
            {
                i += 1;
            }
            if sid < SINGLE_SYL_SLOTS {
                single_slots[sid] = (start, i as u32 - start);
            }
        }

        struct BuildTrieNode {
            syl_id: u16,
            max_subtree_q8: i16,
            entry_start: u32,
            entry_count: u16,
            children: Vec<usize>,
        }
        struct FlatTrieNode {
            syl_id: u16,
            max_subtree_q8: i16,
            child_start: u32,
            child_count: u16,
            entry_count: u16,
            entry_start: u32,
        }

        let mut flat_trie: Vec<FlatTrieNode> = Vec::new();
        if i < items.len() {
            let mut build_nodes: Vec<BuildTrieNode> = Vec::with_capacity((items.len() - i).min(1_000_000));
            build_nodes.push(BuildTrieNode {
                syl_id: 0,
                max_subtree_q8: i16::MIN,
                entry_start: 0,
                entry_count: 0,
                children: Vec::new(),
            });

            while i < items.len() {
                let start = i;
                let syls = &items[start].syllables;
                let bucket_max_q8 = items[start].unigram_q8;
                i += 1;
                while i < items.len() && items[i].syllables == *syls {
                    i += 1;
                }
                let count = (i - start).min(u16::MAX as usize) as u16;

                let mut cur = 0usize;
                if bucket_max_q8 > build_nodes[cur].max_subtree_q8 {
                    build_nodes[cur].max_subtree_q8 = bucket_max_q8;
                }
                for &sid in syls {
                    // Because buckets are visited in lexicographic order of `syllables`, any
                    // existing child matching `sid` is guaranteed to be `children.last()`.
                    let next = match build_nodes[cur].children.last().copied() {
                        Some(last_idx) if build_nodes[last_idx].syl_id == sid.0 => last_idx,
                        _ => {
                            let new_idx = build_nodes.len();
                            build_nodes.push(BuildTrieNode {
                                syl_id: sid.0,
                                max_subtree_q8: bucket_max_q8,
                                entry_start: 0,
                                entry_count: 0,
                                children: Vec::new(),
                            });
                            build_nodes[cur].children.push(new_idx);
                            new_idx
                        }
                    };
                    cur = next;
                    if bucket_max_q8 > build_nodes[cur].max_subtree_q8 {
                        build_nodes[cur].max_subtree_q8 = bucket_max_q8;
                    }
                }
                build_nodes[cur].entry_start = start as u32;
                build_nodes[cur].entry_count = count;
            }

            // Flatten into BFS/CSR order so every node's children occupy a contiguous slice
            // sorted by ascending `syl_id` and depth-1 syllables stay hot in L1 cache.
            flat_trie.reserve_exact(build_nodes.len());
            flat_trie.push(FlatTrieNode {
                syl_id: build_nodes[0].syl_id,
                max_subtree_q8: build_nodes[0].max_subtree_q8,
                child_start: 0,
                child_count: 0,
                entry_count: build_nodes[0].entry_count,
                entry_start: build_nodes[0].entry_start,
            });
            let mut queue: VecDeque<(usize, usize)> = VecDeque::with_capacity(build_nodes.len().min(65536));
            queue.push_back((0, 0));
            while let Some((flat_idx, build_idx)) = queue.pop_front() {
                let child_count = build_nodes[build_idx].children.len();
                if child_count == 0 {
                    continue;
                }
                let child_start = flat_trie.len() as u32;
                flat_trie[flat_idx].child_start = child_start;
                flat_trie[flat_idx].child_count = child_count as u16;
                for &child_build_idx in &build_nodes[build_idx].children {
                    let cn = &build_nodes[child_build_idx];
                    let child_flat_idx = flat_trie.len();
                    flat_trie.push(FlatTrieNode {
                        syl_id: cn.syl_id,
                        max_subtree_q8: cn.max_subtree_q8,
                        child_start: 0,
                        child_count: 0,
                        entry_count: cn.entry_count,
                        entry_start: cn.entry_start,
                    });
                    queue.push_back((child_flat_idx, child_build_idx));
                }
            }
        }

        // 4. Build Initials Index (for 2..=8 syllable entries, top 16 per packed_initials key)
        let mut initials_by_key: FxHashMap<u64, Vec<(i16, u32)>> = FxHashMap::default();
        for (eid, item) in items.iter().enumerate() {
            if item.syllables.len() < 2 || item.syllables.len() > 8 {
                continue;
            }
            let mut letters = [0u8; 8];
            for (idx, s) in item.syllables.iter().enumerate() {
                letters[idx] = s.initial_letter();
            }
            let packed = pack_initials(&letters[..item.syllables.len()]);
            if packed != 0 {
                initials_by_key
                    .entry(packed)
                    .or_default()
                    .push((item.unigram_q8, eid as u32));
            }
        }
        let mut initials_records: Vec<(u64, u32, i16)> = Vec::new();
        for (packed, mut vec) in initials_by_key {
            vec.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));
            for (q8, eid) in vec.into_iter().take(16) {
                initials_records.push((packed, eid, q8));
            }
        }
        initials_records.sort_by(|a, b| {
            a.0.cmp(&b.0)
                .then_with(|| b.2.cmp(&a.2))
                .then_with(|| a.1.cmp(&b.1))
        });

        // 5. Build Bigrams (signed Q8 bonuses/penalties, keeping max positive or negative override)
        let mut bigram_map: FxHashMap<(u32, u32), i16> = FxHashMap::default();
        for (prev, curr, w) in self.bigrams {
            if prev.is_empty() || curr.is_empty() || !w.is_finite() {
                continue;
            }
            let bonus = w.round().clamp(-16384.0, i16::MAX as f64) as i16;
            if bonus == 0 {
                continue;
            }
            let k = (hash_str(&prev), hash_str(&curr));
            bigram_map
                .entry(k)
                .and_modify(|cur| {
                    if (bonus < 0 && (*cur >= 0 || bonus < *cur))
                        || (bonus > 0 && *cur > 0 && bonus > *cur)
                    {
                        *cur = bonus;
                    }
                })
                .or_insert(bonus);
        }
        let mut bigram_records: Vec<(u32, u32, i16)> = bigram_map
            .into_iter()
            .map(|((p, c), b)| (p, c, b))
            .collect();
        bigram_records.sort_by_key(|r| (r.0, r.1));

        // 6. Build S2T chars & phrases
        let mut s2t_chars: Vec<(u32, u32)> = self
            .s2t_chars
            .into_iter()
            .map(|(s, t)| (s as u32, t as u32))
            .collect();
        s2t_chars.sort_by_key(|r| r.0);

        let mut s2t_phrases: Vec<(String, String)> = self.s2t_phrases.into_iter().collect();
        s2t_phrases.sort_by(|a, b| a.0.as_bytes().cmp(b.0.as_bytes()));

        // 7. Build pools (deduplicated string pool + syllable pool)
        let mut str_pool = Vec::<u8>::with_capacity(items.len() * 8);
        let mut str_dedup: FxHashMap<String, u32> = FxHashMap::default();
        let mut intern_str = |s: &str| -> (u32, u16) {
            if let Some(&off) = str_dedup.get(s) {
                return (off, s.len() as u16);
            }
            let off = str_pool.len() as u32;
            str_pool.extend_from_slice(s.as_bytes());
            str_dedup.insert(s.to_string(), off);
            (off, s.len() as u16)
        };

        let mut syl_pool = Vec::<u16>::with_capacity(items.len() * 2);
        struct EncodedEntry {
            text_off: u32,
            text_len: u16,
            unigram_q8: i16,
            syl_off: u32,
            syl_len: u8,
        }
        let mut encoded_entries = Vec::with_capacity(items.len());
        for item in &items {
            let (text_off, text_len) = intern_str(&item.word);
            let syl_off = syl_pool.len() as u32;
            for s in &item.syllables {
                syl_pool.push(s.0);
            }
            encoded_entries.push(EncodedEntry {
                text_off,
                text_len,
                unigram_q8: item.unigram_q8,
                syl_off,
                syl_len: item.syllables.len() as u8,
            });
        }

        let mut encoded_s2t_phrases = Vec::with_capacity(s2t_phrases.len());
        for (simp, trad) in &s2t_phrases {
            let (s_off, s_len) = intern_str(simp);
            let (t_off, t_len) = intern_str(trad);
            encoded_s2t_phrases.push((s_off, s_len, t_off, t_len));
        }

        // 8. Compute offsets
        let single_offset = ZDICT_HEADER_SIZE;
        let trie_offset = single_offset + SINGLE_SYL_SLOTS * 8;
        let multi_offset = trie_offset;
        let entries_offset = trie_offset + flat_trie.len() * TRIE_NODE_SIZE;
        let initials_offset = entries_offset + encoded_entries.len() * ENTRY_RECORD_SIZE;
        let bigrams_offset = initials_offset + initials_records.len() * INITIALS_RECORD_SIZE;
        let s2t_chars_offset = bigrams_offset + bigram_records.len() * BIGRAM_RECORD_SIZE;
        let s2t_phrases_offset = s2t_chars_offset + s2t_chars.len() * S2T_CHAR_RECORD_SIZE;
        let syl_pool_offset = s2t_phrases_offset + encoded_s2t_phrases.len() * S2T_PHRASE_RECORD_SIZE;
        let syl_pool_len = syl_pool.len() * 2;
        let str_pool_offset = syl_pool_offset + syl_pool_len;
        let str_pool_len = str_pool.len();
        let total_size = str_pool_offset + str_pool_len;

        let mut out = vec![0u8; total_size];

        // Write sections
        for (idx, &(start, count)) in single_slots.iter().enumerate() {
            let off = single_offset + idx * 8;
            put_u32(&mut out, off, start);
            put_u32(&mut out, off + 4, count);
        }

        for (idx, node) in flat_trie.iter().enumerate() {
            let off = trie_offset + idx * TRIE_NODE_SIZE;
            put_u16(&mut out, off, node.syl_id);
            put_i16(&mut out, off + 2, node.max_subtree_q8);
            put_u32(&mut out, off + 4, node.child_start);
            put_u16(&mut out, off + 8, node.child_count);
            put_u16(&mut out, off + 10, node.entry_count);
            put_u32(&mut out, off + 12, node.entry_start);
        }

        for (idx, e) in encoded_entries.iter().enumerate() {
            let off = entries_offset + idx * ENTRY_RECORD_SIZE;
            put_u32(&mut out, off, e.text_off);
            put_u16(&mut out, off + 4, e.text_len);
            put_i16(&mut out, off + 6, e.unigram_q8);
            put_u32(&mut out, off + 8, e.syl_off);
            out[off + 12] = e.syl_len;
            out[off + 13] = 0;
            put_u16(&mut out, off + 14, 0);
        }

        for (idx, &(packed, eid, q8)) in initials_records.iter().enumerate() {
            let off = initials_offset + idx * INITIALS_RECORD_SIZE;
            put_u64(&mut out, off, packed);
            put_u32(&mut out, off + 8, eid);
            put_i16(&mut out, off + 12, q8);
            put_u16(&mut out, off + 14, 0);
        }

        for (idx, &(p, c, b)) in bigram_records.iter().enumerate() {
            let off = bigrams_offset + idx * BIGRAM_RECORD_SIZE;
            put_u32(&mut out, off, p);
            put_u32(&mut out, off + 4, c);
            put_i16(&mut out, off + 8, b);
            put_u16(&mut out, off + 10, 0);
        }

        for (idx, &(s, t)) in s2t_chars.iter().enumerate() {
            let off = s2t_chars_offset + idx * S2T_CHAR_RECORD_SIZE;
            put_u32(&mut out, off, s);
            put_u32(&mut out, off + 4, t);
        }

        for (idx, &(s_off, s_len, t_off, t_len)) in encoded_s2t_phrases.iter().enumerate() {
            let off = s2t_phrases_offset + idx * S2T_PHRASE_RECORD_SIZE;
            put_u32(&mut out, off, s_off);
            put_u16(&mut out, off + 4, s_len);
            put_u32(&mut out, off + 6, t_off);
            put_u16(&mut out, off + 10, t_len);
        }

        for (idx, &sid) in syl_pool.iter().enumerate() {
            put_u16(&mut out, syl_pool_offset + idx * 2, sid);
        }

        out[str_pool_offset..str_pool_offset + str_pool_len].copy_from_slice(&str_pool);

        let payload_crc32 = crc32fast::hash(&out[ZDICT_HEADER_SIZE..]);

        let header = ZdictHeader {
            version: ZDICT_VERSION,
            flags: 0,
            entry_count: encoded_entries.len() as u32,
            bigram_count: bigram_records.len() as u32,
            initials_count: initials_records.len() as u32,
            multi_bucket_count: 0,
            s2t_char_count: s2t_chars.len() as u32,
            s2t_phrase_count: encoded_s2t_phrases.len() as u32,
            payload_crc32,
            single_offset: single_offset as u32,
            multi_offset: multi_offset as u32,
            entries_offset: entries_offset as u32,
            initials_offset: initials_offset as u32,
            bigrams_offset: bigrams_offset as u32,
            s2t_chars_offset: s2t_chars_offset as u32,
            s2t_phrases_offset: s2t_phrases_offset as u32,
            syl_pool_offset: syl_pool_offset as u32,
            syl_pool_len: syl_pool_len as u32,
            str_pool_offset: str_pool_offset as u32,
            str_pool_len: str_pool_len as u32,
            trie_offset: trie_offset as u32,
            trie_node_count: flat_trie.len() as u32,
        };
        header.write_to(&mut out);
        Ok(out)
    }

    pub fn write_to_file<P: AsRef<Path>>(self, path: P) -> Result<SystemDict, DictError> {
        let path_ref = path.as_ref();
        if let Some(parent) = path_ref.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let bytes = self.build_bytes()?;
        let tmp = path_ref.with_extension("zdict.tmp");
        {
            let mut f = File::create(&tmp)?;
            f.write_all(&bytes)?;
            f.sync_all()?;
        }
        std::fs::rename(&tmp, path_ref)?;
        SystemDict::open_mmap_verified(path_ref)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use zhuo_pinyin::lookup_syllable;

    #[test]
    fn builder_and_system_dict_roundtrip() {
        let mut b = DictBuilder::new();
        b.add_entries([
            RawWordEntry {
                word: "你好".into(),
                syllables: vec![lookup_syllable("ni").unwrap(), lookup_syllable("hao").unwrap()],
                weight: 50000.0,
            },
            RawWordEntry {
                word: "你".into(),
                syllables: vec![lookup_syllable("ni").unwrap()],
                weight: 90000.0,
            },
            RawWordEntry {
                word: "西安".into(),
                syllables: vec![lookup_syllable("xi").unwrap(), lookup_syllable("an").unwrap()],
                weight: 25000.0,
            },
            RawWordEntry {
                word: "头发".into(),
                syllables: vec![
                    lookup_syllable("tou").unwrap(),
                    lookup_syllable("fa").unwrap(),
                ],
                weight: 8000.0,
            },
        ]);
        b.add_bigrams([("今天".into(), "天气".into(), 1000.0)]);
        b.add_s2t_chars([('发', '發'), ('头', '頭'), ('简', '簡')]);
        b.add_s2t_phrases([("头发".into(), "頭髮".into()), ("以后".into(), "以後".into())]);

        let bytes = b.build_bytes().unwrap();
        let dict = SystemDict::from_bytes(bytes).unwrap();
        assert_eq!(dict.entry_count(), 4);

        let ni_hao = dict.lookup_exact(
            &[lookup_syllable("ni").unwrap(), lookup_syllable("hao").unwrap()],
            10,
        );
        assert_eq!(ni_hao[0].word, "你好");

        let nh = dict.lookup_initials(b"nh", 10);
        assert_eq!(nh[0].word, "你好");

        assert!(dict.bigram_bonus("今天", "天气") > 0);
        assert_eq!(dict.convert_s2t("头发以后"), "頭髮以後");
    }

    #[test]
    fn bigram_builder_merges_duplicates_clamps_i16_and_skips_empty_prev() {
        let mut b = DictBuilder::new();
        b.add_entries([RawWordEntry {
            word: "测试".into(),
            syllables: vec![lookup_syllable("ce").unwrap(), lookup_syllable("shi").unwrap()],
            weight: 1000.0,
        }]);
        b.add_bigrams([
            ("".into(), "天气".into(), 500.0),
            ("今天".into(), "".into(), 500.0),
            ("今天".into(), "天气".into(), 120.0),
            ("今天".into(), "天气".into(), 650.0),
            ("今天".into(), "下雨".into(), 999_999.0),
            ("无效".into(), "零分".into(), 0.0),
            ("把".into(), "$".into(), -900.0),
            ("超级".into(), "负分".into(), -999_999.0),
        ]);

        let dict = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        assert_eq!(dict.bigram_count(), 4);
        assert_eq!(dict.bigram_bonus("今天", "天气"), 650);
        assert_eq!(dict.bigram_bonus("今天", "下雨"), i16::MAX);
        assert_eq!(dict.bigram_bonus("", "天气"), 0);
        assert_eq!(dict.bigram_bonus("无效", "零分"), 0);
        assert_eq!(dict.bigram_bonus("把", "$"), -900);
        assert_eq!(dict.bigram_bonus("超级", "负分"), -16384);
    }

    #[test]
    fn corpus_unigrams_preserve_polyphonic_ratios_and_curated_fallback() {
        let mut b = DictBuilder::new();
        b.add_entries([
            RawWordEntry {
                word: "的".into(),
                syllables: vec![lookup_syllable("de").unwrap()],
                weight: 900.0,
            },
            RawWordEntry {
                word: "的".into(),
                syllables: vec![lookup_syllable("di").unwrap()],
                weight: 100.0,
            },
            RawWordEntry {
                word: "优点".into(),
                syllables: vec![lookup_syllable("you").unwrap(), lookup_syllable("dian").unwrap()],
                weight: 500_000.0,
            },
            RawWordEntry {
                word: "有点".into(),
                syllables: vec![lookup_syllable("you").unwrap(), lookup_syllable("dian").unwrap()],
                weight: 500_000.0,
            },
        ]);
        b.add_curated_entries([RawWordEntry {
            word: "卓输入法".into(),
            syllables: vec![
                lookup_syllable("zhuo").unwrap(),
                lookup_syllable("shu").unwrap(),
                lookup_syllable("ru").unwrap(),
                lookup_syllable("fa").unwrap(),
            ],
            weight: 200_000.0,
        }]);
        b.add_corpus_unigrams([
            ("的".into(), 10_000_000.0),
            ("有点".into(), 1_000_000.0),
            ("优点".into(), 100_000.0),
        ]);

        let dict = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let de = dict.lookup_exact(&[lookup_syllable("de").unwrap()], 4);
        let di = dict.lookup_exact(&[lookup_syllable("di").unwrap()], 4);
        assert!(de[0].unigram_q8 > di[0].unigram_q8);
        let youdian = dict.lookup_exact(
            &[lookup_syllable("you").unwrap(), lookup_syllable("dian").unwrap()],
            4,
        );
        assert_eq!(youdian[0].word, "有点");
        assert_eq!(youdian[1].word, "优点");
        let zhuo = dict.lookup_exact(
            &[
                lookup_syllable("zhuo").unwrap(),
                lookup_syllable("shu").unwrap(),
                lookup_syllable("ru").unwrap(),
                lookup_syllable("fa").unwrap(),
            ],
            4,
        );
        assert_eq!(zhuo[0].word, "卓输入法");
    }

    #[test]
    fn rejects_invalid_magic_bytes() {
        let mut bytes = DictBuilder::new().build_bytes().unwrap();
        bytes[0..8].copy_from_slice(b"BADMAGIC");
        assert!(matches!(
            SystemDict::from_bytes(bytes),
            Err(DictError::InvalidFormat)
        ));
    }

    #[test]
    fn rejects_unsupported_version() {
        let mut bytes = DictBuilder::new().build_bytes().unwrap();
        bytes[8..12].copy_from_slice(&99u32.to_le_bytes());
        assert!(matches!(
            SystemDict::from_bytes(bytes),
            Err(DictError::InvalidFormat)
        ));
    }

    #[test]
    fn rejects_payload_checksum_mismatch() {
        let mut b = DictBuilder::new();
        b.add_entries([RawWordEntry {
            word: "测试".into(),
            syllables: vec![lookup_syllable("ce").unwrap(), lookup_syllable("shi").unwrap()],
            weight: 100.0,
        }]);
        let mut bytes = b.build_bytes().unwrap();
        let last = bytes.len() - 1;
        bytes[last] ^= 0xFF;
        assert!(matches!(
            SystemDict::from_bytes(bytes),
            Err(DictError::ChecksumMismatch)
        ));
    }

    #[test]
    fn rejects_truncated_buffer() {
        let bytes = DictBuilder::new().build_bytes().unwrap();
        let truncated = bytes[..bytes.len() - 10].to_vec();
        assert!(matches!(
            SystemDict::from_bytes(truncated),
            Err(DictError::Truncated)
        ));
    }

    #[test]
    fn v2_syllable_trie_recalls_wans_even_when_ws_initials_bucket_is_saturated() {
        use crate::{SyllableMask, SyllableStep, UserLexicon};

        let mut b = DictBuilder::new();
        // Saturate the Top-16 `ws` initials bucket with 20 higher-frequency `wo/wei/wang/wu + s*`
        // words so `lookup_initials(b"ws", 16)` cannot see `晚上`.
        let distractors = [
            ("我是", "wo", "shi"),
            ("我说", "wo", "shuo"),
            ("网上", "wang", "shang"),
            ("卫生", "wei", "sheng"),
            ("无数", "wu", "shu"),
            ("为啥", "wei", "sha"),
            ("无视", "wu", "shi"),
            ("往事", "wang", "shi"),
            ("尾声", "wei", "sheng"),
            ("卧室", "wo", "shi"),
            ("微商", "wei", "shang"),
            ("外省", "wai", "sheng"),
            ("武术", "wu", "shu"),
            ("物色", "wu", "se"),
            ("无私", "wu", "si"),
            ("文史", "wen", "shi"),
            ("温室", "wen", "shi"),
            ("稳妥", "wen", "suo"),
            ("无所谓", "wu", "suo"),
            ("往生", "wang", "sheng"),
        ];
        for (i, &(w, s1, s2)) in distractors.iter().enumerate() {
            b.add_entries([RawWordEntry {
                word: w.into(),
                syllables: vec![lookup_syllable(s1).unwrap(), lookup_syllable(s2).unwrap()],
                weight: 500_000.0 - (i as f64) * 5_000.0,
            }]);
        }
        b.add_entries([
            RawWordEntry {
                word: "晚上".into(),
                syllables: vec![lookup_syllable("wan").unwrap(), lookup_syllable("shang").unwrap()],
                weight: 120_000.0,
            },
            RawWordEntry {
                word: "完善".into(),
                syllables: vec![lookup_syllable("wan").unwrap(), lookup_syllable("shan").unwrap()],
                weight: 90_000.0,
            },
            RawWordEntry {
                word: "万岁".into(),
                syllables: vec![lookup_syllable("wan").unwrap(), lookup_syllable("sui").unwrap()],
                weight: 60_000.0,
            },
            RawWordEntry {
                word: "晚期".into(),
                syllables: vec![lookup_syllable("wan").unwrap(), lookup_syllable("qi").unwrap()],
                weight: 40_000.0,
            },
            RawWordEntry {
                word: "为什么".into(),
                syllables: vec![
                    lookup_syllable("wei").unwrap(),
                    lookup_syllable("shen").unwrap(),
                    lookup_syllable("me").unwrap(),
                ],
                weight: 300_000.0,
            },
            RawWordEntry {
                word: "没有的".into(),
                syllables: vec![
                    lookup_syllable("mei").unwrap(),
                    lookup_syllable("you").unwrap(),
                    lookup_syllable("de").unwrap(),
                ],
                weight: 80_000.0,
            },
        ]);

        let dict = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        assert_eq!(dict.format_version(), 2);
        assert!(dict.has_syllable_trie());

        // Sanity: flat `ws` initials bucket is indeed saturated and misses `晚上`.
        assert!(
            dict.lookup_initials(b"ws", 16)
                .iter()
                .all(|e| e.word != "晚上"),
            "test setup expects ws initials bucket to be saturated"
        );

        let wan = lookup_syllable("wan").unwrap();
        let wei = lookup_syllable("wei").unwrap();
        let mei = lookup_syllable("mei").unwrap();
        let de = lookup_syllable("de").unwrap();

        // 1) Full-pinyin mixed `wan + s*`
        let hits_s = dict.lookup_syllable_pattern(
            &[
                SyllableStep::Exact(wan),
                SyllableStep::Mask(SyllableMask::from_initial_letter(b's')),
            ],
            8,
        );
        let words_s: Vec<&str> = hits_s.iter().map(|e| e.word).collect();
        assert_eq!(words_s, vec!["晚上", "完善", "万岁"]);

        // 2) T9 mixed `wan + 7(p/q/r/s)`
        let hits_7 = dict.lookup_syllable_pattern(
            &[
                SyllableStep::Exact(wan),
                SyllableStep::Mask(SyllableMask::from_t9_digit(b'7')),
            ],
            8,
        );
        let words_7: Vec<&str> = hits_7.iter().map(|e| e.word).collect();
        assert_eq!(words_7, vec!["晚上", "完善", "万岁", "晚期"]);

        // 3) Multi-letter prefix `wan + sh*`
        let hits_sh = dict.lookup_syllable_pattern(
            &[
                SyllableStep::Exact(wan),
                SyllableStep::Mask(SyllableMask::from_prefix("sh")),
            ],
            8,
        );
        let words_sh: Vec<&str> = hits_sh.iter().map(|e| e.word).collect();
        assert_eq!(words_sh, vec!["晚上", "完善"]);

        // 4) 3-syllable mixed T9 `wei + 7 + 6` -> `为什么`
        let hits_wsm = dict.lookup_syllable_pattern(
            &[
                SyllableStep::Exact(wei),
                SyllableStep::Mask(SyllableMask::from_t9_digit(b'7')),
                SyllableStep::Mask(SyllableMask::from_t9_digit(b'6')),
            ],
            4,
        );
        assert_eq!(hits_wsm.first().map(|e| e.word), Some("为什么"));

        // 5) Middle initial `mei + y* + de` -> `没有的`
        let hits_myd = dict.lookup_syllable_pattern(
            &[
                SyllableStep::Exact(mei),
                SyllableStep::Mask(SyllableMask::from_initial_letter(b'y')),
                SyllableStep::Exact(de),
            ],
            4,
        );
        assert_eq!(hits_myd.first().map(|e| e.word), Some("没有的"));

        // 6) UserLexicon pattern lookup matches learned entries too.
        let mut lex = UserLexicon::in_memory();
        lex.record_commit(
            "王小明",
            &[
                lookup_syllable("wang").unwrap(),
                lookup_syllable("xiao").unwrap(),
                lookup_syllable("ming").unwrap(),
            ],
            None,
            10_000,
        );
        let user_hits = lex.lookup_syllable_pattern(
            &[
                SyllableStep::Exact(lookup_syllable("wang").unwrap()),
                SyllableStep::Mask(SyllableMask::from_t9_digit(b'9')),
                SyllableStep::Mask(SyllableMask::from_t9_digit(b'6')),
            ],
            10_100,
            4,
        );
        assert_eq!(user_hits.first().map(|h| h.word.as_str()), Some("王小明"));
    }

    #[test]
    fn depth1_lookup_syllable_pattern_supports_exact_and_mask() {
        use crate::{SyllableMask, SyllableStep};

        let mut b = DictBuilder::new();
        b.add_entries([
            RawWordEntry {
                word: "我".into(),
                syllables: vec![lookup_syllable("wo").unwrap()],
                weight: 500_000.0,
            },
            RawWordEntry {
                word: "为".into(),
                syllables: vec![lookup_syllable("wei").unwrap()],
                weight: 300_000.0,
            },
            RawWordEntry {
                word: "你".into(),
                syllables: vec![lookup_syllable("ni").unwrap()],
                weight: 400_000.0,
            },
            RawWordEntry {
                word: "我是".into(),
                syllables: vec![lookup_syllable("wo").unwrap(), lookup_syllable("shi").unwrap()],
                weight: 900_000.0,
            },
        ]);
        let dict = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let mask_w = dict.lookup_syllable_pattern(
            &[SyllableStep::Mask(SyllableMask::from_initial_letter(b'w'))],
            4,
        );
        assert_eq!(
            mask_w.iter().map(|e| e.word).collect::<Vec<_>>(),
            vec!["我", "为"]
        );
        let exact_ni = dict.lookup_syllable_pattern(
            &[SyllableStep::Exact(lookup_syllable("ni").unwrap())],
            4,
        );
        assert_eq!(
            exact_ni.iter().map(|e| e.word).collect::<Vec<_>>(),
            vec!["你"]
        );
    }

    #[test]
    fn system_dict_reads_legacy_v1_format_backward_compatibly() {
        use crate::format::{
            hash_syllables, put_i16, put_u16, put_u32, ZdictHeader, ENTRY_RECORD_SIZE,
            MULTI_RECORD_SIZE, SINGLE_SYL_SLOTS, ZDICT_HEADER_SIZE, ZDICT_VERSION_V1,
        };
        use crate::{SyllableMask, SyllableStep};

        let wan = lookup_syllable("wan").unwrap();
        let shang = lookup_syllable("shang").unwrap();
        let syls = [wan, shang];
        let word = "晚上";

        let single_offset = ZDICT_HEADER_SIZE;
        let multi_offset = single_offset + SINGLE_SYL_SLOTS * 8;
        let entries_offset = multi_offset + MULTI_RECORD_SIZE;
        let initials_offset = entries_offset + ENTRY_RECORD_SIZE;
        let bigrams_offset = initials_offset;
        let s2t_chars_offset = bigrams_offset;
        let s2t_phrases_offset = s2t_chars_offset;
        let syl_pool_offset = s2t_phrases_offset;
        let syl_pool_len = 4;
        let str_pool_offset = syl_pool_offset + syl_pool_len;
        let str_pool_len = word.len();
        let mut out = vec![0u8; str_pool_offset + str_pool_len];

        // 1 multi bucket for `[wan, shang]`
        put_u16(&mut out, multi_offset, wan.0);
        out[multi_offset + 2] = 2;
        put_u32(&mut out, multi_offset + 4, hash_syllables(&syls));
        put_u32(&mut out, multi_offset + 8, 0);
        put_u32(&mut out, multi_offset + 12, 1);

        // 1 entry
        put_u32(&mut out, entries_offset, 0);
        put_u16(&mut out, entries_offset + 4, word.len() as u16);
        put_i16(&mut out, entries_offset + 6, -120);
        put_u32(&mut out, entries_offset + 8, 0);
        out[entries_offset + 12] = 2;

        // syl pool & str pool
        put_u16(&mut out, syl_pool_offset, wan.0);
        put_u16(&mut out, syl_pool_offset + 2, shang.0);
        out[str_pool_offset..str_pool_offset + str_pool_len].copy_from_slice(word.as_bytes());

        let crc = crc32fast::hash(&out[ZDICT_HEADER_SIZE..]);
        let header = ZdictHeader {
            version: ZDICT_VERSION_V1,
            flags: 0,
            entry_count: 1,
            bigram_count: 0,
            initials_count: 0,
            multi_bucket_count: 1,
            s2t_char_count: 0,
            s2t_phrase_count: 0,
            payload_crc32: crc,
            single_offset: single_offset as u32,
            multi_offset: multi_offset as u32,
            entries_offset: entries_offset as u32,
            initials_offset: initials_offset as u32,
            bigrams_offset: bigrams_offset as u32,
            s2t_chars_offset: s2t_chars_offset as u32,
            s2t_phrases_offset: s2t_phrases_offset as u32,
            syl_pool_offset: syl_pool_offset as u32,
            syl_pool_len: syl_pool_len as u32,
            str_pool_offset: str_pool_offset as u32,
            str_pool_len: str_pool_len as u32,
            trie_offset: 0,
            trie_node_count: 0,
        };
        header.write_to(&mut out);

        let dict = SystemDict::from_bytes(out).unwrap();
        assert_eq!(dict.format_version(), 1);
        assert!(!dict.has_syllable_trie());
        assert_eq!(dict.lookup_exact(&syls, 4)[0].word, "晚上");
        assert_eq!(dict.lookup_unigram_q8(&syls, "晚上"), Some(-120));
        assert!(dict
            .lookup_syllable_pattern(
                &[
                    SyllableStep::Exact(wan),
                    SyllableStep::Mask(SyllableMask::from_initial_letter(b's')),
                ],
                4
            )
            .is_empty());
    }
}

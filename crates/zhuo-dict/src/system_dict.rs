use crate::error::DictError;
use crate::format::{
    get_i16, get_u16, get_u32, get_u64, hash_str, hash_syllables, pack_initials, ZdictHeader,
    BIGRAM_RECORD_SIZE, ENTRY_RECORD_SIZE, INITIALS_RECORD_SIZE, MULTI_RECORD_SIZE,
    S2T_CHAR_RECORD_SIZE, S2T_PHRASE_RECORD_SIZE, SINGLE_SYL_SLOTS, ZDICT_HEADER_SIZE,
};
use memmap2::Mmap;
use std::fs::File;
use std::path::Path;
use zhuo_pinyin::SyllableId;

#[derive(Debug)]
enum DictBacking {
    Mmap(Mmap),
    Owned(Vec<u8>),
}

impl DictBacking {
    #[inline]
    fn as_bytes(&self) -> &[u8] {
        match self {
            DictBacking::Mmap(m) => m,
            DictBacking::Owned(v) => v,
        }
    }
}

#[derive(Debug, Clone, Copy)]
pub struct DictEntryRef<'a> {
    pub entry_id: u32,
    pub word: &'a str,
    pub unigram_q8: i16,
    pub syl_len: u8,
    pub flags: u8,
    syl_bytes: &'a [u8],
}

impl<'a> DictEntryRef<'a> {
    pub fn matches_syllables(&self, target: &[SyllableId]) -> bool {
        if self.syl_len as usize != target.len() {
            return false;
        }
        for (i, &t) in target.iter().enumerate() {
            let sid = get_u16(self.syl_bytes, i * 2);
            if sid != t.0 {
                return false;
            }
        }
        true
    }

    pub fn syllables(&self) -> Vec<SyllableId> {
        (0..self.syl_len as usize)
            .map(|i| SyllableId(get_u16(self.syl_bytes, i * 2)))
            .collect()
    }
}

#[derive(Debug)]
pub struct SystemDict {
    backing: DictBacking,
    header: ZdictHeader,
    /// In-memory 16-bit prefix index over sorted `bigram_records` (`prev_hash >> 16`).
    /// Keeps `.zdict` v1 untouched on disk while narrowing every lookup to ~15 contiguous records.
    bigram_buckets: Vec<u32>,
}

impl SystemDict {
    pub fn open_mmap<P: AsRef<Path>>(path: P) -> Result<Self, DictError> {
        let file = File::open(path)?;
        // SAFETY: The dictionary file is immutable once compiled and read-only mapped.
        let mmap = unsafe { Mmap::map(&file)? };
        Self::from_backing(DictBacking::Mmap(mmap))
    }

    pub fn from_bytes(bytes: Vec<u8>) -> Result<Self, DictError> {
        Self::from_backing(DictBacking::Owned(bytes))
    }

    fn from_backing(backing: DictBacking) -> Result<Self, DictError> {
        let buf = backing.as_bytes();
        let header = ZdictHeader::read_from(buf).ok_or(DictError::InvalidFormat)?;
        let expected_end = header.str_pool_offset as usize + header.str_pool_len as usize;
        if buf.len() < expected_end || expected_end < ZDICT_HEADER_SIZE {
            return Err(DictError::Truncated);
        }
        let crc = crc32fast::hash(&buf[ZDICT_HEADER_SIZE..expected_end]);
        if crc != header.payload_crc32 {
            return Err(DictError::ChecksumMismatch);
        }
        let total_bigrams = header.bigram_count as usize;
        let bigrams_end = header.bigrams_offset as usize + total_bigrams * BIGRAM_RECORD_SIZE;
        if bigrams_end > expected_end {
            return Err(DictError::Truncated);
        }
        let mut bigram_buckets = vec![0u32; 65_537];
        if total_bigrams > 0 {
            let base = header.bigrams_offset as usize;
            let mut cur_bucket = 0usize;
            for idx in 0..total_bigrams {
                let prev_hash = get_u32(buf, base + idx * BIGRAM_RECORD_SIZE);
                let b = (prev_hash >> 16) as usize;
                while cur_bucket < b {
                    cur_bucket += 1;
                    bigram_buckets[cur_bucket] = idx as u32;
                }
            }
            while cur_bucket < 65_536 {
                cur_bucket += 1;
                bigram_buckets[cur_bucket] = total_bigrams as u32;
            }
        }
        Ok(Self {
            backing,
            header,
            bigram_buckets,
        })
    }

    pub fn entry_count(&self) -> u32 {
        self.header.entry_count
    }

    pub fn bigram_count(&self) -> u32 {
        self.header.bigram_count
    }

    #[inline]
    fn bytes(&self) -> &[u8] {
        self.backing.as_bytes()
    }

    pub fn get_entry(&self, entry_id: u32) -> Option<DictEntryRef<'_>> {
        if entry_id >= self.header.entry_count {
            return None;
        }
        let buf = self.bytes();
        let off = self.header.entries_offset as usize + entry_id as usize * ENTRY_RECORD_SIZE;
        let text_off = get_u32(buf, off) as usize;
        let text_len = get_u16(buf, off + 4) as usize;
        let unigram_q8 = get_i16(buf, off + 6);
        let syl_off = get_u32(buf, off + 8) as usize;
        let syl_len = buf[off + 12];
        let flags = buf[off + 13];

        let str_start = self.header.str_pool_offset as usize + text_off;
        let word = std::str::from_utf8(&buf[str_start..str_start + text_len]).ok()?;
        let syl_start = self.header.syl_pool_offset as usize + syl_off * 2;
        let syl_bytes = &buf[syl_start..syl_start + (syl_len as usize) * 2];

        Some(DictEntryRef {
            entry_id,
            word,
            unigram_q8,
            syl_len,
            flags,
            syl_bytes,
        })
    }

    pub fn lookup_single(&self, syl: SyllableId, limit: usize) -> Vec<DictEntryRef<'_>> {
        let idx = syl.0 as usize;
        if idx == 0 || idx >= SINGLE_SYL_SLOTS {
            return Vec::new();
        }
        let buf = self.bytes();
        let slot_off = self.header.single_offset as usize + idx * 8;
        let start = get_u32(buf, slot_off);
        let count = get_u32(buf, slot_off + 4);
        let take = (count as usize).min(limit);
        let mut out = Vec::with_capacity(take);
        for i in 0..take {
            if let Some(entry) = self.get_entry(start + i as u32) {
                out.push(entry);
            }
        }
        out
    }

    pub fn lookup_exact(&self, syls: &[SyllableId], limit: usize) -> Vec<DictEntryRef<'_>> {
        let mut out = Vec::new();
        self.lookup_exact_into(syls, limit, &mut out);
        out
    }

    pub fn lookup_exact_into<'a>(
        &'a self,
        syls: &[SyllableId],
        limit: usize,
        out: &mut Vec<DictEntryRef<'a>>,
    ) {
        out.clear();
        if syls.is_empty() || limit == 0 {
            return;
        }
        if syls.len() == 1 {
            let idx = syls[0].0 as usize;
            if idx == 0 || idx >= SINGLE_SYL_SLOTS {
                return;
            }
            let buf = self.bytes();
            let slot_off = self.header.single_offset as usize + idx * 8;
            let start = get_u32(buf, slot_off);
            let count = get_u32(buf, slot_off + 4);
            let take = (count as usize).min(limit);
            for i in 0..take {
                if let Some(entry) = self.get_entry(start + i as u32) {
                    out.push(entry);
                }
            }
            return;
        }
        let target_key = (syls[0].0, syls.len() as u8, hash_syllables(syls));
        let buf = self.bytes();
        let total = self.header.multi_bucket_count as usize;
        if total == 0 {
            return;
        }
        let base = self.header.multi_offset as usize;

        let mut lo = 0usize;
        let mut hi = total;
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            let off = base + mid * MULTI_RECORD_SIZE;
            let k = (get_u16(buf, off), buf[off + 2], get_u32(buf, off + 4));
            if k < target_key {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if lo >= total {
            return;
        }
        let off = base + lo * MULTI_RECORD_SIZE;
        let k = (get_u16(buf, off), buf[off + 2], get_u32(buf, off + 4));
        if k != target_key {
            return;
        }
        let start = get_u32(buf, off + 8);
        let count = get_u32(buf, off + 12) as usize;
        for i in 0..count {
            if let Some(e) = self.get_entry(start + i as u32) {
                if e.matches_syllables(syls) {
                    out.push(e);
                    if out.len() >= limit {
                        break;
                    }
                }
            }
        }
    }

    /// Look up the system unigram Q8 score for an exact `(word, syllables)` pair without
    /// the top-N truncation of `lookup_exact_into`.
    pub fn lookup_unigram_q8(&self, syls: &[SyllableId], word: &str) -> Option<i16> {
        if syls.is_empty() || word.is_empty() {
            return None;
        }
        if syls.len() == 1 {
            let idx = syls[0].0 as usize;
            if idx == 0 || idx >= SINGLE_SYL_SLOTS {
                return None;
            }
            let buf = self.bytes();
            let slot_off = self.header.single_offset as usize + idx * 8;
            let start = get_u32(buf, slot_off);
            let count = get_u32(buf, slot_off + 4) as usize;
            for i in 0..count {
                if let Some(entry) = self.get_entry(start + i as u32) {
                    if entry.word == word {
                        return Some(entry.unigram_q8);
                    }
                }
            }
            return None;
        }
        let target_key = (syls[0].0, syls.len() as u8, hash_syllables(syls));
        let buf = self.bytes();
        let total = self.header.multi_bucket_count as usize;
        if total == 0 {
            return None;
        }
        let base = self.header.multi_offset as usize;
        let mut lo = 0usize;
        let mut hi = total;
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            let off = base + mid * MULTI_RECORD_SIZE;
            let k = (get_u16(buf, off), buf[off + 2], get_u32(buf, off + 4));
            if k < target_key {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if lo >= total {
            return None;
        }
        let off = base + lo * MULTI_RECORD_SIZE;
        let k = (get_u16(buf, off), buf[off + 2], get_u32(buf, off + 4));
        if k != target_key {
            return None;
        }
        let start = get_u32(buf, off + 8);
        let count = get_u32(buf, off + 12) as usize;
        for i in 0..count {
            if let Some(e) = self.get_entry(start + i as u32) {
                if e.word == word && e.matches_syllables(syls) {
                    return Some(e.unigram_q8);
                }
            }
        }
        None
    }

    pub fn lookup_initials(&self, initials: &[u8], limit: usize) -> Vec<DictEntryRef<'_>> {
        let packed = pack_initials(initials);
        if packed == 0 {
            return Vec::new();
        }
        let buf = self.bytes();
        let total = self.header.initials_count as usize;
        if total == 0 {
            return Vec::new();
        }
        let base = self.header.initials_offset as usize;
        let mut lo = 0usize;
        let mut hi = total;
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            let off = base + mid * INITIALS_RECORD_SIZE;
            let p = get_u64(buf, off);
            if p < packed {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }

        let mut out = Vec::with_capacity(limit);
        let mut pos = lo;
        while pos < total && out.len() < limit {
            let off = base + pos * INITIALS_RECORD_SIZE;
            let p = get_u64(buf, off);
            if p != packed {
                break;
            }
            let eid = get_u32(buf, off + 8);
            if let Some(entry) = self.get_entry(eid) {
                out.push(entry);
            }
            pos += 1;
        }
        out
    }

    pub fn bigram_bonus(&self, prev: &str, curr: &str) -> i16 {
        if prev.is_empty() || curr.is_empty() {
            return 0;
        }
        self.bigram_bonus_hashed(hash_str(prev), hash_str(curr))
    }

    pub fn bigram_bonus_hashed(&self, prev_hash: u32, curr_hash: u32) -> i16 {
        let total = self.header.bigram_count as usize;
        if total == 0 || prev_hash == 0 || curr_hash == 0 {
            return 0;
        }
        let target = (prev_hash, curr_hash);
        let buf = self.bytes();
        let base = self.header.bigrams_offset as usize;
        let bucket = (prev_hash >> 16) as usize;
        let mut lo = self.bigram_buckets[bucket] as usize;
        let mut hi = (self.bigram_buckets[bucket + 1] as usize).min(total);
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            let off = base + mid * BIGRAM_RECORD_SIZE;
            let k = (get_u32(buf, off), get_u32(buf, off + 4));
            if k < target {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if lo < total {
            let off = base + lo * BIGRAM_RECORD_SIZE;
            if (get_u32(buf, off), get_u32(buf, off + 4)) == target {
                return get_i16(buf, off + 8);
            }
        }
        0
    }

    pub fn convert_s2t(&self, text: &str) -> String {
        if text.is_empty()
            || (self.header.s2t_char_count == 0 && self.header.s2t_phrase_count == 0)
        {
            return text.to_string();
        }
        let mut out = String::with_capacity(text.len());
        let mut idx = 0usize;
        let bytes = text.as_bytes();
        while idx < bytes.len() {
            // Greedy longest phrase match (up to 8 UTF-8 chars)
            if self.header.s2t_phrase_count > 0 {
                let mut matched = None;
                let char_indices: Vec<usize> = text[idx..]
                    .char_indices()
                    .map(|(off, _)| idx + off)
                    .take(8)
                    .collect();
                for end_pos in char_indices.into_iter().rev() {
                    // Check slice from idx to next char boundary after end_pos
                    let ch_len = text[end_pos..]
                        .chars()
                        .next()
                        .map(|c| c.len_utf8())
                        .unwrap_or(0);
                    let slice = &text[idx..end_pos + ch_len];
                    if slice.chars().count() < 2 {
                        continue;
                    }
                    if let Some(trad) = self.lookup_s2t_phrase(slice) {
                        matched = Some((slice.len(), trad));
                        break;
                    }
                }
                if let Some((len, trad)) = matched {
                    out.push_str(trad);
                    idx += len;
                    continue;
                }
            }

            // Fallback single character conversion
            let ch = text[idx..].chars().next().unwrap_or('\0');
            let mapped = self.lookup_s2t_char(ch).unwrap_or(ch);
            out.push(mapped);
            idx += ch.len_utf8();
        }
        out
    }

    fn lookup_s2t_char(&self, simp: char) -> Option<char> {
        let total = self.header.s2t_char_count as usize;
        if total == 0 {
            return None;
        }
        let target = simp as u32;
        let buf = self.bytes();
        let base = self.header.s2t_chars_offset as usize;
        let mut lo = 0usize;
        let mut hi = total;
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            let off = base + mid * S2T_CHAR_RECORD_SIZE;
            let k = get_u32(buf, off);
            if k < target {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if lo < total {
            let off = base + lo * S2T_CHAR_RECORD_SIZE;
            if get_u32(buf, off) == target {
                return char::from_u32(get_u32(buf, off + 4));
            }
        }
        None
    }

    fn lookup_s2t_phrase(&self, simp: &str) -> Option<&str> {
        let total = self.header.s2t_phrase_count as usize;
        if total == 0 {
            return None;
        }
        let buf = self.bytes();
        let base = self.header.s2t_phrases_offset as usize;
        let str_base = self.header.str_pool_offset as usize;
        let mut lo = 0usize;
        let mut hi = total;
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            let off = base + mid * S2T_PHRASE_RECORD_SIZE;
            let s_off = get_u32(buf, off) as usize;
            let s_len = get_u16(buf, off + 4) as usize;
            let cand = &buf[str_base + s_off..str_base + s_off + s_len];
            if cand < simp.as_bytes() {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if lo < total {
            let off = base + lo * S2T_PHRASE_RECORD_SIZE;
            let s_off = get_u32(buf, off) as usize;
            let s_len = get_u16(buf, off + 4) as usize;
            let cand = &buf[str_base + s_off..str_base + s_off + s_len];
            if cand == simp.as_bytes() {
                let t_off = get_u32(buf, off + 6) as usize;
                let t_len = get_u16(buf, off + 10) as usize;
                return std::str::from_utf8(&buf[str_base + t_off..str_base + t_off + t_len]).ok();
            }
        }
        None
    }
}

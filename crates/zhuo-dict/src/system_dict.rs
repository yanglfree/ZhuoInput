use crate::error::DictError;
use crate::format::{
    get_i16, get_u16, get_u32, get_u64, hash_str, hash_syllables, pack_initials, ZdictHeader,
    BIGRAM_RECORD_SIZE, ENTRY_RECORD_SIZE, INITIALS_RECORD_SIZE, MULTI_RECORD_SIZE,
    S2T_CHAR_RECORD_SIZE, S2T_PHRASE_RECORD_SIZE, SINGLE_SYL_SLOTS, TRIE_NODE_SIZE,
    ZDICT_HEADER_SIZE,
};
use memmap2::Mmap;
use std::collections::BinaryHeap;
use std::fs::File;
use std::path::Path;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::OnceLock;
use zhuo_pinyin::{all_syllables, t9_digit_letters, SyllableId};

/// 512-bit syllable membership mask covering all canonical `SyllableId`s (`1..=511`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct SyllableMask {
    bits: [u64; 8],
}

impl SyllableMask {
    #[inline]
    pub const fn empty() -> Self {
        Self { bits: [0; 8] }
    }

    #[inline]
    pub fn insert(&mut self, id: SyllableId) {
        let idx = id.0 as usize;
        if idx > 0 && idx < SINGLE_SYL_SLOTS {
            self.bits[idx >> 6] |= 1u64 << (idx & 63);
        }
    }

    #[inline]
    pub fn contains(&self, id: SyllableId) -> bool {
        let idx = id.0 as usize;
        idx > 0 && idx < SINGLE_SYL_SLOTS && ((self.bits[idx >> 6] >> (idx & 63)) & 1) != 0
    }

    #[inline]
    pub fn is_empty(&self) -> bool {
        self.bits.iter().all(|&w| w == 0)
    }

    #[inline]
    pub fn union_with(&mut self, other: &Self) {
        for (dst, &src) in self.bits.iter_mut().zip(other.bits.iter()) {
            *dst |= src;
        }
    }

    /// Cached mask of all canonical syllables starting with ASCII letter `ch` (`a..=z`).
    #[inline]
    pub fn from_initial_letter(ch: u8) -> Self {
        static LETTER_MASKS: OnceLock<[SyllableMask; 26]> = OnceLock::new();
        let masks = LETTER_MASKS.get_or_init(|| {
            let mut tbl = [SyllableMask::empty(); 26];
            for info in all_syllables() {
                let b = info.initial_letter;
                if b.is_ascii_lowercase() {
                    tbl[(b - b'a') as usize].insert(info.id);
                }
            }
            tbl
        });
        let lower = ch.to_ascii_lowercase();
        if lower.is_ascii_lowercase() {
            masks[(lower - b'a') as usize]
        } else {
            Self::empty()
        }
    }

    /// Cached mask of all canonical syllables whose initial letter maps to T9 digit `'2'..='9'`.
    #[inline]
    pub fn from_t9_digit(digit: u8) -> Self {
        static DIGIT_MASKS: OnceLock<[SyllableMask; 8]> = OnceLock::new();
        let masks = DIGIT_MASKS.get_or_init(|| {
            let mut tbl = [SyllableMask::empty(); 8];
            for (idx, d) in (b'2'..=b'9').enumerate() {
                let mut m = SyllableMask::empty();
                for &ch in t9_digit_letters(d) {
                    if !matches!(ch, b'i' | b'u' | b'v') {
                        m.union_with(&SyllableMask::from_initial_letter(ch));
                    }
                }
                tbl[idx] = m;
            }
            tbl
        });
        if (b'2'..=b'9').contains(&digit) {
            masks[(digit - b'2') as usize]
        } else {
            Self::empty()
        }
    }

    /// Mask of all canonical syllables whose text starts with `prefix` (e.g. `"s"`, `"sh"`).
    pub fn from_prefix(prefix: &str) -> Self {
        if prefix.len() == 1 {
            return Self::from_initial_letter(prefix.as_bytes()[0]);
        }
        let mut mask = Self::empty();
        if !prefix.is_empty() {
            for info in all_syllables() {
                if info.text.starts_with(prefix) {
                    mask.insert(info.id);
                }
            }
        }
        mask
    }

    /// Mask built from an arbitrary iterator of canonical `SyllableId`s.
    pub fn from_iter_ids<I: IntoIterator<Item = SyllableId>>(iter: I) -> Self {
        let mut mask = Self::empty();
        for id in iter {
            mask.insert(id);
        }
        mask
    }

    /// Distinct ASCII initial letters (`a..=z`) represented by syllables in this mask.
    pub fn initial_letters(&self) -> Vec<u8> {
        let mut seen = [false; 26];
        for info in all_syllables() {
            if self.contains(info.id) {
                let b = info.initial_letter;
                if b.is_ascii_lowercase() {
                    seen[(b - b'a') as usize] = true;
                }
            }
        }
        let mut out = Vec::new();
        for (i, &present) in seen.iter().enumerate() {
            if present {
                out.push(b'a' + i as u8);
            }
        }
        out
    }
}

/// One syllable-position constraint in a `SyllableTrie` or `UserLexicon` pattern query.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SyllableStep {
    /// Exact canonical syllable match (O(log C) binary search in `SyllableTrie`).
    Exact(SyllableId),
    /// Bitset match over any allowed syllable set (initial, prefix, T9 digit(s), fuzzy set).
    Mask(SyllableMask),
}

impl SyllableStep {
    #[inline]
    pub fn matches(&self, id: SyllableId) -> bool {
        match self {
            SyllableStep::Exact(target) => *target == id,
            SyllableStep::Mask(mask) => mask.contains(id),
        }
    }
}

#[derive(Debug, Clone, Copy)]
struct TrieNodeRef {
    syl_id: u16,
    max_subtree_q8: i16,
    child_start: u32,
    child_count: u16,
    entry_count: u16,
    entry_start: u32,
}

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
    /// Lazy lock-free 12-bit prefix index over sorted `bigram_records` (`prev_hash >> 20`).
    /// Slot 0 = 0, slot 4096 = `bigram_count`, unresolved slots = `u32::MAX`.
    bigram_buckets: Box<[AtomicU32; 4097]>,
}

impl SystemDict {
    pub fn open_mmap<P: AsRef<Path>>(path: P) -> Result<Self, DictError> {
        let file = File::open(path)?;
        // SAFETY: The dictionary file is immutable once compiled and read-only mapped.
        let mmap = unsafe { Mmap::map(&file)? };
        Self::from_backing(DictBacking::Mmap(mmap), false)
    }

    pub fn open_mmap_verified<P: AsRef<Path>>(path: P) -> Result<Self, DictError> {
        let file = File::open(path)?;
        // SAFETY: The dictionary file is immutable once compiled and read-only mapped.
        let mmap = unsafe { Mmap::map(&file)? };
        Self::from_backing(DictBacking::Mmap(mmap), true)
    }

    pub fn from_bytes(bytes: Vec<u8>) -> Result<Self, DictError> {
        Self::from_backing(DictBacking::Owned(bytes), true)
    }

    pub fn verify_checksum(&self) -> Result<(), DictError> {
        let buf = self.bytes();
        let expected_end = (self.header.str_pool_offset as usize)
            .checked_add(self.header.str_pool_len as usize)
            .ok_or(DictError::Truncated)?;
        if buf.len() < expected_end || expected_end < ZDICT_HEADER_SIZE {
            return Err(DictError::Truncated);
        }
        let crc = crc32fast::hash(&buf[ZDICT_HEADER_SIZE..expected_end]);
        if crc != self.header.payload_crc32 {
            return Err(DictError::ChecksumMismatch);
        }
        Ok(())
    }

    fn from_backing(backing: DictBacking, verify_crc: bool) -> Result<Self, DictError> {
        let buf = backing.as_bytes();
        let header = ZdictHeader::read_from(buf).ok_or(DictError::InvalidFormat)?;
        let expected_end = (header.str_pool_offset as usize)
            .checked_add(header.str_pool_len as usize)
            .ok_or(DictError::Truncated)?;
        if buf.len() < expected_end || expected_end < ZDICT_HEADER_SIZE {
            return Err(DictError::Truncated);
        }
        let section_end = |offset: u32, count: u32, elem_size: usize| -> Result<usize, DictError> {
            (offset as usize)
                .checked_add((count as usize).checked_mul(elem_size).ok_or(DictError::Truncated)?)
                .ok_or(DictError::Truncated)
        };
        let total_bigrams = header.bigram_count as usize;
        let bigrams_end = section_end(header.bigrams_offset, header.bigram_count, BIGRAM_RECORD_SIZE)?;
        let single_end = section_end(header.single_offset, SINGLE_SYL_SLOTS as u32, 8)?;
        let multi_end = section_end(header.multi_offset, header.multi_bucket_count, MULTI_RECORD_SIZE)?;
        let trie_end = section_end(header.trie_offset, header.trie_node_count, TRIE_NODE_SIZE)?;
        let entries_end = section_end(header.entries_offset, header.entry_count, ENTRY_RECORD_SIZE)?;
        let initials_end = section_end(header.initials_offset, header.initials_count, INITIALS_RECORD_SIZE)?;
        let s2t_chars_end = section_end(header.s2t_chars_offset, header.s2t_char_count, S2T_CHAR_RECORD_SIZE)?;
        let s2t_phrases_end = section_end(
            header.s2t_phrases_offset,
            header.s2t_phrase_count,
            S2T_PHRASE_RECORD_SIZE,
        )?;
        let syl_pool_end = (header.syl_pool_offset as usize)
            .checked_add(header.syl_pool_len as usize)
            .ok_or(DictError::Truncated)?;
        if bigrams_end > expected_end
            || single_end > expected_end
            || multi_end > expected_end
            || trie_end > expected_end
            || entries_end > expected_end
            || initials_end > expected_end
            || s2t_chars_end > expected_end
            || s2t_phrases_end > expected_end
            || syl_pool_end > expected_end
        {
            return Err(DictError::Truncated);
        }
        if verify_crc {
            let crc = crc32fast::hash(&buf[ZDICT_HEADER_SIZE..expected_end]);
            if crc != header.payload_crc32 {
                return Err(DictError::ChecksumMismatch);
            }
        }
        let empty_slot = if total_bigrams == 0 { 0 } else { u32::MAX };
        let mut buckets = Vec::with_capacity(4097);
        buckets.push(AtomicU32::new(0));
        for _ in 1..4096 {
            buckets.push(AtomicU32::new(empty_slot));
        }
        buckets.push(AtomicU32::new(total_bigrams as u32));
        let bigram_buckets: Box<[AtomicU32; 4097]> = buckets
            .into_boxed_slice()
            .try_into()
            .unwrap_or_else(|_| unreachable!());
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

    pub fn format_version(&self) -> u32 {
        self.header.version
    }

    pub fn has_syllable_trie(&self) -> bool {
        self.header.trie_node_count > 0
    }

    #[inline]
    fn read_trie_node(&self, node_id: u32) -> Option<TrieNodeRef> {
        if node_id >= self.header.trie_node_count {
            return None;
        }
        let buf = self.bytes();
        let off = self.header.trie_offset as usize + node_id as usize * TRIE_NODE_SIZE;
        Some(TrieNodeRef {
            syl_id: get_u16(buf, off),
            max_subtree_q8: get_i16(buf, off + 2),
            child_start: get_u32(buf, off + 4),
            child_count: get_u16(buf, off + 8),
            entry_count: get_u16(buf, off + 10),
            entry_start: get_u32(buf, off + 12),
        })
    }

    #[inline]
    fn trie_find_child(&self, parent: TrieNodeRef, target: SyllableId) -> Option<(u32, TrieNodeRef)> {
        let count = parent.child_count as usize;
        if count == 0 {
            return None;
        }
        let base_idx = parent.child_start as usize;
        let total = self.header.trie_node_count as usize;
        if base_idx + count > total {
            return None;
        }
        let buf = self.bytes();
        let trie_base = self.header.trie_offset as usize;
        let mut lo = 0usize;
        let mut hi = count;
        let want = target.0;
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            let off = trie_base + (base_idx + mid) * TRIE_NODE_SIZE;
            let sid = get_u16(buf, off);
            if sid < want {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if lo >= count {
            return None;
        }
        let child_id = (base_idx + lo) as u32;
        let node = self.read_trie_node(child_id)?;
        if node.syl_id == want {
            Some((child_id, node))
        } else {
            None
        }
    }

    #[inline]
    fn trie_walk_exact(&self, syls: &[SyllableId]) -> Option<TrieNodeRef> {
        let mut node = self.read_trie_node(0)?;
        for &s in syls {
            let (_, next) = self.trie_find_child(node, s)?;
            node = next;
        }
        Some(node)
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
        if self.header.trie_node_count > 0 {
            if let Some(node) = self.trie_walk_exact(syls) {
                let take = (node.entry_count as usize).min(limit);
                for i in 0..take {
                    if let Some(e) = self.get_entry(node.entry_start + i as u32) {
                        out.push(e);
                    }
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
        if self.header.trie_node_count > 0 {
            let node = self.trie_walk_exact(syls)?;
            for i in 0..(node.entry_count as usize) {
                if let Some(e) = self.get_entry(node.entry_start + i as u32) {
                    if e.word == word {
                        return Some(e.unigram_q8);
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

    /// Best-first branch-and-bound pattern lookup over the v2 `SyllableTrie`.
    ///
    /// Matches entries whose syllable sequence has exact length `steps.len()` and satisfies each
    /// [`SyllableStep`] (`Exact` or bitset `Mask`), returning up to `limit` entries ordered by
    /// descending `unigram_q8`. Returns empty on v1 dictionaries that have no Trie section.
    pub fn lookup_syllable_pattern(
        &self,
        steps: &[SyllableStep],
        limit: usize,
    ) -> Vec<DictEntryRef<'_>> {
        if steps.is_empty() || limit == 0 {
            return Vec::new();
        }
        if steps.len() == 1 {
            return match steps[0] {
                SyllableStep::Exact(sid) => self.lookup_single(sid, limit),
                SyllableStep::Mask(mask) => {
                    let mut out: Vec<DictEntryRef<'_>> = Vec::with_capacity(limit + 1);
                    let buf = self.bytes();
                    for (word_idx, &word_bits) in mask.bits.iter().enumerate() {
                        let mut bits = word_bits;
                        while bits != 0 {
                            let bit = bits.trailing_zeros() as usize;
                            bits &= bits - 1;
                            let sid = (word_idx << 6) + bit;
                            if sid == 0 || sid >= SINGLE_SYL_SLOTS {
                                continue;
                            }
                            let slot_off = self.header.single_offset as usize + sid * 8;
                            let start = get_u32(buf, slot_off);
                            let count = get_u32(buf, slot_off + 4) as usize;
                            if count == 0 {
                                continue;
                            }
                            let take = count.min(limit);
                            for i in 0..take {
                                let Some(entry) = self.get_entry(start + i as u32) else {
                                    break;
                                };
                                if out.len() >= limit
                                    && entry.unigram_q8 <= out[limit - 1].unigram_q8
                                {
                                    break;
                                }
                                let pos = out.partition_point(|existing| {
                                    existing.unigram_q8 > entry.unigram_q8
                                        || (existing.unigram_q8 == entry.unigram_q8
                                            && existing.entry_id < entry.entry_id)
                                });
                                if pos < limit {
                                    out.insert(pos, entry);
                                    if out.len() > limit {
                                        out.pop();
                                    }
                                }
                            }
                        }
                    }
                    out
                }
            };
        }
        if self.header.trie_node_count == 0 {
            return Vec::new();
        }
        // Fast path when every step is Exact.
        if steps.iter().all(|s| matches!(s, SyllableStep::Exact(_))) {
            let exact_syls: Vec<SyllableId> = steps
                .iter()
                .filter_map(|s| match s {
                    SyllableStep::Exact(id) => Some(*id),
                    SyllableStep::Mask(_) => None,
                })
                .collect();
            return self.lookup_exact(&exact_syls, limit);
        }
        let Some(root) = self.read_trie_node(0) else {
            return Vec::new();
        };
        let target_depth = steps.len();
        // Max-heap ordered by admissible upper bound `max_subtree_q8` (tie-break deeper first).
        let mut heap: BinaryHeap<(i16, u8, u32)> = BinaryHeap::with_capacity(64);
        heap.push((root.max_subtree_q8, 0, 0));

        let mut results: Vec<DictEntryRef<'_>> = Vec::with_capacity(limit + 1);
        let mut expansions = 0usize;
        const MAX_EXPANSIONS: usize = 512;

        while let Some((bound_q8, depth, node_id)) = heap.pop() {
            if results.len() >= limit {
                let min_q8 = results[limit - 1].unigram_q8;
                if bound_q8 <= min_q8 {
                    break;
                }
            }
            expansions += 1;
            if expansions > MAX_EXPANSIONS {
                break;
            }
            let Some(node) = self.read_trie_node(node_id) else {
                continue;
            };
            let d = depth as usize;
            if d == target_depth {
                for i in 0..(node.entry_count as usize) {
                    let Some(entry) = self.get_entry(node.entry_start + i as u32) else {
                        break;
                    };
                    if results.len() >= limit && entry.unigram_q8 <= results[limit - 1].unigram_q8 {
                        break;
                    }
                    // Insert keeping descending `unigram_q8` (tie-break by `entry_id`).
                    let pos = results.partition_point(|existing| {
                        existing.unigram_q8 > entry.unigram_q8
                            || (existing.unigram_q8 == entry.unigram_q8
                                && existing.entry_id < entry.entry_id)
                    });
                    if pos < limit {
                        results.insert(pos, entry);
                        if results.len() > limit {
                            results.pop();
                        }
                    }
                }
                continue;
            }

            let next_depth = (d + 1) as u8;
            let is_leaf_step = d + 1 == target_depth;
            let min_q8 = if results.len() >= limit {
                Some(results[limit - 1].unigram_q8)
            } else {
                None
            };

            match steps[d] {
                SyllableStep::Exact(sid) => {
                    if let Some((child_id, child)) = self.trie_find_child(node, sid) {
                        let viable = if is_leaf_step {
                            child.entry_count > 0
                        } else {
                            child.child_count > 0
                        };
                        if viable && min_q8.is_none_or(|m| child.max_subtree_q8 > m) {
                            heap.push((child.max_subtree_q8, next_depth, child_id));
                        }
                    }
                }
                SyllableStep::Mask(mask) => {
                    let count = node.child_count as usize;
                    let base = node.child_start;
                    let total = self.header.trie_node_count;
                    if (base as usize) + count > (total as usize) {
                        continue;
                    }
                    let buf = self.bytes();
                    let trie_base = self.header.trie_offset as usize;
                    for i in 0..count {
                        let child_id = base + i as u32;
                        let off = trie_base + child_id as usize * TRIE_NODE_SIZE;
                        let sid = SyllableId(get_u16(buf, off));
                        if !mask.contains(sid) {
                            continue;
                        }
                        let child_max_q8 = get_i16(buf, off + 2);
                        if let Some(m) = min_q8 {
                            if child_max_q8 <= m {
                                continue;
                            }
                        }
                        let viable = if is_leaf_step {
                            get_u16(buf, off + 10) > 0
                        } else {
                            get_u16(buf, off + 8) > 0
                        };
                        if viable {
                            let push_bound = if is_leaf_step {
                                let estart = get_u32(buf, off + 12);
                                self.get_entry(estart)
                                    .map(|e| e.unigram_q8)
                                    .unwrap_or(child_max_q8)
                            } else {
                                child_max_q8
                            };
                            if min_q8.is_none_or(|m| push_bound > m) {
                                heap.push((push_bound, next_depth, child_id));
                            }
                        }
                    }
                }
            }
        }
        results
    }

    pub fn bigram_bonus(&self, prev: &str, curr: &str) -> i16 {
        if prev.is_empty() || curr.is_empty() {
            return 0;
        }
        self.bigram_bonus_hashed(hash_str(prev), hash_str(curr))
    }

    #[inline]
    fn resolve_bucket(&self, b: usize) -> usize {
        if b >= 4096 {
            return self.header.bigram_count as usize;
        }
        let cached = self.bigram_buckets[b].load(Ordering::Relaxed);
        if cached != u32::MAX {
            return cached as usize;
        }
        let total = self.header.bigram_count as usize;
        let threshold = (b as u32) << 20;
        let buf = self.bytes();
        let base = self.header.bigrams_offset as usize;
        let mut lo = 0usize;
        let mut hi = total;
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            let prev_hash = get_u32(buf, base + mid * BIGRAM_RECORD_SIZE);
            if prev_hash < threshold {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        self.bigram_buckets[b].store(lo as u32, Ordering::Relaxed);
        lo
    }

    pub fn bigram_bonus_hashed(&self, prev_hash: u32, curr_hash: u32) -> i16 {
        let total = self.header.bigram_count as usize;
        if total == 0 || prev_hash == 0 || curr_hash == 0 {
            return 0;
        }
        let target = (prev_hash, curr_hash);
        let buf = self.bytes();
        let base = self.header.bigrams_offset as usize;
        let bucket = (prev_hash >> 20) as usize;
        let mut lo = self.resolve_bucket(bucket);
        let mut hi = self.resolve_bucket(bucket + 1).min(total);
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::builder::{DictBuilder, RawWordEntry};
    use std::sync::Arc;
    use zhuo_pinyin::lookup_syllable;

    #[test]
    fn open_mmap_skips_crc_while_verified_and_verify_checksum_detect_corruption() {
        let dir = std::env::temp_dir().join(format!("zhuo_sysdict_crc_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("test.zdict");

        let mut b = DictBuilder::new();
        b.add_entries([RawWordEntry {
            word: "测试".into(),
            syllables: vec![lookup_syllable("ce").unwrap(), lookup_syllable("shi").unwrap()],
            weight: 100.0,
        }]);
        b.add_bigrams([("今天".into(), "天气".into(), 500.0)]);
        let dict = b.write_to_file(&path).unwrap();
        assert!(dict.verify_checksum().is_ok());
        drop(dict);

        // Corrupt last payload byte without altering the 96-byte header.
        let mut raw = std::fs::read(&path).unwrap();
        let last = raw.len() - 1;
        raw[last] ^= 0x55;
        std::fs::write(&path, raw).unwrap();

        let fast = SystemDict::open_mmap(&path).expect("open_mmap skips full CRC32");
        assert!(matches!(
            fast.verify_checksum(),
            Err(DictError::ChecksumMismatch)
        ));
        assert!(matches!(
            SystemDict::open_mmap_verified(&path),
            Err(DictError::ChecksumMismatch)
        ));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn lazy_4096_bucket_bigram_index_matches_full_scan_and_is_thread_safe() {
        let mut b = DictBuilder::new();
        b.add_entries([RawWordEntry {
            word: "测试".into(),
            syllables: vec![lookup_syllable("ce").unwrap(), lookup_syllable("shi").unwrap()],
            weight: 100.0,
        }]);
        let mut pairs = Vec::new();
        for i in 0..200u32 {
            pairs.push((format!("词{i}"), format!("后{i}"), 10.0 + (i as f64)));
        }
        b.add_bigrams(pairs.clone());
        let bytes = b.build_bytes().unwrap();
        let dict = Arc::new(SystemDict::from_bytes(bytes).unwrap());

        // Verify all present entries, missing entries, and bucket boundaries.
        for (p, c, w) in &pairs {
            let expected = (*w).round() as i16;
            assert_eq!(dict.bigram_bonus(p, c), expected);
        }
        assert_eq!(dict.bigram_bonus("", "后0"), 0);
        assert_eq!(dict.bigram_bonus("词0", ""), 0);
        assert_eq!(dict.bigram_bonus_hashed(0, 123), 0);
        assert_eq!(dict.bigram_bonus_hashed(1 << 20, 999_999), 0);
        assert_eq!(dict.bigram_bonus_hashed((1 << 20) - 1, 999_999), 0);
        assert_eq!(dict.bigram_bonus_hashed(u32::MAX, u32::MAX), 0);

        // Concurrent queries across unresolved buckets.
        let mut handles = Vec::new();
        for tid in 0..4 {
            let d = Arc::clone(&dict);
            let p_clone = pairs.clone();
            handles.push(std::thread::spawn(move || {
                for (idx, (p, c, w)) in p_clone.iter().enumerate() {
                    if idx % 4 == tid {
                        assert_eq!(d.bigram_bonus(p, c), (*w).round() as i16);
                    }
                }
            }));
        }
        for h in handles {
            h.join().unwrap();
        }
    }
}

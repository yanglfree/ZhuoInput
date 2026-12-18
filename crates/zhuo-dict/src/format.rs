use zhuo_pinyin::{initial_letter_to_bit, SyllableId};

pub const ZDICT_MAGIC: [u8; 8] = *b"ZHDICT01";
pub const ZDICT_VERSION_V1: u32 = 1;
pub const ZDICT_VERSION: u32 = 2;
pub const ZDICT_HEADER_SIZE: usize = 96;
pub const SINGLE_SYL_SLOTS: usize = 512;

#[derive(Debug, Clone, Copy)]
pub struct ZdictHeader {
    pub version: u32,
    pub flags: u32,
    pub entry_count: u32,
    pub bigram_count: u32,
    pub initials_count: u32,
    pub multi_bucket_count: u32,
    pub s2t_char_count: u32,
    pub s2t_phrase_count: u32,
    pub payload_crc32: u32,
    pub single_offset: u32,
    pub multi_offset: u32,
    pub entries_offset: u32,
    pub initials_offset: u32,
    pub bigrams_offset: u32,
    pub s2t_chars_offset: u32,
    pub s2t_phrases_offset: u32,
    pub syl_pool_offset: u32,
    pub syl_pool_len: u32,
    pub str_pool_offset: u32,
    pub str_pool_len: u32,
    /// Offset of the v2 SyllableTrie node array (`0` in v1).
    pub trie_offset: u32,
    /// Number of 16-byte nodes in the v2 SyllableTrie (`0` in v1).
    pub trie_node_count: u32,
}

impl ZdictHeader {
    pub fn write_to(&self, out: &mut [u8]) {
        assert!(out.len() >= ZDICT_HEADER_SIZE);
        out[0..8].copy_from_slice(&ZDICT_MAGIC);
        put_u32(out, 8, self.version);
        put_u32(out, 12, self.flags);
        put_u32(out, 16, self.entry_count);
        put_u32(out, 20, self.bigram_count);
        put_u32(out, 24, self.initials_count);
        put_u32(out, 28, self.multi_bucket_count);
        put_u32(out, 32, self.s2t_char_count);
        put_u32(out, 36, self.s2t_phrase_count);
        put_u32(out, 40, self.payload_crc32);
        put_u32(out, 44, self.single_offset);
        put_u32(out, 48, self.multi_offset);
        put_u32(out, 52, self.entries_offset);
        put_u32(out, 56, self.initials_offset);
        put_u32(out, 60, self.bigrams_offset);
        put_u32(out, 64, self.s2t_chars_offset);
        put_u32(out, 68, self.s2t_phrases_offset);
        put_u32(out, 72, self.syl_pool_offset);
        put_u32(out, 76, self.syl_pool_len);
        put_u32(out, 80, self.str_pool_offset);
        put_u32(out, 84, self.str_pool_len);
        put_u32(out, 88, self.trie_offset);
        put_u32(out, 92, self.trie_node_count);
    }

    pub fn read_from(buf: &[u8]) -> Option<Self> {
        if buf.len() < ZDICT_HEADER_SIZE || buf[0..8] != ZDICT_MAGIC {
            return None;
        }
        let version = get_u32(buf, 8);
        if version != ZDICT_VERSION_V1 && version != ZDICT_VERSION {
            return None;
        }
        let (trie_offset, trie_node_count) = if version >= ZDICT_VERSION {
            (get_u32(buf, 88), get_u32(buf, 92))
        } else {
            (0, 0)
        };
        Some(Self {
            version,
            flags: get_u32(buf, 12),
            entry_count: get_u32(buf, 16),
            bigram_count: get_u32(buf, 20),
            initials_count: get_u32(buf, 24),
            multi_bucket_count: get_u32(buf, 28),
            s2t_char_count: get_u32(buf, 32),
            s2t_phrase_count: get_u32(buf, 36),
            payload_crc32: get_u32(buf, 40),
            single_offset: get_u32(buf, 44),
            multi_offset: get_u32(buf, 48),
            entries_offset: get_u32(buf, 52),
            initials_offset: get_u32(buf, 56),
            bigrams_offset: get_u32(buf, 60),
            s2t_chars_offset: get_u32(buf, 64),
            s2t_phrases_offset: get_u32(buf, 68),
            syl_pool_offset: get_u32(buf, 72),
            syl_pool_len: get_u32(buf, 76),
            str_pool_offset: get_u32(buf, 80),
            str_pool_len: get_u32(buf, 84),
            trie_offset,
            trie_node_count,
        })
    }
}

#[inline]
pub fn get_u16(buf: &[u8], off: usize) -> u16 {
    u16::from_le_bytes([buf[off], buf[off + 1]])
}

#[inline]
pub fn get_i16(buf: &[u8], off: usize) -> i16 {
    i16::from_le_bytes([buf[off], buf[off + 1]])
}

#[inline]
pub fn get_u32(buf: &[u8], off: usize) -> u32 {
    u32::from_le_bytes([buf[off], buf[off + 1], buf[off + 2], buf[off + 3]])
}

#[inline]
pub fn get_u64(buf: &[u8], off: usize) -> u64 {
    u64::from_le_bytes([
        buf[off],
        buf[off + 1],
        buf[off + 2],
        buf[off + 3],
        buf[off + 4],
        buf[off + 5],
        buf[off + 6],
        buf[off + 7],
    ])
}

#[inline]
pub fn put_u16(buf: &mut [u8], off: usize, v: u16) {
    buf[off..off + 2].copy_from_slice(&v.to_le_bytes());
}

#[inline]
pub fn put_i16(buf: &mut [u8], off: usize, v: i16) {
    buf[off..off + 2].copy_from_slice(&v.to_le_bytes());
}

#[inline]
pub fn put_u32(buf: &mut [u8], off: usize, v: u32) {
    buf[off..off + 4].copy_from_slice(&v.to_le_bytes());
}

#[inline]
pub fn put_u64(buf: &mut [u8], off: usize, v: u64) {
    buf[off..off + 8].copy_from_slice(&v.to_le_bytes());
}

/// FNV-1a 32-bit hash over UTF-8 string bytes.
#[inline]
pub fn hash_str(s: &str) -> u32 {
    let mut h: u32 = 0x811c_9dc5;
    for &b in s.as_bytes() {
        h ^= b as u32;
        h = h.wrapping_mul(0x0100_0193);
    }
    h
}

/// Zero-allocation FNV-1a 32-bit hash for a 2-word left context key `"2:<prev2>|<prev1>"`.
#[inline]
pub fn hash_two_word_ctx(prev2: &str, prev1: &str) -> u32 {
    let mut h: u32 = 0x811c_9dc5;
    for &b in b"2:" {
        h ^= b as u32;
        h = h.wrapping_mul(0x0100_0193);
    }
    for &b in prev2.as_bytes() {
        h ^= b as u32;
        h = h.wrapping_mul(0x0100_0193);
    }
    h ^= b'|' as u32;
    h = h.wrapping_mul(0x0100_0193);
    for &b in prev1.as_bytes() {
        h ^= b as u32;
        h = h.wrapping_mul(0x0100_0193);
    }
    h
}

/// FNV-1a 32-bit hash over a syllable sequence.
#[inline]
pub fn hash_syllables(syls: &[SyllableId]) -> u32 {
    let mut h: u32 = 0x811c_9dc5;
    for s in syls {
        let bytes = s.0.to_le_bytes();
        h ^= bytes[0] as u32;
        h = h.wrapping_mul(0x0100_0193);
        h ^= bytes[1] as u32;
        h = h.wrapping_mul(0x0100_0193);
    }
    h
}

/// Packs up to 12 initial letters (5 bits each, MSB-aligned) into a `u64`.
/// Returns `0` if empty or > 12 initials.
#[inline]
pub fn pack_initials(letters: &[u8]) -> u64 {
    if letters.is_empty() || letters.len() > 12 {
        return 0;
    }
    let mut packed: u64 = 0;
    for (idx, &ch) in letters.iter().enumerate() {
        let code = initial_letter_to_bit(ch) as u64;
        if code == 0 {
            return 0;
        }
        let shift = 59 - (idx * 5);
        packed |= code << shift;
    }
    packed
}

pub const MULTI_RECORD_SIZE: usize = 16;
pub const TRIE_NODE_SIZE: usize = 16;
pub const ENTRY_RECORD_SIZE: usize = 16;
pub const INITIALS_RECORD_SIZE: usize = 16;
pub const BIGRAM_RECORD_SIZE: usize = 12;
pub const S2T_CHAR_RECORD_SIZE: usize = 8;
pub const S2T_PHRASE_RECORD_SIZE: usize = 12;

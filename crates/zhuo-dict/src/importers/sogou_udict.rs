//! Sogou macOS user-dictionary (`.bin`) word extractor.
//!
//! Sogou stores its per-user learning database in a private, undocumented
//! container (`sgim_gd_usr.bin` with magic `SGPU`, cell dictionaries with
//! `CELL`). Every record keeps an opaque pinyin reference table whose encoding
//! is not portable, followed by a length-prefixed UTF-16LE word string
//! (`u16 byte_len` + `byte_len` bytes of UTF-16LE text).
//!
//! Only the word payload is portable, so the importer extracts the strings and
//! lets the caller re-derive canonical pinyin from the ZhuoInput system
//! dictionary (see `zhuo-cli import-sogou-udict`).

use crate::error::DictError;
use std::collections::HashSet;

const MAGIC_USER: [u8; 4] = *b"SGPU";
const MAGIC_CELL: [u8; 4] = *b"CELL";

/// Shortest word kept by default (single characters are already covered by the
/// system dictionary and only add ranking noise).
pub const DEFAULT_MIN_CHARS: usize = 2;
/// Longest word kept by default; Sogou self-learning mostly produces sentences
/// far shorter than 16 characters.
pub const DEFAULT_MAX_CHARS: usize = 16;

/// Result of extracting words from a Sogou user dictionary container.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct SogouUserDict {
    /// Deduplicated words in first-seen order.
    pub words: Vec<String>,
    /// Number of length-prefixed CJK strings matched before deduplication.
    pub raw_matches: usize,
}

/// Extract UTF-16LE CJK words from a Sogou `SGPU` / `CELL` container.
///
/// Returns [`DictError::InvalidFormat`] when the magic header does not match.
pub fn parse_sogou_userdict_words(
    data: &[u8],
    min_chars: usize,
    max_chars: usize,
) -> Result<SogouUserDict, DictError> {
    if data.len() < 8 {
        return Err(DictError::InvalidFormat);
    }
    let magic = &data[0..4];
    if magic != MAGIC_USER && magic != MAGIC_CELL {
        return Err(DictError::InvalidFormat);
    }

    let min_chars = min_chars.max(1);
    let max_chars = max_chars.max(min_chars);
    let min_bytes = min_chars * 2;
    let max_bytes = max_chars * 2;

    let mut words = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    let mut raw_matches = 0usize;

    let mut pos = 4usize;
    while pos + 2 <= data.len() {
        let byte_len = u16::from_le_bytes([data[pos], data[pos + 1]]) as usize;
        let in_range = byte_len >= min_bytes && byte_len <= max_bytes;
        if in_range && byte_len.is_multiple_of(2) && pos + 2 + byte_len <= data.len() {
            let payload = &data[pos + 2..pos + 2 + byte_len];
            if let Some(word) = decode_cjk_word(payload) {
                raw_matches += 1;
                if seen.insert(word.clone()) {
                    words.push(word);
                }
                pos += 2 + byte_len;
                continue;
            }
        }
        pos += 1;
    }

    Ok(SogouUserDict { words, raw_matches })
}

fn decode_cjk_word(bytes: &[u8]) -> Option<String> {
    let units: Vec<u16> = bytes
        .chunks_exact(2)
        .map(|c| u16::from_le_bytes([c[0], c[1]]))
        .collect();
    let word = String::from_utf16(&units).ok()?;
    if word.is_empty() || !word.chars().all(is_cjk_char) {
        return None;
    }
    Some(word)
}

fn is_cjk_char(c: char) -> bool {
    matches!(
        c as u32,
        0x3400..=0x4DBF | 0x4E00..=0x9FFF | 0xF900..=0xFAFF | 0x20000..=0x2FA1F
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn build_container(magic: &[u8; 4], words: &[&str]) -> Vec<u8> {
        let mut buf = Vec::new();
        buf.extend_from_slice(magic);
        buf.extend_from_slice(&0x28u32.to_le_bytes());
        for word in words {
            let utf16: Vec<u8> = word.encode_utf16().flat_map(|u| u.to_le_bytes()).collect();
            buf.extend_from_slice(&(utf16.len() as u16).to_le_bytes());
            buf.extend_from_slice(&utf16);
        }
        buf
    }

    #[test]
    fn extracts_words_in_order_and_dedupes() {
        let raw = build_container(b"SGPU", &["数据库", "这个", "数据库", "我来配合"]);
        let parsed = parse_sogou_userdict_words(&raw, DEFAULT_MIN_CHARS, DEFAULT_MAX_CHARS).unwrap();
        assert_eq!(parsed.words, vec!["数据库", "这个", "我来配合"]);
        assert_eq!(parsed.raw_matches, 4);
    }

    #[test]
    fn accepts_cell_magic() {
        let raw = build_container(b"CELL", &["魔戒", "精灵宝钻"]);
        let parsed = parse_sogou_userdict_words(&raw, DEFAULT_MIN_CHARS, DEFAULT_MAX_CHARS).unwrap();
        assert_eq!(parsed.words, vec!["魔戒", "精灵宝钻"]);
    }

    #[test]
    fn rejects_unknown_magic() {
        let raw = build_container(b"XXXX", &["数据库"]);
        assert!(parse_sogou_userdict_words(&raw, 2, 16).is_err());
        assert!(parse_sogou_userdict_words(&[], 2, 16).is_err());
    }

    #[test]
    fn filters_short_long_and_ascii_words() {
        let raw = build_container(b"SGPU", &["中", "阿", "数据库", "hello", "abcdefghijklmnopq"]);
        let parsed = parse_sogou_userdict_words(&raw, 2, 16).unwrap();
        assert_eq!(parsed.words, vec!["数据库"]);
        assert_eq!(parsed.raw_matches, 1);
    }

    #[test]
    fn honours_custom_bounds() {
        let raw = build_container(b"SGPU", &["中", "数据库"]);
        let parsed = parse_sogou_userdict_words(&raw, 1, 2).unwrap();
        assert_eq!(parsed.words, vec!["中"]);
    }
}

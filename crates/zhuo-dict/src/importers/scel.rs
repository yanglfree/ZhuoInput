use crate::builder::RawWordEntry;
use crate::error::DictError;
use crate::format::{get_u16, get_u32};
use crate::importers::ImportedLexicon;
use std::collections::HashMap;
use zhuo_pinyin::{lookup_syllable, SyllableId};

const SCEL_PY_TABLE_OFFSET: usize = 0x1540;

fn decode_utf16le_zstring(slice: &[u8]) -> String {
    let mut units = Vec::with_capacity(slice.len() / 2);
    let mut i = 0;
    while i + 1 < slice.len() {
        let u = u16::from_le_bytes([slice[i], slice[i + 1]]);
        if u == 0 {
            break;
        }
        units.push(u);
        i += 2;
    }
    String::from_utf16_lossy(&units)
}

fn decode_utf16le_exact(slice: &[u8]) -> Result<String, DictError> {
    if !slice.len().is_multiple_of(2) {
        return Err(DictError::InvalidScel(
            "odd byte length in UTF-16LE string".into(),
        ));
    }
    let mut units = Vec::with_capacity(slice.len() / 2);
    for chunk in slice.chunks_exact(2) {
        units.push(u16::from_le_bytes([chunk[0], chunk[1]]));
    }
    Ok(String::from_utf16_lossy(&units))
}

/// Parses a Sogou `.scel` binary cell dictionary.
pub fn parse_scel_bytes(data: &[u8]) -> Result<ImportedLexicon, DictError> {
    if data.len() < SCEL_PY_TABLE_OFFSET + 4 {
        return Err(DictError::InvalidScel("file too small".into()));
    }
    let magic_head = get_u32(data, 0);
    let magic_tag = get_u32(data, 4);
    if magic_head != 0x0000_1540 || (magic_tag != 0x0153_4344 && magic_tag != 0x0153_4345) {
        return Err(DictError::InvalidScel("bad .scel magic header".into()));
    }

    let title = decode_utf16le_zstring(&data[0x130..0x338]);
    let category = decode_utf16le_zstring(&data[0x338..0x540]);

    // 1. Parse the pinyin index table that follows the fixed header.
    //
    // The table header stores its entry count in the low u16 (`0x019d`/413 for
    // classic cell dictionaries, `0x01b7`/439 for dictionaries that also index
    // latin letters). Word blocks start right after the table, which lands on
    // 0x2628 for classic dictionaries but further out for the 439-entry variant,
    // so the offset must be derived instead of hardcoded.
    let mut pos = SCEL_PY_TABLE_OFFSET;
    if data.len() < pos + 4 {
        return Err(DictError::InvalidScel("missing pinyin table".into()));
    }
    let declared = get_u16(data, pos) as usize;
    pos += 4;
    let table_limit = if declared == 0 || declared > 8192 {
        usize::MAX
    } else {
        declared
    };
    let mut py_map: HashMap<u16, SyllableId> = HashMap::new();
    let mut parsed_entries = 0usize;
    while parsed_entries < table_limit && pos + 4 <= data.len() {
        let idx = get_u16(data, pos);
        let py_len = get_u16(data, pos + 2) as usize;
        if py_len == 0 || !py_len.is_multiple_of(2) || pos + 4 + py_len > data.len() {
            break;
        }
        let py_str = decode_utf16le_exact(&data[pos + 4..pos + 4 + py_len])?;
        pos += 4 + py_len;
        parsed_entries += 1;
        if let Some(sid) = lookup_syllable(&py_str) {
            py_map.insert(idx, sid);
        }
    }

    // 2. Parse word blocks from the end of the pinyin table to EOF
    let mut entries = Vec::new();
    while pos + 4 <= data.len() {
        let same = get_u16(data, pos) as usize;
        let py_bytes = get_u16(data, pos + 2) as usize;
        pos += 4;
        if same == 0 || py_bytes == 0 || !py_bytes.is_multiple_of(2) || pos + py_bytes > data.len() {
            break;
        }

        let mut syllables = Vec::with_capacity(py_bytes / 2);
        let mut all_valid = true;
        for chunk in data[pos..pos + py_bytes].chunks_exact(2) {
            let idx = u16::from_le_bytes([chunk[0], chunk[1]]);
            if let Some(&sid) = py_map.get(&idx) {
                syllables.push(sid);
            } else {
                all_valid = false;
                break;
            }
        }
        pos += py_bytes;

        for _ in 0..same {
            if pos + 2 > data.len() {
                return Ok(ImportedLexicon {
                    title,
                    category,
                    entries,
                });
            }
            let word_len = get_u16(data, pos) as usize;
            pos += 2;
            if pos + word_len + 2 > data.len() {
                return Ok(ImportedLexicon {
                    title,
                    category,
                    entries,
                });
            }
            let Ok(word) = decode_utf16le_exact(&data[pos..pos + word_len]) else {
                return Ok(ImportedLexicon {
                    title,
                    category,
                    entries,
                });
            };
            pos += word_len;

            let ext_len = get_u16(data, pos) as usize;
            pos += 2;
            if pos + ext_len > data.len() {
                return Ok(ImportedLexicon {
                    title,
                    category,
                    entries,
                });
            }
            let weight = if ext_len >= 2 {
                (get_u16(data, pos) as f64).max(1.0)
            } else {
                100.0
            };
            pos += ext_len;

            if all_valid && !syllables.is_empty() && syllables.len() <= 16 && !word.is_empty() {
                entries.push(RawWordEntry {
                    word,
                    syllables: syllables.clone(),
                    weight,
                });
            }
        }
    }

    Ok(ImportedLexicon {
        title,
        category,
        entries,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn push_utf16le(buf: &mut Vec<u8>, s: &str) {
        for u in s.encode_utf16() {
            buf.extend_from_slice(&u.to_le_bytes());
        }
    }

    fn build_scel_with_table(
        title: &str,
        category: &str,
        table: &[&str],
        words: &[(&str, &[&str], u16)],
    ) -> Vec<u8> {
        let mut buf = vec![0u8; SCEL_PY_TABLE_OFFSET];
        buf[0..8].copy_from_slice(&[0x40, 0x15, 0x00, 0x00, 0x44, 0x43, 0x53, 0x01]);

        let mut t = Vec::new();
        push_utf16le(&mut t, title);
        buf[0x130..0x130 + t.len()].copy_from_slice(&t);

        let mut c = Vec::new();
        push_utf16le(&mut c, category);
        buf[0x338..0x338 + c.len()].copy_from_slice(&c);

        // Pinyin table: entry count + reserved u16, then (idx, byte_len, text).
        buf.extend_from_slice(&(table.len() as u16).to_le_bytes());
        buf.extend_from_slice(&0u16.to_le_bytes());
        for (idx, py) in table.iter().enumerate() {
            let mut py_u16 = Vec::new();
            push_utf16le(&mut py_u16, py);
            buf.extend_from_slice(&(idx as u16).to_le_bytes());
            buf.extend_from_slice(&(py_u16.len() as u16).to_le_bytes());
            buf.extend_from_slice(&py_u16);
        }

        // Word blocks follow the table directly.
        for &(word, syls, freq) in words {
            buf.extend_from_slice(&1u16.to_le_bytes());
            buf.extend_from_slice(&((syls.len() * 2) as u16).to_le_bytes());
            for s in syls {
                let idx = table.iter().position(|x| x == s).unwrap() as u16;
                buf.extend_from_slice(&idx.to_le_bytes());
            }
            let mut w_u16 = Vec::new();
            push_utf16le(&mut w_u16, word);
            buf.extend_from_slice(&(w_u16.len() as u16).to_le_bytes());
            buf.extend_from_slice(&w_u16);
            buf.extend_from_slice(&10u16.to_le_bytes());
            buf.extend_from_slice(&freq.to_le_bytes());
            buf.extend_from_slice(&[0u8; 8]);
        }

        buf
    }

    fn build_synthetic_scel(title: &str, category: &str, words: &[(&str, &[&str], u16)]) -> Vec<u8> {
        build_scel_with_table(title, category, &["zhuo", "shu", "ru", "fa", "ce", "shi"], words)
    }

    #[test]
    fn scel_round_trip_parses_title_and_entries() {
        let raw = build_synthetic_scel(
            "卓输入法词库",
            "计算机",
            &[
                ("卓输入法", &["zhuo", "shu", "ru", "fa"], 888),
                ("测试", &["ce", "shi"], 320),
            ],
        );
        let imported = parse_scel_bytes(&raw).unwrap();
        assert_eq!(imported.title, "卓输入法词库");
        assert_eq!(imported.category, "计算机");
        assert_eq!(imported.entries.len(), 2);
        assert_eq!(imported.entries[0].word, "卓输入法");
        assert_eq!(imported.entries[0].weight, 888.0);
        assert_eq!(imported.entries[1].word, "测试");
    }

    #[test]
    fn extended_pinyin_table_keeps_word_blocks_aligned() {
        // Dictionaries that also index latin letters carry 439 table entries and
        // push the word blocks past the classic 0x2628 offset.
        let table: Vec<String> = (0..500).map(|i| format!("py{i}")).collect();
        let mut table = table;
        table.push("zhuo".to_string());
        table.push("shu".to_string());
        let table_refs: Vec<&str> = table.iter().map(String::as_str).collect();
        let raw = build_scel_with_table(
            "扩展词库",
            "测试",
            &table_refs,
            &[("卓书", &["zhuo", "shu"], 500)],
        );
        assert!(
            raw.len() > 0x2628,
            "table + words should extend past the classic word offset"
        );
        let imported = parse_scel_bytes(&raw).unwrap();
        assert_eq!(imported.title, "扩展词库");
        assert_eq!(imported.entries.len(), 1);
        assert_eq!(imported.entries[0].word, "卓书");
        assert_eq!(imported.entries[0].weight, 500.0);
    }

    #[test]
    fn rejects_empty_and_too_short_scel_bytes() {
        assert!(parse_scel_bytes(&[]).is_err());
        assert!(parse_scel_bytes(&[0u8; 64]).is_err());
    }

    #[test]
    fn rejects_bad_magic_scel_bytes() {
        let bad = vec![0u8; SCEL_PY_TABLE_OFFSET + 64];
        assert!(matches!(parse_scel_bytes(&bad), Err(DictError::InvalidScel(_))));
    }
}

use crate::builder::RawWordEntry;
use serde::{Deserialize, Serialize};
use zhuo_pinyin::{lookup_syllable, SyllableId};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CustomPhrase {
    pub code: String,
    pub text: String,
    pub rank: u16,
}

/// Parse plain TSV/space-separated `word\tpinyin[\tweight]` entries.
pub fn parse_tsv_entries(content: &str) -> Vec<RawWordEntry> {
    let mut out = Vec::new();
    for line in content.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        let parts: Vec<&str> = if trimmed.contains('\t') {
            trimmed.split('\t').collect()
        } else {
            trimmed.split_whitespace().collect()
        };
        if parts.len() < 2 {
            continue;
        }
        let word = parts[0].trim();
        let py_str = parts[1].trim();
        let mut syllables: Vec<SyllableId> = Vec::new();
        let mut ok = true;
        for tok in py_str.split([' ', '\'']) {
            let tok = tok.trim();
            if tok.is_empty() {
                continue;
            }
            if let Some(id) = lookup_syllable(tok) {
                syllables.push(id);
            } else {
                ok = false;
                break;
            }
        }
        if !ok || syllables.is_empty() || syllables.len() > 16 || word.is_empty() {
            continue;
        }
        let weight = parts
            .get(2)
            .and_then(|s| s.trim().parse::<f64>().ok())
            .unwrap_or(50.0)
            .max(1.0);
        out.push(RawWordEntry {
            word: word.to_string(),
            syllables,
            weight,
        });
    }
    out
}

/// Parse custom phrase TSV (`code\ttext[\trank]`).
pub fn parse_custom_phrases(content: &str) -> Vec<CustomPhrase> {
    let mut out = Vec::new();
    for line in content.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        let parts: Vec<&str> = trimmed.split('\t').collect();
        if parts.len() < 2 {
            continue;
        }
        let code = parts[0].trim().to_ascii_lowercase();
        let text = parts[1].trim().to_string();
        if code.is_empty() || text.is_empty() {
            continue;
        }
        let rank = parts
            .get(2)
            .and_then(|s| s.trim().parse::<u16>().ok())
            .unwrap_or(1);
        out.push(CustomPhrase { code, text, rank });
    }
    out
}

/// Parse bigram TSV (`prev\tcurr\tweight`).
pub fn parse_bigrams(content: &str) -> Vec<(String, String, f64)> {
    let mut out = Vec::new();
    for line in content.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        let parts: Vec<&str> = trimmed.split('\t').collect();
        if parts.len() < 2 {
            continue;
        }
        let prev = parts[0].trim();
        let curr = parts[1].trim();
        if prev.is_empty() || curr.is_empty() {
            continue;
        }
        let weight = parts
            .get(2)
            .and_then(|s| s.trim().parse::<f64>().ok())
            .unwrap_or(50.0);
        out.push((prev.to_string(), curr.to_string(), weight));
    }
    out
}

/// Parse OpenCC `STCharacters.txt` (`simp\ttrad1 trad2 ...`).
pub fn parse_s2t_chars(content: &str) -> Vec<(char, char)> {
    let mut out = Vec::new();
    for line in content.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        let Some((k, v)) = trimmed.split_once('\t') else {
            continue;
        };
        let Some(simp) = k.trim().chars().next() else {
            continue;
        };
        let Some(trad) = v.split_whitespace().next().and_then(|s| s.chars().next()) else {
            continue;
        };
        if simp != trad {
            out.push((simp, trad));
        }
    }
    out
}

/// Parse OpenCC `STPhrases.txt` (`simp\ttrad1 trad2 ...`).
pub fn parse_s2t_phrases(content: &str) -> Vec<(String, String)> {
    let mut out = Vec::new();
    for line in content.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        let Some((k, v)) = trimmed.split_once('\t') else {
            continue;
        };
        let simp = k.trim();
        let Some(trad) = v.split_whitespace().next() else {
            continue;
        };
        if simp.chars().count() >= 2 && simp != trad {
            out.push((simp.to_string(), trad.to_string()));
        }
    }
    out
}

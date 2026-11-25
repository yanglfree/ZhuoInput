use crate::builder::RawWordEntry;
use zhuo_pinyin::{lookup_syllable, SyllableId};

/// Parse Rime `.dict.yaml` text format:
/// Skips YAML front-matter (`---` ... `...`) and `#` comments.
/// Accepts lines `word\tpinyin\tweight` (weight optional, defaults to 1).
pub fn parse_rime_yaml(content: &str) -> Vec<RawWordEntry> {
    let mut entries = Vec::new();
    let mut in_yaml_header = false;
    let mut seen_header_end = false;

    for (line_idx, raw_line) in content.lines().enumerate() {
        let line = raw_line.trim_end_matches(&['\r', '\n'][..]);
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if line_idx < 120 && !seen_header_end {
            if trimmed == "---" {
                in_yaml_header = true;
                continue;
            }
            if trimmed == "..." {
                in_yaml_header = false;
                seen_header_end = true;
                continue;
            }
            if in_yaml_header {
                continue;
            }
        }

        let mut cols = line.split('\t');
        let Some(word) = cols.next().map(str::trim) else {
            continue;
        };
        if word.is_empty() {
            continue;
        }
        let Some(py_col) = cols.next().map(str::trim) else {
            continue;
        };
        // Skip pure ASCII single-letter lines in rime_ice.dict.yaml
        if py_col.is_empty() || word.is_ascii() {
            continue;
        }

        let mut syllables: Vec<SyllableId> = Vec::new();
        let mut valid = true;
        for tok in py_col.split_whitespace() {
            if let Some(id) = lookup_syllable(tok) {
                syllables.push(id);
            } else {
                valid = false;
                break;
            }
        }
        if !valid || syllables.is_empty() || syllables.len() > 16 {
            continue;
        }

        let weight: f64 = cols
            .next()
            .and_then(|w| w.trim().parse::<f64>().ok())
            .unwrap_or(10.0)
            .max(1.0);

        entries.push(RawWordEntry {
            word: word.to_string(),
            syllables,
            weight,
        });
    }

    entries
}

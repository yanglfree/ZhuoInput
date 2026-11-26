pub mod rime;
pub mod scel;
pub mod sogou_udict;
pub mod tsv;

pub use rime::parse_rime_yaml;
pub use scel::parse_scel_bytes;
pub use sogou_udict::{
    parse_sogou_userdict_words, SogouUserDict, DEFAULT_MAX_CHARS, DEFAULT_MIN_CHARS,
};
pub use tsv::{
    parse_bigrams, parse_custom_phrases, parse_s2t_chars, parse_s2t_phrases, parse_tsv_entries,
    CustomPhrase,
};

use crate::builder::RawWordEntry;
use crate::error::DictError;
use std::fs;
use std::path::Path;

#[derive(Debug, Clone, Default)]
pub struct ImportedLexicon {
    pub title: String,
    pub category: String,
    pub entries: Vec<RawWordEntry>,
}

/// Auto-detect `.scel`, `.yaml`/`.yml`, or `.tsv`/`.txt` and parse word entries.
pub fn import_auto_file<P: AsRef<Path>>(path: P) -> Result<ImportedLexicon, DictError> {
    let p = path.as_ref();
    let ext = p
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    if ext == "scel" {
        let bytes = fs::read(p)?;
        return parse_scel_bytes(&bytes);
    }
    let content = fs::read_to_string(p)?;
    if ext == "yaml" || ext == "yml" {
        let entries = parse_rime_yaml(&content);
        return Ok(ImportedLexicon {
            title: p
                .file_stem()
                .and_then(|s| s.to_str())
                .unwrap_or("rime")
                .to_string(),
            category: "rime".to_string(),
            entries,
        });
    }
    let entries = parse_tsv_entries(&content);
    Ok(ImportedLexicon {
        title: p
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("tsv")
            .to_string(),
        category: "tsv".to_string(),
        entries,
    })
}

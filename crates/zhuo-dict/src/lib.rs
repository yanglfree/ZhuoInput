pub mod builder;
pub mod error;
pub mod format;
pub mod importers;
pub mod system_dict;
pub mod user_lexicon;

pub use builder::{DictBuilder, RawWordEntry};
pub use error::DictError;
pub use format::{hash_str, hash_syllables, hash_two_word_ctx, pack_initials};
pub use importers::{
    import_auto_file, parse_bigrams, parse_custom_phrases, parse_rime_yaml, parse_s2t_chars,
    parse_s2t_phrases, parse_scel_bytes, parse_sogou_userdict_words, parse_tsv_entries,
    CustomPhrase, ImportedLexicon, SogouUserDict, DEFAULT_MAX_CHARS, DEFAULT_MIN_CHARS,
};
pub use system_dict::{DictEntryRef, SyllableMask, SyllableStep, SystemDict};
pub use user_lexicon::{UserLexicon, UserLexiconStats, UserLookupHit};

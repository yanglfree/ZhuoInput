use thiserror::Error;

#[derive(Debug, Error)]
pub enum DictError {
    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
    #[error("Invalid dictionary magic or version")]
    InvalidFormat,
    #[error("Dictionary CRC32 checksum mismatch")]
    ChecksumMismatch,
    #[error("Truncated dictionary buffer")]
    Truncated,
    #[error("Invalid UTF-8 in dictionary")]
    InvalidUtf8,
    #[error("Invalid .scel file: {0}")]
    InvalidScel(String),
}

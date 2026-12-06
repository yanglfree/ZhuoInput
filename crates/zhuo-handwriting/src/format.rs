use std::collections::HashMap;
use std::fs::{self, File};
use std::io::Write;
use std::path::Path;
use thiserror::Error;

pub const ZHAND_MAGIC: [u8; 8] = *b"ZHAND01\0";
pub const ZHAND_VERSION: u32 = 1;
pub const ZHAND_HEADER_SIZE: usize = 64;
pub const TEMPLATE_RECORD_SIZE: usize = 28;
pub const GRID_DIM: usize = 128; // 4x4 spatial cells x 8 directional bins
pub const POINTS_PER_STROKE: usize = 5;
pub const STROKE_BYTES: usize = POINTS_PER_STROKE * 2; // 5 * (x: u8, y: u8)
pub const ASSOC_ENTRY_SIZE: usize = 6; // str_off: u32, str_len: u16

pub const FLAG_SIMPLIFIED: u8 = 1 << 0;
pub const FLAG_TRADITIONAL: u8 = 1 << 1;
pub const FLAG_ASCII: u8 = 1 << 2;
pub const FLAG_DIGIT: u8 = 1 << 3;
pub const FLAG_PUNCT: u8 = 1 << 4;

#[derive(Debug, Error)]
pub enum HandwritingError {
    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
    #[error("invalid .zhand magic or version")]
    InvalidFormat,
    #[error("truncated .zhand data")]
    Truncated,
    #[error("checksum mismatch in .zhand payload")]
    ChecksumMismatch,
    #[error("invalid UTF-8 string pool in .zhand")]
    InvalidUtf8,
}

#[derive(Debug, Clone, Copy)]
pub struct ZhandHeader {
    pub version: u32,
    pub flags: u32,
    pub template_count: u32,
    pub payload_crc32: u32,
    pub templates_offset: u32,
    pub grids_offset: u32,
    pub strokes_offset: u32,
    pub assoc_entries_offset: u32,
    pub str_pool_offset: u32,
    pub str_pool_len: u32,
    pub total_strokes: u32,
    pub assoc_entry_count: u32,
}

impl ZhandHeader {
    pub fn write_to(&self, out: &mut [u8]) {
        assert!(out.len() >= ZHAND_HEADER_SIZE);
        out[0..8].copy_from_slice(&ZHAND_MAGIC);
        put_u32(out, 8, self.version);
        put_u32(out, 12, self.flags);
        put_u32(out, 16, self.template_count);
        put_u32(out, 20, self.payload_crc32);
        put_u32(out, 24, self.templates_offset);
        put_u32(out, 28, self.grids_offset);
        put_u32(out, 32, self.strokes_offset);
        put_u32(out, 36, self.assoc_entries_offset);
        put_u32(out, 40, self.str_pool_offset);
        put_u32(out, 44, self.str_pool_len);
        put_u32(out, 48, self.total_strokes);
        put_u32(out, 52, self.assoc_entry_count);
        put_u32(out, 56, 0);
        put_u32(out, 60, 0);
    }

    pub fn read_from(buf: &[u8]) -> Option<Self> {
        if buf.len() < ZHAND_HEADER_SIZE || buf[0..8] != ZHAND_MAGIC {
            return None;
        }
        let version = get_u32(buf, 8);
        if version != ZHAND_VERSION {
            return None;
        }
        Some(Self {
            version,
            flags: get_u32(buf, 12),
            template_count: get_u32(buf, 16),
            payload_crc32: get_u32(buf, 20),
            templates_offset: get_u32(buf, 24),
            grids_offset: get_u32(buf, 28),
            strokes_offset: get_u32(buf, 32),
            assoc_entries_offset: get_u32(buf, 36),
            str_pool_offset: get_u32(buf, 40),
            str_pool_len: get_u32(buf, 44),
            total_strokes: get_u32(buf, 48),
            assoc_entry_count: get_u32(buf, 52),
        })
    }
}

#[derive(Debug, Clone, Copy)]
pub struct TemplateRecord {
    pub codepoint: u32,
    pub stroke_count: u8,
    pub flags: u8,
    pub aspect_q8: i8,
    pub pinyin_len: u8,
    pub freq_q8: i16,
    pub assoc_count: u16,
    pub stroke_offset: u32,
    pub pinyin_offset: u32,
    pub assoc_offset: u32,
}

impl TemplateRecord {
    pub fn read_from(buf: &[u8], off: usize) -> Self {
        Self {
            codepoint: get_u32(buf, off),
            stroke_count: buf[off + 4],
            flags: buf[off + 5],
            aspect_q8: buf[off + 6] as i8,
            pinyin_len: buf[off + 7],
            freq_q8: get_i16(buf, off + 8),
            assoc_count: get_u16(buf, off + 10),
            stroke_offset: get_u32(buf, off + 12),
            pinyin_offset: get_u32(buf, off + 16),
            assoc_offset: get_u32(buf, off + 20),
        }
    }

    pub fn write_to(&self, out: &mut [u8], off: usize) {
        put_u32(out, off, self.codepoint);
        out[off + 4] = self.stroke_count;
        out[off + 5] = self.flags;
        out[off + 6] = self.aspect_q8 as u8;
        out[off + 7] = self.pinyin_len;
        put_i16(out, off + 8, self.freq_q8);
        put_u16(out, off + 10, self.assoc_count);
        put_u32(out, off + 12, self.stroke_offset);
        put_u32(out, off + 16, self.pinyin_offset);
        put_u32(out, off + 20, self.assoc_offset);
        put_u32(out, off + 24, 0);
    }
}

pub struct EncodedTemplate {
    pub codepoint: u32,
    pub stroke_count: u8,
    pub flags: u8,
    pub aspect_q8: i8,
    pub freq_q8: i16,
    pub grid: [u8; GRID_DIM],
    pub strokes: Vec<[u8; STROKE_BYTES]>,
    pub pinyin: String,
    pub assocs: Vec<String>,
}

struct StringPool {
    buf: Vec<u8>,
    intern: HashMap<String, (u32, u16)>,
}

impl StringPool {
    fn new() -> Self {
        Self {
            buf: Vec::new(),
            intern: HashMap::new(),
        }
    }

    fn insert(&mut self, s: &str) -> (u32, u16) {
        if let Some(&existing) = self.intern.get(s) {
            return existing;
        }
        let off = self.buf.len() as u32;
        let bytes = s.as_bytes();
        let len = bytes.len().min(u16::MAX as usize) as u16;
        self.buf.extend_from_slice(&bytes[..len as usize]);
        let pair = (off, len);
        self.intern.insert(s.to_string(), pair);
        pair
    }
}

pub fn encode_zhand_bytes(mut templates: Vec<EncodedTemplate>) -> Vec<u8> {
    // Sort by (codepoint, stroke_count, flags) so binary search on codepoint finds contiguous records.
    templates.sort_by(|a, b| {
        a.codepoint
            .cmp(&b.codepoint)
            .then_with(|| a.stroke_count.cmp(&b.stroke_count))
            .then_with(|| a.flags.cmp(&b.flags))
    });

    let mut pool = StringPool::new();
    let mut records = Vec::with_capacity(templates.len());
    let mut grids_buf = Vec::with_capacity(templates.len() * GRID_DIM);
    let mut strokes_buf = Vec::with_capacity(templates.len() * 8 * STROKE_BYTES);
    let mut assoc_buf = Vec::with_capacity(templates.len() * 4 * ASSOC_ENTRY_SIZE);

    let mut total_strokes: u32 = 0;
    let mut assoc_entry_count: u32 = 0;

    for tmpl in &templates {
        let stroke_offset = total_strokes;
        for s in &tmpl.strokes {
            strokes_buf.extend_from_slice(s);
            total_strokes += 1;
        }

        let (py_off, py_len) = if tmpl.pinyin.is_empty() {
            (0u32, 0u8)
        } else {
            let (off, len) = pool.insert(&tmpl.pinyin);
            (off, len.min(255) as u8)
        };

        let assoc_offset = assoc_entry_count;
        let assoc_count = tmpl.assocs.len().min(u16::MAX as usize) as u16;
        for word in tmpl.assocs.iter().take(assoc_count as usize) {
            let (soff, slen) = pool.insert(word);
            let mut rec = [0u8; ASSOC_ENTRY_SIZE];
            put_u32(&mut rec, 0, soff);
            put_u16(&mut rec, 4, slen);
            assoc_buf.extend_from_slice(&rec);
            assoc_entry_count += 1;
        }

        grids_buf.extend_from_slice(&tmpl.grid);
        records.push(TemplateRecord {
            codepoint: tmpl.codepoint,
            stroke_count: tmpl.stroke_count,
            flags: tmpl.flags,
            aspect_q8: tmpl.aspect_q8,
            pinyin_len: py_len,
            freq_q8: tmpl.freq_q8,
            assoc_count,
            stroke_offset,
            pinyin_offset: py_off,
            assoc_offset,
        });
    }

    let templates_offset = ZHAND_HEADER_SIZE;
    let grids_offset = templates_offset + records.len() * TEMPLATE_RECORD_SIZE;
    let strokes_offset = grids_offset + grids_buf.len();
    let assoc_entries_offset = strokes_offset + strokes_buf.len();
    let str_pool_offset = assoc_entries_offset + assoc_buf.len();
    let total_len = str_pool_offset + pool.buf.len();

    let mut out = vec![0u8; total_len];
    for (idx, rec) in records.iter().enumerate() {
        rec.write_to(&mut out, templates_offset + idx * TEMPLATE_RECORD_SIZE);
    }
    out[grids_offset..strokes_offset].copy_from_slice(&grids_buf);
    out[strokes_offset..assoc_entries_offset].copy_from_slice(&strokes_buf);
    out[assoc_entries_offset..str_pool_offset].copy_from_slice(&assoc_buf);
    out[str_pool_offset..total_len].copy_from_slice(&pool.buf);

    let payload_crc32 = crc32fast::hash(&out[ZHAND_HEADER_SIZE..total_len]);
    let header = ZhandHeader {
        version: ZHAND_VERSION,
        flags: 0,
        template_count: records.len() as u32,
        payload_crc32,
        templates_offset: templates_offset as u32,
        grids_offset: grids_offset as u32,
        strokes_offset: strokes_offset as u32,
        assoc_entries_offset: assoc_entries_offset as u32,
        str_pool_offset: str_pool_offset as u32,
        str_pool_len: pool.buf.len() as u32,
        total_strokes,
        assoc_entry_count,
    };
    header.write_to(&mut out);
    out
}

pub fn write_zhand_file(path: &Path, templates: Vec<EncodedTemplate>) -> Result<usize, HandwritingError> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }
    let bytes = encode_zhand_bytes(templates);
    let len = bytes.len();
    let mut f = File::create(path)?;
    f.write_all(&bytes)?;
    f.flush()?;
    Ok(len)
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

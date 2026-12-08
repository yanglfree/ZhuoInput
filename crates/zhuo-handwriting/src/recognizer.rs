use crate::features::{decode_stroke_5, extract_features, resample_stroke_fixed_10, Stroke};
use crate::format::{
    get_u16, get_u32, ASSOC_ENTRY_SIZE, FLAG_ASCII, FLAG_DIGIT, FLAG_PUNCT, FLAG_SIMPLIFIED,
    FLAG_TRADITIONAL, GRID_DIM, POINTS_PER_STROKE, STROKE_BYTES, TEMPLATE_RECORD_SIZE,
    ZHAND_HEADER_SIZE,
};
use crate::HandwritingError;
use memmap2::Mmap;
use rustc_hash::FxHashMap;
use std::fs::File;
use std::path::Path;
use std::sync::OnceLock;

#[derive(Debug, Clone)]
pub struct HandwritingCandidate {
    pub text: String,
    pub pinyin: String,
    pub score: f32,
}

#[derive(Debug, Clone, Copy)]
pub struct RecognizeOptions {
    pub limit: usize,
    pub prefer_traditional: bool,
    pub include_ascii: bool,
}

impl Default for RecognizeOptions {
    fn default() -> Self {
        Self {
            limit: 32,
            prefer_traditional: false,
            include_ascii: true,
        }
    }
}

#[derive(Debug)]
enum ModelBacking {
    Mmap(Mmap),
    Owned(Vec<u8>),
}

impl ModelBacking {
    #[inline]
    fn as_bytes(&self) -> &[u8] {
        match self {
            ModelBacking::Mmap(m) => m,
            ModelBacking::Owned(v) => v,
        }
    }
}

#[derive(Debug, Clone, Copy)]
struct CompactTemplate {
    idx: u32,
    flags: u8,
    aspect_q8: i8,
    stroke_count: u8,
    inv_grid_norm: f32,
    freq_norm: f32,
}

#[derive(Debug, Default)]
struct StrokeBucket {
    metas: Vec<CompactTemplate>,
    grids: Vec<u8>,
}

#[derive(Debug)]
struct StrokeBucketIndex {
    buckets: [StrokeBucket; 33],
}

impl StrokeBucketIndex {
    fn build(model: &HandwritingModel) -> Self {
        let mut buckets: [StrokeBucket; 33] = std::array::from_fn(|_| StrokeBucket::default());
        let total = model.template_count();
        for idx in 0..total {
            let Some(rec) = model.get_record(idx) else {
                continue;
            };
            let tgrid = model.get_grid(idx);
            let mut t_sq: u32 = 0;
            for &b in tgrid.iter().take(GRID_DIM) {
                let v = b as u32;
                t_sq += v * v;
            }
            let inv_grid_norm = 1.0 / (t_sq as f32).sqrt().max(1e-6);
            let freq_norm = ((rec.freq_q8 as f32 + 3200.0) / 3200.0).clamp(0.0, 1.0);
            let b = (rec.stroke_count as usize).min(32);
            buckets[b].metas.push(CompactTemplate {
                idx: idx as u32,
                flags: rec.flags,
                aspect_q8: rec.aspect_q8,
                stroke_count: rec.stroke_count,
                inv_grid_norm,
                freq_norm,
            });
            buckets[b].grids.extend_from_slice(tgrid);
        }
        Self { buckets }
    }
}

#[derive(Debug)]
pub struct HandwritingModel {
    backing: ModelBacking,
    header: crate::format::ZhandHeader,
    bucket_index: OnceLock<StrokeBucketIndex>,
}

impl HandwritingModel {
    pub fn open_mmap<P: AsRef<Path>>(path: P) -> Result<Self, HandwritingError> {
        let file = File::open(path)?;
        // SAFETY: The handwriting model file is immutable once compiled and read-only mapped.
        let mmap = unsafe { Mmap::map(&file)? };
        Self::from_backing(ModelBacking::Mmap(mmap), false)
    }

    pub fn open_mmap_verified<P: AsRef<Path>>(path: P) -> Result<Self, HandwritingError> {
        let file = File::open(path)?;
        // SAFETY: The handwriting model file is immutable once compiled and read-only mapped.
        let mmap = unsafe { Mmap::map(&file)? };
        Self::from_backing(ModelBacking::Mmap(mmap), true)
    }

    pub fn from_bytes(bytes: Vec<u8>) -> Result<Self, HandwritingError> {
        Self::from_backing(ModelBacking::Owned(bytes), true)
    }

    pub fn verify_checksum(&self) -> Result<(), HandwritingError> {
        let buf = self.bytes();
        let expected_end = (self.header.str_pool_offset as usize)
            .checked_add(self.header.str_pool_len as usize)
            .ok_or(HandwritingError::Truncated)?;
        if buf.len() < expected_end || expected_end < ZHAND_HEADER_SIZE {
            return Err(HandwritingError::Truncated);
        }
        let crc = crc32fast::hash(&buf[ZHAND_HEADER_SIZE..expected_end]);
        if crc != self.header.payload_crc32 {
            return Err(HandwritingError::ChecksumMismatch);
        }
        Ok(())
    }

    fn from_backing(backing: ModelBacking, verify_crc: bool) -> Result<Self, HandwritingError> {
        let buf = backing.as_bytes();
        let header = crate::format::ZhandHeader::read_from(buf)
            .ok_or(HandwritingError::InvalidFormat)?;
        let expected_end = (header.str_pool_offset as usize)
            .checked_add(header.str_pool_len as usize)
            .ok_or(HandwritingError::Truncated)?;
        if buf.len() < expected_end || expected_end < ZHAND_HEADER_SIZE {
            return Err(HandwritingError::Truncated);
        }
        let templates_end = (header.templates_offset as usize)
            .checked_add(
                (header.template_count as usize)
                    .checked_mul(TEMPLATE_RECORD_SIZE)
                    .ok_or(HandwritingError::Truncated)?,
            )
            .ok_or(HandwritingError::Truncated)?;
        let grids_end = (header.grids_offset as usize)
            .checked_add(
                (header.template_count as usize)
                    .checked_mul(GRID_DIM)
                    .ok_or(HandwritingError::Truncated)?,
            )
            .ok_or(HandwritingError::Truncated)?;
        let strokes_end = (header.strokes_offset as usize)
            .checked_add(
                (header.total_strokes as usize)
                    .checked_mul(STROKE_BYTES)
                    .ok_or(HandwritingError::Truncated)?,
            )
            .ok_or(HandwritingError::Truncated)?;
        let assoc_end = (header.assoc_entries_offset as usize)
            .checked_add(
                (header.assoc_entry_count as usize)
                    .checked_mul(ASSOC_ENTRY_SIZE)
                    .ok_or(HandwritingError::Truncated)?,
            )
            .ok_or(HandwritingError::Truncated)?;
        if templates_end > header.grids_offset as usize
            || grids_end > header.strokes_offset as usize
            || strokes_end > header.assoc_entries_offset as usize
            || assoc_end > header.str_pool_offset as usize
        {
            return Err(HandwritingError::Truncated);
        }
        if verify_crc {
            let crc = crc32fast::hash(&buf[ZHAND_HEADER_SIZE..expected_end]);
            if crc != header.payload_crc32 {
                return Err(HandwritingError::ChecksumMismatch);
            }
        }
        Ok(Self {
            backing,
            header,
            bucket_index: OnceLock::new(),
        })
    }

    #[inline]
    fn stroke_index(&self) -> &StrokeBucketIndex {
        self.bucket_index
            .get_or_init(|| StrokeBucketIndex::build(self))
    }

    #[inline]
    pub fn template_count(&self) -> usize {
        self.header.template_count as usize
    }

    #[inline]
    fn bytes(&self) -> &[u8] {
        self.backing.as_bytes()
    }

    #[inline]
    pub fn get_record(&self, idx: usize) -> Option<crate::format::TemplateRecord> {
        if idx >= self.template_count() {
            return None;
        }
        let off = self.header.templates_offset as usize + idx * TEMPLATE_RECORD_SIZE;
        Some(crate::format::TemplateRecord::read_from(self.bytes(), off))
    }

    #[inline]
    pub fn get_grid(&self, idx: usize) -> &[u8] {
        let off = self.header.grids_offset as usize + idx * GRID_DIM;
        &self.bytes()[off..off + GRID_DIM]
    }

    #[inline]
    pub fn get_stroke_bytes(&self, stroke_idx: u32) -> &[u8] {
        let off = self.header.strokes_offset as usize + (stroke_idx as usize) * STROKE_BYTES;
        &self.bytes()[off..off + STROKE_BYTES]
    }

    pub fn get_pinyin(&self, rec: &crate::format::TemplateRecord) -> &str {
        if rec.pinyin_len == 0 {
            return "";
        }
        let start = self.header.str_pool_offset as usize + rec.pinyin_offset as usize;
        let end = start + rec.pinyin_len as usize;
        std::str::from_utf8(&self.bytes()[start..end]).unwrap_or("")
    }

    pub fn get_assocs(&self, rec: &crate::format::TemplateRecord, limit: usize) -> Vec<&str> {
        let count = (rec.assoc_count as usize).min(limit);
        let mut out = Vec::with_capacity(count);
        let buf = self.bytes();
        let base = self.header.assoc_entries_offset as usize;
        let str_base = self.header.str_pool_offset as usize;
        for i in 0..count {
            let off = base + (rec.assoc_offset as usize + i) * ASSOC_ENTRY_SIZE;
            let soff = get_u32(buf, off) as usize;
            let slen = get_u16(buf, off + 4) as usize;
            if let Ok(s) = std::str::from_utf8(&buf[str_base + soff..str_base + soff + slen]) {
                out.push(s);
            }
        }
        out
    }

    pub fn predict_assoc(&self, ch: char, limit: usize) -> Vec<&str> {
        let n = self.template_count();
        if n == 0 || limit == 0 {
            return Vec::new();
        }
        let target = ch as u32;
        let mut lo = 0usize;
        let mut hi = n;
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            let rec = self.get_record(mid).unwrap();
            if rec.codepoint < target {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        let mut out = Vec::new();
        let mut idx = lo;
        while idx < n && out.len() < limit {
            let rec = self.get_record(idx).unwrap();
            if rec.codepoint != target {
                break;
            }
            for w in self.get_assocs(&rec, limit) {
                if !out.contains(&w) {
                    out.push(w);
                    if out.len() >= limit {
                        break;
                    }
                }
            }
            idx += 1;
        }
        out
    }
}

pub struct HandwritingEngine {
    model: HandwritingModel,
}

impl HandwritingEngine {
    pub fn new(model: HandwritingModel) -> Self {
        Self { model }
    }

    pub fn open_mmap<P: AsRef<Path>>(path: P) -> Result<Self, HandwritingError> {
        Ok(Self::new(HandwritingModel::open_mmap(path)?))
    }

    pub fn open_mmap_verified<P: AsRef<Path>>(path: P) -> Result<Self, HandwritingError> {
        Ok(Self::new(HandwritingModel::open_mmap_verified(path)?))
    }

    pub fn from_bytes(bytes: Vec<u8>) -> Result<Self, HandwritingError> {
        Ok(Self::new(HandwritingModel::from_bytes(bytes)?))
    }

    pub fn model(&self) -> &HandwritingModel {
        &self.model
    }

    pub fn template_count(&self) -> usize {
        self.model.template_count()
    }

    pub fn predict_assoc(&self, ch: char, limit: usize) -> Vec<&str> {
        self.model.predict_assoc(ch, limit)
    }

    pub fn recognize(&self, strokes: &[Stroke], opts: RecognizeOptions) -> Vec<HandwritingCandidate> {
        self.recognize_with_context(strokes, opts, |_| 0.0)
    }

    pub fn recognize_with_context<F>(
        &self,
        strokes: &[Stroke],
        opts: RecognizeOptions,
        mut context_bonus_fn: F,
    ) -> Vec<HandwritingCandidate>
    where
        F: FnMut(&str) -> f32,
    {
        let Some(feat) = extract_features(strokes) else {
            return Vec::new();
        };
        let n_in = feat.strokes_f32.len();
        if n_in == 0 || opts.limit == 0 {
            return Vec::new();
        }

        let (min_s, max_s) = match n_in {
            1 => (1usize, 3usize),
            2 => (1usize, 4usize),
            3..=5 => (n_in.saturating_sub(2), n_in + 3),
            _ => (n_in.saturating_sub(3), n_in + 4),
        };

        // Flatten input point cloud once for bidirectional SoA Chamfer distance
        let mut in_x: Vec<f32> = Vec::with_capacity(n_in * POINTS_PER_STROKE);
        let mut in_y: Vec<f32> = Vec::with_capacity(n_in * POINTS_PER_STROKE);
        for s in &feat.strokes_f32 {
            for &(x, y) in s {
                in_x.push(x);
                in_y.push(y);
            }
        }
        // Precompute merged consecutive input strokes ONCE per query (used by DTW split branch)
        let mut merged_in: Vec<[(f32, f32); POINTS_PER_STROKE]> =
            Vec::with_capacity(n_in.saturating_sub(1));
        for i in 0..n_in.saturating_sub(1) {
            let mut combined = [(0.0f32, 0.0f32); POINTS_PER_STROKE * 2];
            combined[..POINTS_PER_STROKE].copy_from_slice(&feat.strokes_f32[i]);
            combined[POINTS_PER_STROKE..].copy_from_slice(&feat.strokes_f32[i + 1]);
            merged_in.push(resample_stroke_fixed_10(&combined));
        }

        let in_grid_sq: f32 = feat.grid.iter().map(|&v| (v as f32) * (v as f32)).sum();
        let in_inv_norm = 1.0 / in_grid_sq.sqrt().max(1e-6);

        // Stage 1: Coarse retrieval over stroke-count bucketed contiguous directional grids
        // using a fixed-capacity min-heap of size `TOP_K = 64` (avoids pushing/sorting 8k items).
        const TOP_K: usize = 64;
        let index = self.model.stroke_index();
        let mut coarse: Vec<(usize, f32, f32, f32)> = Vec::with_capacity(TOP_K);
        let b_start = min_s.min(32);
        let b_end = max_s.min(32);
        for b in b_start..=b_end {
            let bucket = &index.buckets[b];
            if bucket.metas.is_empty() {
                continue;
            }
            let fixed_count_pen =
                ((n_in as isize - b as isize).abs() as f32) / (n_in.max(b) as f32).max(1.0);
            for (meta, tgrid) in bucket
                .metas
                .iter()
                .zip(bucket.grids.chunks_exact(GRID_DIM))
            {
                if !opts.include_ascii && (meta.flags & (FLAG_ASCII | FLAG_DIGIT | FLAG_PUNCT)) != 0
                {
                    continue;
                }
                let count_pen = if b < 32 {
                    fixed_count_pen
                } else {
                    let sc = meta.stroke_count as usize;
                    if sc < min_s || sc > max_s {
                        continue;
                    }
                    ((n_in as isize - sc as isize).abs() as f32) / (n_in.max(sc) as f32).max(1.0)
                };
                let dot = grid_dot_u8(&feat.grid, tgrid);
                let dir_sim = (dot as f32) * in_inv_norm * meta.inv_grid_norm;
                let aspect_diff =
                    ((feat.aspect_q8 as i16 - meta.aspect_q8 as i16).abs() as f32) / 31.0;
                let coarse_score =
                    dir_sim - 0.10 * count_pen - 0.04 * aspect_diff + 0.025 * meta.freq_norm;
                if coarse.len() < TOP_K {
                    coarse.push((meta.idx as usize, coarse_score, dir_sim, meta.freq_norm));
                    if coarse.len() == TOP_K {
                        min_heap_build(&mut coarse);
                    }
                } else if coarse_score > coarse[0].1 {
                    coarse[0] = (meta.idx as usize, coarse_score, dir_sim, meta.freq_norm);
                    min_heap_sift_down(&mut coarse, 0);
                }
            }
        }

        if coarse.is_empty() {
            return Vec::new();
        }
        coarse.sort_unstable_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal));

        // Stage 2: Fine structural matching with reusable scratch buffers
        let mut t_strokes: Vec<[(f32, f32); POINTS_PER_STROKE]> = Vec::with_capacity(32);
        let mut t_x: Vec<f32> = Vec::with_capacity(160);
        let mut t_y: Vec<f32> = Vec::with_capacity(160);
        let mut dists_buf: Vec<f32> = Vec::with_capacity(n_in * 32);
        let mut dp_buf: Vec<f32> = Vec::with_capacity((n_in + 1) * 33);
        let mut merged_tm_buf: Vec<Option<[(f32, f32); POINTS_PER_STROKE]>> = Vec::with_capacity(32);
        let mut used_in_buf: Vec<bool> = Vec::with_capacity(n_in);
        let mut used_tm_buf: Vec<bool> = Vec::with_capacity(32);
        let mut pairs_buf: Vec<(usize, usize)> = Vec::with_capacity(n_in);
        let mut best_by_char: FxHashMap<char, (f32, usize)> = FxHashMap::default();
        let mut cutoff_scores: Vec<f32> = Vec::with_capacity(TOP_K);
        let mut char_buf = [0u8; 4];
        let mut kth_cutoff = f32::NEG_INFINITY;
        let mut cutoff_dirty = false;

        for &(idx, _coarse_score, dir_sim, freq_norm) in &coarse {
            let rec = self.model.get_record(idx).unwrap();
            let Some(ch) = char::from_u32(rec.codepoint) else {
                continue;
            };
            let sc = rec.stroke_count as usize;
            let count_pen =
                ((n_in as isize - sc as isize).abs() as f32) / (n_in.max(sc) as f32).max(1.0);
            let aspect_diff = ((feat.aspect_q8 as i16 - rec.aspect_q8 as i16).abs() as f32) / 31.0;

            let mut charset_bonus = 0.0f32;
            let is_punct = (rec.flags & FLAG_PUNCT) != 0;
            let is_cjk = (rec.flags & (FLAG_ASCII | FLAG_DIGIT | FLAG_PUNCT)) == 0;
            if is_punct {
                charset_bonus -= 0.08;
            } else if opts.prefer_traditional {
                if (rec.flags & FLAG_TRADITIONAL) != 0 && (rec.flags & FLAG_SIMPLIFIED) == 0 {
                    charset_bonus = 0.03;
                } else if (rec.flags & FLAG_SIMPLIFIED) != 0 && (rec.flags & FLAG_TRADITIONAL) == 0 {
                    charset_bonus = -0.025;
                }
            } else if (rec.flags & FLAG_SIMPLIFIED) != 0 {
                charset_bonus = 0.025;
            } else if (rec.flags & FLAG_TRADITIONAL) != 0 {
                charset_bonus = -0.025;
            } else if is_cjk {
                charset_bonus = 0.015;
            }

            if cutoff_dirty && best_by_char.len() >= opts.limit {
                cutoff_scores.clear();
                cutoff_scores.extend(best_by_char.values().map(|v| v.0));
                cutoff_scores.select_nth_unstable_by(opts.limit - 1, |a, b| {
                    b.partial_cmp(a).unwrap_or(std::cmp::Ordering::Equal)
                });
                kth_cutoff = cutoff_scores[opts.limit - 1];
                cutoff_dirty = false;
            }
            let prev_char_score = best_by_char.get(&ch).map_or(f32::NEG_INFINITY, |p| p.0);
            let required_score = prev_char_score.max(kth_cutoff);
            let static_base = 0.34 * dir_sim
                - 0.08 * count_pen
                - 0.05 * aspect_diff
                + 0.05 * freq_norm
                + charset_bonus;

            // Exact branch-and-bound: struct_sim <= 1.0, chamfer_sim <= 1.0, ctx_bonus <= 0.12
            if static_base + 0.42 + 0.16 + 0.12 < required_score {
                continue;
            }

            t_strokes.clear();
            t_x.clear();
            t_y.clear();
            for si in 0..sc {
                let pts = decode_stroke_5(self.model.get_stroke_bytes(rec.stroke_offset + si as u32));
                for &(px, py) in &pts {
                    t_x.push(px);
                    t_y.push(py);
                }
                t_strokes.push(pts);
            }

            let d_struct = if n_in == sc {
                let mut diag_sum = 0.0f32;
                for (in_s, tm_s) in feat.strokes_f32.iter().zip(t_strokes.iter()) {
                    diag_sum += stroke_dist_5(in_s, tm_s);
                }
                let d_ordered = diag_sum / (n_in as f32);
                if d_ordered <= 0.025 {
                    d_ordered
                } else {
                    let row_min_sum =
                        fill_dists_matrix(&feat.strokes_f32, &t_strokes, &mut dists_buf);
                    if (row_min_sum / (n_in as f32)) + 0.025 >= d_ordered {
                        d_ordered
                    } else {
                        let d_unordered = unordered_stroke_distance(
                            n_in,
                            sc,
                            &dists_buf,
                            &mut used_in_buf,
                            &mut used_tm_buf,
                            &mut pairs_buf,
                        );
                        d_ordered.min(d_unordered + 0.025)
                    }
                }
            } else {
                let row_min_sum = fill_dists_matrix(&feat.strokes_f32, &t_strokes, &mut dists_buf);
                let d_ordered = stroke_sequence_dtw(
                    &feat.strokes_f32,
                    &t_strokes,
                    &merged_in,
                    &dists_buf,
                    &mut dp_buf,
                    &mut merged_tm_buf,
                );
                let unord_lb = (row_min_sum + 0.28 * (n_in.abs_diff(sc) as f32))
                    / (n_in.max(sc) as f32).max(1.0);
                if unord_lb + 0.025 >= d_ordered {
                    d_ordered
                } else {
                    let d_unordered = unordered_stroke_distance(
                        n_in,
                        sc,
                        &dists_buf,
                        &mut used_in_buf,
                        &mut used_tm_buf,
                        &mut pairs_buf,
                    );
                    d_ordered.min(d_unordered + 0.025)
                }
            };

            let struct_sim = (-3.2 * d_struct).exp();
            let ch_str = ch.encode_utf8(&mut char_buf);
            let ctx_bonus = context_bonus_fn(ch_str).clamp(-0.05, 0.12);
            let partial_no_chamfer = static_base + 0.42 * struct_sim + ctx_bonus;
            if partial_no_chamfer + 0.16 < required_score {
                continue;
            }

            let d_chamfer = chamfer_distance_soa(&in_x, &in_y, &t_x, &t_y);
            let chamfer_sim = (-4.5 * d_chamfer).exp();
            let score = partial_no_chamfer + 0.16 * chamfer_sim;

            match best_by_char.get_mut(&ch) {
                Some(prev) => {
                    if score > prev.0 {
                        *prev = (score, idx);
                        if score > kth_cutoff {
                            cutoff_dirty = true;
                        }
                    }
                }
                None => {
                    best_by_char.insert(ch, (score, idx));
                    if best_by_char.len() >= opts.limit && score > kth_cutoff {
                        cutoff_dirty = true;
                    }
                }
            }
        }

        let mut winners: Vec<(char, f32, usize)> = best_by_char
            .into_iter()
            .map(|(ch, (score, idx))| (ch, score, idx))
            .collect();
        winners.sort_by(|a, b| {
            b.1.partial_cmp(&a.1)
                .unwrap_or(std::cmp::Ordering::Equal)
                .then_with(|| a.0.cmp(&b.0))
        });
        winners.truncate(opts.limit);
        winners
            .into_iter()
            .map(|(ch, score, idx)| {
                let rec = self.model.get_record(idx).unwrap();
                HandwritingCandidate {
                    text: ch.to_string(),
                    pinyin: self.model.get_pinyin(&rec).to_string(),
                    score,
                }
            })
            .collect()
    }
}

#[inline]
fn min_heap_sift_down(heap: &mut [(usize, f32, f32, f32)], mut pos: usize) {
    let len = heap.len();
    loop {
        let left = pos * 2 + 1;
        if left >= len {
            break;
        }
        let right = left + 1;
        let mut smallest = left;
        if right < len && heap[right].1 < heap[left].1 {
            smallest = right;
        }
        if heap[pos].1 <= heap[smallest].1 {
            break;
        }
        heap.swap(pos, smallest);
        pos = smallest;
    }
}

#[inline]
fn min_heap_build(heap: &mut [(usize, f32, f32, f32)]) {
    for i in (0..(heap.len() / 2)).rev() {
        min_heap_sift_down(heap, i);
    }
}

#[cfg(target_arch = "aarch64")]
#[inline]
fn grid_dot_u8(a: &[u8; GRID_DIM], b: &[u8]) -> u32 {
    use std::arch::aarch64::*;
    debug_assert_eq!(b.len(), GRID_DIM);
    unsafe {
        let mut acc = vdupq_n_u32(0);
        let a_ptr = a.as_ptr();
        let b_ptr = b.as_ptr();
        let mut i = 0usize;
        while i < GRID_DIM {
            let va = vld1q_u8(a_ptr.add(i));
            let vb = vld1q_u8(b_ptr.add(i));
            let lo = vmull_u8(vget_low_u8(va), vget_low_u8(vb));
            let hi = vmull_high_u8(va, vb);
            let sum16 = vaddq_u16(lo, hi);
            acc = vpadalq_u16(acc, sum16);
            i += 16;
        }
        vaddvq_u32(acc)
    }
}

#[cfg(not(target_arch = "aarch64"))]
#[inline]
fn grid_dot_u8(a: &[u8; GRID_DIM], b: &[u8]) -> u32 {
    let b_arr: &[u8; GRID_DIM] = b.try_into().expect("GRID_DIM chunk");
    let mut s0 = 0u32;
    let mut s1 = 0u32;
    let mut s2 = 0u32;
    let mut s3 = 0u32;
    let mut i = 0;
    while i < GRID_DIM {
        s0 += (a[i] as u32) * (b_arr[i] as u32);
        s1 += (a[i + 1] as u32) * (b_arr[i + 1] as u32);
        s2 += (a[i + 2] as u32) * (b_arr[i + 2] as u32);
        s3 += (a[i + 3] as u32) * (b_arr[i + 3] as u32);
        i += 4;
    }
    s0 + s1 + s2 + s3
}

#[inline]
fn fill_dists_matrix(
    input: &[[(f32, f32); POINTS_PER_STROKE]],
    tmpl: &[[(f32, f32); POINTS_PER_STROKE]],
    dists: &mut Vec<f32>,
) -> f32 {
    let n = input.len();
    let m = tmpl.len();
    dists.clear();
    dists.resize(n * m, 0.0);
    let mut row_min_sum = 0.0f32;
    for (i, in_s) in input.iter().enumerate() {
        let mut row_min = f32::INFINITY;
        let row_off = i * m;
        for (j, tm_s) in tmpl.iter().enumerate() {
            let d = stroke_dist_5(in_s, tm_s);
            dists[row_off + j] = d;
            if d < row_min {
                row_min = d;
            }
        }
        row_min_sum += row_min;
    }
    row_min_sum
}

#[cfg(target_arch = "aarch64")]
#[inline]
fn stroke_dist_5(
    a: &[(f32, f32); POINTS_PER_STROKE],
    b: &[(f32, f32); POINTS_PER_STROKE],
) -> f32 {
    use std::arch::aarch64::*;
    unsafe {
        let va = vld2q_f32(a.as_ptr() as *const f32);
        let vb = vld2q_f32(b.as_ptr() as *const f32);
        let dx = vsubq_f32(va.0, vb.0);
        let dy = vsubq_f32(va.1, vb.1);
        let d2 = vfmaq_f32(vmulq_f32(dx, dx), dy, dy);
        let d = vsqrtq_f32(d2);
        let sum4 = vaddvq_f32(d);
        let dx4 = a[4].0 - b[4].0;
        let dy4 = a[4].1 - b[4].1;
        (sum4 + (dx4 * dx4 + dy4 * dy4).sqrt()) * 0.2
    }
}

#[cfg(not(target_arch = "aarch64"))]
#[inline]
fn stroke_dist_5(
    a: &[(f32, f32); POINTS_PER_STROKE],
    b: &[(f32, f32); POINTS_PER_STROKE],
) -> f32 {
    let mut sum = 0.0f32;
    for k in 0..POINTS_PER_STROKE {
        let dx = a[k].0 - b[k].0;
        let dy = a[k].1 - b[k].1;
        sum += (dx * dx + dy * dy).sqrt();
    }
    sum / (POINTS_PER_STROKE as f32)
}

fn stroke_sequence_dtw(
    input: &[[(f32, f32); POINTS_PER_STROKE]],
    tmpl: &[[(f32, f32); POINTS_PER_STROKE]],
    merged_in: &[[(f32, f32); POINTS_PER_STROKE]],
    dists: &[f32],
    dp: &mut Vec<f32>,
    merged_tm: &mut Vec<Option<[(f32, f32); POINTS_PER_STROKE]>>,
) -> f32 {
    let n = input.len();
    let m = tmpl.len();
    if n == 0 || m == 0 {
        return 10.0;
    }
    if n == m {
        let mut total = 0.0f32;
        for i in 0..n {
            total += dists[i * m + i];
        }
        return total / (n as f32);
    }

    const INF: f32 = 1e6;
    let cols = m + 1;
    dp.clear();
    dp.resize((n + 1) * cols, INF);
    dp[0] = 0.0;
    merged_tm.clear();
    merged_tm.resize(m.saturating_sub(1), None);

    for i in 1..=n {
        for j in 1..=m {
            let mut best = dp[(i - 1) * cols + (j - 1)] + dists[(i - 1) * m + (j - 1)];
            // Skip stroke penalty for stray/missing stroke
            let skip_in = dp[(i - 1) * cols + j] + 0.36;
            if skip_in < best {
                best = skip_in;
            }
            let skip_tm = dp[i * cols + (j - 1)] + 0.36;
            if skip_tm < best {
                best = skip_tm;
            }
            // Exact branch-and-bound: merged_stroke_dist >= 0.025
            if j >= 2 && dp[(i - 1) * cols + (j - 2)] + 0.025 < best {
                let merged = *merged_tm[j - 2].get_or_insert_with(|| {
                    let mut combined = [(0.0f32, 0.0f32); POINTS_PER_STROKE * 2];
                    combined[..POINTS_PER_STROKE].copy_from_slice(&tmpl[j - 2]);
                    combined[POINTS_PER_STROKE..].copy_from_slice(&tmpl[j - 1]);
                    resample_stroke_fixed_10(&combined)
                });
                let d_merge =
                    dp[(i - 1) * cols + (j - 2)] + stroke_dist_5(&input[i - 1], &merged) + 0.025;
                if d_merge < best {
                    best = d_merge;
                }
            }
            if i >= 2 && dp[(i - 2) * cols + (j - 1)] + 0.025 < best {
                let d_split = dp[(i - 2) * cols + (j - 1)]
                    + stroke_dist_5(&tmpl[j - 1], &merged_in[i - 2])
                    + 0.025;
                if d_split < best {
                    best = d_split;
                }
            }
            dp[i * cols + j] = best;
        }
    }
    dp[n * cols + m] / (n.max(m) as f32)
}

fn unordered_stroke_distance(
    n: usize,
    m: usize,
    dists: &[f32],
    used_in: &mut Vec<bool>,
    used_tm: &mut Vec<bool>,
    pairs: &mut Vec<(usize, usize)>,
) -> f32 {
    if n == 0 || m == 0 {
        return 10.0;
    }

    let k = n.min(m);
    used_in.clear();
    used_in.resize(n, false);
    used_tm.clear();
    used_tm.resize(m, false);
    pairs.clear();

    // Precompute argmin column per row so greedy matching is O(n^2) rather than O(n^3).
    let mut row_best_j = [0usize; 64];
    let mut row_best_d = [f32::INFINITY; 64];
    if n <= 64 {
        for i in 0..n {
            let row = &dists[i * m..(i + 1) * m];
            let mut bj = 0;
            let mut bd = f32::INFINITY;
            for (j, &d) in row.iter().enumerate() {
                if d < bd {
                    bd = d;
                    bj = j;
                }
            }
            row_best_j[i] = bj;
            row_best_d[i] = bd;
        }
        for _ in 0..k {
            let mut best_i = 0;
            let mut best_d = f32::INFINITY;
            for i in 0..n {
                if !used_in[i] && row_best_d[i] < best_d {
                    best_d = row_best_d[i];
                    best_i = i;
                }
            }
            let best_j = row_best_j[best_i];
            used_in[best_i] = true;
            used_tm[best_j] = true;
            pairs.push((best_i, best_j));
            for i in 0..n {
                if !used_in[i] && row_best_j[i] == best_j {
                    let row = &dists[i * m..(i + 1) * m];
                    let mut bj = 0;
                    let mut bd = f32::INFINITY;
                    for j in 0..m {
                        if !used_tm[j] && row[j] < bd {
                            bd = row[j];
                            bj = j;
                        }
                    }
                    row_best_j[i] = bj;
                    row_best_d[i] = bd;
                }
            }
        }
    } else {
        for _ in 0..k {
            let mut best_i = 0;
            let mut best_j = 0;
            let mut best_d = f32::INFINITY;
            for i in 0..n {
                if used_in[i] {
                    continue;
                }
                for j in 0..m {
                    if used_tm[j] {
                        continue;
                    }
                    let d = dists[i * m + j];
                    if d < best_d {
                        best_d = d;
                        best_i = i;
                        best_j = j;
                    }
                }
            }
            used_in[best_i] = true;
            used_tm[best_j] = true;
            pairs.push((best_i, best_j));
        }
    }

    // 2-opt local swaps among matched pairs
    if pairs.len() >= 2 {
        for _pass in 0..2 {
            let mut improved = false;
            for a in 0..pairs.len() {
                for b in (a + 1)..pairs.len() {
                    let (ia, ja) = pairs[a];
                    let (ib, jb) = pairs[b];
                    let cur = dists[ia * m + ja] + dists[ib * m + jb];
                    let swp = dists[ia * m + jb] + dists[ib * m + ja];
                    if swp + 1e-5 < cur {
                        pairs[a] = (ia, jb);
                        pairs[b] = (ib, ja);
                        improved = true;
                    }
                }
            }
            if !improved {
                break;
            }
        }
    }

    let sum_matched: f32 = pairs.iter().map(|&(i, j)| dists[i * m + j]).sum();
    let unmatched = n.abs_diff(m) as f32;
    (sum_matched + 0.28 * unmatched) / (n.max(m) as f32)
}

#[cfg(target_arch = "aarch64")]
#[inline]
fn chamfer_one_side_neon(ax: &[f32], ay: &[f32], bx: &[f32], by: &[f32]) -> f32 {
    use std::arch::aarch64::*;
    let na = ax.len();
    let nb = bx.len();
    unsafe {
        let pax = ax.as_ptr();
        let pay = ay.as_ptr();
        let pbx = bx.as_ptr();
        let pby = by.as_ptr();
        let mut sum = 0.0f32;
        let mut i = 0usize;
        // 4-way outer unroll: amortizes bx/by loads 4x in L1 registers
        while i + 4 <= na {
            let x0 = vdupq_n_f32(*pax.add(i));
            let y0 = vdupq_n_f32(*pay.add(i));
            let x1 = vdupq_n_f32(*pax.add(i + 1));
            let y1 = vdupq_n_f32(*pay.add(i + 1));
            let x2 = vdupq_n_f32(*pax.add(i + 2));
            let y2 = vdupq_n_f32(*pay.add(i + 2));
            let x3 = vdupq_n_f32(*pax.add(i + 3));
            let y3 = vdupq_n_f32(*pay.add(i + 3));
            let mut b0 = vdupq_n_f32(f32::INFINITY);
            let mut b1 = vdupq_n_f32(f32::INFINITY);
            let mut b2 = vdupq_n_f32(f32::INFINITY);
            let mut b3 = vdupq_n_f32(f32::INFINITY);
            let mut j = 0usize;
            while j + 4 <= nb {
                let ux = vld1q_f32(pbx.add(j));
                let uy = vld1q_f32(pby.add(j));
                let dx0 = vsubq_f32(x0, ux);
                let dy0 = vsubq_f32(y0, uy);
                b0 = vminq_f32(b0, vfmaq_f32(vmulq_f32(dx0, dx0), dy0, dy0));
                let dx1 = vsubq_f32(x1, ux);
                let dy1 = vsubq_f32(y1, uy);
                b1 = vminq_f32(b1, vfmaq_f32(vmulq_f32(dx1, dx1), dy1, dy1));
                let dx2 = vsubq_f32(x2, ux);
                let dy2 = vsubq_f32(y2, uy);
                b2 = vminq_f32(b2, vfmaq_f32(vmulq_f32(dx2, dx2), dy2, dy2));
                let dx3 = vsubq_f32(x3, ux);
                let dy3 = vsubq_f32(y3, uy);
                b3 = vminq_f32(b3, vfmaq_f32(vmulq_f32(dx3, dx3), dy3, dy3));
                j += 4;
            }
            let mut m0 = vminvq_f32(b0);
            let mut m1 = vminvq_f32(b1);
            let mut m2 = vminvq_f32(b2);
            let mut m3 = vminvq_f32(b3);
            let ax0 = *pax.add(i);
            let ay0 = *pay.add(i);
            let ax1 = *pax.add(i + 1);
            let ay1 = *pay.add(i + 1);
            let ax2 = *pax.add(i + 2);
            let ay2 = *pay.add(i + 2);
            let ax3 = *pax.add(i + 3);
            let ay3 = *pay.add(i + 3);
            while j < nb {
                let ux = *pbx.add(j);
                let uy = *pby.add(j);
                let dx0 = ax0 - ux;
                let dy0 = ay0 - uy;
                m0 = m0.min(dx0 * dx0 + dy0 * dy0);
                let dx1 = ax1 - ux;
                let dy1 = ay1 - uy;
                m1 = m1.min(dx1 * dx1 + dy1 * dy1);
                let dx2 = ax2 - ux;
                let dy2 = ay2 - uy;
                m2 = m2.min(dx2 * dx2 + dy2 * dy2);
                let dx3 = ax3 - ux;
                let dy3 = ay3 - uy;
                m3 = m3.min(dx3 * dx3 + dy3 * dy3);
                j += 1;
            }
            let mins = [m0, m1, m2, m3];
            let sq = vsqrtq_f32(vld1q_f32(mins.as_ptr()));
            sum += vaddvq_f32(sq);
            i += 4;
        }
        while i < na {
            let x = *pax.add(i);
            let y = *pay.add(i);
            let vx = vdupq_n_f32(x);
            let vy = vdupq_n_f32(y);
            let mut best_v = vdupq_n_f32(f32::INFINITY);
            let mut j = 0usize;
            while j + 4 <= nb {
                let ux = vld1q_f32(pbx.add(j));
                let uy = vld1q_f32(pby.add(j));
                let dx = vsubq_f32(vx, ux);
                let dy = vsubq_f32(vy, uy);
                best_v = vminq_f32(best_v, vfmaq_f32(vmulq_f32(dx, dx), dy, dy));
                j += 4;
            }
            let mut best = vminvq_f32(best_v);
            while j < nb {
                let dx = x - *pbx.add(j);
                let dy = y - *pby.add(j);
                best = best.min(dx * dx + dy * dy);
                j += 1;
            }
            sum += best.sqrt();
            i += 1;
        }
        sum
    }
}

#[cfg(not(target_arch = "aarch64"))]
#[inline]
fn chamfer_one_side_neon(ax: &[f32], ay: &[f32], bx: &[f32], by: &[f32]) -> f32 {
    let mut sum = 0.0f32;
    for (&x, &y) in ax.iter().zip(ay.iter()) {
        let mut best = f32::INFINITY;
        for (&ux, &uy) in bx.iter().zip(by.iter()) {
            let dx = x - ux;
            let dy = y - uy;
            best = best.min(dx * dx + dy * dy);
        }
        sum += best.sqrt();
    }
    sum
}

fn chamfer_distance_soa(ax: &[f32], ay: &[f32], bx: &[f32], by: &[f32]) -> f32 {
    if ax.is_empty() || bx.is_empty() {
        return 10.0;
    }
    let sum_a = chamfer_one_side_neon(ax, ay, bx, by);
    let sum_b = chamfer_one_side_neon(bx, by, ax, ay);
    0.5 * (sum_a / (ax.len() as f32) + sum_b / (bx.len() as f32))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::builder::{HandwritingBuilder, RawTemplateSource};
    use crate::features::resample_stroke_5;
    use crate::format::encode_zhand_bytes;

    #[test]
    fn open_mmap_skips_crc_while_verified_and_verify_checksum_detect_corruption() {
        let dir = std::env::temp_dir().join(format!("zhuo_hw_crc_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("hw.zhand");

        let mut b = HandwritingBuilder::new();
        b.add_templates(vec![RawTemplateSource {
            ch: '一',
            strokes: vec![vec![(10.0, 50.0), (90.0, 50.0)]],
            flags: FLAG_SIMPLIFIED,
        }]);
        let eng = b.write_to_file(&path).unwrap();
        assert!(eng.model().verify_checksum().is_ok());
        drop(eng);

        let mut raw = std::fs::read(&path).unwrap();
        let last = raw.len() - 1;
        raw[last] ^= 0xFF;
        std::fs::write(&path, raw).unwrap();

        let fast = HandwritingModel::open_mmap(&path).expect("open_mmap skips full CRC32");
        assert!(matches!(
            fast.verify_checksum(),
            Err(HandwritingError::ChecksumMismatch)
        ));
        assert!(matches!(
            HandwritingModel::open_mmap_verified(&path),
            Err(HandwritingError::ChecksumMismatch)
        ));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn resample_stroke_fixed_10_matches_resample_stroke_5() {
        let pts: [(f32, f32); 10] = [
            (0.1, 0.1),
            (0.2, 0.15),
            (0.35, 0.25),
            (0.5, 0.4),
            (0.6, 0.55),
            (0.7, 0.6),
            (0.8, 0.72),
            (0.85, 0.8),
            (0.9, 0.85),
            (0.95, 0.9),
        ];
        let a = resample_stroke_fixed_10(&pts);
        let b = resample_stroke_5(&pts);
        for k in 0..POINTS_PER_STROKE {
            assert!((a[k].0 - b[k].0).abs() < 1e-5);
            assert!((a[k].1 - b[k].1).abs() < 1e-5);
        }
    }

    #[test]
    fn stroke_bucket_index_clamps_high_stroke_count_to_bucket_32() {
        let mut strokes = Vec::with_capacity(34);
        for i in 0..34 {
            let y = 10.0 + (i as f32) * 2.0;
            strokes.push(vec![(10.0, y), (90.0, y)]);
        }
        let mut b = HandwritingBuilder::new();
        b.add_templates(vec![RawTemplateSource {
            ch: '齉',
            strokes: strokes.clone(),
            flags: FLAG_SIMPLIFIED,
        }]);
        let bytes = encode_zhand_bytes(b.build_encoded());
        let eng = HandwritingEngine::from_bytes(bytes).unwrap();
        let cands = eng.recognize(&strokes, RecognizeOptions::default());
        assert!(!cands.is_empty());
        assert_eq!(cands[0].text, "齉");
    }
}

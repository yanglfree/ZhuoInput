use crate::features::{decode_stroke_5, extract_features, Point, Stroke};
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

#[derive(Debug)]
pub struct HandwritingModel {
    backing: ModelBacking,
    header: crate::format::ZhandHeader,
}

impl HandwritingModel {
    pub fn open_mmap<P: AsRef<Path>>(path: P) -> Result<Self, HandwritingError> {
        let file = File::open(path)?;
        // SAFETY: The handwriting model file is immutable once compiled and read-only mapped.
        let mmap = unsafe { Mmap::map(&file)? };
        Self::from_backing(ModelBacking::Mmap(mmap))
    }

    pub fn from_bytes(bytes: Vec<u8>) -> Result<Self, HandwritingError> {
        Self::from_backing(ModelBacking::Owned(bytes))
    }

    fn from_backing(backing: ModelBacking) -> Result<Self, HandwritingError> {
        let buf = backing.as_bytes();
        let header = crate::format::ZhandHeader::read_from(buf)
            .ok_or(HandwritingError::InvalidFormat)?;
        let expected_end = header.str_pool_offset as usize + header.str_pool_len as usize;
        if buf.len() < expected_end || expected_end < ZHAND_HEADER_SIZE {
            return Err(HandwritingError::Truncated);
        }
        let templates_end =
            header.templates_offset as usize + header.template_count as usize * TEMPLATE_RECORD_SIZE;
        let grids_end = header.grids_offset as usize + header.template_count as usize * GRID_DIM;
        let strokes_end = header.strokes_offset as usize + header.total_strokes as usize * STROKE_BYTES;
        let assoc_end = header.assoc_entries_offset as usize
            + header.assoc_entry_count as usize * ASSOC_ENTRY_SIZE;
        if templates_end > header.grids_offset as usize
            || grids_end > header.strokes_offset as usize
            || strokes_end > header.assoc_entries_offset as usize
            || assoc_end > header.str_pool_offset as usize
        {
            return Err(HandwritingError::Truncated);
        }
        let crc = crc32fast::hash(&buf[ZHAND_HEADER_SIZE..expected_end]);
        if crc != header.payload_crc32 {
            return Err(HandwritingError::ChecksumMismatch);
        }
        Ok(Self { backing, header })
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

        let in_grid_sq: f32 = feat.grid.iter().map(|&v| (v as f32) * (v as f32)).sum();
        let in_grid_norm = in_grid_sq.sqrt().max(1e-6);

        // Stage 1: Coarse retrieval over directional grids
        let total = self.model.template_count();
        let mut coarse: Vec<(usize, f32, f32, f32)> = Vec::with_capacity(512);
        for idx in 0..total {
            let Some(rec) = self.model.get_record(idx) else {
                continue;
            };
            if !opts.include_ascii && (rec.flags & (FLAG_ASCII | FLAG_DIGIT | FLAG_PUNCT)) != 0 {
                continue;
            }
            let sc = rec.stroke_count as usize;
            if sc < min_s || sc > max_s {
                continue;
            }
            let tgrid = self.model.get_grid(idx);
            let mut dot: u32 = 0;
            let mut t_sq: u32 = 0;
            for (&fa, &fb) in feat.grid.iter().zip(tgrid.iter()).take(GRID_DIM) {
                let a = fa as u32;
                let b = fb as u32;
                dot += a * b;
                t_sq += b * b;
            }
            let dir_sim = (dot as f32) / (in_grid_norm * (t_sq as f32).sqrt().max(1e-6));
            let count_pen =
                ((n_in as isize - sc as isize).abs() as f32) / (n_in.max(sc) as f32).max(1.0);
            let aspect_diff = ((feat.aspect_q8 as i16 - rec.aspect_q8 as i16).abs() as f32) / 31.0;
            let freq_norm = ((rec.freq_q8 as f32 + 3200.0) / 3200.0).clamp(0.0, 1.0);

            let coarse_score = dir_sim - 0.10 * count_pen - 0.04 * aspect_diff + 0.025 * freq_norm;
            coarse.push((idx, coarse_score, dir_sim, freq_norm));
        }

        if coarse.is_empty() {
            return Vec::new();
        }

        let top_k = 160usize.min(coarse.len());
        if coarse.len() > top_k {
            coarse.select_nth_unstable_by(top_k - 1, |a, b| {
                b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal)
            });
            coarse.truncate(top_k);
        }

        // Flatten input point cloud once for bidirectional Chamfer distance
        let mut in_cloud: Vec<Point> = Vec::with_capacity(n_in * POINTS_PER_STROKE);
        for s in &feat.strokes_f32 {
            in_cloud.extend_from_slice(s);
        }

        // Stage 2: Fine structural matching
        let mut t_strokes: Vec<[(f32, f32); POINTS_PER_STROKE]> = Vec::with_capacity(32);
        let mut t_cloud: Vec<Point> = Vec::with_capacity(160);
        let mut best_by_char: FxHashMap<char, HandwritingCandidate> = FxHashMap::default();
        let mut char_buf = [0u8; 4];

        for &(idx, _coarse_score, dir_sim, freq_norm) in &coarse {
            let rec = self.model.get_record(idx).unwrap();
            let Some(ch) = char::from_u32(rec.codepoint) else {
                continue;
            };
            let sc = rec.stroke_count as usize;
            t_strokes.clear();
            t_cloud.clear();
            for si in 0..sc {
                let pts = decode_stroke_5(self.model.get_stroke_bytes(rec.stroke_offset + si as u32));
                t_cloud.extend_from_slice(&pts);
                t_strokes.push(pts);
            }

            let d_ordered = stroke_sequence_dtw(&feat.strokes_f32, &t_strokes);
            let d_unordered = unordered_stroke_distance(&feat.strokes_f32, &t_strokes);
            let d_struct = d_ordered.min(d_unordered + 0.025);
            let d_chamfer = chamfer_distance(&in_cloud, &t_cloud);

            let count_pen =
                ((n_in as isize - sc as isize).abs() as f32) / (n_in.max(sc) as f32).max(1.0);
            let aspect_diff = ((feat.aspect_q8 as i16 - rec.aspect_q8 as i16).abs() as f32) / 31.0;

            let struct_sim = (-3.2 * d_struct).exp();
            let chamfer_sim = (-4.5 * d_chamfer).exp();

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

            let ch_str = ch.encode_utf8(&mut char_buf);
            let ctx_bonus = context_bonus_fn(ch_str).clamp(-0.05, 0.12);

            let score = 0.34 * dir_sim
                + 0.42 * struct_sim
                + 0.16 * chamfer_sim
                - 0.08 * count_pen
                - 0.05 * aspect_diff
                + 0.05 * freq_norm
                + charset_bonus
                + ctx_bonus;

            let pinyin = self.model.get_pinyin(&rec).to_string();
            let replace = match best_by_char.get(&ch) {
                Some(prev) => score > prev.score,
                None => true,
            };
            if replace {
                best_by_char.insert(
                    ch,
                    HandwritingCandidate {
                        text: ch_str.to_string(),
                        pinyin,
                        score,
                    },
                );
            }
        }

        let mut results: Vec<HandwritingCandidate> = best_by_char.into_values().collect();
        results.sort_by(|a, b| {
            b.score
                .partial_cmp(&a.score)
                .unwrap_or(std::cmp::Ordering::Equal)
                .then_with(|| a.text.cmp(&b.text))
        });
        results.truncate(opts.limit);
        results
    }
}

#[inline]
fn stroke_dist_5(
    a: &[(f32, f32); POINTS_PER_STROKE],
    b: &[(f32, f32); POINTS_PER_STROKE],
) -> f32 {
    let mut sum = 0.0f32;
    for k in 0..POINTS_PER_STROKE {
        sum += (a[k].0 - b[k].0).hypot(a[k].1 - b[k].1);
    }
    sum / (POINTS_PER_STROKE as f32)
}

#[inline]
fn merged_stroke_dist(
    a: &[(f32, f32); POINTS_PER_STROKE],
    b1: &[(f32, f32); POINTS_PER_STROKE],
    b2: &[(f32, f32); POINTS_PER_STROKE],
) -> f32 {
    let mut combined = [(0.0f32, 0.0f32); POINTS_PER_STROKE * 2];
    combined[..POINTS_PER_STROKE].copy_from_slice(b1);
    combined[POINTS_PER_STROKE..].copy_from_slice(b2);
    let merged = crate::features::resample_stroke_5(&combined);
    stroke_dist_5(a, &merged) + 0.025
}

fn stroke_sequence_dtw(
    input: &[[(f32, f32); POINTS_PER_STROKE]],
    tmpl: &[[(f32, f32); POINTS_PER_STROKE]],
) -> f32 {
    let n = input.len();
    let m = tmpl.len();
    if n == 0 || m == 0 {
        return 10.0;
    }
    if n == m {
        let mut total = 0.0f32;
        for i in 0..n {
            total += stroke_dist_5(&input[i], &tmpl[i]);
        }
        return total / (n as f32);
    }

    const INF: f32 = 1e6;
    let cols = m + 1;
    let mut dp = vec![INF; (n + 1) * cols];
    dp[0] = 0.0;

    for i in 1..=n {
        for j in 1..=m {
            let mut best = dp[(i - 1) * cols + (j - 1)] + stroke_dist_5(&input[i - 1], &tmpl[j - 1]);
            // 1 input stroke merges 2 template strokes (cursive 连笔)
            if j >= 2 {
                let d_merge =
                    dp[(i - 1) * cols + (j - 2)] + merged_stroke_dist(&input[i - 1], &tmpl[j - 2], &tmpl[j - 1]);
                if d_merge < best {
                    best = d_merge;
                }
            }
            // 2 input strokes split 1 template stroke
            if i >= 2 {
                let d_split =
                    dp[(i - 2) * cols + (j - 1)] + merged_stroke_dist(&tmpl[j - 1], &input[i - 2], &input[i - 1]);
                if d_split < best {
                    best = d_split;
                }
            }
            // Skip stroke penalty for stray/missing stroke
            let skip_in = dp[(i - 1) * cols + j] + 0.36;
            if skip_in < best {
                best = skip_in;
            }
            let skip_tm = dp[i * cols + (j - 1)] + 0.36;
            if skip_tm < best {
                best = skip_tm;
            }
            dp[i * cols + j] = best;
        }
    }
    dp[n * cols + m] / (n.max(m) as f32)
}

fn unordered_stroke_distance(
    input: &[[(f32, f32); POINTS_PER_STROKE]],
    tmpl: &[[(f32, f32); POINTS_PER_STROKE]],
) -> f32 {
    let n = input.len();
    let m = tmpl.len();
    if n == 0 || m == 0 {
        return 10.0;
    }

    // Build pairwise distance matrix (input x tmpl)
    let mut dists = vec![0.0f32; n * m];
    for i in 0..n {
        for j in 0..m {
            dists[i * m + j] = stroke_dist_5(&input[i], &tmpl[j]);
        }
    }

    let k = n.min(m);
    // Greedy minimum matching + 2-opt refinement on matched pairs
    let mut used_in = vec![false; n];
    let mut used_tm = vec![false; m];
    let mut pairs: Vec<(usize, usize)> = Vec::with_capacity(k);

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

fn chamfer_distance(a: &[Point], b: &[Point]) -> f32 {
    if a.is_empty() || b.is_empty() {
        return 10.0;
    }
    let mut sum_a = 0.0f32;
    for &(ax, ay) in a {
        let mut best = f32::INFINITY;
        for &(bx, by) in b {
            let d = (ax - bx).hypot(ay - by);
            if d < best {
                best = d;
            }
        }
        sum_a += best;
    }
    let mut sum_b = 0.0f32;
    for &(bx, by) in b {
        let mut best = f32::INFINITY;
        for &(ax, ay) in a {
            let d = (ax - bx).hypot(ay - by);
            if d < best {
                best = d;
            }
        }
        sum_b += best;
    }
    0.5 * (sum_a / (a.len() as f32) + sum_b / (b.len() as f32))
}

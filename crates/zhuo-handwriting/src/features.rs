use crate::format::{GRID_DIM, POINTS_PER_STROKE, STROKE_BYTES};
use std::f32::consts::PI;

pub type Point = (f32, f32);
pub type Stroke = Vec<Point>;

pub struct ExtractedFeatures {
    pub grid: [u8; GRID_DIM],
    pub strokes: Vec<[u8; STROKE_BYTES]>,
    pub strokes_f32: Vec<[(f32, f32); POINTS_PER_STROKE]>,
    pub aspect_q8: i8,
}

/// Preprocess raw touch/template strokes into normalized `[0.05, 0.95]^2` strokes,
/// 128-dim directional histogram grid, and quantized 5-point-per-stroke descriptors.
pub fn extract_features(raw_strokes: &[Stroke]) -> Option<ExtractedFeatures> {
    let mut cleaned: Vec<Vec<Point>> = Vec::with_capacity(raw_strokes.len());
    for stroke in raw_strokes {
        let mut pts = Vec::with_capacity(stroke.len().max(2));
        for &(x, y) in stroke {
            if !x.is_finite() || !y.is_finite() {
                continue;
            }
            if let Some(&(px, py)) = pts.last() {
                let dx = x - px;
                let dy = y - py;
                if dx * dx + dy * dy < 1e-6 {
                    continue;
                }
            }
            pts.push((x, y));
        }
        if pts.is_empty() {
            continue;
        }
        if pts.len() == 1 {
            // Synthesize a tiny 2-point dot segment so single taps/dots never divide by zero.
            let (x, y) = pts[0];
            pts.push((x + 0.01, y + 0.01));
        } else if pts.len() >= 3 {
            // Light 3-point smoothing [0.25, 0.5, 0.25] keeping endpoints fixed, in-place.
            let mut prev = pts[0];
            for i in 1..(pts.len() - 1) {
                let cur = pts[i];
                let next = pts[i + 1];
                pts[i] = (
                    0.25 * prev.0 + 0.5 * cur.0 + 0.25 * next.0,
                    0.25 * prev.1 + 0.5 * cur.1 + 0.25 * next.1,
                );
                prev = cur;
            }
        }
        cleaned.push(pts);
    }

    if cleaned.is_empty() {
        return None;
    }

    // Global bounding box
    let mut min_x = f32::INFINITY;
    let mut max_x = f32::NEG_INFINITY;
    let mut min_y = f32::INFINITY;
    let mut max_y = f32::NEG_INFINITY;
    for s in &cleaned {
        for &(x, y) in s {
            if x < min_x {
                min_x = x;
            }
            if x > max_x {
                max_x = x;
            }
            if y < min_y {
                min_y = y;
            }
            if y > max_y {
                max_y = y;
            }
        }
    }

    let w = (max_x - min_x).max(0.0);
    let h = (max_y - min_y).max(0.0);
    let extent = w.max(h).max(1e-3);
    let cx = 0.5 * (min_x + max_x);
    let cy = 0.5 * (min_y + max_y);
    let scale = 0.90 / extent;

    let ratio = ((w + 0.08 * extent) / (h + 0.08 * extent)).clamp(1.0 / 16.0, 16.0);
    let aspect_q8 = (ratio.log2().clamp(-4.0, 4.0) * 31.0).round() as i8;

    for s in &mut cleaned {
        for p in s.iter_mut() {
            p.0 = (0.5 + (p.0 - cx) * scale).clamp(0.0, 1.0);
            p.1 = (0.5 + (p.1 - cy) * scale).clamp(0.0, 1.0);
        }
    }

    // 128-dim directional grid: 4x4 spatial bilinear soft-voting x 8 circular orientation bins.
    let mut grid_f = [0.0f32; GRID_DIM];
    for s in &cleaned {
        let mut total_len = 0.0f32;
        for pair in s.windows(2) {
            let dx = pair[1].0 - pair[0].0;
            let dy = pair[1].1 - pair[0].1;
            total_len += (dx * dx + dy * dy).sqrt();
        }
        if total_len < 0.03 {
            // Tiny dot: distribute energy evenly across 8 bins at its cell.
            let mx = s.iter().map(|p| p.0).sum::<f32>() / (s.len() as f32);
            let my = s.iter().map(|p| p.1).sum::<f32>() / (s.len() as f32);
            let weight = 0.05 / 8.0;
            add_spatial_soft_bins(&mut grid_f, mx, my, weight);
            continue;
        }
        for pair in s.windows(2) {
            let dx = pair[1].0 - pair[0].0;
            let dy = pair[1].1 - pair[0].1;
            let seg_len = (dx * dx + dy * dy).sqrt();
            if seg_len < 1e-5 {
                continue;
            }
            let mx = 0.5 * (pair[0].0 + pair[1].0);
            let my = 0.5 * (pair[0].1 + pair[1].1);
            // Map angle (-PI..PI] into [0, 8) circular orientation bins.
            let mut angle = dy.atan2(dx);
            if angle < 0.0 {
                angle += 2.0 * PI;
            }
            let bin_f = (angle / (2.0 * PI)) * 8.0;
            let b0 = (bin_f.floor() as usize) % 8;
            let b1 = (b0 + 1) % 8;
            let fb = bin_f - bin_f.floor();
            add_spatial_oriented(&mut grid_f, mx, my, b0, seg_len * (1.0 - fb));
            add_spatial_oriented(&mut grid_f, mx, my, b1, seg_len * fb);
        }
    }

    let l2 = grid_f.iter().map(|v| v * v).sum::<f32>().sqrt();
    let mut grid = [0u8; GRID_DIM];
    if l2 > 1e-6 {
        let inv = 255.0 / l2;
        for i in 0..GRID_DIM {
            grid[i] = (grid_f[i] * inv).round().clamp(0.0, 255.0) as u8;
        }
    }

    // Resample each stroke to 5 equidistant points and quantize to u8
    let mut strokes = Vec::with_capacity(cleaned.len());
    let mut strokes_f32 = Vec::with_capacity(cleaned.len());
    for s in &cleaned {
        let pts5 = resample_stroke_5(s);
        let mut bytes = [0u8; STROKE_BYTES];
        for (i, &(px, py)) in pts5.iter().enumerate() {
            bytes[i * 2] = (px * 255.0).round().clamp(0.0, 255.0) as u8;
            bytes[i * 2 + 1] = (py * 255.0).round().clamp(0.0, 255.0) as u8;
        }
        strokes.push(bytes);
        strokes_f32.push(pts5);
    }

    Some(ExtractedFeatures {
        grid,
        strokes,
        strokes_f32,
        aspect_q8,
    })
}

type AxisWeights = [(usize, f32); 2];

fn spatial_weights(mx: f32, my: f32) -> (AxisWeights, AxisWeights) {
    let gx = (mx * 4.0 - 0.5).clamp(0.0, 3.0);
    let gy = (my * 4.0 - 0.5).clamp(0.0, 3.0);
    let x0 = (gx.floor() as usize).min(3);
    let y0 = (gy.floor() as usize).min(3);
    let x1 = (x0 + 1).min(3);
    let y1 = (y0 + 1).min(3);
    let fx = gx - (x0 as f32);
    let fy = gy - (y0 as f32);
    (
        [(x0, 1.0 - fx), (x1, fx)],
        [(y0, 1.0 - fy), (y1, fy)],
    )
}

#[inline]
fn add_spatial_oriented(grid: &mut [f32; GRID_DIM], mx: f32, my: f32, bin: usize, weight: f32) {
    let (xs, ys) = spatial_weights(mx, my);
    for (xi, wx) in xs {
        for (yi, wy) in ys {
            let cell = yi * 4 + xi;
            grid[cell * 8 + bin] += weight * wx * wy;
        }
    }
}

#[inline]
fn add_spatial_soft_bins(grid: &mut [f32; GRID_DIM], mx: f32, my: f32, weight_per_bin: f32) {
    let (xs, ys) = spatial_weights(mx, my);
    for (xi, wx) in xs {
        for (yi, wy) in ys {
            let cell = yi * 4 + xi;
            let w = weight_per_bin * wx * wy;
            for b in 0..8 {
                grid[cell * 8 + b] += w;
            }
        }
    }
}

pub fn resample_stroke_5(pts: &[Point]) -> [(f32, f32); POINTS_PER_STROKE] {
    if pts.is_empty() {
        return [(0.5, 0.5); POINTS_PER_STROKE];
    }
    if pts.len() == 1 {
        return [pts[0]; POINTS_PER_STROKE];
    }
    let mut cum_stack = [0.0f32; 128];
    let mut cum_heap = Vec::new();
    let cum: &mut [f32] = if pts.len() <= 128 {
        &mut cum_stack[..pts.len()]
    } else {
        cum_heap.resize(pts.len(), 0.0f32);
        &mut cum_heap
    };

    let mut total = 0.0f32;
    for (i, pair) in pts.windows(2).enumerate() {
        let dx = pair[1].0 - pair[0].0;
        let dy = pair[1].1 - pair[0].1;
        total += (dx * dx + dy * dy).sqrt();
        cum[i + 1] = total;
    }
    if total < 1e-5 {
        return [pts[0]; POINTS_PER_STROKE];
    }

    let mut out = [(0.0f32, 0.0f32); POINTS_PER_STROKE];
    out[0] = pts[0];
    out[POINTS_PER_STROKE - 1] = pts[pts.len() - 1];
    let mut seg = 0usize;
    let last_cum = cum.len() - 1;
    for (k, slot) in out.iter_mut().enumerate().take(POINTS_PER_STROKE - 1).skip(1) {
        let target = total * (k as f32) / ((POINTS_PER_STROKE - 1) as f32);
        while seg + 1 < last_cum && cum[seg + 1] < target {
            seg += 1;
        }
        let seg_start = cum[seg];
        let seg_end = cum[seg + 1];
        let denom = (seg_end - seg_start).max(1e-6);
        let t = ((target - seg_start) / denom).clamp(0.0, 1.0);
        *slot = (
            pts[seg].0 + (pts[seg + 1].0 - pts[seg].0) * t,
            pts[seg].1 + (pts[seg + 1].1 - pts[seg].1) * t,
        );
    }
    out
}

/// Zero-allocation fixed-10-point stroke resampler used on the DTW merge/split hot path.
#[inline]
pub fn resample_stroke_fixed_10(pts: &[(f32, f32); 10]) -> [(f32, f32); POINTS_PER_STROKE] {
    let mut cum = [0.0f32; 10];
    let mut total = 0.0f32;
    for i in 0..9 {
        let dx = pts[i + 1].0 - pts[i].0;
        let dy = pts[i + 1].1 - pts[i].1;
        total += (dx * dx + dy * dy).sqrt();
        cum[i + 1] = total;
    }
    if total < 1e-5 {
        return [pts[0]; POINTS_PER_STROKE];
    }

    let mut out = [(0.0f32, 0.0f32); POINTS_PER_STROKE];
    out[0] = pts[0];
    out[POINTS_PER_STROKE - 1] = pts[9];
    let mut seg = 0usize;
    for (k, slot) in out.iter_mut().enumerate().take(POINTS_PER_STROKE - 1).skip(1) {
        let target = total * (k as f32) / ((POINTS_PER_STROKE - 1) as f32);
        while seg + 1 < 9 && cum[seg + 1] < target {
            seg += 1;
        }
        let seg_start = cum[seg];
        let seg_end = cum[seg + 1];
        let denom = (seg_end - seg_start).max(1e-6);
        let t = ((target - seg_start) / denom).clamp(0.0, 1.0);
        *slot = (
            pts[seg].0 + (pts[seg + 1].0 - pts[seg].0) * t,
            pts[seg].1 + (pts[seg + 1].1 - pts[seg].1) * t,
        );
    }
    out
}

#[inline]
pub fn decode_stroke_5(buf: &[u8]) -> [(f32, f32); POINTS_PER_STROKE] {
    let mut out = [(0.0f32, 0.0f32); POINTS_PER_STROKE];
    const INV: f32 = 1.0 / 255.0;
    for i in 0..POINTS_PER_STROKE {
        out[i] = (buf[i * 2] as f32 * INV, buf[i * 2 + 1] as f32 * INV);
    }
    out
}

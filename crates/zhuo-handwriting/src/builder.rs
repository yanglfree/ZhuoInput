use crate::features::{extract_features, Point, Stroke};
use crate::format::{
    write_zhand_file, EncodedTemplate, FLAG_ASCII, FLAG_DIGIT, FLAG_PUNCT, FLAG_SIMPLIFIED,
    FLAG_TRADITIONAL,
};
use crate::recognizer::HandwritingEngine;
use crate::HandwritingError;
use rustc_hash::{FxHashMap, FxHashSet};
use serde::Deserialize;
use std::path::Path;
use zhuo_dict::{parse_bigrams, parse_rime_yaml, parse_s2t_chars, SystemDict};

#[derive(Deserialize)]
struct RawGraphicsLine {
    character: String,
    medians: Vec<Vec<[f32; 2]>>,
}

#[derive(Debug, Clone)]
pub struct RawTemplateSource {
    pub ch: char,
    pub strokes: Vec<Stroke>,
    pub flags: u8,
}

/// Parse `makemeahanzi/graphics.txt` (JSONL with Y-up coordinates: `y_down = 900.0 - y_raw`).
pub fn parse_makemeahanzi_jsonl(content: &str) -> Vec<RawTemplateSource> {
    let mut out = Vec::new();
    for line in content.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let Ok(parsed) = serde_json::from_str::<RawGraphicsLine>(trimmed) else {
            continue;
        };
        let mut chars = parsed.character.chars();
        let Some(ch) = chars.next() else {
            continue;
        };
        if chars.next().is_some() || parsed.medians.is_empty() {
            continue;
        }
        let mut strokes = Vec::with_capacity(parsed.medians.len());
        for m in &parsed.medians {
            if m.is_empty() {
                continue;
            }
            let pts: Stroke = m.iter().map(|&[x, y]| (x, 900.0 - y)).collect();
            strokes.push(pts);
        }
        if !strokes.is_empty() {
            out.push(RawTemplateSource {
                ch,
                strokes,
                flags: 0,
            });
        }
    }
    out
}

/// Parse `animCJK/graphicsZhHans.txt` or `graphicsZhHant.txt` (JSONL whose `medians` also use Y-up font coordinates: `y_down = 900.0 - y_raw`).
pub fn parse_animcjk_jsonl(content: &str, default_flags: u8) -> Vec<RawTemplateSource> {
    let mut out = Vec::new();
    for line in content.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let Ok(parsed) = serde_json::from_str::<RawGraphicsLine>(trimmed) else {
            continue;
        };
        let mut chars = parsed.character.chars();
        let Some(ch) = chars.next() else {
            continue;
        };
        if chars.next().is_some() || parsed.medians.is_empty() {
            continue;
        }
        let mut strokes = Vec::with_capacity(parsed.medians.len());
        for m in &parsed.medians {
            if m.is_empty() {
                continue;
            }
            let pts: Stroke = m.iter().map(|&[x, y]| (x, 900.0 - y)).collect();
            strokes.push(pts);
        }
        if !strokes.is_empty() {
            out.push(RawTemplateSource {
                ch,
                strokes,
                flags: default_flags,
            });
        }
    }
    out
}

fn seg(x0: f32, y0: f32, x1: f32, y1: f32) -> Stroke {
    vec![
        (x0, y0),
        (0.5 * (x0 + x1), 0.5 * (y0 + y1)),
        (x1, y1),
    ]
}

fn arc(cx: f32, cy: f32, rx: f32, ry: f32, deg_start: f32, deg_end: f32, steps: usize) -> Stroke {
    let mut pts = Vec::with_capacity(steps + 1);
    for i in 0..=steps {
        let t = (i as f32) / (steps as f32);
        let rad = (deg_start + (deg_end - deg_start) * t).to_radians();
        pts.push((cx + rx * rad.cos(), cy + ry * rad.sin()));
    }
    pts
}

/// Programmatic canonical + variant templates for digits `0-9`, `A-Z`, `a-z`, and common punctuation.
pub fn generate_ascii_and_punct_templates() -> Vec<RawTemplateSource> {
    let mut out = Vec::new();
    let mut push = |ch: char, flags: u8, strokes: Vec<Stroke>| {
        out.push(RawTemplateSource { ch, strokes, flags });
    };

    // Digits 0-9 (with single/multi-stroke variants)
    push('0', FLAG_DIGIT | FLAG_ASCII, vec![arc(50.0, 50.0, 26.0, 38.0, -90.0, 270.0, 16)]);
    push('0', FLAG_DIGIT | FLAG_ASCII, vec![arc(50.0, 50.0, 26.0, 38.0, 270.0, -90.0, 16)]);
    push('1', FLAG_DIGIT | FLAG_ASCII, vec![seg(50.0, 14.0, 50.0, 86.0)]);
    push('1', FLAG_DIGIT | FLAG_ASCII, vec![vec![(35.0, 28.0), (50.0, 14.0), (50.0, 86.0)]]);
    push('2', FLAG_DIGIT | FLAG_ASCII, vec![{
        let mut s = arc(50.0, 34.0, 24.0, 20.0, -170.0, 20.0, 10);
        s.push((24.0, 84.0));
        s.push((76.0, 84.0));
        s
    }]);
    push('3', FLAG_DIGIT | FLAG_ASCII, vec![{
        let mut s = arc(48.0, 32.0, 22.0, 18.0, -150.0, 90.0, 10);
        s.extend(arc(48.0, 68.0, 24.0, 18.0, -90.0, 165.0, 10));
        s
    }]);
    push('4', FLAG_DIGIT | FLAG_ASCII, vec![vec![(58.0, 14.0), (22.0, 62.0), (78.0, 62.0)], seg(58.0, 14.0, 58.0, 86.0)]);
    push('4', FLAG_DIGIT | FLAG_ASCII, vec![vec![(28.0, 16.0), (28.0, 58.0), (76.0, 58.0)], seg(62.0, 16.0, 62.0, 86.0)]);
    push('5', FLAG_DIGIT | FLAG_ASCII, vec![{
        let mut s = vec![(72.0, 16.0), (30.0, 16.0), (28.0, 46.0)];
        s.extend(arc(48.0, 66.0, 26.0, 20.0, -120.0, 160.0, 12));
        s
    }]);
    push('5', FLAG_DIGIT | FLAG_ASCII, vec![
        {
            let mut s = vec![(30.0, 16.0), (28.0, 46.0)];
            s.extend(arc(48.0, 66.0, 26.0, 20.0, -120.0, 160.0, 12));
            s
        },
        seg(30.0, 16.0, 74.0, 16.0),
    ]);
    push('6', FLAG_DIGIT | FLAG_ASCII, vec![{
        let mut s = arc(54.0, 46.0, 24.0, 36.0, -45.0, -200.0, 10);
        s.extend(arc(50.0, 66.0, 24.0, 20.0, 180.0, -180.0, 12));
        s
    }]);
    push('7', FLAG_DIGIT | FLAG_ASCII, vec![vec![(24.0, 18.0), (74.0, 18.0), (42.0, 86.0)]]);
    push('7', FLAG_DIGIT | FLAG_ASCII, vec![vec![(24.0, 18.0), (74.0, 18.0), (42.0, 86.0)], seg(38.0, 52.0, 68.0, 52.0)]);
    push('8', FLAG_DIGIT | FLAG_ASCII, vec![{
        let mut s = arc(50.0, 32.0, 20.0, 18.0, -90.0, 270.0, 10);
        s.extend(arc(50.0, 68.0, 24.0, 18.0, -90.0, 270.0, 12));
        s
    }]);
    push('9', FLAG_DIGIT | FLAG_ASCII, vec![{
        let mut s = arc(48.0, 34.0, 22.0, 18.0, 0.0, -360.0, 12);
        s.push((70.0, 34.0));
        s.push((64.0, 86.0));
        s
    }]);

    // Uppercase A-Z
    push('A', FLAG_ASCII, vec![seg(50.0, 14.0, 22.0, 86.0), seg(50.0, 14.0, 78.0, 86.0), seg(32.0, 58.0, 68.0, 58.0)]);
    push('A', FLAG_ASCII, vec![vec![(22.0, 86.0), (50.0, 14.0), (78.0, 86.0)], seg(32.0, 58.0, 68.0, 58.0)]);
    push('B', FLAG_ASCII, vec![seg(28.0, 14.0, 28.0, 86.0), {
        let mut s = arc(48.0, 32.0, 24.0, 18.0, -90.0, 90.0, 8);
        s.extend(arc(48.0, 68.0, 26.0, 18.0, -90.0, 90.0, 8));
        s
    }]);
    push('C', FLAG_ASCII, vec![arc(54.0, 50.0, 28.0, 36.0, -45.0, -315.0, 16)]);
    push('D', FLAG_ASCII, vec![seg(28.0, 14.0, 28.0, 86.0), arc(34.0, 50.0, 40.0, 36.0, -90.0, 90.0, 14)]);
    push('E', FLAG_ASCII, vec![seg(28.0, 14.0, 28.0, 86.0), seg(28.0, 14.0, 74.0, 14.0), seg(28.0, 50.0, 66.0, 50.0), seg(28.0, 86.0, 74.0, 86.0)]);
    push('E', FLAG_ASCII, vec![vec![(74.0, 14.0), (28.0, 14.0), (28.0, 86.0), (74.0, 86.0)], seg(28.0, 50.0, 66.0, 50.0)]);
    push('F', FLAG_ASCII, vec![seg(28.0, 14.0, 28.0, 86.0), seg(28.0, 14.0, 74.0, 14.0), seg(28.0, 50.0, 64.0, 50.0)]);
    push('G', FLAG_ASCII, vec![arc(52.0, 50.0, 28.0, 36.0, -40.0, -330.0, 14), vec![(54.0, 52.0), (78.0, 52.0), (78.0, 82.0)]]);
    push('H', FLAG_ASCII, vec![seg(26.0, 14.0, 26.0, 86.0), seg(74.0, 14.0, 74.0, 86.0), seg(26.0, 50.0, 74.0, 50.0)]);
    push('I', FLAG_ASCII, vec![seg(50.0, 14.0, 50.0, 86.0), seg(34.0, 14.0, 66.0, 14.0), seg(34.0, 86.0, 66.0, 86.0)]);
    push('J', FLAG_ASCII, vec![{
        let mut s = seg(64.0, 14.0, 64.0, 68.0);
        s.extend(arc(46.0, 68.0, 18.0, 18.0, 0.0, 175.0, 8));
        s
    }]);
    push('K', FLAG_ASCII, vec![seg(26.0, 14.0, 26.0, 86.0), vec![(74.0, 14.0), (28.0, 50.0), (76.0, 86.0)]]);
    push('K', FLAG_ASCII, vec![seg(26.0, 14.0, 26.0, 86.0), seg(74.0, 14.0, 28.0, 50.0), seg(36.0, 44.0, 76.0, 86.0)]);
    push('L', FLAG_ASCII, vec![vec![(28.0, 14.0), (28.0, 86.0), (76.0, 86.0)]]);
    push('M', FLAG_ASCII, vec![seg(20.0, 86.0, 20.0, 14.0), vec![(20.0, 14.0), (50.0, 62.0), (80.0, 14.0)], seg(80.0, 14.0, 80.0, 86.0)]);
    push('M', FLAG_ASCII, vec![vec![(20.0, 86.0), (20.0, 14.0), (50.0, 62.0), (80.0, 14.0), (80.0, 86.0)]]);
    push('N', FLAG_ASCII, vec![seg(24.0, 86.0, 24.0, 14.0), vec![(24.0, 14.0), (76.0, 86.0), (76.0, 14.0)]]);
    push('N', FLAG_ASCII, vec![vec![(24.0, 86.0), (24.0, 14.0), (76.0, 86.0), (76.0, 14.0)]]);
    push('O', FLAG_ASCII, vec![arc(50.0, 50.0, 30.0, 36.0, -90.0, 270.0, 16)]);
    push('P', FLAG_ASCII, vec![seg(28.0, 14.0, 28.0, 86.0), arc(46.0, 34.0, 26.0, 20.0, -90.0, 90.0, 10)]);
    push('Q', FLAG_ASCII, vec![arc(50.0, 50.0, 30.0, 36.0, -90.0, 270.0, 16), seg(54.0, 64.0, 82.0, 88.0)]);
    push('R', FLAG_ASCII, vec![seg(28.0, 14.0, 28.0, 86.0), arc(46.0, 34.0, 26.0, 20.0, -90.0, 90.0, 10), seg(44.0, 54.0, 76.0, 86.0)]);
    push('S', FLAG_ASCII, vec![{
        let mut s = arc(50.0, 32.0, 24.0, 18.0, -20.0, -260.0, 10);
        s.extend(arc(50.0, 68.0, 24.0, 18.0, -90.0, 160.0, 10));
        s
    }]);
    push('T', FLAG_ASCII, vec![seg(20.0, 16.0, 80.0, 16.0), seg(50.0, 16.0, 50.0, 86.0)]);
    push('U', FLAG_ASCII, vec![{
        let mut s = seg(26.0, 16.0, 26.0, 62.0);
        s.extend(arc(50.0, 62.0, 24.0, 24.0, 180.0, 0.0, 10));
        s.push((74.0, 16.0));
        s
    }]);
    push('V', FLAG_ASCII, vec![vec![(22.0, 16.0), (50.0, 86.0), (78.0, 16.0)]]);
    push('W', FLAG_ASCII, vec![vec![(16.0, 16.0), (34.0, 86.0), (50.0, 36.0), (66.0, 86.0), (84.0, 16.0)]]);
    push('X', FLAG_ASCII, vec![seg(22.0, 16.0, 78.0, 86.0), seg(78.0, 16.0, 22.0, 86.0)]);
    push('Y', FLAG_ASCII, vec![seg(22.0, 16.0, 50.0, 52.0), seg(78.0, 16.0, 50.0, 52.0), seg(50.0, 52.0, 50.0, 86.0)]);
    push('Y', FLAG_ASCII, vec![vec![(22.0, 16.0), (50.0, 52.0), (78.0, 16.0)], seg(50.0, 52.0, 50.0, 86.0)]);
    push('Z', FLAG_ASCII, vec![vec![(22.0, 18.0), (78.0, 18.0), (22.0, 84.0), (78.0, 84.0)]]);

    // Lowercase a-z (distinct shapes from uppercase)
    push('a', FLAG_ASCII, vec![arc(48.0, 60.0, 24.0, 24.0, 0.0, -360.0, 14), seg(72.0, 38.0, 74.0, 84.0)]);
    push('b', FLAG_ASCII, vec![seg(28.0, 14.0, 28.0, 86.0), arc(50.0, 64.0, 22.0, 22.0, -160.0, 180.0, 14)]);
    push('c', FLAG_ASCII, vec![arc(54.0, 60.0, 24.0, 26.0, -40.0, -320.0, 14)]);
    push('d', FLAG_ASCII, vec![arc(48.0, 64.0, 22.0, 22.0, 0.0, -360.0, 14), seg(70.0, 14.0, 70.0, 86.0)]);
    push('e', FLAG_ASCII, vec![{
        let mut s = seg(28.0, 58.0, 74.0, 58.0);
        s.extend(arc(50.0, 60.0, 24.0, 24.0, 0.0, -315.0, 14));
        s
    }]);
    push('f', FLAG_ASCII, vec![{
        let mut s = arc(58.0, 28.0, 16.0, 14.0, -15.0, -180.0, 8);
        s.push((42.0, 86.0));
        s
    }, seg(28.0, 48.0, 64.0, 48.0)]);
    push('g', FLAG_ASCII, vec![arc(50.0, 46.0, 22.0, 20.0, 0.0, -360.0, 12), {
        let mut s = seg(72.0, 28.0, 72.0, 78.0);
        s.extend(arc(52.0, 78.0, 20.0, 14.0, 0.0, 160.0, 8));
        s
    }]);
    push('h', FLAG_ASCII, vec![seg(28.0, 14.0, 28.0, 86.0), {
        let mut s = arc(50.0, 58.0, 22.0, 20.0, 180.0, 0.0, 8);
        s.push((72.0, 86.0));
        s
    }]);
    push('i', FLAG_ASCII, vec![seg(50.0, 40.0, 50.0, 86.0), vec![(50.0, 20.0), (50.0, 22.0)]]);
    push('j', FLAG_ASCII, vec![{
        let mut s = seg(56.0, 38.0, 56.0, 76.0);
        s.extend(arc(42.0, 76.0, 14.0, 14.0, 0.0, 170.0, 8));
        s
    }, vec![(56.0, 18.0), (56.0, 20.0)]]);
    push('k', FLAG_ASCII, vec![seg(28.0, 14.0, 28.0, 86.0), vec![(68.0, 42.0), (30.0, 62.0), (70.0, 86.0)]]);
    push('l', FLAG_ASCII, vec![seg(50.0, 14.0, 50.0, 86.0)]);
    push('m', FLAG_ASCII, vec![seg(20.0, 40.0, 20.0, 84.0), {
        let mut s = arc(34.0, 54.0, 14.0, 14.0, 180.0, 0.0, 6);
        s.push((48.0, 84.0));
        s
    }, {
        let mut s = arc(62.0, 54.0, 14.0, 14.0, 180.0, 0.0, 6);
        s.push((76.0, 84.0));
        s
    }]);
    push('n', FLAG_ASCII, vec![seg(28.0, 40.0, 28.0, 84.0), {
        let mut s = arc(50.0, 56.0, 22.0, 18.0, 180.0, 0.0, 8);
        s.push((72.0, 84.0));
        s
    }]);
    push('o', FLAG_ASCII, vec![arc(50.0, 60.0, 24.0, 24.0, -90.0, 270.0, 14)]);
    push('p', FLAG_ASCII, vec![seg(28.0, 34.0, 28.0, 92.0), arc(50.0, 54.0, 22.0, 20.0, -140.0, 180.0, 14)]);
    push('q', FLAG_ASCII, vec![arc(48.0, 52.0, 22.0, 20.0, 0.0, -360.0, 12), seg(70.0, 34.0, 70.0, 92.0)]);
    push('r', FLAG_ASCII, vec![seg(32.0, 40.0, 32.0, 84.0), arc(52.0, 54.0, 20.0, 16.0, 180.0, 30.0, 8)]);
    push('s', FLAG_ASCII, vec![{
        let mut s = arc(50.0, 48.0, 20.0, 14.0, -20.0, -260.0, 8);
        s.extend(arc(50.0, 72.0, 20.0, 14.0, -90.0, 160.0, 8));
        s
    }]);
    push('t', FLAG_ASCII, vec![seg(48.0, 18.0, 48.0, 84.0), seg(28.0, 42.0, 68.0, 42.0)]);
    push('u', FLAG_ASCII, vec![{
        let mut s = seg(28.0, 40.0, 28.0, 66.0);
        s.extend(arc(50.0, 66.0, 22.0, 18.0, 180.0, 0.0, 8));
        s.push((72.0, 40.0));
        s
    }, seg(72.0, 40.0, 72.0, 84.0)]);
    push('v', FLAG_ASCII, vec![vec![(24.0, 40.0), (50.0, 84.0), (76.0, 40.0)]]);
    push('w', FLAG_ASCII, vec![vec![(16.0, 40.0), (34.0, 84.0), (50.0, 52.0), (66.0, 84.0), (84.0, 40.0)]]);
    push('x', FLAG_ASCII, vec![seg(26.0, 40.0, 74.0, 84.0), seg(74.0, 40.0, 26.0, 84.0)]);
    push('y', FLAG_ASCII, vec![seg(24.0, 40.0, 50.0, 70.0), seg(74.0, 40.0, 34.0, 92.0)]);
    push('z', FLAG_ASCII, vec![vec![(24.0, 42.0), (74.0, 42.0), (24.0, 84.0), (74.0, 84.0)]]);

    // Common punctuation
    push('。', FLAG_PUNCT, vec![arc(50.0, 50.0, 16.0, 16.0, -90.0, 270.0, 12)]);
    push('，', FLAG_PUNCT, vec![vec![(52.0, 42.0), (48.0, 58.0), (38.0, 72.0)]]);
    push(',', FLAG_PUNCT | FLAG_ASCII, vec![vec![(54.0, 44.0), (48.0, 62.0), (40.0, 74.0)]]);
    push('.', FLAG_PUNCT | FLAG_ASCII, vec![vec![(50.0, 68.0), (51.0, 69.0)]]);
    push('？', FLAG_PUNCT, vec![{
        let mut s = arc(48.0, 32.0, 20.0, 18.0, -165.0, 70.0, 10);
        s.push((48.0, 64.0));
        s
    }, vec![(48.0, 80.0), (48.0, 82.0)]]);
    push('?', FLAG_PUNCT | FLAG_ASCII, vec![{
        let mut s = arc(48.0, 32.0, 20.0, 18.0, -165.0, 70.0, 10);
        s.push((48.0, 64.0));
        s
    }, vec![(48.0, 80.0), (48.0, 82.0)]]);
    push('！', FLAG_PUNCT, vec![seg(50.0, 16.0, 50.0, 64.0), vec![(50.0, 80.0), (50.0, 82.0)]]);
    push('!', FLAG_PUNCT | FLAG_ASCII, vec![seg(50.0, 16.0, 50.0, 64.0), vec![(50.0, 80.0), (50.0, 82.0)]]);
    push('-', FLAG_PUNCT | FLAG_ASCII, vec![seg(20.0, 50.0, 80.0, 50.0)]);
    push('+', FLAG_PUNCT | FLAG_ASCII, vec![seg(20.0, 50.0, 80.0, 50.0), seg(50.0, 20.0, 50.0, 80.0)]);
    push('=', FLAG_PUNCT | FLAG_ASCII, vec![seg(20.0, 40.0, 80.0, 40.0), seg(20.0, 62.0, 80.0, 62.0)]);
    push('/', FLAG_PUNCT | FLAG_ASCII, vec![seg(74.0, 16.0, 26.0, 84.0)]);
    push('@', FLAG_PUNCT | FLAG_ASCII, vec![{
        let mut s = arc(50.0, 52.0, 16.0, 16.0, 0.0, -340.0, 10);
        s.extend(arc(50.0, 52.0, 34.0, 34.0, 20.0, -310.0, 14));
        s
    }]);

    out
}

pub struct HandwritingBuilder {
    templates: Vec<RawTemplateSource>,
    pinyin_map: FxHashMap<char, String>,
    freq_map: FxHashMap<char, i16>,
    simplified_set: FxHashSet<char>,
    traditional_set: FxHashSet<char>,
    assoc_map: FxHashMap<char, Vec<(String, i32)>>,
}

impl Default for HandwritingBuilder {
    fn default() -> Self {
        Self::new()
    }
}

impl HandwritingBuilder {
    pub fn new() -> Self {
        Self {
            templates: Vec::new(),
            pinyin_map: FxHashMap::default(),
            freq_map: FxHashMap::default(),
            simplified_set: FxHashSet::default(),
            traditional_set: FxHashSet::default(),
            assoc_map: FxHashMap::default(),
        }
    }

    pub fn add_templates(&mut self, items: Vec<RawTemplateSource>) {
        self.templates.extend(items);
    }

    pub fn load_metadata_from_system_dict(&mut self, dict: &SystemDict) {
        let mut best_py: FxHashMap<char, (String, i16)> = FxHashMap::default();
        let mut assoc_scores: FxHashMap<char, FxHashMap<String, i32>> = FxHashMap::default();

        for eid in 0..dict.entry_count() {
            let Some(e) = dict.get_entry(eid) else {
                continue;
            };
            let char_count = e.word.chars().count();
            if char_count == 1 {
                if let Some(ch) = e.word.chars().next() {
                    let cur_q8 = self.freq_map.get(&ch).copied().unwrap_or(i16::MIN);
                    if e.unigram_q8 > cur_q8 {
                        self.freq_map.insert(ch, e.unigram_q8);
                    }
                    let syls = e.syllables();
                    if let Some(&sid) = syls.first() {
                        let py = sid.text();
                        if !py.is_empty() {
                            let replace = match best_py.get(&ch) {
                                Some((_, old_q8)) => e.unigram_q8 > *old_q8,
                                None => true,
                            };
                            if replace {
                                best_py.insert(ch, (py.to_string(), e.unigram_q8));
                            }
                        }
                    }
                }
            } else if (2..=4).contains(&char_count) {
                let mut chars = e.word.chars();
                if let Some(first) = chars.next() {
                    let rest: String = chars.collect();
                    if !rest.is_empty() && rest.chars().all(|c| !c.is_ascii_control()) {
                        let score = (e.unigram_q8 as i32) + if char_count == 2 { 250 } else { 0 };
                        let inner = assoc_scores.entry(first).or_default();
                        inner
                            .entry(rest)
                            .and_modify(|s| {
                                if score > *s {
                                    *s = score;
                                }
                            })
                            .or_insert(score);
                    }
                }
            }
        }

        for (ch, (py, _)) in best_py {
            self.pinyin_map.entry(ch).or_insert(py);
        }
        for (ch, map) in assoc_scores {
            let entry = self.assoc_map.entry(ch).or_default();
            for (word, score) in map {
                entry.push((word, score));
            }
        }
    }

    pub fn load_rime_8105(&mut self, text: &str) {
        let entries = parse_rime_yaml(text);
        let mut best_py: FxHashMap<char, (String, f64)> = FxHashMap::default();
        for e in entries {
            if e.syllables.len() == 1 {
                if let Some(ch) = e.word.chars().next() {
                    self.simplified_set.insert(ch);
                    if !self.freq_map.contains_key(&ch) && e.weight > 0.0 {
                        let approx_q8 = ((e.weight + 1.0).ln() * 256.0 - 3800.0).clamp(-3200.0, 0.0) as i16;
                        self.freq_map.insert(ch, approx_q8);
                    }
                    let py = e.syllables[0].text();
                    if !py.is_empty() {
                        let replace = match best_py.get(&ch) {
                            Some((_, old_w)) => e.weight > *old_w,
                            None => true,
                        };
                        if replace {
                            best_py.insert(ch, (py.to_string(), e.weight));
                        }
                    }
                }
            }
        }
        for (ch, (py, _)) in best_py {
            self.pinyin_map.entry(ch).or_insert(py);
        }
    }

    pub fn load_opencc_s2t_chars(&mut self, text: &str) {
        for (simp, trad) in parse_s2t_chars(text) {
            self.simplified_set.insert(simp);
            self.traditional_set.insert(trad);
        }
    }

    pub fn load_bigrams_tsv(&mut self, text: &str) {
        for (prev, curr, bonus) in parse_bigrams(text) {
            if prev.chars().count() == 1 && !curr.is_empty() && curr.chars().count() <= 3 {
                if let Some(ch) = prev.chars().next() {
                    let entry = self.assoc_map.entry(ch).or_default();
                    entry.push((curr, bonus as i32));
                }
            }
        }
    }

    pub fn build_encoded(mut self) -> Vec<EncodedTemplate> {
        // Deduplicate templates by (ch, stroke_count) when directional grid cosine similarity >= 0.96,
        // avoiding near-identical MakeMeAHanzi + AnimCJK duplicates while preserving distinct variants.
        let mut by_char_sc: FxHashMap<(char, u8), Vec<[u8; 128]>> = FxHashMap::default();
        let mut encoded = Vec::with_capacity(self.templates.len());

        // Pre-sort assoc lists per char
        let mut finalized_assocs: FxHashMap<char, Vec<String>> = FxHashMap::default();
        for (ch, mut list) in std::mem::take(&mut self.assoc_map) {
            list.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
            let mut deduped = Vec::with_capacity(10);
            for (w, _) in list {
                if !deduped.contains(&w) {
                    deduped.push(w);
                    if deduped.len() >= 10 {
                        break;
                    }
                }
            }
            finalized_assocs.insert(ch, deduped);
        }

        for src in self.templates {
            let Some(feat) = extract_features(&src.strokes) else {
                continue;
            };
            let sc = feat.strokes.len().min(255) as u8;
            if sc == 0 {
                continue;
            }
            let norm_a: f32 = feat
                .grid
                .iter()
                .map(|&v| (v as f32) * (v as f32))
                .sum::<f32>()
                .sqrt()
                .max(1e-6);
            let existing = by_char_sc.entry((src.ch, sc)).or_default();
            let is_near_dup = existing.iter().any(|prev| {
                let mut dot = 0u32;
                let mut sq_b = 0u32;
                for (&fa, &fb) in feat.grid.iter().zip(prev.iter()) {
                    let a = fa as u32;
                    let b = fb as u32;
                    dot += a * b;
                    sq_b += b * b;
                }
                let cos = (dot as f32) / (norm_a * (sq_b as f32).sqrt().max(1e-6));
                cos >= 0.96
            });
            if is_near_dup {
                continue;
            }
            existing.push(feat.grid);

            let mut flags = src.flags;
            if self.simplified_set.contains(&src.ch) {
                flags |= FLAG_SIMPLIFIED;
            }
            if self.traditional_set.contains(&src.ch) {
                flags |= FLAG_TRADITIONAL;
            }

            let freq_q8 = self.freq_map.get(&src.ch).copied().unwrap_or(
                if (flags & FLAG_PUNCT) != 0 {
                    -2900
                } else if (flags & (FLAG_ASCII | FLAG_DIGIT)) != 0 {
                    -1800
                } else {
                    -2600
                },
            );
            let pinyin = self.pinyin_map.get(&src.ch).cloned().unwrap_or_default();
            let assocs = finalized_assocs.get(&src.ch).cloned().unwrap_or_default();

            encoded.push(EncodedTemplate {
                codepoint: src.ch as u32,
                stroke_count: sc,
                flags,
                aspect_q8: feat.aspect_q8,
                freq_q8,
                grid: feat.grid,
                strokes: feat.strokes,
                pinyin,
                assocs,
            });
        }
        encoded
    }

    pub fn write_to_file(self, path: &Path) -> Result<HandwritingEngine, HandwritingError> {
        let encoded = self.build_encoded();
        write_zhand_file(path, encoded)?;
        HandwritingEngine::open_mmap_verified(path)
    }
}

pub fn normalize_points(points: &[Point]) -> Stroke {
    points.to_vec()
}

use crate::fuzzy::{expand_syllable_with_fuzzy, FuzzyFlags};
use crate::shuangpin::{decode_shuangpin_pair, shuangpin_initial_letter, PinyinSchema};
use crate::syllable::{lookup_syllable, prefixes_of, SyllableId};
use crate::typo::typo_candidates;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum MatchKind {
    Exact,
    Fuzzy,
    Abbrev,
    Prefix,
    Typo,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SyllableEdge {
    pub start: u16,
    pub end: u16,
    pub syllable: SyllableId,
    pub match_kind: MatchKind,
    /// Penalty in Q8 log-prob units (positive number = cost to subtract from score).
    pub penalty_q8: i16,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AbbrevEdge {
    pub start: u16,
    pub end: u16,
    pub initial_letter: u8,
    pub penalty_q8: i16,
}

#[derive(Debug, Clone)]
pub struct SyllableLattice {
    pub raw_len: usize,
    pub clean_chars: String,
    pub edges: Vec<SyllableEdge>,
    pub abbrev_edges: Vec<AbbrevEdge>,
    pub apostrophes: Vec<usize>,
    pub is_t9: bool,
}

impl SyllableLattice {
    pub fn edges_from(&self, start: usize) -> impl Iterator<Item = &SyllableEdge> {
        self.edges.iter().filter(move |e| e.start as usize == start)
    }

    pub fn abbrev_from(&self, start: usize) -> impl Iterator<Item = &AbbrevEdge> {
        self.abbrev_edges
            .iter()
            .filter(move |e| e.start as usize == start)
    }
}

pub fn build_syllable_dag(
    raw: &str,
    schema: PinyinSchema,
    fuzzy: FuzzyFlags,
) -> SyllableLattice {
    build_syllable_dag_with_options(raw, schema, fuzzy, true)
}

pub fn build_syllable_dag_with_options(
    raw: &str,
    schema: PinyinSchema,
    fuzzy: FuzzyFlags,
    enable_typo: bool,
) -> SyllableLattice {
    let lower = raw.to_ascii_lowercase();
    let bytes = lower.as_bytes();
    let n = bytes.len();

    let mut edges = Vec::new();
    let mut abbrev_edges = Vec::new();
    let mut apostrophes = Vec::new();

    for (i, &b) in bytes.iter().enumerate() {
        if b == b'\'' {
            apostrophes.push(i);
        }
    }

    if schema.is_shuangpin() {
        build_shuangpin_dag(bytes, schema, fuzzy, &mut edges, &mut abbrev_edges);
    } else {
        build_full_pinyin_dag(bytes, fuzzy, enable_typo, &mut edges, &mut abbrev_edges);
    }

    // Deduplicate identical (start, end, syllable) keeping lowest penalty,
    // then sort by start asc, longest span desc, lowest penalty asc.
    edges.sort_by_key(|e| (e.start, e.end, e.syllable.0, e.penalty_q8));
    let mut dedup_edges: Vec<SyllableEdge> = Vec::with_capacity(edges.len());
    for e in edges {
        if let Some(last) = dedup_edges.last() {
            if last.start == e.start && last.end == e.end && last.syllable == e.syllable {
                continue;
            }
        }
        dedup_edges.push(e);
    }
    dedup_edges.sort_by_key(|e| {
        (
            e.start,
            std::cmp::Reverse(e.end.saturating_sub(e.start)),
            e.penalty_q8,
            e.syllable.0,
        )
    });

    SyllableLattice {
        raw_len: n,
        clean_chars: lower,
        edges: dedup_edges,
        abbrev_edges,
        apostrophes,
        is_t9: false,
    }
}

fn build_full_pinyin_dag(
    bytes: &[u8],
    fuzzy: FuzzyFlags,
    enable_typo: bool,
    edges: &mut Vec<SyllableEdge>,
    abbrev_edges: &mut Vec<AbbrevEdge>,
) {
    let n = bytes.len();
    let mut i = 0;
    while i < n {
        if bytes[i] == b'\'' {
            i += 1;
            continue;
        }

        // Try 1..=6 char full syllables
        let max_len = (n - i).min(6);
        let mut matched_full = false;
        for len in 1..=max_len {
            let end = i + len;
            let slice = &bytes[i..end];
            if slice.contains(&b'\'') {
                break;
            }
            if let Ok(s) = std::str::from_utf8(slice) {
                // Only match standalone nasal syllables ("m", "n", "ng") when whole token or isolated
                if matches!(s, "m" | "n" | "ng") && n > 2 {
                    continue;
                }
                if let Some(syl) = lookup_syllable(s) {
                    matched_full = true;
                    edges.push(SyllableEdge {
                        start: i as u16,
                        end: end as u16,
                        syllable: syl,
                        match_kind: MatchKind::Exact,
                        penalty_q8: 0,
                    });
                    for fz in expand_syllable_with_fuzzy(syl, fuzzy) {
                        edges.push(SyllableEdge {
                            start: i as u16,
                            end: end as u16,
                            syllable: fz,
                            match_kind: MatchKind::Fuzzy,
                            penalty_q8: 160,
                        });
                    }
                }
            }
        }

        // Abbrev initial edges:
        // 1) 2-letter zh/ch/sh initial abbreviation
        if i + 1 < n {
            let pair = &bytes[i..i + 2];
            if matches!(pair, b"zh" | b"ch" | b"sh") {
                abbrev_edges.push(AbbrevEdge {
                    start: i as u16,
                    end: (i + 2) as u16,
                    initial_letter: pair[0],
                    penalty_q8: 320,
                });
            }
        }
        // 2) Single-letter initial abbreviation
        let b = bytes[i];
        if b.is_ascii_lowercase() && !matches!(b, b'i' | b'u' | b'v') {
            abbrev_edges.push(AbbrevEdge {
                start: i as u16,
                end: (i + 1) as u16,
                initial_letter: b,
                penalty_q8: 420,
            });
        } else if matches!(b, b'i' | b'u' | b'v') && !matched_full {
            // Allow v as u in casual typing
            if b == b'v' {
                abbrev_edges.push(AbbrevEdge {
                    start: i as u16,
                    end: (i + 1) as u16,
                    initial_letter: b'y',
                    penalty_q8: 520,
                });
            }
        }

        // 3) Trailing prefix edges (only when reaching end of input, e.g. `zhongg` -> `zhong` + `g*`)
        let tail_len = n - i;
        if (1..=5).contains(&tail_len) {
            let tail = &bytes[i..n];
            if !tail.contains(&b'\'') {
                if let Ok(tail_str) = std::str::from_utf8(tail) {
                    if lookup_syllable(tail_str).is_none() {
                        for syl in prefixes_of(tail_str) {
                            edges.push(SyllableEdge {
                                start: i as u16,
                                end: n as u16,
                                syllable: syl,
                                match_kind: MatchKind::Prefix,
                                penalty_q8: 380,
                            });
                        }
                    }
                }
            }
        }

        i += 1;
    }

    if enable_typo && !can_reach_end_without_typo(bytes, edges) {
        for start in 0..n {
            if bytes[start] == b'\'' {
                continue;
            }
            let max_len = (n - start).min(7);
            for len in 2..=max_len {
                let end = start + len;
                let slice = &bytes[start..end];
                if slice.contains(&b'\'') {
                    break;
                }
                if let Ok(token) = std::str::from_utf8(slice) {
                    for (syl, penalty_q8) in typo_candidates(token) {
                        edges.push(SyllableEdge {
                            start: start as u16,
                            end: end as u16,
                            syllable: syl,
                            match_kind: MatchKind::Typo,
                            penalty_q8,
                        });
                    }
                }
            }
        }
    }
}

fn can_reach_end_without_typo(bytes: &[u8], edges: &[SyllableEdge]) -> bool {
    let n = bytes.len();
    if n == 0 {
        return true;
    }
    let mut reachable = vec![false; n + 1];
    reachable[0] = true;
    for i in 0..n {
        if !reachable[i] {
            continue;
        }
        if bytes[i] == b'\'' {
            reachable[i + 1] = true;
            continue;
        }
        for e in edges {
            if e.start as usize == i && e.match_kind != MatchKind::Typo {
                reachable[e.end as usize] = true;
            }
        }
    }
    reachable[n]
}

fn build_shuangpin_dag(
    bytes: &[u8],
    schema: PinyinSchema,
    fuzzy: FuzzyFlags,
    edges: &mut Vec<SyllableEdge>,
    abbrev_edges: &mut Vec<AbbrevEdge>,
) {
    let n = bytes.len();
    let mut i = 0;
    while i < n {
        if bytes[i] == b'\'' {
            i += 1;
            continue;
        }
        if i + 1 < n && bytes[i + 1] != b'\'' {
            let syls = decode_shuangpin_pair(schema, bytes[i], bytes[i + 1]);
            for syl in syls {
                edges.push(SyllableEdge {
                    start: i as u16,
                    end: (i + 2) as u16,
                    syllable: syl,
                    match_kind: MatchKind::Exact,
                    penalty_q8: 0,
                });
                for fz in expand_syllable_with_fuzzy(syl, fuzzy) {
                    edges.push(SyllableEdge {
                        start: i as u16,
                        end: (i + 2) as u16,
                        syllable: fz,
                        match_kind: MatchKind::Fuzzy,
                        penalty_q8: 160,
                    });
                }
            }
        }
        // Trailing single key in Shuangpin -> treat as initial abbreviation
        if let Some(init_letter) = shuangpin_initial_letter(schema, bytes[i]) {
            abbrev_edges.push(AbbrevEdge {
                start: i as u16,
                end: (i + 1) as u16,
                initial_letter: init_letter,
                penalty_q8: 380,
            });
        }
        i += 1;
    }
}

/// Format raw input into display preedit with automatic syllable segmentation apostrophes
/// based on the winning Viterbi syllable boundaries (e.g. `jintiantianqi` -> `jin'tian'tian'qi`).
pub fn format_preedit_with_apostrophes(raw: &str, boundaries: &[(u16, u16)]) -> String {
    if raw.is_empty() {
        return String::new();
    }
    if boundaries.is_empty() {
        return raw.to_string();
    }
    let mut out = String::with_capacity(raw.len() + boundaries.len());
    let mut last_end = 0usize;
    for (idx, &(start, end)) in boundaries.iter().enumerate() {
        let s = start as usize;
        let e = end as usize;
        if s > last_end && s <= raw.len() {
            let gap = &raw[last_end..s];
            if gap != "'" {
                out.push_str(gap);
            }
        }
        if idx > 0 && !out.ends_with('\'') && !out.is_empty() {
            out.push('\'');
        }
        if e <= raw.len() && s < e {
            out.push_str(&raw[s..e]);
            last_end = e;
        }
    }
    if last_end < raw.len() {
        let tail = &raw[last_end..];
        if tail != "'" && !out.ends_with('\'') && !out.is_empty() {
            out.push('\'');
        }
        out.push_str(tail);
    }
    out
}

/// 9-Key T9 digit-to-letters helper for mobile/HarmonyOS touch keyboards.
pub fn t9_digit_letters(digit: u8) -> &'static [u8] {
    match digit {
        b'2' => b"abc",
        b'3' => b"def",
        b'4' => b"ghi",
        b'5' => b"jkl",
        b'6' => b"mno",
        b'7' => b"pqrs",
        b'8' => b"tuv",
        b'9' => b"wxyz",
        _ => b"",
    }
}

/// Build a `SyllableLattice` from a T9 digit string (e.g. `"64426"` -> `ni'hao`).
pub fn t9_digits_to_dag(digits: &str, fuzzy: FuzzyFlags) -> SyllableLattice {
    let bytes = digits.as_bytes();
    let n = bytes.len();
    let mut edges = Vec::new();
    let mut abbrev_edges = Vec::new();

    for i in 0..n {
        // 1-digit initial abbreviation
        for &ch in t9_digit_letters(bytes[i]) {
            if !matches!(ch, b'i' | b'u' | b'v') {
                abbrev_edges.push(AbbrevEdge {
                    start: i as u16,
                    end: (i + 1) as u16,
                    initial_letter: ch,
                    penalty_q8: 420,
                });
            }
        }

        // Generate letter combinations up to len 6 that match valid syllables
        let max_len = (n - i).min(6);
        let mut current = [0u8; 6];
        t9_dfs(
            bytes,
            i,
            0,
            max_len,
            &mut current,
            fuzzy,
            &mut edges,
        );
    }

    edges.sort_by_key(|e| (e.start, e.end, e.syllable.0, e.penalty_q8));
    edges.dedup_by_key(|e| (e.start, e.end, e.syllable.0));

    SyllableLattice {
        raw_len: n,
        clean_chars: digits.to_string(),
        edges,
        abbrev_edges,
        apostrophes: Vec::new(),
        is_t9: true,
    }
}

fn t9_dfs(
    digits: &[u8],
    start: usize,
    depth: usize,
    max_len: usize,
    buf: &mut [u8; 6],
    fuzzy: FuzzyFlags,
    edges: &mut Vec<SyllableEdge>,
) {
    if depth >= 1 {
        if let Ok(s) = std::str::from_utf8(&buf[..depth]) {
            if let Some(syl) = lookup_syllable(s) {
                edges.push(SyllableEdge {
                    start: start as u16,
                    end: (start + depth) as u16,
                    syllable: syl,
                    match_kind: MatchKind::Exact,
                    penalty_q8: 0,
                });
                for fz in expand_syllable_with_fuzzy(syl, fuzzy) {
                    edges.push(SyllableEdge {
                        start: start as u16,
                        end: (start + depth) as u16,
                        syllable: fz,
                        match_kind: MatchKind::Fuzzy,
                        penalty_q8: 160,
                    });
                }
            }
        }
    }
    if depth == max_len {
        return;
    }
    for &ch in t9_digit_letters(digits[start + depth]) {
        buf[depth] = ch;
        t9_dfs(digits, start, depth + 1, max_len, buf, fuzzy, edges);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dag_handles_xian_ambiguity_and_apostrophe() {
        let lat = build_syllable_dag("xian", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        let has_xian = lat
            .edges
            .iter()
            .any(|e| e.start == 0 && e.end == 4 && e.syllable.text() == "xian");
        let has_xi = lat
            .edges
            .iter()
            .any(|e| e.start == 0 && e.end == 2 && e.syllable.text() == "xi");
        let has_an = lat
            .edges
            .iter()
            .any(|e| e.start == 2 && e.end == 4 && e.syllable.text() == "an");
        assert!(has_xian && has_xi && has_an);

        let lat_split = build_syllable_dag("xi'an", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(!lat_split
            .edges
            .iter()
            .any(|e| e.syllable.text() == "xian"));
        assert!(lat_split
            .edges
            .iter()
            .any(|e| e.start == 0 && e.end == 2 && e.syllable.text() == "xi"));
        assert!(lat_split
            .edges
            .iter()
            .any(|e| e.start == 3 && e.end == 5 && e.syllable.text() == "an"));
    }

    #[test]
    fn dag_t9_finds_nihao() {
        // 64426 = ni(64) hao(426)
        let lat = t9_digits_to_dag("64426", FuzzyFlags::empty());
        assert!(lat
            .edges
            .iter()
            .any(|e| e.start == 0 && e.end == 2 && e.syllable.text() == "ni"));
        assert!(lat
            .edges
            .iter()
            .any(|e| e.start == 2 && e.end == 5 && e.syllable.text() == "hao"));
    }

    #[test]
    fn dag_typo_recovers_ygno_ygnode_and_nihso_but_skips_valid_inputs() {
        let lat_ygno = build_syllable_dag("ygno", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(lat_ygno
            .edges
            .iter()
            .any(|e| e.start == 0 && e.end == 4 && e.syllable.text() == "yong" && e.match_kind == MatchKind::Typo));

        let lat_ygnode =
            build_syllable_dag("ygnode", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(lat_ygnode
            .edges
            .iter()
            .any(|e| e.start == 0 && e.end == 4 && e.syllable.text() == "yong" && e.match_kind == MatchKind::Typo));
        assert!(lat_ygnode
            .edges
            .iter()
            .any(|e| e.start == 4 && e.end == 6 && e.syllable.text() == "de" && e.match_kind == MatchKind::Exact));

        let lat_nihso = build_syllable_dag("nihso", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(lat_nihso
            .edges
            .iter()
            .any(|e| e.start == 0 && e.end == 2 && e.syllable.text() == "ni" && e.match_kind == MatchKind::Exact));
        assert!(lat_nihso
            .edges
            .iter()
            .any(|e| e.start == 2 && e.end == 5 && e.syllable.text() == "hao" && e.match_kind == MatchKind::Typo));

        // Valid inputs and trailing-prefix inputs should NOT generate Typo edges.
        let lat_meiy = build_syllable_dag("meiy", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(!lat_meiy.edges.iter().any(|e| e.match_kind == MatchKind::Typo));
        assert!(lat_meiy
            .edges
            .iter()
            .any(|e| e.start == 3 && e.end == 4 && e.syllable.text() == "you" && e.match_kind == MatchKind::Prefix));

        let lat_valid =
            build_syllable_dag("jintiantianqi", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(!lat_valid.edges.iter().any(|e| e.match_kind == MatchKind::Typo));
    }
}

use crate::fuzzy::{expand_syllable_with_fuzzy, FuzzyFlags};
use crate::shuangpin::{decode_shuangpin_pair, shuangpin_initial_letter, PinyinSchema};
use crate::syllable::{is_nasal_syllable, lookup_syllable, prefixes_of, SyllableId};
use crate::typo::{
    prefix_tail_typo_candidates, transposition_typo_candidates, typo_candidates,
    valid_syllable_transpositions,
};

/// Cost of completing a tail that cannot be a syllable on its own (`zhongg` -> `zhong` + `guo`).
const TRAILING_PREFIX_PENALTY_Q8: i16 = 380;
/// Extra cost of speculatively extending a tail that already is a syllable (`fan|ti` -> `fan|tie`,
/// `quan|zhuan` -> `quan|zhuang`).
const SPECULATIVE_EXTENSION_PENALTY_Q8: i16 = 1650;
/// Penalty for an unfinished T9 prefix (`sho` -> `shou`, `qio` -> `qiong`) when the same digit span
/// already has complete exact syllables (`pin`, `qin`). Exceeds `SPECULATIVE_EXTENSION_PENALTY_Q8`
/// so exact syllables always rank ahead of unfinished prefixes while keeping `sho` reachable in the
/// T9 left rail.
const T9_COMPETING_PREFIX_PENALTY_Q8: i16 = 2400;
/// Penalty for splitting inside a valid syllable before an un-apostrophed zero-initial
/// `a/o/e` syllable after a vowel (`xi|an` inside `xian`, `yu|e` inside `yue`), while
/// leaving explicit apostrophes (`xi'an`) and consonant-coda transitions (`fang|an`) unpenalized.
const VOWEL_HIATUS_PENALTY_Q8: i16 = 220;
/// Penalty for an un-apostrophed trailing single-letter zero-initial syllable (`o`/`a`/`e`) in T9
/// (`pi|o`, `qi|o`) so junk two-char splits never compete with complete syllables (`pin`/`qin`).
const T9_UNAPOSTROPHED_SINGLE_VOWEL_PENALTY_Q8: i16 = 520;
/// Always-on adjacent transposition penalty for a non-syllable token (`mingtina` -> `ming|tian`)
/// even when the raw input already has an `Exact` split (`ming|ti|na`).
const ALWAYSON_NON_SYLLABLE_SWAP_PENALTY_Q8: i16 = 1200;
/// Always-on vowel-swap penalty for a valid syllable (`zhonggou` -> `zhong|guo`) when paired
/// with another syllable so high-frequency phrases win without overriding valid words (`yihuo`).
const ALWAYSON_VALID_SYLLABLE_SWAP_PENALTY_Q8: i16 = 1550;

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

impl SyllableEdge {
    /// True when this edge speculatively extends an already valid trailing syllable
    /// (`zhuan` -> `zhuang`, `ne` -> `neng`), as opposed to completing an unfinished consonant
    /// tail (`zhongg` -> `guo`, `quang` -> `guo`).
    #[inline]
    pub fn is_speculative_prefix(&self) -> bool {
        self.match_kind == MatchKind::Prefix && self.penalty_q8 >= SPECULATIVE_EXTENSION_PENALTY_Q8
    }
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
    /// Byte offsets where an un-apostrophed zero-initial `a/o/e` follows a vowel while bisecting
    /// a valid `Exact` syllable (`qu|an` in `quan`, `zhu|an` in `zhuan`, `xi|an` in `xian`).
    pub vowel_hiatus_positions: Vec<u16>,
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

    #[inline]
    pub fn is_vowel_hiatus(&self, pos: usize) -> bool {
        self.vowel_hiatus_positions.contains(&(pos as u16))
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
    let mut vowel_hiatus_positions = Vec::new();

    for (i, &b) in bytes.iter().enumerate() {
        if b == b'\'' {
            apostrophes.push(i);
        }
    }

    if schema.is_shuangpin() {
        build_shuangpin_dag(bytes, schema, fuzzy, &mut edges, &mut abbrev_edges);
    } else {
        build_full_pinyin_dag(
            bytes,
            fuzzy,
            enable_typo,
            &mut edges,
            &mut abbrev_edges,
            &mut vowel_hiatus_positions,
        );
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
        vowel_hiatus_positions,
        is_t9: false,
    }
}

fn build_full_pinyin_dag(
    bytes: &[u8],
    fuzzy: FuzzyFlags,
    enable_typo: bool,
    edges: &mut Vec<SyllableEdge>,
    abbrev_edges: &mut Vec<AbbrevEdge>,
    vowel_hiatus_positions: &mut Vec<u16>,
) {
    let n = bytes.len();
    // `gang` is a complete syllable; reading it as `gan` + a guessed `g` (`gang`/`guang`/...)
    // produces confident two-character "words" (`干干`, `干光`) that outrank `刚` once the user has
    // typed `干` a few times. Only completion-friendly input (`zhongg`, `gongne`) may guess a tail.
    let whole_is_syllable = std::str::from_utf8(bytes)
        .ok()
        .and_then(lookup_syllable)
        .is_some();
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

        i += 1;
    }

    // Penalize un-apostrophed zero-initial `a/o/e` splits that bisect a valid Exact syllable
    // (`xi|an` inside `xian`, `yu|e` inside `yue`), while leaving explicit `xi'an` unpenalized.
    let mut spanned_by_exact = vec![false; n + 1];
    for e in edges.iter() {
        if e.match_kind == MatchKind::Exact && e.end > e.start + 1 {
            for flag in &mut spanned_by_exact[(e.start as usize + 1)..(e.end as usize)] {
                *flag = true;
            }
        }
    }
    for s in 1..n {
        if matches!(bytes[s - 1], b'a' | b'e' | b'i' | b'o' | b'u' | b'v')
            && matches!(bytes[s], b'a' | b'o' | b'e')
            && spanned_by_exact[s]
        {
            vowel_hiatus_positions.push(s as u16);
        }
    }
    for e in edges.iter_mut() {
        let s = e.start as usize;
        if s > 0
            && matches!(e.match_kind, MatchKind::Exact | MatchKind::Fuzzy)
            && vowel_hiatus_positions.contains(&(s as u16))
        {
            e.penalty_q8 = e.penalty_q8.saturating_add(VOWEL_HIATUS_PENALTY_Q8);
        }
    }

    // Compute positions reachable from 0 purely via unpenalized Exact syllables (skipping `'`),
    // then mark interior positions of any reachable trailing Exact syllable `(s..n)`.
    //
    // This generalizes the `whole_is_syllable` guard to multi-syllable inputs: when the tail is
    // already a complete, cleanly reachable syllable (`jin|rong|gang`, `yi|ge|fang`, `yi|ge|jin`),
    // we must not bisect it with a trailing `Prefix` edge (`gan + g`, `fan + g`, `ji + n`) that
    // lets two-char guesses (`金融坩埚`, `金融尴尬`, `一个反感`) hijack the intended syllable.
    // Meanwhile, inputs whose only trailing Exact syllable is a penalized vowel-hiatus split
    // (`quang` -> `qu|ang` bisecting `quan`, `yuang`, `tuang`, `tiang`) or has an explicit
    // apostrophe (`jinronggan'g`) still allow normal trailing prefix completion.
    let mut exact_reachable = vec![false; n + 1];
    exact_reachable[0] = true;
    let mut edge_idx = 0usize;
    for pos in 0..n {
        if exact_reachable[pos] && bytes[pos] == b'\'' {
            exact_reachable[pos + 1] = true;
        }
        while edge_idx < edges.len() && (edges[edge_idx].start as usize) < pos {
            edge_idx += 1;
        }
        while edge_idx < edges.len() && (edges[edge_idx].start as usize) == pos {
            let e = &edges[edge_idx];
            if exact_reachable[pos] && e.match_kind == MatchKind::Exact && e.penalty_q8 == 0 {
                exact_reachable[e.end as usize] = true;
            }
            edge_idx += 1;
        }
    }
    let mut inside_trailing_exact = vec![false; n + 1];
    for e in edges.iter() {
        let s = e.start as usize;
        let end = e.end as usize;
        if e.match_kind == MatchKind::Exact
            && e.penalty_q8 == 0
            && end == n
            && end > s + 1
            && exact_reachable[s]
        {
            for flag in &mut inside_trailing_exact[(s + 1)..end] {
                *flag = true;
            }
        }
    }

    // 3) Trailing prefix edges: the token that ends the input may still be an unfinished
    // syllable while typing (`zhongg` -> `zhong` + `guo`, `gongne` -> `gong` + `neng`).
    if !whole_is_syllable {
        let start_min = n.saturating_sub(5);
        for i in start_min..n {
            if bytes[i] == b'\'' || inside_trailing_exact[i] {
                continue;
            }
            let tail_len = n - i;
            let tail = &bytes[i..n];
            if tail.contains(&b'\'') {
                continue;
            }
            if let Ok(tail_str) = std::str::from_utf8(tail) {
                let exact = lookup_syllable(tail_str);
                // A whole-input syllable (`ji`) is never silently extended, and a bare one-letter
                // tail (`nv|e`) would only produce junk like `nv` + `er`, so a completion needs a
                // real unfinished syllable: no syllable yet, a nasal, or 2+ letters after another
                // syllable. Nasals (`gongn`, `gongm`) are syllables themselves, yet they are
                // nearly always the start of a longer one; without completions for them the input
                // cannot reach the end and typo correction would rewrite `gongn` as `gong`.
                // A doubled nasal (`enn`, `tiann`) is a stuck key instead, left to typo recovery.
                let forced_completion =
                    is_nasal_syllable(tail_str) && (i == 0 || bytes[i] != bytes[i - 1]);
                let allow_extend =
                    exact.is_none() || (i > 0 && (tail_len >= 2 || forced_completion));
                if allow_extend {
                    for syl in prefixes_of(tail_str) {
                        // A completed syllable keeps its zero-penalty edge; only longer syllables
                        // are worth adding as unfinished-syllable completions.
                        if Some(syl) == exact {
                            continue;
                        }
                        // Completing a tail that is no syllable yet is what the user aims at, while
                        // extending an already valid syllable (`fan|ti` -> `fan|tie`, `shou|ji` ->
                        // `shou|jia`) is only a guess and must stay below the exact readings.
                        let penalty_q8 = if exact.is_none() || forced_completion {
                            TRAILING_PREFIX_PENALTY_Q8
                        } else {
                            SPECULATIVE_EXTENSION_PENALTY_Q8
                        };
                        edges.push(SyllableEdge {
                            start: i as u16,
                            end: n as u16,
                            syllable: syl,
                            match_kind: MatchKind::Prefix,
                            penalty_q8,
                        });
                    }
                }
            }
        }
    }

    if enable_typo {
        let strict_reachable = compute_strict_reachable(bytes, edges);

        if !can_reach_end_without_typo(bytes, edges) {
            // Tier 1: Input cannot reach the end even with Prefix completions.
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
        } else if !strict_reachable[n] {
            // Tier 2: Reachable only via trailing Prefix (`jiancah` -> `jian|ca|h`).
            // Allow same-length high-precision corrections on the tail token without deletion/omission.
            let start_min = n.saturating_sub(6);
            for start in start_min..n {
                if !strict_reachable[start] || spanned_by_exact[start] || bytes[start] == b'\'' {
                    continue;
                }
                let slice = &bytes[start..n];
                if slice.len() < 2 || slice.contains(&b'\'') {
                    continue;
                }
                if let Ok(token) = std::str::from_utf8(slice) {
                    for (syl, penalty_q8) in prefix_tail_typo_candidates(token) {
                        edges.push(SyllableEdge {
                            start: start as u16,
                            end: n as u16,
                            syllable: syl,
                            match_kind: MatchKind::Typo,
                            penalty_q8,
                        });
                    }
                }
            }
        } else if n >= 4 && !whole_is_syllable {
            // Tier 3: Pure Exact/Fuzzy reachable multi-syllable input.
            // Tier 3a: Always-on adjacent transposition for non-syllable spans (`ming|tina` -> `tian`).
            for start in 0..n {
                if !strict_reachable[start] || spanned_by_exact[start] || bytes[start] == b'\'' {
                    continue;
                }
                let max_len = (n - start).min(6);
                for len in 3..=max_len {
                    let end = start + len;
                    let slice = &bytes[start..end];
                    if slice.contains(&b'\'') {
                        break;
                    }
                    if end != n && (!strict_reachable[end] || spanned_by_exact[end]) {
                        continue;
                    }
                    if let Ok(token) = std::str::from_utf8(slice) {
                        for (syl, penalty_q8) in
                            transposition_typo_candidates(token, ALWAYSON_NON_SYLLABLE_SWAP_PENALTY_Q8)
                        {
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

            // Tier 3b: Always-on vowel-swap pairs on valid syllables (`zhong|gou` -> `zhong|guo`).
            if n >= 5 {
                let mut swap_edges = Vec::new();
                for e in edges.iter() {
                    if e.match_kind == MatchKind::Exact
                        && (e.end - e.start) >= 3
                        && !(e.start == 0 && e.end as usize == n)
                        && strict_reachable[e.start as usize]
                    {
                        for &swapped in valid_syllable_transpositions(e.syllable) {
                            swap_edges.push(SyllableEdge {
                                start: e.start,
                                end: e.end,
                                syllable: swapped,
                                match_kind: MatchKind::Typo,
                                penalty_q8: ALWAYSON_VALID_SYLLABLE_SWAP_PENALTY_Q8,
                            });
                        }
                    }
                }
                edges.extend(swap_edges);
            }
        }
    }
}

fn compute_strict_reachable(bytes: &[u8], edges: &[SyllableEdge]) -> Vec<bool> {
    let n = bytes.len();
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
            if e.start as usize == i && matches!(e.match_kind, MatchKind::Exact | MatchKind::Fuzzy) {
                reachable[e.end as usize] = true;
            }
        }
    }
    reachable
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
        if bytes[i] == b'\'' {
            continue;
        }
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

    let apostrophes: Vec<usize> = bytes
        .iter()
        .enumerate()
        .filter_map(|(idx, &b)| (b == b'\'').then_some(idx))
        .collect();

    // Compute positions reachable from 0 via Exact edges (skipping `'`).
    let mut exact_reachable = vec![false; n + 1];
    exact_reachable[0] = true;
    edges.sort_by_key(|e| (e.start, e.end, e.syllable.0, e.penalty_q8));
    let mut edge_idx = 0usize;
    for pos in 0..n {
        if exact_reachable[pos] && bytes[pos] == b'\'' {
            exact_reachable[pos + 1] = true;
        }
        while edge_idx < edges.len() && (edges[edge_idx].start as usize) < pos {
            edge_idx += 1;
        }
        while edge_idx < edges.len() && (edges[edge_idx].start as usize) == pos {
            let e = &edges[edge_idx];
            if exact_reachable[pos] && e.match_kind == MatchKind::Exact && e.penalty_q8 == 0 {
                exact_reachable[e.end as usize] = true;
            }
            edge_idx += 1;
        }
    }

    // Trailing prefix completion for T9:
    // 1) Single-digit input (`"6"` -> m/n/o, `"4"` -> g/h): expand initial letters into Prefix edges
    //    so single taps always surface high-frequency characters rather than an empty bar.
    // 2) Multi-digit unfinished tails (`"94"` -> zh*, `"9466"` -> zhon -> zhong): expand valid
    //    non-exact 2..=5 digit prefixes starting from exact-reachable boundaries.
    if n == 1 && bytes[0] != b'\'' {
        for &ch in t9_digit_letters(bytes[0]) {
            if matches!(ch, b'i' | b'u' | b'v') {
                continue;
            }
            let buf = [ch];
            if let Ok(s) = std::str::from_utf8(&buf) {
                let exact = lookup_syllable(s);
                for syl in prefixes_of(s) {
                    if Some(syl) == exact {
                        continue;
                    }
                    edges.push(SyllableEdge {
                        start: 0,
                        end: 1,
                        syllable: syl,
                        match_kind: MatchKind::Prefix,
                        penalty_q8: TRAILING_PREFIX_PENALTY_Q8,
                    });
                }
            }
        }
    } else if n >= 2 {
        let start_min = n.saturating_sub(5);
        for i in start_min..n {
            if !exact_reachable[i] || bytes[i] == b'\'' {
                continue;
            }
            let tail = &bytes[i..n];
            if tail.len() < 2 || tail.contains(&b'\'') {
                continue;
            }
            // If this span `i..n` already has at least one complete exact syllable (e.g. `746` ->
            // `pin`/`qin`), unfinished prefixes on the same span (`sho` -> `shou`, `qio` -> `qiong`)
            // remain available for the T9 left rail but must not outrank exact syllables.
            let has_exact_on_span = edges.iter().any(|e| {
                e.match_kind == MatchKind::Exact
                    && e.penalty_q8 == 0
                    && e.start as usize == i
                    && e.end as usize == n
            });
            let prefix_penalty = if has_exact_on_span {
                T9_COMPETING_PREFIX_PENALTY_Q8
            } else {
                TRAILING_PREFIX_PENALTY_Q8
            };
            let mut buf = [0u8; 6];
            t9_prefix_dfs(bytes, i, 0, tail.len(), prefix_penalty, &mut buf, &mut edges);
        }

        // If no multi-digit syllable starts at offset 0 (e.g. mixed initial + full pinyin like
        // `4`+`945464` (`h`+`yijing`), or a typo/super-abbrev like `4945464` / `7777`), expand the
        // first digit's initials as 0..1 Prefix edges so Viterbi and single-char fallback never
        // stall with an empty candidate bar.
        let has_multi_digit_start_zero = edges.iter().any(|e| e.start == 0 && e.end >= 2);
        if !has_multi_digit_start_zero && bytes[0] != b'\'' {
            for &ch in t9_digit_letters(bytes[0]) {
                if matches!(ch, b'i' | b'u' | b'v') {
                    continue;
                }
                let buf = [ch];
                if let Ok(s) = std::str::from_utf8(&buf) {
                    let exact = lookup_syllable(s);
                    for syl in prefixes_of(s) {
                        if Some(syl) == exact {
                            continue;
                        }
                        edges.push(SyllableEdge {
                            start: 0,
                            end: 1,
                            syllable: syl,
                            match_kind: MatchKind::Prefix,
                            penalty_q8: TRAILING_PREFIX_PENALTY_Q8,
                        });
                    }
                }
            }
        }
    }

    edges.sort_by_key(|e| (e.start, e.end, e.syllable.0, e.penalty_q8));
    edges.dedup_by_key(|e| (e.start, e.end, e.syllable.0));

    SyllableLattice {
        raw_len: n,
        clean_chars: digits.to_string(),
        edges,
        abbrev_edges,
        apostrophes,
        vowel_hiatus_positions: Vec::new(),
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
            if !(matches!(s, "m" | "n" | "ng") && digits.len() > 2) {
                if let Some(syl) = lookup_syllable(s) {
                    let exact_penalty = if depth == 1
                        && start > 0
                        && digits[start - 1] != b'\''
                        && matches!(s, "a" | "o" | "e")
                    {
                        T9_UNAPOSTROPHED_SINGLE_VOWEL_PENALTY_Q8
                    } else {
                        0
                    };
                    edges.push(SyllableEdge {
                        start: start as u16,
                        end: (start + depth) as u16,
                        syllable: syl,
                        match_kind: MatchKind::Exact,
                        penalty_q8: exact_penalty,
                    });
                    for fz in expand_syllable_with_fuzzy(syl, fuzzy) {
                        edges.push(SyllableEdge {
                            start: start as u16,
                            end: (start + depth) as u16,
                            syllable: fz,
                            match_kind: MatchKind::Fuzzy,
                            penalty_q8: 160i16.saturating_add(exact_penalty),
                        });
                    }
                }
            }
        }
    }
    if depth == max_len {
        return;
    }
    let next_digit = digits[start + depth];
    if next_digit == b'\'' {
        return;
    }
    for &ch in t9_digit_letters(next_digit) {
        buf[depth] = ch;
        t9_dfs(digits, start, depth + 1, max_len, buf, fuzzy, edges);
    }
}

fn t9_prefix_dfs(
    digits: &[u8],
    start: usize,
    depth: usize,
    target_len: usize,
    prefix_penalty: i16,
    buf: &mut [u8; 6],
    edges: &mut Vec<SyllableEdge>,
) {
    if depth >= 1 {
        if let Ok(s) = std::str::from_utf8(&buf[..depth]) {
            let candidates = prefixes_of(s);
            if candidates.is_empty() {
                return;
            }
            if depth == target_len {
                // Only complete tails that are not already exact syllables (`zh`, `zhon`, `zho`),
                // so already-valid syllables like `ni`/`mi` are not speculatively extended.
                if lookup_syllable(s).is_none() {
                    for syl in candidates {
                        edges.push(SyllableEdge {
                            start: start as u16,
                            end: (start + depth) as u16,
                            syllable: syl,
                            match_kind: MatchKind::Prefix,
                            penalty_q8: prefix_penalty,
                        });
                    }
                }
                return;
            }
        }
    }
    if depth == target_len {
        return;
    }
    for &ch in t9_digit_letters(digits[start + depth]) {
        buf[depth] = ch;
        t9_prefix_dfs(
            digits,
            start,
            depth + 1,
            target_len,
            prefix_penalty,
            buf,
            edges,
        );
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

    /// `gang` is a complete syllable: reading it as `gan` + a guessed `g` produced confident
    /// two-character "words" (`干干`, `干光`) that buried `刚` once `干` was typed often.
    #[test]
    fn whole_syllable_input_does_not_guess_a_tail_syllable() {
        let lat = build_syllable_dag("gang", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(lat.edges.iter().any(|e| e.start == 0 && e.end == 4));
        assert!(
            lat.edges
                .iter()
                .all(|e| !(e.match_kind == MatchKind::Prefix && e.start > 0)),
            "unexpected tail guesses: {:?}",
            lat.edges
                .iter()
                .filter(|e| e.match_kind == MatchKind::Prefix)
                .collect::<Vec<_>>()
        );

        // Input that cannot be a syllable still guesses its unfinished tail (`zhongg` -> `guo`).
        let lat = build_syllable_dag("zhongg", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(lat
            .edges
            .iter()
            .any(|e| e.match_kind == MatchKind::Prefix && e.start == 5 && e.end == 6));
    }

    #[test]
    fn trailing_complete_syllable_in_phrase_is_not_bisected_by_prefix_edge() {
        // Multi-syllable inputs ending with a complete reachable syllable (`jinrong|gang`,
        // `yige|fang`, `yige|jin`) must not bisect that tail syllable with a trailing Prefix edge.
        for (raw, bad_start) in [("jinronggang", 10u16), ("yigefang", 7u16), ("yigejin", 6u16)] {
            let lat = build_syllable_dag(raw, PinyinSchema::FullPinyin, FuzzyFlags::empty());
            assert!(
                !lat.edges
                    .iter()
                    .any(|e| e.match_kind == MatchKind::Prefix && e.start == bad_start),
                "unexpected bisecting Prefix edge at {bad_start} in `{raw}`: {:?}",
                lat.edges
                    .iter()
                    .filter(|e| e.match_kind == MatchKind::Prefix)
                    .collect::<Vec<_>>()
            );
        }

        // Explicit apostrophe (`jinronggan'g`) still allows trailing prefix completion.
        let lat_apos =
            build_syllable_dag("jinronggan'g", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(lat_apos.edges.iter().any(|e| {
            e.match_kind == MatchKind::Prefix
                && e.start == 11
                && e.end == 12
                && e.syllable.text() == "guo"
        }));

        // Genuine unfinished tails & vowel-hiatus `-uang`/`-iang` stems (`quang` -> `quan|g`,
        // `yuang` -> `yuan|g`, `tiang` -> `tian|g`, etc.) keep their trailing Prefix completions.
        for (raw, expected_start, expected_syl) in [
            ("jinronggangg", 11u16, "gan"),
            ("yigefanga", 7u16, "gan"),
            ("quang", 4u16, "guo"),
            ("yuang", 4u16, "gong"),
            ("tuang", 4u16, "gou"),
            ("xuang", 4u16, "gou"),
            ("diang", 4u16, "gong"),
            ("tiang", 4u16, "gong"),
        ] {
            let lat = build_syllable_dag(raw, PinyinSchema::FullPinyin, FuzzyFlags::empty());
            assert!(
                lat.edges.iter().any(|e| {
                    e.match_kind == MatchKind::Prefix
                        && e.start == expected_start
                        && e.syllable.text() == expected_syl
                }),
                "expected Prefix `{expected_syl}` at {expected_start} in `{raw}`"
            );
        }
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

    #[test]
    fn dag_completes_nasal_tail_instead_of_typo_correcting_it() {
        // `gongn` is `gong` + an unfinished `neng`, not a typo of `gong`.
        let lat = build_syllable_dag("gongn", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(!lat.edges.iter().any(|e| e.match_kind == MatchKind::Typo));
        assert!(lat
            .edges
            .iter()
            .any(|e| e.start == 4
                && e.end == 5
                && e.syllable.text() == "neng"
                && e.match_kind == MatchKind::Prefix));

        // A doubled nasal is a stuck key, not an unfinished syllable: `enn` still typo-recovers.
        let lat_enn = build_syllable_dag("enn", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(lat_enn
            .edges
            .iter()
            .any(|e| e.match_kind == MatchKind::Typo));
        assert!(!lat_enn
            .edges
            .iter()
            .any(|e| e.match_kind == MatchKind::Prefix));
    }

    #[test]
    fn dag_extends_a_trailing_syllable_only_mid_input() {
        // `gong|ne` may still become `gong|neng`.
        let lat = build_syllable_dag("gongne", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(lat
            .edges
            .iter()
            .any(|e| e.start == 4
                && e.end == 6
                && e.syllable.text() == "neng"
                && e.match_kind == MatchKind::Prefix));

        // A whole-input syllable is never silently extended (`ji` must not offer `jian`).
        let lat_ji = build_syllable_dag("ji", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(!lat_ji
            .edges
            .iter()
            .any(|e| e.syllable.text() == "jian" && e.match_kind == MatchKind::Prefix));

        // A one-letter tail after another syllable stays untouched (`nv|e` must not grow into `er`).
        let lat_nve = build_syllable_dag("nve", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(!lat_nve
            .edges
            .iter()
            .any(|e| e.match_kind == MatchKind::Prefix));
    }

    #[test]
    fn dag_penalizes_unapostrophed_vowel_hiatus_splits() {
        let lat = build_syllable_dag("xian", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        let xian = lat
            .edges
            .iter()
            .find(|e| e.start == 0 && e.end == 4 && e.syllable.text() == "xian")
            .unwrap();
        let an = lat
            .edges
            .iter()
            .find(|e| e.start == 2 && e.end == 4 && e.syllable.text() == "an")
            .unwrap();
        assert_eq!(xian.penalty_q8, 0);
        assert!(an.penalty_q8 >= VOWEL_HIATUS_PENALTY_Q8);

        let lat_split = build_syllable_dag("xi'an", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        let an_split = lat_split
            .edges
            .iter()
            .find(|e| e.start == 3 && e.end == 5 && e.syllable.text() == "an")
            .unwrap();
        assert_eq!(an_split.penalty_q8, 0);
        assert!(!lat_split.is_vowel_hiatus(3));

        // `quanzhuan` marks both `qu|an` (offset 2) and `zhu|an` (offset 7) as vowel hiatuses,
        // and flags `zhuan -> zhuang` as a speculative prefix (unlike unfinished `quang -> guo`).
        let lat_qz =
            build_syllable_dag("quanzhuan", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(lat_qz.is_vowel_hiatus(2));
        assert!(lat_qz.is_vowel_hiatus(7));
        let zhuang_ext = lat_qz
            .edges
            .iter()
            .find(|e| e.start == 4 && e.end == 9 && e.syllable.text() == "zhuang")
            .expect("expected speculative zhuang extension on quanzhuan");
        assert!(zhuang_ext.is_speculative_prefix());

        let lat_qu_az =
            build_syllable_dag("qu'anzhuang", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(!lat_qu_az.is_vowel_hiatus(3));

        let lat_quang = build_syllable_dag("quang", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        let guo_tail = lat_quang
            .edges
            .iter()
            .find(|e| e.start == 4 && e.end == 5 && e.syllable.text() == "guo")
            .expect("expected unfinished-tail guo completion on quang");
        assert!(!guo_tail.is_speculative_prefix());
    }

    #[test]
    fn property_random_canonical_syllable_concatenations_retain_covering_path() {
        use crate::syllable::{all_syllables, Final};

        let table: Vec<_> = all_syllables()
            .iter()
            .filter(|s| s.final_part != Final::Special)
            .collect();
        let mut seed: u64 = 0x9E37_79B9_7F4A_7C15;
        let mut next_u64 = || -> u64 {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            seed
        };

        for _case in 0..5_000 {
            let count = ((next_u64() % 8) + 1) as usize;
            let mut raw = String::new();
            for _ in 0..count {
                let syl = &table[(next_u64() as usize) % table.len()];
                raw.push_str(syl.text);
            }
            let lat = build_syllable_dag(&raw, PinyinSchema::FullPinyin, FuzzyFlags::empty());
            let target = lat.clean_chars.len();
            let mut reachable = vec![false; target + 1];
            reachable[0] = true;
            for pos in 0..target {
                if !reachable[pos] {
                    continue;
                }
                for edge in lat.edges_from(pos) {
                    let end = edge.end as usize;
                    if end <= target {
                        reachable[end] = true;
                    }
                }
            }
            assert!(
                reachable[target],
                "concatenated canonical syllables {:?} lost full covering path in DAG",
                raw
            );
        }
    }

    #[test]
    fn apostrophe_forces_boundary_across_ambiguous_vowels() {
        for raw in ["ping'an", "xi'an", "tian'e", "hai'ou"] {
            let lat = build_syllable_dag(raw, PinyinSchema::FullPinyin, FuzzyFlags::empty());
            assert!(!lat.edges.is_empty(), "expected edges for {raw}");
            assert!(
                !lat.edges.iter().any(|e| raw[e.start as usize..e.end as usize].contains('\'')),
                "edge unexpectedly crossed explicit apostrophe in {raw}"
            );
        }
    }

    #[test]
    fn shuangpin_dag_builds_pairs_and_formats_apostrophe_cleanly() {
        let lat = build_syllable_dag("vsgo", PinyinSchema::Xiaohe, FuzzyFlags::empty());
        assert!(lat
            .edges
            .iter()
            .any(|e| e.start == 0 && e.end == 2 && e.syllable.text() == "zhong"));
        assert!(lat
            .edges
            .iter()
            .any(|e| e.start == 2 && e.end == 4 && e.syllable.text() == "guo"));
    }

    #[test]
    fn t9_digits_decode_multi_syllable_and_ignore_zero_one() {
        assert!(t9_digit_letters(b'0').is_empty());
        assert!(t9_digit_letters(b'1').is_empty());
        assert_eq!(t9_digit_letters(b'9'), b"wxyz");

        let lat = t9_digits_to_dag("0164", FuzzyFlags::empty());
        assert!(!lat.edges_from(2).collect::<Vec<_>>().is_empty());

        let split = t9_digits_to_dag("94'26", FuzzyFlags::empty());
        assert_eq!(split.apostrophes, vec![2]);
        assert!(split
            .edges
            .iter()
            .any(|e| e.start == 0 && e.end == 2 && e.syllable.text() == "xi"));
        assert!(split
            .edges
            .iter()
            .any(|e| e.start == 3 && e.end == 5 && e.syllable.text() == "an"));
        assert!(!split
            .edges
            .iter()
            .any(|e| e.syllable.text() == "xian"));
    }

    #[test]
    fn t9_competing_prefix_is_marked_speculative_when_exact_span_exists() {
        let lat = t9_digits_to_dag("746", FuzzyFlags::empty());
        assert!(lat
            .edges
            .iter()
            .any(|e| e.start == 0 && e.end == 3 && e.syllable.text() == "pin" && e.match_kind == MatchKind::Exact));
        let shou_edge = lat
            .edges
            .iter()
            .find(|e| e.start == 0 && e.end == 3 && e.syllable.text() == "shou")
            .expect("expected sho->shou prefix edge for T9 left rail");
        assert_eq!(shou_edge.match_kind, MatchKind::Prefix);
        assert!(
            shou_edge.is_speculative_prefix(),
            "competing T9 prefix sho->shou must be marked speculative so pin/qin rank first"
        );

        // Unfinished span with no exact 0..4 syllable (`9466` -> `zhon` -> `zhong`) remains non-speculative.
        let lat_zhon = t9_digits_to_dag("9466", FuzzyFlags::empty());
        let zhong_edge = lat_zhon
            .edges
            .iter()
            .find(|e| e.start == 0 && e.end == 4 && e.syllable.text() == "zhong")
            .expect("expected zhon->zhong prefix edge");
        assert!(!zhong_edge.is_speculative_prefix());
    }

    #[test]
    fn leading_and_consecutive_apostrophes_are_safe() {
        let lat = build_syllable_dag("''ni''hao''", PinyinSchema::FullPinyin, FuzzyFlags::empty());
        assert!(lat.edges.iter().any(|e| e.syllable.text() == "ni"));
        assert!(lat.edges.iter().any(|e| e.syllable.text() == "hao"));
    }

    #[test]
    fn tiered_typo_dag_recovers_prefix_masked_and_alwayson_swaps_respecting_flag() {
        // Tier 2: Prefix-masked tails generate Typo edges alongside Prefix edges.
        let prefix_masked = [
            ("jiancah", "cha", 4, 7),
            ("jianseh", "she", 4, 7),
            ("kaisih", "shi", 3, 6),
            ("xihuam", "huan", 2, 6),
        ];
        for (raw, expected_syl, start, end) in prefix_masked {
            let lat = build_syllable_dag(raw, PinyinSchema::FullPinyin, FuzzyFlags::empty());
            assert!(
                lat.edges.iter().any(|e| {
                    e.start == start
                        && e.end == end
                        && e.syllable.text() == expected_syl
                        && e.match_kind == MatchKind::Typo
                }),
                "expected Tier 2 Typo edge {expected_syl} ({start}..{end}) for `{raw}`"
            );
            assert!(
                lat.edges.iter().any(|e| e.match_kind == MatchKind::Prefix),
                "expected Prefix edge to remain present for `{raw}`"
            );
        }

        // Tier 3a: Always-on non-syllable adjacent transpositions on exact-reachable inputs.
        let non_syl_swaps = [
            ("mingtina", "tian", 4, 8),
            ("xianzia", "zai", 4, 7),
            ("pengyuo", "you", 4, 7),
            ("shijina", "jian", 3, 7),
        ];
        for (raw, expected_syl, start, end) in non_syl_swaps {
            let lat = build_syllable_dag(raw, PinyinSchema::FullPinyin, FuzzyFlags::empty());
            assert!(
                lat.edges.iter().any(|e| {
                    e.start == start
                        && e.end == end
                        && e.syllable.text() == expected_syl
                        && e.match_kind == MatchKind::Typo
                        && e.penalty_q8 == ALWAYSON_NON_SYLLABLE_SWAP_PENALTY_Q8
                }),
                "expected Tier 3a Typo edge {expected_syl} ({start}..{end}) for `{raw}`"
            );
        }

        // Tier 3b: Always-on valid-syllable vowel swaps on multi-syllable inputs.
        let valid_swaps = [("zhonggou", "guo", 5, 8), ("gongzou", "zuo", 4, 7)];
        for (raw, expected_syl, start, end) in valid_swaps {
            let lat = build_syllable_dag(raw, PinyinSchema::FullPinyin, FuzzyFlags::empty());
            assert!(
                lat.edges.iter().any(|e| {
                    e.start == start
                        && e.end == end
                        && e.syllable.text() == expected_syl
                        && e.match_kind == MatchKind::Typo
                        && e.penalty_q8 == ALWAYSON_VALID_SYLLABLE_SWAP_PENALTY_Q8
                }),
                "expected Tier 3b Typo edge {expected_syl} ({start}..{end}) for `{raw}`"
            );
        }

        // Whole single-syllable inputs never receive Tier 3 typo edges.
        for single in ["gou", "xian"] {
            let lat = build_syllable_dag(single, PinyinSchema::FullPinyin, FuzzyFlags::empty());
            assert!(
                !lat.edges.iter().any(|e| e.match_kind == MatchKind::Typo),
                "unexpected Typo edge on whole syllable `{single}`"
            );
        }

        // `enable_typo = false` suppresses all Tier 1/2/3 Typo edges.
        for raw in ["ygno", "jiancah", "mingtina", "zhonggou"] {
            let lat = build_syllable_dag_with_options(
                raw,
                PinyinSchema::FullPinyin,
                FuzzyFlags::empty(),
                false,
            );
            assert!(
                !lat.edges.iter().any(|e| e.match_kind == MatchKind::Typo),
                "expected zero Typo edges when enable_typo=false on `{raw}`"
            );
        }
    }
}

use std::collections::HashMap;
use std::sync::OnceLock;

use crate::syllable::{all_syllables, lookup_syllable, syllable_info, SyllableId};

struct TypoIndex {
    /// Sorted ASCII bytes (padded with 0 for len < 6) mapped to syllables of that multiset.
    by_sorted: HashMap<(u8, [u8; 6]), Vec<SyllableId>>,
    /// 1-char omissions (`skip >= 1`) for syllables of len 4..=6 indexed by `(omitted_len, bytes)`.
    by_omission: HashMap<(u8, [u8; 5]), Vec<SyllableId>>,
    /// Valid Mandarin syllables formed by swapping two adjacent interior/final vowels (e.g. `gou` <-> `guo`).
    valid_vowel_swaps: Vec<Vec<SyllableId>>,
}

static TYPO_INDEX: OnceLock<TypoIndex> = OnceLock::new();

#[inline]
fn is_ascii_vowel(b: u8) -> bool {
    matches!(b, b'a' | b'e' | b'i' | b'o' | b'u')
}

fn typo_index() -> &'static TypoIndex {
    TYPO_INDEX.get_or_init(|| {
        let mut by_sorted: HashMap<(u8, [u8; 6]), Vec<SyllableId>> = HashMap::new();
        let mut by_omission: HashMap<(u8, [u8; 5]), Vec<SyllableId>> = HashMap::new();
        let max_id = all_syllables()
            .iter()
            .map(|info| info.id.0 as usize)
            .max()
            .unwrap_or(0);
        let mut valid_vowel_swaps = vec![Vec::new(); max_id + 1];
        let mut buf = [0u8; 6];

        for info in all_syllables() {
            let bytes = info.text.as_bytes();
            let len = bytes.len();
            if (3..=6).contains(&len) && is_target_syllable_allowed(info.text) {
                for k in 1..(len - 1) {
                    if bytes[k] != bytes[k + 1]
                        && is_ascii_vowel(bytes[k])
                        && is_ascii_vowel(bytes[k + 1])
                    {
                        buf[..len].copy_from_slice(bytes);
                        buf.swap(k, k + 1);
                        if let Ok(cand) = std::str::from_utf8(&buf[..len]) {
                            if let Some(other) = lookup_syllable(cand) {
                                if other != info.id && is_target_syllable_allowed(other.text()) {
                                    let slot = &mut valid_vowel_swaps[info.id.0 as usize];
                                    if !slot.contains(&other) {
                                        slot.push(other);
                                    }
                                }
                            }
                        }
                    }
                }
            }

            if !(3..=6).contains(&len) || matches!(info.text, "hng") {
                continue;
            }
            let mut key = [0u8; 6];
            key[..len].copy_from_slice(bytes);
            key[..len].sort_unstable();
            by_sorted.entry((len as u8, key)).or_default().push(info.id);

            if (4..=6).contains(&len) {
                for skip in 1..len {
                    let mut okey = [0u8; 5];
                    let mut out = 0usize;
                    for (idx, &b) in bytes.iter().enumerate() {
                        if idx != skip {
                            okey[out] = b;
                            out += 1;
                        }
                    }
                    by_omission
                        .entry((out as u8, okey))
                        .or_default()
                        .push(info.id);
                }
            }
        }
        TypoIndex {
            by_sorted,
            by_omission,
            valid_vowel_swaps,
        }
    })
}

#[inline]
fn is_target_syllable_allowed(text: &str) -> bool {
    text.len() >= 2 && !matches!(text, "ng" | "hm" | "hng")
}

fn push_candidate(best: &mut Vec<(SyllableId, i16)>, id: SyllableId, penalty: i16) {
    // `all_syllables()` is the INVALID-free view (index 0 == id 1); look ids up through
    // `syllable_info` so id 418 (`wu`) does not index past the end.
    let Some(info) = syllable_info(id) else {
        return;
    };
    if !is_target_syllable_allowed(info.text) {
        return;
    }
    if let Some(existing) = best.iter_mut().find(|(eid, _)| *eid == id) {
        if penalty < existing.1 {
            existing.1 = penalty;
        }
    } else {
        best.push((id, penalty));
    }
}

#[inline]
fn qwerty_neighbors(b: u8) -> &'static [u8] {
    match b {
        b'q' => b"was",
        b'w' => b"qeasd",
        b'e' => b"wrsdf",
        b'r' => b"etdfg",
        b't' => b"ryfgh",
        b'y' => b"tughj",
        b'u' => b"yihjk",
        b'i' => b"uojkl",
        b'o' => b"ipkl",
        b'p' => b"ol",
        b'a' => b"qwszx",
        b's' => b"qweadzxc",
        b'd' => b"wersfxcv",
        b'f' => b"ertdgcvb",
        b'g' => b"rtyfhvbn",
        b'h' => b"tyugjbnm",
        b'j' => b"yuihknm",
        b'k' => b"uiojlm",
        b'l' => b"iopk",
        b'z' => b"asx",
        b'x' => b"asdzc",
        b'c' => b"sdfxv",
        b'v' => b"dfgcb",
        b'b' => b"fghvn",
        b'n' => b"ghjbm",
        b'm' => b"hjkn",
        _ => b"",
    }
}

#[inline]
fn is_qwerty_neighbor(a: u8, b: u8) -> bool {
    qwerty_neighbors(a).contains(&b)
}

/// Find plausible Mandarin syllable corrections for a mistyped lowercase ASCII token.
/// Returns pairs of `(SyllableId, penalty_q8)` sorted by ascending penalty.
pub fn typo_candidates(token: &str) -> Vec<(SyllableId, i16)> {
    let bytes = token.as_bytes();
    let len = bytes.len();
    if !(2..=7).contains(&len) || !bytes.iter().all(|b| b.is_ascii_lowercase()) {
        return Vec::new();
    }
    if lookup_syllable(token).is_some() {
        return Vec::new();
    }

    let index = typo_index();
    let mut best: Vec<(SyllableId, i16)> = Vec::new();
    let mut buf = [0u8; 8];
    let has_vowel = bytes
        .iter()
        .any(|b| matches!(b, b'a' | b'e' | b'i' | b'o' | b'u' | b'v'));

    if has_vowel {
        // 1. Adjacent transposition (e.g. `zhogn` -> `zhong`, `in` -> `ni`)
        if len <= 6 {
            for k in 0..(len - 1) {
                if bytes[k] == bytes[k + 1] {
                    continue;
                }
                buf[..len].copy_from_slice(bytes);
                buf.swap(k, k + 1);
                if let Ok(cand) = std::str::from_utf8(&buf[..len]) {
                    if let Some(id) = lookup_syllable(cand) {
                        let penalty = if len == 2 { 680 } else { 520 };
                        push_candidate(&mut best, id, penalty);
                    }
                }
            }
        }

        // 2. Extra / doubled letter deletion (e.g. `yoong` -> `yong`, `yopng` -> `yong`)
        if (3..=7).contains(&len) {
            for skip in 0..len {
                let mut out = 0usize;
                for (idx, &ch) in bytes.iter().enumerate() {
                    if idx != skip {
                        buf[out] = ch;
                        out += 1;
                    }
                }
                if let Ok(cand) = std::str::from_utf8(&buf[..out]) {
                    if let Some(id) = lookup_syllable(cand) {
                        let is_doubled = (skip > 0 && bytes[skip] == bytes[skip - 1])
                            || (skip + 1 < len && bytes[skip] == bytes[skip + 1]);
                        let is_adj_extra = (skip > 0
                            && is_qwerty_neighbor(bytes[skip], bytes[skip - 1]))
                            || (skip + 1 < len
                                && is_qwerty_neighbor(bytes[skip], bytes[skip + 1]));
                        let penalty = if is_doubled {
                            480
                        } else if is_adj_extra {
                            620
                        } else if len >= 4 && skip > 0 {
                            820
                        } else {
                            continue;
                        };
                        push_candidate(&mut best, id, penalty);
                    }
                }
            }
        }

        // 3. QWERTY adjacent-key 1-char substitution (e.g. `hso` -> `hao`)
        if len <= 6 {
            buf[..len].copy_from_slice(bytes);
            for k in 0..len {
                let orig = bytes[k];
                for &nb in qwerty_neighbors(orig) {
                    buf[k] = nb;
                    if let Ok(cand) = std::str::from_utf8(&buf[..len]) {
                        if let Some(id) = lookup_syllable(cand) {
                            let penalty = if len == 2 {
                                900
                            } else if k > 0 {
                                600
                            } else {
                                740
                            };
                            push_candidate(&mut best, id, penalty);
                        }
                    }
                }
                buf[k] = orig;
            }
        }

        // 4. Non-adjacent permutation / multiset anagram (e.g. `ygno` -> `yong`)
        if (3..=6).contains(&len) {
            let mut sorted = [0u8; 6];
            sorted[..len].copy_from_slice(bytes);
            sorted[..len].sort_unstable();
            if let Some(cands) = index.by_sorted.get(&(len as u8, sorted)) {
                for &id in cands {
                    let syl_bytes = id.text().as_bytes();
                    if syl_bytes == bytes {
                        continue;
                    }
                    let same_first = syl_bytes[0] == bytes[0];
                    let penalty = if same_first {
                        640
                    } else if len >= 4 {
                        760
                    } else {
                        840
                    };
                    push_candidate(&mut best, id, penalty);
                }
            }
        }
    }

    // 5. Missing interior or final letter (O(1) preindexed lookup, e.g. `zhng` -> `zhong`/`zhang`)
    if (3..=5).contains(&len) {
        let mut okey = [0u8; 5];
        okey[..len].copy_from_slice(bytes);
        if let Some(cands) = index.by_omission.get(&(len as u8, okey)) {
            for &id in cands {
                push_candidate(&mut best, id, 720);
            }
        }
    }

    best.sort_by_key(|&(id, pen)| (pen, id.0));
    best.truncate(8);
    best
}

#[inline]
fn has_pinyin_vowel(bytes: &[u8]) -> bool {
    bytes
        .iter()
        .any(|b| matches!(b, b'a' | b'e' | b'i' | b'o' | b'u' | b'v'))
}

/// Return valid Mandarin syllables produced by swapping two adjacent interior/final vowels
/// of `syl` (e.g. `gou` <-> `guo`, `zou` <-> `zuo`, `lai` <-> `lia`).
pub fn valid_syllable_transpositions(syl: SyllableId) -> &'static [SyllableId] {
    typo_index()
        .valid_vowel_swaps
        .get(syl.0 as usize)
        .map(Vec::as_slice)
        .unwrap_or(&[])
}

/// Find valid Mandarin syllables produced by a single adjacent transposition of a non-syllable
/// lowercase ASCII token (`cah` -> `cha`, `tina` -> `tian`, `zia` -> `zai`, `em` -> `me`).
pub fn transposition_typo_candidates(token: &str, penalty_q8: i16) -> Vec<(SyllableId, i16)> {
    let bytes = token.as_bytes();
    let len = bytes.len();
    if !(2..=6).contains(&len)
        || !bytes.iter().all(|b| b.is_ascii_lowercase())
        || !has_pinyin_vowel(bytes)
        || lookup_syllable(token).is_some()
    {
        return Vec::new();
    }

    let mut best: Vec<(SyllableId, i16)> = Vec::new();
    let mut buf = [0u8; 6];
    for k in 0..(len - 1) {
        if bytes[k] == bytes[k + 1] {
            continue;
        }
        buf[..len].copy_from_slice(bytes);
        buf.swap(k, k + 1);
        if let Ok(cand) = std::str::from_utf8(&buf[..len]) {
            if let Some(id) = lookup_syllable(cand) {
                push_candidate(&mut best, id, penalty_q8);
            }
        }
    }
    best.sort_by_key(|&(id, pen)| (pen, id.0));
    best
}

/// Find high-precision same-length typo candidates for a tail token masked by a trailing `Prefix`
/// edge (e.g. `cah` -> `cha` in `jiancah`, `huam` -> `huan` in `xihuam`).
///
/// Deletion and omission rules are deliberately excluded so unfinished prefixes like `meiy` or
/// `gongn` are never rewritten backward.
pub fn prefix_tail_typo_candidates(token: &str) -> Vec<(SyllableId, i16)> {
    let bytes = token.as_bytes();
    let len = bytes.len();
    if !(2..=6).contains(&len)
        || !bytes.iter().all(|b| b.is_ascii_lowercase())
        || !has_pinyin_vowel(bytes)
        || lookup_syllable(token).is_some()
    {
        return Vec::new();
    }

    let index = typo_index();
    let mut best: Vec<(SyllableId, i16)> = Vec::new();
    let mut buf = [0u8; 6];

    // Rule A: Adjacent transposition (e.g. `cah` -> `cha`, `seh` -> `she`, `sih` -> `shi`, `em` -> `me`)
    for k in 0..(len - 1) {
        if bytes[k] == bytes[k + 1] {
            continue;
        }
        buf[..len].copy_from_slice(bytes);
        buf.swap(k, k + 1);
        if let Ok(cand) = std::str::from_utf8(&buf[..len]) {
            if let Some(id) = lookup_syllable(cand) {
                let penalty = if len == 2 { 680 } else { 520 };
                push_candidate(&mut best, id, penalty);
            }
        }
    }

    // Rule B: Non-initial QWERTY adjacent-key substitution (len 4..=6, e.g. `huam` -> `huan`)
    if (4..=6).contains(&len) {
        buf[..len].copy_from_slice(bytes);
        for k in 1..len {
            let orig = bytes[k];
            for &nb in qwerty_neighbors(orig) {
                buf[k] = nb;
                if let Ok(cand) = std::str::from_utf8(&buf[..len]) {
                    if let Some(id) = lookup_syllable(cand) {
                        push_candidate(&mut best, id, 620);
                    }
                }
            }
            buf[k] = orig;
        }
    }

    // Rule C: Same-first-letter multiset permutation (len 4..=6)
    if (4..=6).contains(&len) {
        let mut sorted = [0u8; 6];
        sorted[..len].copy_from_slice(bytes);
        sorted[..len].sort_unstable();
        if let Some(cands) = index.by_sorted.get(&(len as u8, sorted)) {
            for &id in cands {
                let syl_bytes = id.text().as_bytes();
                if syl_bytes != bytes && syl_bytes[0] == bytes[0] {
                    push_candidate(&mut best, id, 640);
                }
            }
        }
    }

    best.sort_by_key(|&(id, pen)| (pen, id.0));
    best.truncate(6);
    best
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resolves_non_adjacent_anagram_ygno_to_yong() {
        let cands = typo_candidates("ygno");
        let yong = lookup_syllable("yong").unwrap();
        assert!(
            cands.iter().any(|&(id, _)| id == yong),
            "expected yong in typo_candidates(ygno), got {:?}",
            cands
        );
        assert_eq!(cands[0].0, yong);
    }

    #[test]
    fn resolves_adjacent_swap_doubled_qwerty_and_omission() {
        let zhong = lookup_syllable("zhong").unwrap();
        assert_eq!(typo_candidates("zhogn")[0].0, zhong);

        let yong = lookup_syllable("yong").unwrap();
        assert_eq!(typo_candidates("yoong")[0].0, yong);

        let hao = lookup_syllable("hao").unwrap();
        assert_eq!(typo_candidates("hso")[0].0, hao);

        let zhng_cands = typo_candidates("zhng");
        let zhang = lookup_syllable("zhang").unwrap();
        assert!(zhng_cands
            .iter()
            .any(|&(id, _)| id == zhong || id == zhang));
    }

    #[test]
    fn exact_syllable_yields_no_typos() {
        assert!(typo_candidates("yong").is_empty());
        assert!(typo_candidates("mei").is_empty());
        assert!(typo_candidates("l").is_empty());
    }

    /// `wu` is the last row of the syllable table (id 418) while `all_syllables()` is 0-based,
    /// so correcting `wi` -> `wu` used to index one past the end and panic inside the IME
    /// (typing "window"/"wifi" then dropped the whole composition).
    #[test]
    fn corrects_wi_to_wu_without_indexing_past_the_table() {
        let wu = lookup_syllable("wu").unwrap();
        assert_eq!(wu.text(), "wu");
        assert_eq!(wu.0 as usize, all_syllables().len());
        assert!(typo_candidates("wi").iter().any(|&(id, _)| id == wu));
    }

    /// Exhaustive guard: every short lowercase token must stay in bounds and never panic.
    #[test]
    fn short_tokens_never_panic() {
        for a in b'a'..=b'z' {
            for b in b'a'..=b'z' {
                let _ = typo_candidates(&String::from_utf8(vec![a, b]).unwrap());
                for c in b'a'..=b'z' {
                    let _ = typo_candidates(&String::from_utf8(vec![a, b, c]).unwrap());
                }
            }
        }
    }

    #[test]
    fn transposition_candidates_recover_swaps_and_skip_exact_syllables() {
        let cha = lookup_syllable("cha").unwrap();
        let tian = lookup_syllable("tian").unwrap();
        let zai = lookup_syllable("zai").unwrap();
        let me = lookup_syllable("me").unwrap();

        assert_eq!(transposition_typo_candidates("cah", 980), vec![(cha, 980)]);
        assert_eq!(transposition_typo_candidates("tina", 980), vec![(tian, 980)]);
        assert_eq!(transposition_typo_candidates("zia", 980), vec![(zai, 980)]);
        assert_eq!(transposition_typo_candidates("em", 980), vec![(me, 980)]);

        assert!(transposition_typo_candidates("cha", 980).is_empty());
        assert!(transposition_typo_candidates("gou", 980).is_empty());
        assert!(transposition_typo_candidates("xian", 980).is_empty());
    }

    #[test]
    fn prefix_tail_typo_candidates_avoid_deleting_unfinished_prefixes() {
        let cha = lookup_syllable("cha").unwrap();
        let huan = lookup_syllable("huan").unwrap();
        let me = lookup_syllable("me").unwrap();

        assert!(prefix_tail_typo_candidates("cah").iter().any(|&(id, _)| id == cha));
        assert!(prefix_tail_typo_candidates("huam").iter().any(|&(id, _)| id == huan));
        assert!(prefix_tail_typo_candidates("em").iter().any(|&(id, _)| id == me));

        assert!(prefix_tail_typo_candidates("gongn").is_empty());
        assert!(prefix_tail_typo_candidates("meiy").is_empty());
        assert!(prefix_tail_typo_candidates("tam").is_empty());
    }

    #[test]
    fn valid_syllable_transpositions_cover_vowel_swap_pairs_only() {
        let pairs = [
            ("gou", "guo"),
            ("zou", "zuo"),
            ("shou", "shuo"),
            ("mei", "mie"),
            ("diu", "dui"),
            ("lai", "lia"),
        ];
        for (a, b) in pairs {
            let sa = lookup_syllable(a).unwrap();
            let sb = lookup_syllable(b).unwrap();
            assert!(
                valid_syllable_transpositions(sa).contains(&sb),
                "expected {b} in valid_syllable_transpositions({a})"
            );
            assert!(
                valid_syllable_transpositions(sb).contains(&sa),
                "expected {a} in valid_syllable_transpositions({b})"
            );
        }

        for non_swap in ["jian", "tian", "zhong"] {
            let syl = lookup_syllable(non_swap).unwrap();
            assert!(
                valid_syllable_transpositions(syl).is_empty(),
                "expected no vowel swaps for {non_swap}"
            );
        }
    }
}

use crate::config::{CharsetMode, EngineConfig};
use crate::macros::dynamic_macro_candidates;
use crate::v_mode::evaluate_v_mode;
use rustc_hash::{FxHashMap, FxHashSet};
use std::borrow::Cow;
use zhuo_dict::{hash_str, hash_two_word_ctx, DictEntryRef, SystemDict, UserLexicon};
use zhuo_pinyin::{
    build_syllable_dag_with_options, t9_digits_to_dag, MatchKind, SyllableEdge, SyllableId,
    SyllableLattice,
};

const BEAM_WIDTH: usize = 8;
const SEGMENT_PENALTY_Q8: i32 = 880;
const MULTI_CHAR_LEN_BONUS_Q8: i32 = 140;
const COVERAGE_WEIGHT_PER_BYTE: i32 = 2200;
const FULL_SPAN_BONUS_Q8: i32 = 9000;
const MAX_SYS_BIGRAM_Q8: i32 = 1750;
const MAX_BACKOFF_BIGRAM_Q8: i32 = 420;
const MAX_EOS_BIGRAM_Q8: i32 = 360;
const MAX_EDGE_SYLS: usize = 5;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CandidateSource {
    Sentence,
    UserPhrase,
    CustomPhrase,
    SystemPhrase,
    SingleChar,
    Abbrev,
    VMode,
    Macro,
    RawAscii,
}

#[derive(Debug, Clone)]
pub struct Candidate {
    pub text: String,
    pub comment: String,
    pub consumed_bytes: usize,
    pub syllables: Vec<SyllableId>,
    pub boundaries: Vec<(u16, u16)>,
    pub score: i32,
    pub source: CandidateSource,
    /// True when the syllables behind this candidate needed typo correction (`纠错`).
    pub has_typo: bool,
}

#[derive(Debug, Clone)]
pub struct DecodeOutput {
    pub candidates: Vec<Candidate>,
    pub best_boundaries: Vec<(u16, u16)>,
}

#[derive(Debug, Clone)]
struct WordEdge<'a> {
    start: u16,
    end: u16,
    word: Cow<'a, str>,
    word_hash: u32,
    first_char_hash: u32,
    last_char_hash: u32,
    char_len: u8,
    syllables: [SyllableId; MAX_EDGE_SYLS],
    boundaries: [(u16, u16); MAX_EDGE_SYLS],
    syl_len: u8,
    base_score: i32,
    is_user: bool,
    has_typo: bool,
    has_prefix: bool,
}

#[inline]
fn word_hashes(s: &str) -> (u32, u32, u32, u8) {
    let mut chars = s.chars();
    let Some(first) = chars.next() else {
        return (0, 0, 0, 0);
    };
    let mut last = first;
    let mut len = 1u8;
    for ch in chars {
        last = ch;
        len = len.saturating_add(1);
    }
    let wh = hash_str(s);
    if len == 1 {
        (wh, wh, wh, 1)
    } else {
        let mut buf = [0u8; 4];
        let fh = hash_str(first.encode_utf8(&mut buf));
        let lh = hash_str(last.encode_utf8(&mut buf));
        (wh, fh, lh, len)
    }
}

impl<'a> WordEdge<'a> {
    #[inline]
    fn syllables_slice(&self) -> &[SyllableId] {
        &self.syllables[..self.syl_len as usize]
    }

    #[inline]
    fn boundaries_slice(&self) -> &[(u16, u16)] {
        &self.boundaries[..self.syl_len as usize]
    }
}

#[derive(Debug, Clone)]
struct BeamPath<'a> {
    score: i32,
    segments: Vec<WordEdge<'a>>,
}

pub struct LatticeDecoder;

impl LatticeDecoder {
    #[allow(clippy::too_many_arguments)]
    pub fn decode(
        raw_tail: &str,
        prev_committed: Option<&str>,
        system: &SystemDict,
        user: &UserLexicon,
        config: &EngineConfig,
        now_ms: u64,
        tz_offset_minutes: i16,
        is_t9: bool,
    ) -> DecodeOutput {
        if raw_tail.is_empty() {
            return DecodeOutput {
                candidates: Vec::new(),
                best_boundaries: Vec::new(),
            };
        }

        // 1. Check v-mode (only in FullPinyin when starting with 'v' and length > 1)
        if config.enable_v_mode
            && !config.pinyin_schema.is_shuangpin()
            && raw_tail.len() > 1
            && (raw_tail.starts_with('v') || raw_tail.starts_with('V'))
        {
            let v_cands = evaluate_v_mode(raw_tail);
            if !v_cands.is_empty() {
                return DecodeOutput {
                    candidates: v_cands,
                    best_boundaries: Vec::new(),
                };
            }
        }

        let lower = raw_tail.to_ascii_lowercase();
        let lattice = if is_t9 {
            t9_digits_to_dag(&lower, config.fuzzy_flags)
        } else {
            build_syllable_dag_with_options(
                &lower,
                config.pinyin_schema,
                config.fuzzy_flags,
                config.enable_typo_correction,
            )
        };

        let mut candidates: Vec<Candidate> = Vec::new();
        let mut best_boundaries: Vec<(u16, u16)> = Vec::new();

        // 2. Custom phrases exact match
        for cp in user.lookup_custom_phrases(&lower) {
            candidates.push(Candidate {
                text: cp.text.clone(),
                comment: "短语".to_string(),
                consumed_bytes: raw_tail.len(),
                syllables: Vec::new(),
                boundaries: Vec::new(),
                score: 5000 - (cp.rank as i32 * 20),
                source: CandidateSource::CustomPhrase,
                has_typo: false,
            });
        }

        // 3. Dynamic macros (`rq`, `sj`, `xq`)
        if config.enable_macros {
            candidates.extend(dynamic_macro_candidates(&lower, now_ms, tz_offset_minutes));
        }

        // 4. Build WordEdges across the SyllableLattice for Beam Viterbi
        let word_edges = collect_word_edges(&lattice, system, user, now_ms);

        // Run Beam-Search Viterbi
        let full_paths = run_beam_viterbi(&lattice, &word_edges, prev_committed, system, user, now_ms);
        if let Some(best) = full_paths.first() {
            best_boundaries = best
                .segments
                .iter()
                .flat_map(|seg| seg.boundaries_slice().iter().copied())
                .collect();
        }
        for (idx, path) in full_paths.iter().take(3).enumerate() {
            let used_typo = path.segments.iter().any(|s| s.has_typo);
            if path.segments.len() >= 2 && (idx == 0 || used_typo) {
                let sentence_text: String =
                    path.segments.iter().map(|s| s.word.as_ref()).collect();
                let syls: Vec<SyllableId> = path
                    .segments
                    .iter()
                    .flat_map(|s| s.syllables_slice().iter().copied())
                    .collect();
                let bnds: Vec<(u16, u16)> = path
                    .segments
                    .iter()
                    .flat_map(|s| s.boundaries_slice().iter().copied())
                    .collect();
                let rank_adj = match idx {
                    0 => 300,
                    1 => -150,
                    _ => -300,
                };
                candidates.push(Candidate {
                    text: sentence_text,
                    comment: if used_typo {
                        "纠错".to_string()
                    } else {
                        String::new()
                    },
                    consumed_bytes: raw_tail.len(),
                    syllables: syls,
                    boundaries: bnds,
                    score: path.score
                        + FULL_SPAN_BONUS_Q8
                        + (raw_tail.len() as i32 * COVERAGE_WEIGHT_PER_BYTE)
                        + rank_adj,
                    source: CandidateSource::Sentence,
                    has_typo: used_typo,
                });
            }
        }

        // 5. Prefix/Exact words starting at offset 0 (allows progressive selection!)
        let mut prefix_words: Vec<&WordEdge<'_>> = word_edges
            .iter()
            .filter(|we| we.start == 0)
            .collect();
        prefix_words.sort_by(|a, b| {
            let a_full = a.end as usize == raw_tail.len();
            let b_full = b.end as usize == raw_tail.len();
            b_full
                .cmp(&a_full)
                .then_with(|| b.syl_len.cmp(&a.syl_len))
                .then_with(|| b.base_score.cmp(&a.base_score))
        });

        for we in prefix_words.into_iter().take(120) {
            let source = if we.is_user {
                CandidateSource::UserPhrase
            } else if we.syl_len > 1 {
                CandidateSource::SystemPhrase
            } else {
                CandidateSource::SingleChar
            };
            let full_bonus = if we.end as usize == raw_tail.len() {
                if we.has_prefix && we.syl_len >= 3 {
                    FULL_SPAN_BONUS_Q8 - SEGMENT_PENALTY_Q8 - 250
                } else {
                    FULL_SPAN_BONUS_Q8 - SEGMENT_PENALTY_Q8 + 400
                }
            } else {
                0
            };
            let coverage_bonus = (we.end as i32) * COVERAGE_WEIGHT_PER_BYTE;
            let len_bonus = (we.syl_len as i32) * 180;
            candidates.push(Candidate {
                text: we.word.to_string(),
                comment: if we.has_typo {
                    "纠错".to_string()
                } else {
                    String::new()
                },
                consumed_bytes: we.end as usize,
                syllables: we.syllables_slice().to_vec(),
                boundaries: we.boundaries_slice().to_vec(),
                score: we.base_score + full_bonus + coverage_bonus + len_bonus,
                source,
                has_typo: we.has_typo,
            });
        }

        // 6. Single-letter MRU boost + Abbreviated/Mixed Pinyin (`sgsrf`, `meiyde`, `nh`)
        if config.enable_abbrev_pinyin && lattice.raw_len == 1 {
            let b = lower.as_bytes()[0];
            if b.is_ascii_lowercase() {
                for (uword, uboost) in user.lookup_initials(&[b], now_ms, 8) {
                    candidates.push(Candidate {
                        text: uword,
                        comment: String::new(),
                        consumed_bytes: 1,
                        syllables: Vec::new(),
                        boundaries: vec![(0, 1)],
                        score: FULL_SPAN_BONUS_Q8 + uboost as i32 + 2400,
                        source: CandidateSource::UserPhrase,
                        has_typo: false,
                    });
                }
            }
        }
        if config.enable_abbrev_pinyin && lattice.raw_len >= 2 && lattice.raw_len <= 10 {
            let abbrev_seqs = collect_abbrev_sequences(&lattice);
            for (initials, exact_constraints, consumed) in abbrev_seqs {
                let cov = (consumed as i32) * (COVERAGE_WEIGHT_PER_BYTE / 2);
                let mix_bonus = (exact_constraints.len() as i32) * 350;
                if exact_constraints.is_empty() {
                    for (uword, uboost) in user.lookup_initials(&initials, now_ms, 5) {
                        candidates.push(Candidate {
                            text: uword,
                            comment: String::new(),
                            consumed_bytes: consumed,
                            syllables: Vec::new(),
                            boundaries: Vec::new(),
                            score: uboost as i32 + cov + 1500,
                            source: CandidateSource::Abbrev,
                            has_typo: false,
                        });
                    }
                }
                for entry in system.lookup_initials(&initials, 10) {
                    if user.is_suppressed(entry.word) {
                        continue;
                    }
                    let entry_syls = entry.syllables();
                    if !exact_constraints
                        .iter()
                        .all(|&(idx, req)| entry_syls.get(idx) == Some(&req))
                    {
                        continue;
                    }
                    let bonus = if consumed == raw_tail.len() { 2600 } else { -400 };
                    candidates.push(Candidate {
                        text: entry.word.to_string(),
                        comment: String::new(),
                        consumed_bytes: consumed,
                        syllables: entry_syls,
                        boundaries: Vec::new(),
                        score: entry.unigram_q8 as i32 + bonus + cov + mix_bonus,
                        source: CandidateSource::Abbrev,
                        has_typo: false,
                    });
                }
            }
        }

        // 7. Sort, project Simplified/Traditional, deduplicate
        candidates.sort_by(|a, b| b.score.cmp(&a.score).then_with(|| b.consumed_bytes.cmp(&a.consumed_bytes)));

        let mut seen = FxHashSet::default();
        let mut deduped = Vec::with_capacity(candidates.len().min(64));
        for mut c in candidates {
            if config.charset == CharsetMode::Traditional
                && !matches!(c.source, CandidateSource::VMode | CandidateSource::Macro | CandidateSource::RawAscii)
            {
                c.text = system.convert_s2t(&c.text);
            }
            if seen.insert(c.text.clone()) {
                deduped.push(c);
                if deduped.len() >= 64 {
                    break;
                }
            }
        }

        // 8. Keep the typed ASCII word selectable (`windows`) and recall remembered words.
        //
        // Ranking rules (Space must never stop committing the Chinese candidate by accident):
        // - no candidate explains the whole input -> the word is Candidate #1 (nothing better exists);
        // - remembered word (exact or as a completion of this prefix) -> English first, that is what
        //   the user keeps choosing here;
        // - otherwise -> right after the best Chinese candidate, so the word is one digit away but
        //   Space still commits Chinese;
        // - clean pinyin (`nihao`) stays untouched unless the user remembered that exact word.
        let has_uppercase = raw_tail.bytes().any(|b| b.is_ascii_uppercase());
        let camelcase = config.auto_english_camelcase && has_uppercase;
        let ascii_word = !is_t9
            && raw_tail.len() >= 2
            && raw_tail.bytes().all(|b| b.is_ascii_alphabetic());
        let clean_full_span = deduped.iter().any(|c| {
            c.consumed_bytes == raw_tail.len()
                && !c.has_typo
                && matches!(
                    c.source,
                    CandidateSource::Sentence
                        | CandidateSource::SystemPhrase
                        | CandidateSource::UserPhrase
                        | CandidateSource::SingleChar
                        | CandidateSource::Abbrev
                        | CandidateSource::CustomPhrase
                )
        });

        let mut english_block: Vec<Candidate> = Vec::new();
        let mut english_has_memory = false;
        if config.enable_english_candidates && ascii_word {
            let lower = raw_tail.to_ascii_lowercase();
            let learned_exact = user.lookup_english_exact(&lower, now_ms);
            let learned_prefix = if raw_tail.len() >= 3 {
                user.lookup_english_prefix(&lower, now_ms, 3)
            } else {
                Vec::new()
            };
            let has_memory = learned_exact.is_some() || !learned_prefix.is_empty();
            english_has_memory = has_memory;
            let remembered_boost = learned_exact.as_ref().map(|(_, b)| *b).unwrap_or(0) as i32;

            if !clean_full_span || has_memory {
                let suppress = user.is_suppressed(raw_tail);
                if !suppress {
                    english_block.push(Candidate {
                        text: raw_tail.to_string(),
                        comment: "英文".to_string(),
                        consumed_bytes: raw_tail.len(),
                        syllables: Vec::new(),
                        boundaries: Vec::new(),
                        score: FULL_SPAN_BONUS_Q8 + 6000 + remembered_boost,
                        source: CandidateSource::RawAscii,
                        has_typo: false,
                    });
                }
                for (word, boost) in learned_prefix {
                    if word.eq_ignore_ascii_case(raw_tail) || user.is_suppressed(&word) {
                        continue;
                    }
                    english_block.push(Candidate {
                        text: word,
                        comment: "英文".to_string(),
                        consumed_bytes: raw_tail.len(),
                        syllables: Vec::new(),
                        boundaries: Vec::new(),
                        score: FULL_SPAN_BONUS_Q8 + 4000 + boost as i32,
                        source: CandidateSource::RawAscii,
                        has_typo: false,
                    });
                }
            }
        }
        if english_block.is_empty() && camelcase && !seen.contains(raw_tail) {
            english_block.push(Candidate {
                text: raw_tail.to_string(),
                comment: "英文".to_string(),
                consumed_bytes: raw_tail.len(),
                syllables: Vec::new(),
                boundaries: Vec::new(),
                score: FULL_SPAN_BONUS_Q8 + 6000,
                source: CandidateSource::RawAscii,
                has_typo: false,
            });
        }

        if !english_block.is_empty() {
            let top_covers = deduped
                .first()
                .is_some_and(|c| c.consumed_bytes == raw_tail.len());
            let english_first =
                camelcase || (!clean_full_span && (!top_covers || english_has_memory));
            let insert_at = if english_first { 0 } else { 1.min(deduped.len()) };
            if deduped.is_empty() {
                deduped = english_block;
            } else {
                deduped.splice(insert_at..insert_at, english_block);
            }
        }
        deduped.truncate(64);

        // 9. Keep single characters reachable: when a word-only first page is full (`shishi` ->
        // 事实/实施/试试/实时/适时/时时/实事), the character the user may want (`是`, `事`) would
        // only show up on page 2. Promote the best single character to the end of the first page.
        let page_size = config.page_size.clamp(5, 9);
        if deduped.len() > page_size {
            let is_char = |c: &Candidate| {
                !matches!(
                    c.source,
                    CandidateSource::RawAscii | CandidateSource::Macro | CandidateSource::VMode
                ) && c.text.chars().count() == 1
            };
            if !deduped.iter().take(page_size).any(is_char) {
                if let Some(idx) = deduped.iter().position(is_char) {
                    let single = deduped.remove(idx);
                    let at = page_size - 1;
                    deduped.insert(at, single);
                }
            }
        }

        DecodeOutput {
            candidates: deduped,
            best_boundaries,
        }
    }
}

fn collect_word_edges<'a>(
    lattice: &SyllableLattice,
    system: &'a SystemDict,
    user: &UserLexicon,
    now_ms: u64,
) -> Vec<WordEdge<'a>> {
    let mut by_start: Vec<Vec<&SyllableEdge>> = vec![Vec::new(); lattice.raw_len + 1];
    for e in &lattice.edges {
        if (e.start as usize) < lattice.raw_len {
            by_start[e.start as usize].push(e);
        }
    }

    let mut out = Vec::with_capacity(lattice.raw_len * 16);
    let mut sys_buf: Vec<DictEntryRef<'a>> = Vec::with_capacity(24);
    let mut path_syls: Vec<SyllableId> = Vec::with_capacity(MAX_EDGE_SYLS);
    let mut path_bnds: Vec<(u16, u16)> = Vec::with_capacity(MAX_EDGE_SYLS);
    for start in 0..lattice.raw_len {
        if by_start[start].is_empty() {
            continue;
        }
        // Enumerate syllable paths of length 1..=5 starting at `start`
        path_syls.clear();
        path_bnds.clear();
        let mut path_count = 0usize;
        let edge_base = out.len();
        enum_paths(
            start,
            start,
            0,
            false,
            false,
            lattice.raw_len,
            &by_start,
            &lattice.apostrophes,
            &mut path_syls,
            &mut path_bnds,
            &mut path_count,
            &mut |end, syls, bnds, edge_penalty, has_typo, has_prefix| {
                let limit = if syls.len() == 1 {
                    if start == 0 {
                        if lattice.raw_len == 1 { 10 } else { 24 }
                    } else if has_prefix {
                        2
                    } else {
                        16
                    }
                } else if has_prefix {
                    4
                } else {
                    12
                };
                system.lookup_exact_into(syls, limit, &mut sys_buf);

                let syl_len = syls.len().min(MAX_EDGE_SYLS);
                let mut syl_arr = [SyllableId::INVALID; MAX_EDGE_SYLS];
                syl_arr[..syl_len].copy_from_slice(&syls[..syl_len]);
                let mut bnd_arr = [(0u16, 0u16); MAX_EDGE_SYLS];
                bnd_arr[..syl_len].copy_from_slice(&bnds[..syl_len]);

                // Lookup user lexicon first
                for (uword, uboost) in user.lookup_exact(syls, now_ms) {
                    let sys_q8 = sys_buf
                        .iter()
                        .find(|e| e.word == uword)
                        .map(|e| (e.unigram_q8 as i32) / 4)
                        .unwrap_or(0);
                    let (word_hash, first_char_hash, last_char_hash, char_len) = word_hashes(&uword);
                    out.push(WordEdge {
                        start: start as u16,
                        end: end as u16,
                        word: Cow::Owned(uword),
                        word_hash,
                        first_char_hash,
                        last_char_hash,
                        char_len,
                        syllables: syl_arr,
                        boundaries: bnd_arr,
                        syl_len: syl_len as u8,
                        base_score: uboost as i32 + sys_q8 - edge_penalty
                            + (syl_len as i32 * MULTI_CHAR_LEN_BONUS_Q8),
                        is_user: true,
                        has_typo,
                        has_prefix,
                    });
                }

                // Lookup system dict
                let len_bonus = if syl_len > 1 {
                    (syl_len as i32) * MULTI_CHAR_LEN_BONUS_Q8
                } else {
                    0
                };
                for &entry in &sys_buf {
                    if user.is_suppressed(entry.word) {
                        continue;
                    }
                    let (word_hash, first_char_hash, last_char_hash, char_len) =
                        word_hashes(entry.word);
                    out.push(WordEdge {
                        start: start as u16,
                        end: end as u16,
                        word: Cow::Borrowed(entry.word),
                        word_hash,
                        first_char_hash,
                        last_char_hash,
                        char_len,
                        syllables: syl_arr,
                        boundaries: bnd_arr,
                        syl_len: syl_len as u8,
                        base_score: entry.unigram_q8 as i32 - edge_penalty + len_bonus,
                        is_user: false,
                        has_typo,
                        has_prefix,
                    });
                }
            },
        );
        if start > 0 && out.len().saturating_sub(edge_base) > 16 {
            let mut one_syl_prefixes = Vec::new();
            let mut kept = Vec::with_capacity(out.len() - edge_base);
            for we in out.drain(edge_base..) {
                if we.has_prefix && we.syl_len == 1 && we.end as usize == lattice.raw_len {
                    one_syl_prefixes.push(we);
                } else {
                    kept.push(we);
                }
            }
            if one_syl_prefixes.len() > 12 {
                one_syl_prefixes.sort_by(|a, b| b.base_score.cmp(&a.base_score));
                one_syl_prefixes.truncate(12);
            }
            out.extend(kept);
            out.extend(one_syl_prefixes);
        }
    }
    out
}

#[allow(clippy::too_many_arguments)]
fn enum_paths<F>(
    root_start: usize,
    pos: usize,
    acc_penalty: i32,
    acc_typo: bool,
    acc_prefix: bool,
    raw_len: usize,
    by_start: &[Vec<&SyllableEdge>],
    apostrophes: &[usize],
    syls: &mut Vec<SyllableId>,
    bnds: &mut Vec<(u16, u16)>,
    path_count: &mut usize,
    emit: &mut F,
) where
    F: FnMut(usize, &[SyllableId], &[(u16, u16)], i32, bool, bool),
{
    if *path_count >= 64 || syls.len() >= 5 {
        return;
    }
    // Skip apostrophe boundary when continuing multi-syllable words
    let next_pos = if apostrophes.contains(&pos) { pos + 1 } else { pos };
    if next_pos >= by_start.len() {
        return;
    }

    // Iterate top 6 non-prefix edges plus gated trailing Prefix edges reaching end of input.
    let mut non_prefix_seen = 0usize;
    for &edge in &by_start[next_pos] {
        let is_prefix = edge.match_kind == MatchKind::Prefix;
        if is_prefix {
            if edge.end as usize != raw_len {
                continue;
            }
            if !(syls.is_empty() || syls.len() == 1 || (syls.len() == 2 && root_start == 0)) {
                continue;
            }
        } else {
            if non_prefix_seen >= 6 {
                continue;
            }
            non_prefix_seen += 1;
            *path_count += 1;
        }
        syls.push(edge.syllable);
        bnds.push((edge.start, edge.end));
        let new_pen = acc_penalty + edge.penalty_q8 as i32;
        let new_typo = acc_typo || edge.match_kind == MatchKind::Typo;
        let new_prefix = acc_prefix || is_prefix;

        emit(edge.end as usize, syls, bnds, new_pen, new_typo, new_prefix);

        if !is_prefix && *path_count < 64 {
            enum_paths(
                root_start,
                edge.end as usize,
                new_pen,
                new_typo,
                new_prefix,
                raw_len,
                by_start,
                apostrophes,
                syls,
                bnds,
                path_count,
                emit,
            );
        }

        syls.pop();
        bnds.pop();
    }
}

#[derive(Debug, Clone, Copy)]
struct PathNode {
    parent: Option<u32>,
    edge_idx: u32,
}

#[derive(Debug, Clone, Copy)]
struct BeamState<'a> {
    score: i32,
    last_word: &'a str,
    last_hash: u32,
    ctx_pair_hash: u32,
    last_char_hash: u32,
    last_char_len: u8,
    is_bos: bool,
    node_idx: Option<u32>,
}

fn reconstruct_segments<'a>(
    word_edges: &[WordEdge<'a>],
    nodes: &[PathNode],
    mut node_idx: Option<u32>,
) -> Vec<WordEdge<'a>> {
    let mut segs = Vec::new();
    while let Some(idx) = node_idx {
        let node = nodes[idx as usize];
        segs.push(word_edges[node.edge_idx as usize].clone());
        node_idx = node.parent;
    }
    segs.reverse();
    segs
}

fn run_beam_viterbi<'a>(
    lattice: &SyllableLattice,
    word_edges: &'a [WordEdge<'a>],
    prev_committed: Option<&'a str>,
    system: &SystemDict,
    user: &UserLexicon,
    now_ms: u64,
) -> Vec<BeamPath<'a>> {
    let n = lattice.raw_len;
    let mut by_start: Vec<Vec<u32>> = vec![Vec::new(); n + 1];
    for (idx, we) in word_edges.iter().enumerate() {
        let s = we.start as usize;
        if s <= n {
            by_start[s].push(idx as u32);
        }
    }

    let bos_hash = hash_str("^");
    let eos_hash = hash_str("$");
    let prev_str = prev_committed.unwrap_or("");
    let (_, _, prev_last_ch_hash, prev_char_len) = word_hashes(prev_str);
    let init_is_bos = prev_str.is_empty();
    let init_last_hash = if init_is_bos {
        bos_hash
    } else {
        hash_str(prev_str)
    };

    let mut nodes: Vec<PathNode> = Vec::with_capacity(n * BEAM_WIDTH * 12);
    let mut beams: Vec<Vec<BeamState<'a>>> = vec![Vec::new(); n + 1];
    beams[0].push(BeamState {
        score: 0,
        last_word: prev_str,
        last_hash: init_last_hash,
        ctx_pair_hash: 0,
        last_char_hash: prev_last_ch_hash,
        last_char_len: prev_char_len,
        is_bos: init_is_bos,
        node_idx: None,
    });

    let mut kept_states: Vec<BeamState<'a>> = Vec::with_capacity(BEAM_WIDTH);
    for pos in 0..n {
        if beams[pos].is_empty() {
            continue;
        }
        // If `pos` is an apostrophe, advance states across it
        let mut next_pos = pos;
        while next_pos < n && lattice.apostrophes.contains(&next_pos) {
            next_pos += 1;
        }
        if next_pos != pos {
            let cur = std::mem::take(&mut beams[pos]);
            beams[next_pos].extend(cur);
            continue;
        }

        let mut raw_states = std::mem::take(&mut beams[pos]);
        raw_states.sort_by(|a, b| b.score.cmp(&a.score));
        kept_states.clear();
        for st in raw_states {
            if !kept_states
                .iter()
                .any(|k| k.last_hash == st.last_hash && k.ctx_pair_hash == st.ctx_pair_hash)
            {
                kept_states.push(st);
                if kept_states.len() >= BEAM_WIDTH {
                    break;
                }
            }
        }

        for state in &kept_states {
            for &edge_idx in &by_start[pos] {
                let we = &word_edges[edge_idx as usize];
                let direct_sys = system.bigram_bonus_hashed(state.last_hash, we.word_hash) as i32;
                let two_ctx_sys = if state.ctx_pair_hash != 0 {
                    system.bigram_bonus_hashed(state.ctx_pair_hash, we.word_hash) as i32
                } else {
                    0
                };
                let bi_sys = if direct_sys != 0 || two_ctx_sys != 0 {
                    (direct_sys + two_ctx_sys).clamp(-1200, MAX_SYS_BIGRAM_Q8)
                } else if !state.is_bos && (state.last_char_len >= 2 || we.char_len >= 2) {
                    let b1 = if state.last_char_len >= 2 {
                        system.bigram_bonus_hashed(state.last_char_hash, we.word_hash) as i32
                    } else {
                        0
                    };
                    let b2 = if we.char_len >= 2 {
                        system.bigram_bonus_hashed(state.last_hash, we.first_char_hash) as i32
                    } else {
                        0
                    };
                    ((b1.max(b2) * 9) / 16).min(MAX_BACKOFF_BIGRAM_Q8)
                } else {
                    0
                };
                let eos_bonus = if we.end as usize == n && !we.has_prefix && n >= 6 {
                    let eos_raw = system.bigram_bonus_hashed(we.word_hash, eos_hash) as i32;
                    if eos_raw < 0 {
                        eos_raw.max(-900)
                    } else {
                        (eos_raw / 2).min(MAX_EOS_BIGRAM_Q8)
                    }
                } else {
                    0
                };
                let bi_usr = if state.is_bos {
                    0
                } else {
                    user.bigram_bonus(state.last_word, we.word.as_ref(), now_ms) as i32
                };
                let new_score = state.score
                    + we.base_score
                    + bi_sys
                    + eos_bonus
                    + bi_usr
                    - SEGMENT_PENALTY_Q8;
                let new_node_idx = nodes.len() as u32;
                nodes.push(PathNode {
                    parent: state.node_idx,
                    edge_idx,
                });
                let next_ctx_hash = if !state.is_bos
                    && state.last_char_len <= 2
                    && we.char_len <= 2
                    && state.last_char_len + we.char_len <= 4
                {
                    hash_two_word_ctx(state.last_word, we.word.as_ref())
                } else {
                    0
                };
                beams[we.end as usize].push(BeamState {
                    score: new_score,
                    last_word: we.word.as_ref(),
                    last_hash: we.word_hash,
                    ctx_pair_hash: next_ctx_hash,
                    last_char_hash: we.last_char_hash,
                    last_char_len: we.char_len,
                    is_bos: false,
                    node_idx: Some(new_node_idx),
                });
            }
        }
    }

    let mut finals = std::mem::take(&mut beams[n]);
    finals.sort_by(|a, b| b.score.cmp(&a.score));

    let mut seen_sentences = FxHashMap::default();
    let mut top = Vec::new();
    for st in finals {
        let segments = reconstruct_segments(word_edges, &nodes, st.node_idx);
        let text: String = segments.iter().map(|s| s.word.as_ref()).collect();
        if seen_sentences.insert(text, ()).is_none() {
            top.push(BeamPath {
                score: st.score,
                segments,
            });
            if top.len() >= 3 {
                break;
            }
        }
    }
    top
}

type AbbrevSeq = (Vec<u8>, Vec<(usize, SyllableId)>, usize);

#[derive(Clone, Copy)]
enum AbbrevStep {
    Initial(usize, u8),
    Exact(usize, u8, SyllableId),
}

fn collect_abbrev_sequences(lattice: &SyllableLattice) -> Vec<AbbrevSeq> {
    let mut by_start: Vec<Vec<AbbrevStep>> = vec![Vec::new(); lattice.raw_len + 1];
    // Include Exact full syllables first (when len >= 2 and short query) so mixed inputs like `meiyde` match.
    if lattice.raw_len <= 8 {
        for e in &lattice.edges {
            if e.match_kind == MatchKind::Exact && e.end > e.start + 1 {
                if let Some(&init) = e.syllable.text().as_bytes().first() {
                    by_start[e.start as usize].push(AbbrevStep::Exact(
                        e.end as usize,
                        init,
                        e.syllable,
                    ));
                }
            }
        }
    }
    for ae in &lattice.abbrev_edges {
        by_start[ae.start as usize].push(AbbrevStep::Initial(ae.end as usize, ae.initial_letter));
    }

    let mut results: Vec<AbbrevSeq> = Vec::new();
    let mut seq = Vec::new();
    let mut constraints = Vec::new();
    abbrev_dfs(
        0,
        lattice.raw_len,
        &by_start,
        &lattice.apostrophes,
        &mut seq,
        &mut constraints,
        &mut results,
    );
    results.sort_by(|a, b| {
        b.2.cmp(&a.2)
            .then_with(|| b.1.len().cmp(&a.1.len()))
            .then_with(|| b.0.len().cmp(&a.0.len()))
    });
    results.dedup();
    results.truncate(6);
    results
}

fn abbrev_dfs(
    pos: usize,
    target_end: usize,
    by_start: &[Vec<AbbrevStep>],
    apostrophes: &[usize],
    seq: &mut Vec<u8>,
    constraints: &mut Vec<(usize, SyllableId)>,
    results: &mut Vec<AbbrevSeq>,
) {
    if pos == target_end {
        if seq.len() >= 2 {
            results.push((seq.clone(), constraints.clone(), pos));
        }
        return;
    }
    if seq.len() >= 8 || results.len() >= 16 {
        return;
    }
    let next_pos = if apostrophes.contains(&pos) { pos + 1 } else { pos };
    if next_pos >= by_start.len() {
        return;
    }
    for &step in &by_start[next_pos] {
        match step {
            AbbrevStep::Initial(end, letter) => {
                seq.push(letter);
                abbrev_dfs(end, target_end, by_start, apostrophes, seq, constraints, results);
                seq.pop();
            }
            AbbrevStep::Exact(end, letter, syl) => {
                let idx = seq.len();
                seq.push(letter);
                constraints.push((idx, syl));
                abbrev_dfs(end, target_end, by_start, apostrophes, seq, constraints, results);
                constraints.pop();
                seq.pop();
            }
        }
    }
}

use crate::config::{CharsetMode, EngineConfig};
use crate::macros::dynamic_macro_candidates;
use crate::v_mode::evaluate_v_mode;
use rustc_hash::{FxHashMap, FxHashSet};
use zhuo_dict::{SystemDict, UserLexicon};
use zhuo_pinyin::{
    build_syllable_dag, t9_digits_to_dag, MatchKind, SyllableEdge, SyllableId, SyllableLattice,
};

const BEAM_WIDTH: usize = 6;
const SEGMENT_PENALTY_Q8: i32 = 340;
const MULTI_CHAR_LEN_BONUS_Q8: i32 = 160;
const COVERAGE_WEIGHT_PER_BYTE: i32 = 550;
const FULL_SPAN_BONUS_Q8: i32 = 9000;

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
}

#[derive(Debug, Clone)]
pub struct DecodeOutput {
    pub candidates: Vec<Candidate>,
    pub best_boundaries: Vec<(u16, u16)>,
}

#[derive(Debug, Clone)]
struct WordEdge {
    start: usize,
    end: usize,
    word: String,
    syllables: Vec<SyllableId>,
    boundaries: Vec<(u16, u16)>,
    base_score: i32,
    is_user: bool,
}

#[derive(Debug, Clone)]
struct BeamState {
    score: i32,
    last_word: String,
    segments: Vec<WordEdge>,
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
            build_syllable_dag(&lower, config.pinyin_schema, config.fuzzy_flags)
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
                .flat_map(|seg| seg.boundaries.iter().copied())
                .collect();

            if best.segments.len() >= 2 {
                let sentence_text: String =
                    best.segments.iter().map(|s| s.word.as_str()).collect();
                let syls: Vec<SyllableId> = best
                    .segments
                    .iter()
                    .flat_map(|s| s.syllables.iter().copied())
                    .collect();
                candidates.push(Candidate {
                    text: sentence_text,
                    comment: String::new(),
                    consumed_bytes: raw_tail.len(),
                    syllables: syls,
                    boundaries: best_boundaries.clone(),
                    score: best.score
                        + FULL_SPAN_BONUS_Q8
                        + (raw_tail.len() as i32 * COVERAGE_WEIGHT_PER_BYTE)
                        + 300,
                    source: CandidateSource::Sentence,
                });
            }
        }

        // 5. Prefix/Exact words starting at offset 0 (allows progressive selection!)
        let mut prefix_words: Vec<&WordEdge> = word_edges
            .iter()
            .filter(|we| we.start == 0)
            .collect();
        prefix_words.sort_by(|a, b| {
            let a_full = a.end == raw_tail.len();
            let b_full = b.end == raw_tail.len();
            b_full
                .cmp(&a_full)
                .then_with(|| b.syllables.len().cmp(&a.syllables.len()))
                .then_with(|| b.base_score.cmp(&a.base_score))
        });

        for we in prefix_words.into_iter().take(60) {
            let source = if we.is_user {
                CandidateSource::UserPhrase
            } else if we.syllables.len() > 1 {
                CandidateSource::SystemPhrase
            } else {
                CandidateSource::SingleChar
            };
            let full_bonus = if we.end == raw_tail.len() {
                FULL_SPAN_BONUS_Q8 + 500
            } else {
                0
            };
            let coverage_bonus = (we.end as i32) * COVERAGE_WEIGHT_PER_BYTE;
            let len_bonus = (we.syllables.len() as i32) * 180;
            candidates.push(Candidate {
                text: we.word.clone(),
                comment: String::new(),
                consumed_bytes: we.end,
                syllables: we.syllables.clone(),
                boundaries: we.boundaries.clone(),
                score: we.base_score + full_bonus + coverage_bonus + len_bonus,
                source,
            });
        }

        // 6. Abbreviated Pinyin (`sgsrf`, `zhsrmghg`, `nh`)
        if config.enable_abbrev_pinyin && lattice.raw_len >= 2 && lattice.raw_len <= 10 {
            let abbrev_seqs = collect_abbrev_sequences(&lattice);
            for (initials, consumed) in abbrev_seqs {
                let cov = (consumed as i32) * (COVERAGE_WEIGHT_PER_BYTE / 2);
                for (uword, uboost) in user.lookup_initials(&initials, now_ms, 5) {
                    candidates.push(Candidate {
                        text: uword,
                        comment: String::new(),
                        consumed_bytes: consumed,
                        syllables: Vec::new(),
                        boundaries: Vec::new(),
                        score: uboost as i32 + cov + 1500,
                        source: CandidateSource::Abbrev,
                    });
                }
                for entry in system.lookup_initials(&initials, 8) {
                    if user.is_suppressed(entry.word) {
                        continue;
                    }
                    let bonus = if consumed == raw_tail.len() { 2600 } else { -400 };
                    candidates.push(Candidate {
                        text: entry.word.to_string(),
                        comment: String::new(),
                        consumed_bytes: consumed,
                        syllables: entry.syllables(),
                        boundaries: Vec::new(),
                        score: entry.unigram_q8 as i32 + bonus + cov,
                        source: CandidateSource::Abbrev,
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

        // 8. If nothing matched (or mixed camelCase English), add raw ASCII fallback
        if (deduped.is_empty()
            || (config.auto_english_camelcase
                && raw_tail.chars().any(|c| c.is_ascii_uppercase())
                && raw_tail.len() >= 2))
            && !seen.contains(raw_tail)
        {
            let pos = if deduped.is_empty() { 0 } else { deduped.len().min(2) };
            deduped.insert(
                pos,
                Candidate {
                    text: raw_tail.to_string(),
                    comment: "英文".to_string(),
                    consumed_bytes: raw_tail.len(),
                    syllables: Vec::new(),
                    boundaries: Vec::new(),
                    score: -10_000,
                    source: CandidateSource::RawAscii,
                },
            );
        }

        DecodeOutput {
            candidates: deduped,
            best_boundaries,
        }
    }
}

fn collect_word_edges(
    lattice: &SyllableLattice,
    system: &SystemDict,
    user: &UserLexicon,
    now_ms: u64,
) -> Vec<WordEdge> {
    let mut by_start: Vec<Vec<&SyllableEdge>> = vec![Vec::new(); lattice.raw_len + 1];
    for e in &lattice.edges {
        if (e.start as usize) < lattice.raw_len {
            by_start[e.start as usize].push(e);
        }
    }

    let mut out = Vec::new();
    for start in 0..lattice.raw_len {
        if by_start[start].is_empty() {
            continue;
        }
        // Enumerate syllable paths of length 1..=6 starting at `start`
        let mut path_syls: Vec<SyllableId> = Vec::with_capacity(6);
        let mut path_bnds: Vec<(u16, u16)> = Vec::with_capacity(6);
        let mut path_count = 0usize;
        enum_paths(
            start,
            0,
            &by_start,
            &lattice.apostrophes,
            &mut path_syls,
            &mut path_bnds,
            &mut path_count,
            &mut |end, syls, bnds, edge_penalty| {
                // Lookup user lexicon first
                for (uword, uboost) in user.lookup_exact(syls, now_ms) {
                    out.push(WordEdge {
                        start,
                        end,
                        word: uword,
                        syllables: syls.to_vec(),
                        boundaries: bnds.to_vec(),
                        base_score: uboost as i32 - edge_penalty + (syls.len() as i32 * MULTI_CHAR_LEN_BONUS_Q8),
                        is_user: true,
                    });
                }

                // Lookup system dict
                let limit = if syls.len() == 1 {
                    if start == 0 { 16 } else { 5 }
                } else {
                    6
                };
                for entry in system.lookup_exact(syls, limit) {
                    if user.is_suppressed(entry.word) {
                        continue;
                    }
                    let len_bonus = if syls.len() > 1 {
                        (syls.len() as i32) * MULTI_CHAR_LEN_BONUS_Q8
                    } else {
                        0
                    };
                    out.push(WordEdge {
                        start,
                        end,
                        word: entry.word.to_string(),
                        syllables: syls.to_vec(),
                        boundaries: bnds.to_vec(),
                        base_score: entry.unigram_q8 as i32 - edge_penalty + len_bonus,
                        is_user: false,
                    });
                }
            },
        );
    }
    out
}

#[allow(clippy::too_many_arguments)]
fn enum_paths<F>(
    pos: usize,
    acc_penalty: i32,
    by_start: &[Vec<&SyllableEdge>],
    apostrophes: &[usize],
    syls: &mut Vec<SyllableId>,
    bnds: &mut Vec<(u16, u16)>,
    path_count: &mut usize,
    emit: &mut F,
) where
    F: FnMut(usize, &[SyllableId], &[(u16, u16)], i32),
{
    if *path_count >= 48 || syls.len() >= 5 {
        return;
    }
    // Skip apostrophe boundary when continuing multi-syllable words
    let next_pos = if apostrophes.contains(&pos) { pos + 1 } else { pos };
    if next_pos >= by_start.len() {
        return;
    }

    // Iterate top edges at this node (longest-first ordering already guaranteed by SyllableLattice)
    for &edge in by_start[next_pos].iter().take(6) {
        // Skip interior prefix edges unless it starts a 1-syllable word
        if edge.match_kind == MatchKind::Prefix && !syls.is_empty() {
            continue;
        }
        syls.push(edge.syllable);
        bnds.push((edge.start, edge.end));
        let new_pen = acc_penalty + edge.penalty_q8 as i32;
        *path_count += 1;

        emit(edge.end as usize, syls, bnds, new_pen);

        if edge.match_kind != MatchKind::Prefix && *path_count < 48 {
            enum_paths(
                edge.end as usize,
                new_pen,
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

fn run_beam_viterbi(
    lattice: &SyllableLattice,
    word_edges: &[WordEdge],
    prev_committed: Option<&str>,
    system: &SystemDict,
    user: &UserLexicon,
    now_ms: u64,
) -> Vec<BeamState> {
    let n = lattice.raw_len;
    let mut by_start: Vec<Vec<&WordEdge>> = vec![Vec::new(); n + 1];
    for we in word_edges {
        if we.start <= n {
            by_start[we.start].push(we);
        }
    }

    let mut beams: Vec<Vec<BeamState>> = vec![Vec::new(); n + 1];
    beams[0].push(BeamState {
        score: 0,
        last_word: prev_committed.unwrap_or("").to_string(),
        segments: Vec::new(),
    });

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
            let cloned = beams[pos].clone();
            beams[next_pos].extend(cloned);
            continue;
        }

        let current_states = std::mem::take(&mut beams[pos]);
        // Deduplicate & prune current beam
        let mut best_states = current_states;
        best_states.sort_by(|a, b| b.score.cmp(&a.score));
        best_states.truncate(BEAM_WIDTH);

        for state in &best_states {
            for &we in &by_start[pos] {
                let bi_sys = if state.last_word.is_empty() {
                    0
                } else {
                    system.bigram_bonus(&state.last_word, &we.word) as i32
                };
                let bi_usr = if state.last_word.is_empty() {
                    0
                } else {
                    user.bigram_bonus(&state.last_word, &we.word, now_ms) as i32
                };
                let new_score =
                    state.score + we.base_score + bi_sys + bi_usr - SEGMENT_PENALTY_Q8;
                let mut new_segs = state.segments.clone();
                new_segs.push(we.clone());
                beams[we.end].push(BeamState {
                    score: new_score,
                    last_word: we.word.clone(),
                    segments: new_segs,
                });
            }
        }
        beams[pos] = best_states;
    }

    let mut finals = std::mem::take(&mut beams[n]);
    finals.sort_by(|a, b| b.score.cmp(&a.score));

    let mut seen_sentences = FxHashMap::default();
    let mut top = Vec::new();
    for st in finals {
        let text: String = st.segments.iter().map(|s| s.word.as_str()).collect();
        if seen_sentences.insert(text, ()).is_none() {
            top.push(st);
            if top.len() >= 3 {
                break;
            }
        }
    }
    top
}

fn collect_abbrev_sequences(lattice: &SyllableLattice) -> Vec<(Vec<u8>, usize)> {
    let mut by_start: Vec<Vec<(usize, u8)>> = vec![Vec::new(); lattice.raw_len + 1];
    for ae in &lattice.abbrev_edges {
        by_start[ae.start as usize].push((ae.end as usize, ae.initial_letter));
    }

    let mut results: Vec<(Vec<u8>, usize)> = Vec::new();
    let mut seq = Vec::new();
    abbrev_dfs(0, lattice.raw_len, &by_start, &mut seq, &mut results);
    results.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| b.0.len().cmp(&a.0.len())));
    results.dedup();
    results.truncate(6);
    results
}

fn abbrev_dfs(
    pos: usize,
    target_end: usize,
    by_start: &[Vec<(usize, u8)>],
    seq: &mut Vec<u8>,
    results: &mut Vec<(Vec<u8>, usize)>,
) {
    if pos == target_end {
        if seq.len() >= 2 {
            results.push((seq.clone(), pos));
        }
        return;
    }
    if seq.len() >= 8 || results.len() >= 24 {
        return;
    }
    for &(end, letter) in &by_start[pos] {
        seq.push(letter);
        abbrev_dfs(end, target_end, by_start, seq, results);
        seq.pop();
    }
}

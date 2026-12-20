use crate::config::{CharsetMode, EngineConfig};
use crate::macros::dynamic_macro_candidates;
use crate::v_mode::evaluate_v_mode;
use rustc_hash::FxHashSet;
use std::borrow::Cow;
use std::sync::OnceLock;
use zhuo_dict::{
    hash_str, hash_two_word_ctx, DictEntryRef, SyllableMask, SyllableStep, SystemDict, UserLexicon,
};
use zhuo_pinyin::{
    build_syllable_dag_with_options, t9_digit_letters, t9_digits_to_dag, FuzzyFlags, MatchKind,
    SyllableEdge, SyllableId, SyllableLattice,
};

const DEFAULT_BEAM_WIDTH: usize = 8;
const DEFAULT_MAX_PER_STATE_SIG: usize = 2;
const DEFAULT_FINAL_BEAM_WIDTH: usize = 24;
const DEFAULT_SEGMENT_PENALTY_Q8: i32 = 880;
const DEFAULT_MULTI_CHAR_LEN_BONUS_Q8: i32 = 140;
/// Ranking discount for a user word the system dictionary does not know (typically bulk-imported
/// from a personal dictionary): it must not outrank a common system word for the same syllables.
const UNKNOWN_USER_WORD_PENALTY_Q8: i32 = 1200;
const COVERAGE_WEIGHT_PER_BYTE: i32 = 2200;
const FULL_SPAN_BONUS_Q8: i32 = 9000;
const DEFAULT_MAX_SYS_BIGRAM_Q8: i32 = 1750;
const DEFAULT_MAX_BACKOFF_BIGRAM_Q8: i32 = 420;
const DEFAULT_MAX_EOS_BIGRAM_Q8: i32 = 360;
/// Minimum user boost required for a full-span per-key MRU `UserPhrase` to stay ahead of
/// multi-segment `Sentence` splits (roughly ~18-24h of freshness before decaying back to normal).
const FRESH_KEY_MRU_BOOST_THRESHOLD: i16 = 2200;
const MAX_EDGE_SYLS: usize = 5;
const MAX_LEARNED_PHRASE_SYLS: usize = 8;
const MAX_CANDIDATES: usize = 256;
const LEADING_SINGLE_CHAR_LIMIT: usize = 256;

/// Internal decoder tuning constants for Viterbi beam search and N-best sentence assembly.
///
/// Carried on `EngineConfig` with `#[serde(skip)]` so tests and eval sweeps can vary parameters
/// programmatically without exposing them in persisted `config.json` or Preferences UI.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DecoderTuning {
    pub beam_width: usize,
    pub max_per_state_sig: usize,
    pub final_beam_width: usize,
    pub segment_penalty_q8: i32,
    pub multi_char_len_bonus_q8: i32,
    pub coverage_weight_per_byte: i32,
    pub full_span_bonus_q8: i32,
    pub max_sys_bigram_q8: i32,
    pub max_backoff_bigram_q8: i32,
    pub max_eos_bigram_q8: i32,
    pub sentence_rank_penalty: [i32; 3],
}

impl Default for DecoderTuning {
    fn default() -> Self {
        Self {
            beam_width: DEFAULT_BEAM_WIDTH,
            max_per_state_sig: DEFAULT_MAX_PER_STATE_SIG,
            final_beam_width: DEFAULT_FINAL_BEAM_WIDTH,
            segment_penalty_q8: DEFAULT_SEGMENT_PENALTY_Q8,
            multi_char_len_bonus_q8: DEFAULT_MULTI_CHAR_LEN_BONUS_Q8,
            coverage_weight_per_byte: COVERAGE_WEIGHT_PER_BYTE,
            full_span_bonus_q8: FULL_SPAN_BONUS_Q8,
            max_sys_bigram_q8: DEFAULT_MAX_SYS_BIGRAM_Q8,
            max_backoff_bigram_q8: DEFAULT_MAX_BACKOFF_BIGRAM_Q8,
            max_eos_bigram_q8: DEFAULT_MAX_EOS_BIGRAM_Q8,
            sentence_rank_penalty: [300, -120, -260],
        }
    }
}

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
    Handwriting,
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
    viterbi_score: i32,
    user_boost: i16,
    is_user: bool,
    is_used: bool,
    is_key_mru: bool,
    has_typo: bool,
    has_prefix: bool,
    has_speculative_prefix: bool,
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

        let mut candidates: Vec<Candidate> = Vec::with_capacity(256);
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

        let tuning = &config.tuning;

        // 4. Build WordEdges across the SyllableLattice for Beam Viterbi
        let word_edges = collect_word_edges(&lattice, system, user, tuning, now_ms);

        // Run Beam-Search Viterbi
        let full_paths =
            run_beam_viterbi(&lattice, &word_edges, prev_committed, system, user, tuning, now_ms);
        if let Some(best) = full_paths.first() {
            best_boundaries = best
                .segments
                .iter()
                .flat_map(|seg| seg.boundaries_slice().iter().copied())
                .collect();
        }
        // Sentence N-best assembly rules:
        // - Emit up to 3 text-distinct multi-segment sentences (`segments.len() >= 2`).
        // - Single-segment paths (`segments.len() == 1`) are excluded here because Step 5 emits
        //   all full-span words starting at offset 0 (preventing duplicate single-word candidates).
        // - Rank #1 is best multi-segment sentence or best full-span phrase by score; 2nd & 3rd
        //   distinct sentences are guaranteed a slot inside Page 1 after deduplication without
        //   displacing full-span UserPhrase or CustomPhrase candidates.
        let mut emitted_sentences = 0usize;
        let mut best_sentence_score: Option<i32> = None;
        let mut long_path_syls: Vec<Vec<SyllableId>> = Vec::new();
        for path in &full_paths {
            if path.segments.len() < 2 {
                continue;
            }
            let used_typo = path.segments.iter().any(|s| s.has_typo);
            let sentence_text: String = path.segments.iter().map(|s| s.word.as_ref()).collect();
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
            if !used_typo
                && syls.len() > MAX_EDGE_SYLS
                && syls.len() <= MAX_LEARNED_PHRASE_SYLS
                && !long_path_syls.iter().any(|s| s == &syls)
            {
                long_path_syls.push(syls.clone());
            }
            let rank_adj = tuning.sentence_rank_penalty[emitted_sentences.min(2)];
            emitted_sentences += 1;
            let sent_score = path.score
                + tuning.full_span_bonus_q8
                + (raw_tail.len() as i32 * tuning.coverage_weight_per_byte)
                + rank_adj;
            best_sentence_score = Some(best_sentence_score.map_or(sent_score, |cur| cur.max(sent_score)));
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
                score: sent_score,
                source: CandidateSource::Sentence,
                has_typo: used_typo,
            });
            if emitted_sentences >= 3 {
                break;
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

        let mut fresh_mru_indices: Vec<usize> = Vec::new();
        let mut best_fresh_mru_score: Option<i32> = None;
        for we in prefix_words.into_iter().take(120) {
            let source = if we.is_user {
                CandidateSource::UserPhrase
            } else if we.syl_len > 1 {
                CandidateSource::SystemPhrase
            } else {
                CandidateSource::SingleChar
            };
            let is_full = we.end as usize == raw_tail.len();
            let full_bonus = if is_full {
                if we.has_speculative_prefix {
                    tuning.full_span_bonus_q8 - tuning.segment_penalty_q8 - 450
                } else if we.has_prefix && we.syl_len >= 3 {
                    tuning.full_span_bonus_q8 - tuning.segment_penalty_q8 - 250
                } else {
                    tuning.full_span_bonus_q8 - tuning.segment_penalty_q8 + 400
                }
            } else {
                0
            };
            let coverage_bonus = (we.end as i32) * tuning.coverage_weight_per_byte;
            let len_bonus = (we.syl_len as i32) * 180;
            let score = we.base_score + full_bonus + coverage_bonus + len_bonus;
            let cand_idx = candidates.len();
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
                score,
                source,
                has_typo: we.has_typo,
            });
            if is_full
                && we.is_user
                && we.is_used
                && we.is_key_mru
                && !we.has_typo
                && !we.has_prefix
                && we.user_boost >= FRESH_KEY_MRU_BOOST_THRESHOLD
            {
                fresh_mru_indices.push(cand_idx);
                best_fresh_mru_score = Some(best_fresh_mru_score.map_or(score, |cur| cur.max(score)));
            }
        }

        // Supplement complete single-character homophones for the leading exact syllable(s) at
        // offset 0 so large homophone sets (e.g. `shi` with 83 chars including `屎` at #45, or
        // `yi` with 141 chars) are never truncated at Viterbi's per-node cap of 24.
        {
            let mut leading_edges: Vec<&SyllableEdge> = lattice
                .edges_from(0)
                .filter(|e| e.match_kind == MatchKind::Exact && e.penalty_q8 == 0)
                .collect();
            let best_first_end = best_boundaries.first().map(|&(_, end)| end);
            leading_edges.sort_by(|a, b| {
                let a_best = best_first_end == Some(a.end);
                let b_best = best_first_end == Some(b.end);
                b_best
                    .cmp(&a_best)
                    .then_with(|| b.end.cmp(&a.end))
                    .then_with(|| a.syllable.0.cmp(&b.syllable.0))
            });
            let mut single_buf: Vec<DictEntryRef<'_>> = Vec::with_capacity(160);
            let max_leading = if is_t9 { 3 } else { 2 };
            for edge in leading_edges.into_iter().take(max_leading) {
                system.lookup_exact_into(&[edge.syllable], LEADING_SINGLE_CHAR_LIMIT, &mut single_buf);
                let is_full = edge.end as usize == raw_tail.len();
                let full_bonus = if is_full {
                    tuning.full_span_bonus_q8 - tuning.segment_penalty_q8 + 400
                } else {
                    0
                };
                let coverage_bonus = (edge.end as i32) * tuning.coverage_weight_per_byte;
                let len_bonus = 180;
                for &entry in &single_buf {
                    if user.is_suppressed(entry.word) {
                        continue;
                    }
                    let score = entry.unigram_q8 as i32 + full_bonus + coverage_bonus + len_bonus;
                    candidates.push(Candidate {
                        text: entry.word.to_string(),
                        comment: String::new(),
                        consumed_bytes: edge.end as usize,
                        syllables: vec![edge.syllable],
                        boundaries: vec![(edge.start, edge.end)],
                        score,
                        source: CandidateSource::SingleChar,
                        has_typo: false,
                    });
                }
            }
        }

        // Also recall 6..=8 syllable learned phrases whose exact syllable path was decoded above.
        for syls in long_path_syls {
            for hit in user.lookup_exact_detailed(&syls, now_ms) {
                if !hit.is_used {
                    continue;
                }
                let sys_q8 = system
                    .lookup_unigram_q8(&syls, &hit.word)
                    .map(|q8| (q8 as i32) / 4)
                    .unwrap_or(-(UNKNOWN_USER_WORD_PENALTY_Q8 / 2));
                let full_bonus = tuning.full_span_bonus_q8 - tuning.segment_penalty_q8 + 400;
                let coverage_bonus = (raw_tail.len() as i32) * tuning.coverage_weight_per_byte;
                let len_bonus = (syls.len() as i32) * (tuning.multi_char_len_bonus_q8 + 180);
                let score = hit.boost as i32 + sys_q8 + full_bonus + coverage_bonus + len_bonus;
                let cand_idx = candidates.len();
                candidates.push(Candidate {
                    text: hit.word,
                    comment: String::new(),
                    consumed_bytes: raw_tail.len(),
                    syllables: hit.syllables,
                    boundaries: best_boundaries.clone(),
                    score,
                    source: CandidateSource::UserPhrase,
                    has_typo: false,
                });
                if hit.is_key_mru && hit.boost >= FRESH_KEY_MRU_BOOST_THRESHOLD {
                    fresh_mru_indices.push(cand_idx);
                    best_fresh_mru_score =
                        Some(best_fresh_mru_score.map_or(score, |cur| cur.max(score)));
                }
            }
        }

        // A freshly selected exact full-span UserPhrase must not be displaced by a multi-segment
        // Sentence split that accumulated segment/context bigrams across the same pinyin.
        if let (Some(sent_score), Some(best_mru)) = (best_sentence_score, best_fresh_mru_score) {
            if best_mru <= sent_score {
                let lift = (sent_score - best_mru) + 1;
                for idx in fresh_mru_indices {
                    candidates[idx].score += lift;
                }
            }
        }

        // 6. Single-letter MRU boost + Abbreviated/Mixed Pinyin (`sgsrf`, `meiyde`, `nh`)
        if config.enable_abbrev_pinyin && lattice.raw_len == 1 {
            let b = lower.as_bytes()[0];
            let single_letters: &[u8] = if is_t9 {
                t9_digit_letters(b)
            } else if b.is_ascii_lowercase() {
                std::slice::from_ref(&b)
            } else {
                &[]
            };
            for &ch in single_letters {
                if matches!(ch, b'i' | b'u' | b'v') {
                    continue;
                }
                for hit in user.lookup_initials_detailed(&[ch], now_ms, 8) {
                    if !hit.is_used {
                        continue;
                    }
                    candidates.push(Candidate {
                        text: hit.word,
                        comment: String::new(),
                        consumed_bytes: 1,
                        syllables: hit.syllables,
                        boundaries: vec![(0, 1)],
                        score: FULL_SPAN_BONUS_Q8 + hit.boost as i32 + 2400,
                        source: CandidateSource::UserPhrase,
                        has_typo: false,
                    });
                }
            }
        }
        if config.enable_abbrev_pinyin && lattice.raw_len >= 2 && lattice.raw_len <= 10 {
            let has_full_single_exact = lattice.edges.iter().any(|e| {
                e.start == 0
                    && e.end as usize == raw_tail.len()
                    && e.match_kind == MatchKind::Exact
                    && e.penalty_q8 == 0
            });
            let has_clean_full_exact = has_full_single_exact
                || word_edges.iter().any(|we| {
                    we.start == 0
                        && we.end as usize == raw_tail.len()
                        && !we.has_typo
                        && !we.has_prefix
                })
                || full_paths.iter().any(|p| {
                    p.segments.len() >= 2
                        && p.segments.iter().all(|s| !s.has_typo && !s.has_prefix)
                });

            // 6a. v2 SyllableTrie mixed & progressive prefix recall:
            //     Handles `Exact + Initial` (`wans`, T9 `9267` -> `晚上`), `Exact + Prefix`
            //     (`wansh`, T9 `92674` -> `晚上`), and multi-segment mixed queries
            //     (`weism` / T9 `93476` -> `为什么`, `meiyde` -> `没有的`) without flat
            //     initials-bucket Top-16 truncation.
            //     - Skipped when a single complete Exact syllable already covers `0..raw_len`
            //       (protects `gang` -> `刚` and T9 `746` -> `pin`/`qin`).
            //     - In Full Pinyin, also skipped when a clean exact full-span decode already exists
            //       (protects exact sentences like `jinronggang` / `quanzhuan`).
            let run_trie_patterns = system.has_syllable_trie()
                && !has_full_single_exact
                && (is_t9 || !has_clean_full_exact);
            if run_trie_patterns {
                let prev_hash = prev_committed.map(hash_str).unwrap_or(0);
                let patterns = collect_trie_patterns(&lattice, config.fuzzy_flags);
                let full_bonus = tuning.full_span_bonus_q8 - tuning.segment_penalty_q8 + 400;
                let coverage_bonus = (raw_tail.len() as i32) * tuning.coverage_weight_per_byte;
                for pat in patterns {
                    let (mask_penalty, len_bonus) = if is_t9 {
                        (
                            (pat.single_mask_count as i32) * 900
                                + (pat.multi_prefix_count as i32) * 550,
                            (pat.steps.len() as i32) * 180,
                        )
                    } else {
                        (
                            (pat.single_mask_count as i32) * 450
                                + (pat.multi_prefix_count as i32) * 300,
                            (pat.steps.len() as i32) * (180 + tuning.multi_char_len_bonus_q8),
                        )
                    };

                    let cand_boundaries = if matches!(pat.steps.first(), Some(SyllableStep::Exact(_))) {
                        pat.boundaries.clone()
                    } else {
                        Vec::new()
                    };

                    for hit in user.lookup_syllable_pattern(&pat.steps, now_ms, 8) {
                        let sys_base = system
                            .lookup_unigram_q8(&hit.syllables, &hit.word)
                            .map(i32::from)
                            .unwrap_or(-2200);
                        let user_adj = if !hit.is_used {
                            (hit.boost as i32).min(600) - UNKNOWN_USER_WORD_PENALTY_Q8
                        } else {
                            hit.boost as i32
                        };
                        let ctx_bi = if prev_hash != 0 {
                            let wh = hash_str(&hit.word);
                            (system.bigram_bonus_hashed(prev_hash, wh) as i32)
                                .clamp(-tuning.max_sys_bigram_q8, tuning.max_sys_bigram_q8)
                                + user.bigram_bonus_hashed(prev_hash, wh, now_ms) as i32
                        } else {
                            0
                        };
                        let score = sys_base
                            + user_adj
                            + ctx_bi
                            - mask_penalty
                            + full_bonus
                            + coverage_bonus
                            + len_bonus;
                        candidates.push(Candidate {
                            text: hit.word,
                            comment: String::new(),
                            consumed_bytes: raw_tail.len(),
                            syllables: hit.syllables,
                            boundaries: cand_boundaries.clone(),
                            score,
                            source: CandidateSource::Abbrev,
                            has_typo: false,
                        });
                    }

                    for entry in system.lookup_syllable_pattern(&pat.steps, 8) {
                        if user.is_suppressed(entry.word) {
                            continue;
                        }
                        let ctx_bi = if prev_hash != 0 {
                            let wh = hash_str(entry.word);
                            (system.bigram_bonus_hashed(prev_hash, wh) as i32)
                                .clamp(-tuning.max_sys_bigram_q8, tuning.max_sys_bigram_q8)
                                + user.bigram_bonus_hashed(prev_hash, wh, now_ms) as i32
                        } else {
                            0
                        };
                        let score = entry.unigram_q8 as i32
                            + ctx_bi
                            - mask_penalty
                            + full_bonus
                            + coverage_bonus
                            + len_bonus;
                        candidates.push(Candidate {
                            text: entry.word.to_string(),
                            comment: String::new(),
                            consumed_bytes: raw_tail.len(),
                            syllables: entry.syllables(),
                            boundaries: cand_boundaries.clone(),
                            score,
                            source: CandidateSource::Abbrev,
                            has_typo: false,
                        });
                    }
                }
            }

            // 6b. Pure/digraph abbreviation recall (`nh`, `gshm`, `zhgr`, `sgsrf`, T9 `476` -> `干什么`).
            //     On Full Pinyin with v2 `SyllableTrie`, use exact bitmask `zh`/`ch`/`sh` steps so
            //     `gshm` filters out `s*` words and lifts the 16-entry flat initials cap.
            if !is_t9 && system.has_syllable_trie() && !has_full_single_exact {
                let prev_hash = prev_committed.map(hash_str).unwrap_or(0);
                let full_seqs = collect_full_abbrev_step_seqs(&lattice, config.fuzzy_flags);
                for seq in full_seqs {
                    let cov = (seq.consumed as i32) * (COVERAGE_WEIGHT_PER_BYTE / 2);
                    let split_pen = (seq.digraph_splits as i32) * 450;
                    let mut user_emitted = 0usize;
                    for hit in user.lookup_initials_detailed(&seq.initials, now_ms, 24) {
                        if hit.syllables.len() != seq.steps.len()
                            || !seq
                                .steps
                                .iter()
                                .zip(hit.syllables.iter())
                                .all(|(st, &s)| st.matches(s))
                        {
                            continue;
                        }
                        let user_bonus = if !hit.is_used {
                            1500 - UNKNOWN_USER_WORD_PENALTY_Q8
                        } else if seq.consumed == raw_tail.len() {
                            2600
                        } else {
                            1500
                        };
                        candidates.push(Candidate {
                            text: hit.word,
                            comment: String::new(),
                            consumed_bytes: seq.consumed,
                            syllables: hit.syllables,
                            boundaries: Vec::new(),
                            score: hit.boost as i32 + cov + user_bonus - split_pen,
                            source: CandidateSource::Abbrev,
                            has_typo: false,
                        });
                        user_emitted += 1;
                        if user_emitted >= 8 {
                            break;
                        }
                    }
                    for entry in system.lookup_syllable_pattern(&seq.steps, 20) {
                        if user.is_suppressed(entry.word) {
                            continue;
                        }
                        let ctx_bi = if prev_hash != 0 {
                            let wh = hash_str(entry.word);
                            (system.bigram_bonus_hashed(prev_hash, wh) as i32)
                                .clamp(-tuning.max_sys_bigram_q8, tuning.max_sys_bigram_q8)
                                + user.bigram_bonus_hashed(prev_hash, wh, now_ms) as i32
                        } else {
                            0
                        };
                        let bonus = if seq.consumed == raw_tail.len() {
                            2600
                        } else {
                            -400
                        };
                        candidates.push(Candidate {
                            text: entry.word.to_string(),
                            comment: String::new(),
                            consumed_bytes: seq.consumed,
                            syllables: entry.syllables(),
                            boundaries: Vec::new(),
                            score: entry.unigram_q8 as i32 + ctx_bi + bonus + cov - split_pen,
                            source: CandidateSource::Abbrev,
                            has_typo: false,
                        });
                    }
                }
            } else {
                let mut abbrev_seqs = collect_abbrev_sequences(&lattice);
                if run_trie_patterns {
                    abbrev_seqs.retain(|(_, exact_constraints, _)| exact_constraints.is_empty());
                }
                if is_t9 && lattice.raw_len >= 3 {
                    let has_clean_full = candidates.iter().any(|c| {
                        c.consumed_bytes == raw_tail.len() && !c.has_typo
                    });
                    if !has_clean_full {
                        abbrev_seqs.extend(collect_t9_prefix_abbrevs(&lattice));
                    }
                }
                for (initials, exact_constraints, consumed) in abbrev_seqs {
                    let cov = (consumed as i32) * (COVERAGE_WEIGHT_PER_BYTE / 2);
                    let mix_bonus = (exact_constraints.len() as i32) * 350;
                    let user_limit = if exact_constraints.is_empty() { 8 } else { 24 };
                    let mut user_emitted = 0usize;
                    for hit in user.lookup_initials_detailed(&initials, now_ms, user_limit) {
                        if !exact_constraints.is_empty()
                            && !exact_constraints
                                .iter()
                                .all(|&(idx, req)| hit.syllables.get(idx) == Some(&req))
                        {
                            continue;
                        }
                        let user_bonus = if !hit.is_used {
                            1500 - UNKNOWN_USER_WORD_PENALTY_Q8
                        } else if consumed == raw_tail.len() {
                            2600
                        } else {
                            1500
                        };
                        candidates.push(Candidate {
                            text: hit.word,
                            comment: String::new(),
                            consumed_bytes: consumed,
                            syllables: hit.syllables,
                            boundaries: Vec::new(),
                            score: hit.boost as i32 + cov + mix_bonus + user_bonus,
                            source: CandidateSource::Abbrev,
                            has_typo: false,
                        });
                        user_emitted += 1;
                        if user_emitted >= 8 {
                            break;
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

            // 6c. Multi-segment Viterbi sentence assembly for pure-initial or mixed-initial strings
            //     (`wszgr` -> `我是中国人`, `jtwscsm` -> `今天晚上吃什么`, `tashism` -> `他是什么`)
            //     when no clean full-span Chinese candidate exists yet.
            let has_clean_full_chinese = candidates.iter().any(|c| {
                c.consumed_bytes == raw_tail.len()
                    && !c.has_typo
                    && !matches!(c.source, CandidateSource::RawAscii)
            });
            if !is_t9
                && system.has_syllable_trie()
                && !has_clean_full_chinese
                && (4..=12).contains(&lattice.raw_len)
            {
                let abbrev_sents = decode_abbrev_sentences(
                    &lattice,
                    prev_committed,
                    system,
                    user,
                    tuning,
                    config.fuzzy_flags,
                    now_ms,
                );
                candidates.extend(abbrev_sents);
            }

            // 6d. Full-Pinyin progressive prefix abbreviations (`wsmzqbjx` -> `为什么` at Page 1)
            //     when even multi-segment abbreviation assembly could not cover the whole string.
            let still_no_clean_full = !candidates.iter().any(|c| {
                c.consumed_bytes == raw_tail.len()
                    && !c.has_typo
                    && !matches!(c.source, CandidateSource::RawAscii)
            });
            if !is_t9
                && system.has_syllable_trie()
                && still_no_clean_full
                && lattice.raw_len >= 4
            {
                for seq in collect_full_pinyin_prefix_abbrevs(&lattice, config.fuzzy_flags) {
                    let cov = (seq.consumed as i32) * (COVERAGE_WEIGHT_PER_BYTE / 2);
                    let split_pen = (seq.digraph_splits as i32) * 450;
                    for hit in user.lookup_initials_detailed(&seq.initials, now_ms, 8) {
                        if hit.syllables.len() != seq.steps.len()
                            || !seq
                                .steps
                                .iter()
                                .zip(hit.syllables.iter())
                                .all(|(st, &s)| st.matches(s))
                        {
                            continue;
                        }
                        let user_bonus = if hit.is_used { 1500 } else { 400 };
                        candidates.push(Candidate {
                            text: hit.word,
                            comment: String::new(),
                            consumed_bytes: seq.consumed,
                            syllables: hit.syllables,
                            boundaries: Vec::new(),
                            score: hit.boost as i32 + cov + user_bonus - split_pen,
                            source: CandidateSource::Abbrev,
                            has_typo: false,
                        });
                    }
                    for entry in system.lookup_syllable_pattern(&seq.steps, 6) {
                        if user.is_suppressed(entry.word) {
                            continue;
                        }
                        candidates.push(Candidate {
                            text: entry.word.to_string(),
                            comment: String::new(),
                            consumed_bytes: seq.consumed,
                            syllables: entry.syllables(),
                            boundaries: Vec::new(),
                            score: entry.unigram_q8 as i32 + cov - 300 - split_pen,
                            source: CandidateSource::Abbrev,
                            has_typo: false,
                        });
                    }
                }
            }
        }

        // 7. Sort, project Simplified/Traditional, deduplicate
        candidates.sort_by(|a, b| b.score.cmp(&a.score).then_with(|| b.consumed_bytes.cmp(&a.consumed_bytes)));

        let mut seen = FxHashSet::with_capacity_and_hasher(
            candidates.len().min(MAX_CANDIDATES),
            Default::default(),
        );
        let mut deduped = Vec::with_capacity(candidates.len().min(MAX_CANDIDATES));
        for mut c in candidates {
            if user.is_suppressed(&c.text) {
                continue;
            }
            if config.charset == CharsetMode::Traditional
                && !matches!(c.source, CandidateSource::VMode | CandidateSource::Macro | CandidateSource::RawAscii)
            {
                c.text = system.convert_s2t(&c.text);
            }
            if !seen.contains(c.text.as_str()) {
                seen.insert(c.text.clone());
                deduped.push(c);
                if deduped.len() >= MAX_CANDIDATES {
                    break;
                }
            }
        }

        // Ensure 2nd and 3rd distinct sentences appear inside Page 1 (leaving slot `page_size - 1`
        // available for Step 9 single-character fallback, without displacing full-span UserPhrase
        // or CustomPhrase candidates). Skip forced Page-1 sentence injection for T9 inputs that
        // already have a complete single-syllable exact match covering the full input (e.g. `746` ->
        // `pin`/`qin`), so junk two-char splits (`qi+o` -> `弃哦`, `pi+o` -> `批哦`) cannot push
        // genuine homophones like `拼` off Page 1.
        let page_size = config.page_size.clamp(5, 9);
        let t9_has_full_single_exact = is_t9
            && lattice
                .edges_from(0)
                .any(|e| e.match_kind == MatchKind::Exact && e.penalty_q8 == 0 && e.end as usize == raw_tail.len());
        if !t9_has_full_single_exact {
            let is_protected_full_span = |c: &Candidate| -> bool {
                c.consumed_bytes == raw_tail.len()
                    && matches!(
                        c.source,
                        CandidateSource::UserPhrase | CandidateSource::CustomPhrase
                    )
            };
            let safe_page1_limit = page_size.saturating_sub(1);
            let mut extra_sentences: Vec<Candidate> = Vec::new();
            let mut idx = safe_page1_limit;
            while idx < deduped.len() {
                if deduped[idx].source == CandidateSource::Sentence {
                    extra_sentences.push(deduped.remove(idx));
                } else {
                    idx += 1;
                }
            }
            for sent in extra_sentences {
                let mut insert_at = deduped
                    .iter()
                    .position(|c| {
                        !is_protected_full_span(c)
                            && (c.consumed_bytes < raw_tail.len() || c.score <= sent.score)
                    })
                    .unwrap_or(deduped.len());
                if insert_at >= safe_page1_limit {
                    // Find the last non-protected slot inside `0..safe_page1_limit`
                    let fallback_pos = (0..safe_page1_limit.min(deduped.len()))
                        .rev()
                        .find(|&i| !is_protected_full_span(&deduped[i]));
                    if let Some(pos) = fallback_pos {
                        insert_at = pos;
                    } else {
                        insert_at = deduped.len().min(page_size);
                    }
                }
                deduped.insert(insert_at, sent);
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
        deduped.truncate(MAX_CANDIDATES);

        // 9. Keep single characters reachable: when a word-only first page is full (`shishi` ->
        // 事实/实施/试试/实时/适时/时时/实事), the character the user may want (`是`, `事`) would
        // only show up on page 2. Promote the best single character to the end of the first page.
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

        if let Some(top) = deduped.first() {
            if top.consumed_bytes == raw_tail.len() && !top.boundaries.is_empty() {
                best_boundaries = top.boundaries.clone();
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
    tuning: &DecoderTuning,
    now_ms: u64,
) -> Vec<WordEdge<'a>> {
    let mut by_start: Vec<Vec<&SyllableEdge>> = vec![Vec::new(); lattice.raw_len + 1];
    for e in &lattice.edges {
        if (e.start as usize) < lattice.raw_len {
            by_start[e.start as usize].push(e);
        }
    }
    if lattice.is_t9 {
        // In T9, each digit maps to 3-4 letters so a single offset often has 10-20 exact syllables.
        // Prioritize non-prefix, lower-penalty, LONGER syllables first (`shen` len 4 before `pi` len 2).
        for bucket in &mut by_start {
            bucket.sort_by(|a, b| {
                let a_pref = a.match_kind == MatchKind::Prefix;
                let b_pref = b.match_kind == MatchKind::Prefix;
                a_pref
                    .cmp(&b_pref)
                    .then_with(|| a.penalty_q8.cmp(&b.penalty_q8))
                    .then_with(|| (b.end - b.start).cmp(&(a.end - a.start)))
                    .then_with(|| a.syllable.0.cmp(&b.syllable.0))
            });
        }
    } else {
        // Prioritize Exact/Fuzzy before Typo, and non-Prefix before Prefix, so typo edges never
        // crowd out clean syllables inside `enum_paths`.
        for bucket in &mut by_start {
            bucket.sort_by_key(|e| {
                (
                    e.match_kind == MatchKind::Prefix,
                    e.match_kind == MatchKind::Typo,
                    std::cmp::Reverse(e.end.saturating_sub(e.start)),
                    e.penalty_q8,
                    e.syllable.0,
                )
            });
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
        // Never open a new word boundary (`start > 0`) at an un-apostrophed vowel hiatus that
        // bisects a valid `Exact` syllable (`qu | an'zhuang` inside `quan`, `quan'zhu | an`
        // inside `zhuan`). Intra-word hiatus phrases (`xi'an` -> `西安`, `qi'e` -> `企鹅`) start
        // before the hiatus and explicit apostrophes (`qu'anzhuang`, `quan'zhu'an`) are not
        // marked as vowel hiatuses, so both remain unaffected.
        if start > 0 && lattice.is_vowel_hiatus(start) {
            continue;
        }
        // Enumerate syllable paths of length 1..=5 starting at `start`
        path_syls.clear();
        path_bnds.clear();
        let mut path_budget = PathBudget::default();
        let edge_base = out.len();
        let mut emit_path = |end: usize,
                             syls: &[SyllableId],
                             bnds: &[(u16, u16)],
                             edge_penalty: i32,
                             has_typo: bool,
                             has_prefix: bool,
                             has_speculative_prefix: bool| {
            let total_penalty = edge_penalty;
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

            // A bulk-imported word the system dictionary has never seen gets no unigram
            // evidence: discount unused imports by `UNKNOWN_USER_WORD_PENALTY_Q8` so they
            // cannot shadow common system words (`异格` vs `一个`). Words the user actually
            // committed (`is_used`) resolve their exact system unigram even outside `sys_buf`'s
            // top-N window, and only take a mild OOV floor when genuinely absent.
            for hit in user.lookup_exact_detailed(syls, now_ms) {
                let sys_unigram = sys_buf
                    .iter()
                    .find(|e| e.word == hit.word)
                    .map(|e| e.unigram_q8)
                    .or_else(|| {
                        if hit.is_used {
                            system.lookup_unigram_q8(syls, &hit.word)
                        } else {
                            None
                        }
                    });
                let (base_sys_q8, base_boost) = if hit.is_used {
                    let q8 = match sys_unigram {
                        Some(q8) => (q8 as i32) / 4,
                        None => -(UNKNOWN_USER_WORD_PENALTY_Q8 / 2),
                    };
                    (q8, hit.boost as i32)
                } else {
                    let q8 = match sys_unigram {
                        Some(q8) => q8 as i32,
                        None => -UNKNOWN_USER_WORD_PENALTY_Q8,
                    };
                    (q8, (hit.boost as i32).min(120))
                };
                let base_score = base_boost + base_sys_q8 - total_penalty
                    + (syl_len as i32 * tuning.multi_char_len_bonus_q8);
                // Put user words on the same unigram scale as SystemDict inside Viterbi so
                // cross-segmentation splits (e.g. `ji'an` + `cha`) cannot outscore clean phrases.
                let viterbi_sys_q8 = match sys_unigram {
                    Some(q8) => q8 as i32,
                    None if hit.is_used => -2800,
                    None => -4200,
                };
                let viterbi_boost_cap = if !hit.is_used {
                    120
                } else if syl_len == 1 {
                    620
                } else {
                    1150
                };
                let viterbi_len_bonus = if syl_len > 1 {
                    (syl_len as i32) * tuning.multi_char_len_bonus_q8
                } else {
                    0
                };
                let viterbi_score = (hit.boost as i32).min(viterbi_boost_cap) + viterbi_sys_q8
                    - total_penalty
                    + viterbi_len_bonus;
                let (word_hash, first_char_hash, last_char_hash, char_len) =
                    word_hashes(&hit.word);
                out.push(WordEdge {
                    start: start as u16,
                    end: end as u16,
                    word: Cow::Owned(hit.word),
                    word_hash,
                    first_char_hash,
                    last_char_hash,
                    char_len,
                    syllables: syl_arr,
                    boundaries: bnd_arr,
                    syl_len: syl_len as u8,
                    base_score,
                    viterbi_score,
                    user_boost: hit.boost,
                    is_user: true,
                    is_used: hit.is_used,
                    is_key_mru: hit.is_key_mru,
                    has_typo,
                    has_prefix,
                    has_speculative_prefix,
                });
            }

            // Lookup system dict
            let len_bonus = if syl_len > 1 {
                (syl_len as i32) * tuning.multi_char_len_bonus_q8
            } else {
                0
            };
            for &entry in &sys_buf {
                if user.is_suppressed(entry.word) {
                    continue;
                }
                let (word_hash, first_char_hash, last_char_hash, char_len) =
                    word_hashes(entry.word);
                let score = entry.unigram_q8 as i32 - total_penalty + len_bonus;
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
                    base_score: score,
                    viterbi_score: score,
                    user_boost: 0,
                    is_user: false,
                    is_used: false,
                    is_key_mru: false,
                    has_typo,
                    has_prefix,
                    has_speculative_prefix,
                });
            }
        };

        if lattice.is_t9 {
            enum_paths_t9(
                start,
                lattice.raw_len,
                &by_start,
                &lattice.apostrophes,
                &mut emit_path,
            );
        } else {
            enum_paths(
                start,
                start,
                0,
                false,
                false,
                false,
                false,
                lattice.raw_len,
                &by_start,
                &lattice.apostrophes,
                &mut path_syls,
                &mut path_bnds,
                &mut path_budget,
                &mut emit_path,
            );
        }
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

#[derive(Default)]
struct PathBudget {
    exact: usize,
    typo: usize,
}

#[allow(clippy::too_many_arguments)]
fn enum_paths<F>(
    root_start: usize,
    pos: usize,
    acc_penalty: i32,
    acc_typo: bool,
    acc_alwayson_typo: bool,
    acc_prefix: bool,
    acc_speculative_prefix: bool,
    raw_len: usize,
    by_start: &[Vec<&SyllableEdge>],
    apostrophes: &[usize],
    syls: &mut Vec<SyllableId>,
    bnds: &mut Vec<(u16, u16)>,
    budget: &mut PathBudget,
    emit: &mut F,
) where
    F: FnMut(usize, &[SyllableId], &[(u16, u16)], i32, bool, bool, bool),
{
    if syls.len() >= 5 {
        return;
    }
    if acc_typo {
        if budget.typo >= 24 {
            return;
        }
    } else if budget.exact >= 64 && budget.typo >= 24 {
        return;
    }
    // Skip apostrophe boundary when continuing multi-syllable words
    let next_pos = if apostrophes.contains(&pos) { pos + 1 } else { pos };
    if next_pos >= by_start.len() {
        return;
    }

    // Iterate top 6 clean non-prefix edges plus up to 4 Typo edges and gated trailing Prefix edges.
    let mut exact_non_prefix_seen = 0usize;
    let mut typo_seen = 0usize;
    for &edge in &by_start[next_pos] {
        let is_prefix = edge.match_kind == MatchKind::Prefix;
        let is_typo = edge.match_kind == MatchKind::Typo;
        let is_alwayson_typo = is_typo && edge.penalty_q8 >= 980;
        if is_prefix {
            if edge.end as usize != raw_len {
                continue;
            }
            if !(syls.is_empty() || syls.len() == 1 || (syls.len() == 2 && root_start == 0)) {
                continue;
            }
        } else if is_typo {
            if (is_alwayson_typo && acc_alwayson_typo) || typo_seen >= 4 || budget.typo >= 24 {
                continue;
            }
            typo_seen += 1;
            budget.typo += 1;
        } else {
            if exact_non_prefix_seen >= 6 {
                continue;
            }
            if acc_typo {
                if budget.typo >= 24 {
                    continue;
                }
                budget.typo += 1;
            } else {
                if budget.exact >= 64 {
                    continue;
                }
                budget.exact += 1;
            }
            exact_non_prefix_seen += 1;
        }
        syls.push(edge.syllable);
        bnds.push((edge.start, edge.end));
        let new_pen = acc_penalty + edge.penalty_q8 as i32;
        let new_typo = acc_typo || is_typo;
        let new_alwayson_typo = acc_alwayson_typo || is_alwayson_typo;
        let new_prefix = acc_prefix || is_prefix;
        let new_speculative = acc_speculative_prefix || edge.is_speculative_prefix();

        emit(
            edge.end as usize,
            syls,
            bnds,
            new_pen,
            new_typo,
            new_prefix,
            new_speculative,
        );

        let can_recurse = !is_prefix && if new_typo { budget.typo < 24 } else { budget.exact < 64 };
        if can_recurse {
            enum_paths(
                root_start,
                edge.end as usize,
                new_pen,
                new_typo,
                new_alwayson_typo,
                new_prefix,
                new_speculative,
                raw_len,
                by_start,
                apostrophes,
                syls,
                bnds,
                budget,
                emit,
            );
        }

        syls.pop();
        bnds.pop();
    }
}

/// Breadth-first syllable-path enumerator for T9 lattices where each position has 10-20 valid
/// exact syllables. Emits every depth-1 syllable unconditionally (never starving longer syllables
/// like `shen` behind shorter `pi`/`qi`/`ri`/`si`) and expands depths 2..=5 longest-first with
/// bounded per-depth budgets so phrases like `426743663` (`gan'shen'me` -> `干什么`) are always
/// discovered in sub-millisecond time.
fn enum_paths_t9<F>(
    root_start: usize,
    raw_len: usize,
    by_start: &[Vec<&SyllableEdge>],
    apostrophes: &[usize],
    emit: &mut F,
) where
    F: FnMut(usize, &[SyllableId], &[(u16, u16)], i32, bool, bool, bool),
{
    struct PartialPath {
        end: usize,
        syls: [SyllableId; MAX_EDGE_SYLS],
        bnds: [(u16, u16); MAX_EDGE_SYLS],
        len: usize,
        penalty: i32,
        has_typo: bool,
    }

    let mut frontier: Vec<PartialPath> = Vec::with_capacity(24);
    let mut non_prefix_frontier = 0usize;
    let allow_head_single_prefix = root_start == 0
        && !by_start[0].iter().any(|e| e.match_kind != MatchKind::Prefix && e.end >= 2);
    for &edge in &by_start[root_start] {
        let is_prefix = edge.match_kind == MatchKind::Prefix;
        if is_prefix
            && edge.end as usize != raw_len
            && !(allow_head_single_prefix && edge.end == 1)
        {
            continue;
        }
        let syl_slice = [edge.syllable];
        let bnd_slice = [(edge.start, edge.end)];
        let pen = edge.penalty_q8 as i32;
        let has_typo = edge.match_kind == MatchKind::Typo;
        emit(
            edge.end as usize,
            &syl_slice,
            &bnd_slice,
            pen,
            has_typo,
            is_prefix,
            edge.is_speculative_prefix(),
        );

        if !is_prefix && non_prefix_frontier < 18 && (edge.end as usize) < raw_len {
            non_prefix_frontier += 1;
            let mut syls = [SyllableId::INVALID; MAX_EDGE_SYLS];
            let mut bnds = [(0u16, 0u16); MAX_EDGE_SYLS];
            syls[0] = edge.syllable;
            bnds[0] = (edge.start, edge.end);
            frontier.push(PartialPath {
                end: edge.end as usize,
                syls,
                bnds,
                len: 1,
                penalty: pen,
                has_typo,
            });
        }
    }

    // Per-depth expansion budgets (index = target syllable count 2..=5).
    const DEPTH_EMIT_BUDGET: [usize; 6] = [0, 0, 240, 320, 160, 80];
    const DEPTH_FRONTIER_CAP: [usize; 6] = [0, 18, 48, 36, 20, 0];
    const MAX_EDGES_PER_NODE: usize = 16;

    for depth in 2..=MAX_EDGE_SYLS {
        if frontier.is_empty() {
            break;
        }
        let emit_budget = DEPTH_EMIT_BUDGET[depth];
        let next_cap = DEPTH_FRONTIER_CAP[depth];
        let mut emitted = 0usize;
        let mut next_frontier: Vec<PartialPath> = Vec::with_capacity(next_cap.min(64));

        'outer: for cur in &frontier {
            let next_pos = if apostrophes.contains(&cur.end) {
                cur.end + 1
            } else {
                cur.end
            };
            if next_pos >= by_start.len() {
                continue;
            }
            let mut non_prefix_seen = 0usize;
            for &edge in &by_start[next_pos] {
                let is_prefix = edge.match_kind == MatchKind::Prefix;
                if is_prefix {
                    if edge.end as usize != raw_len {
                        continue;
                    }
                    if !(cur.len == 1 || (cur.len == 2 && root_start == 0)) {
                        continue;
                    }
                } else {
                    if non_prefix_seen >= MAX_EDGES_PER_NODE {
                        continue;
                    }
                    non_prefix_seen += 1;
                }

                let mut syls = cur.syls;
                let mut bnds = cur.bnds;
                syls[cur.len] = edge.syllable;
                bnds[cur.len] = (edge.start, edge.end);
                let new_len = cur.len + 1;
                let new_pen = cur.penalty + edge.penalty_q8 as i32;
                let new_typo = cur.has_typo || edge.match_kind == MatchKind::Typo;

                emit(
                    edge.end as usize,
                    &syls[..new_len],
                    &bnds[..new_len],
                    new_pen,
                    new_typo,
                    is_prefix,
                    edge.is_speculative_prefix(),
                );
                emitted += 1;

                if !is_prefix && next_cap > 0 && (edge.end as usize) < raw_len {
                    next_frontier.push(PartialPath {
                        end: edge.end as usize,
                        syls,
                        bnds,
                        len: new_len,
                        penalty: new_pen,
                        has_typo: new_typo,
                    });
                }

                if emitted >= emit_budget {
                    break 'outer;
                }
            }
        }

        if next_frontier.len() > next_cap {
            // Keep paths that span more digits with lower penalty so 3-4 letter syllables win.
            next_frontier.sort_by(|a, b| {
                a.penalty
                    .cmp(&b.penalty)
                    .then_with(|| b.end.cmp(&a.end))
            });
            next_frontier.truncate(next_cap);
        }
        frontier = next_frontier;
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
    path_hash: u32,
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
    tuning: &DecoderTuning,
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

    let beam_width = if lattice.is_t9 {
        tuning.beam_width.max(16)
    } else {
        tuning.beam_width.max(3)
    };
    let max_per_sig = tuning.max_per_state_sig.clamp(1, beam_width);
    let mut nodes: Vec<PathNode> = Vec::with_capacity(n * beam_width * 12);
    let mut beams: Vec<Vec<BeamState<'a>>> = vec![Vec::new(); n + 1];
    beams[0].push(BeamState {
        score: 0,
        last_word: prev_str,
        last_hash: init_last_hash,
        ctx_pair_hash: 0,
        path_hash: 0x811c_9dc5,
        last_char_hash: prev_last_ch_hash,
        last_char_len: prev_char_len,
        is_bos: init_is_bos,
        node_idx: None,
    });

    let mut kept_states: Vec<BeamState<'a>> = Vec::with_capacity(beam_width);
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
            let mut same_sig_count = 0usize;
            let mut exact_dup = false;
            for k in &kept_states {
                if k.last_hash == st.last_hash && k.ctx_pair_hash == st.ctx_pair_hash {
                    if k.path_hash == st.path_hash {
                        exact_dup = true;
                        break;
                    }
                    same_sig_count += 1;
                }
            }
            if !exact_dup && same_sig_count < max_per_sig {
                kept_states.push(st);
                if kept_states.len() >= beam_width {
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
                    (direct_sys + two_ctx_sys).clamp(-1200, tuning.max_sys_bigram_q8)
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
                    ((b1.max(b2) * 9) / 16).min(tuning.max_backoff_bigram_q8)
                } else {
                    0
                };
                let eos_bonus = if we.end as usize == n && !we.has_prefix && n >= 6 {
                    let eos_raw = system.bigram_bonus_hashed(we.word_hash, eos_hash) as i32;
                    if eos_raw < 0 {
                        eos_raw.max(-900)
                    } else {
                        (eos_raw / 2).min(tuning.max_eos_bigram_q8)
                    }
                } else {
                    0
                };
                let bi_usr = if state.is_bos {
                    0
                } else {
                    user.bigram_bonus_hashed(state.last_hash, we.word_hash, now_ms) as i32
                };
                let new_score = state.score
                    + we.viterbi_score
                    + bi_sys
                    + eos_bonus
                    + bi_usr
                    - tuning.segment_penalty_q8;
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
                let next_path_hash =
                    state.path_hash.wrapping_mul(0x0100_0193) ^ we.word_hash;
                beams[we.end as usize].push(BeamState {
                    score: new_score,
                    last_word: we.word.as_ref(),
                    last_hash: we.word_hash,
                    ctx_pair_hash: next_ctx_hash,
                    path_hash: next_path_hash,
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

    let final_limit = tuning.final_beam_width.max(3);
    let mut seen_sentences = FxHashSet::default();
    let mut top = Vec::new();
    let mut multi_seg_count = 0usize;
    for st in finals.into_iter().take(final_limit) {
        let segments = reconstruct_segments(word_edges, &nodes, st.node_idx);
        let is_multi = segments.len() >= 2;
        let text: String = segments.iter().map(|s| s.word.as_ref()).collect();
        if seen_sentences.insert(text) {
            if is_multi {
                multi_seg_count += 1;
            }
            top.push(BeamPath {
                score: st.score,
                segments,
            });
            if multi_seg_count >= 3 {
                break;
            }
        }
    }
    top
}

type AbbrevSeq = (Vec<u8>, Vec<(usize, SyllableId)>, usize);

#[derive(Debug, Clone, PartialEq, Eq)]
struct TriePattern {
    steps: Vec<SyllableStep>,
    boundaries: Vec<(u16, u16)>,
    exact_count: usize,
    multi_prefix_count: usize,
    single_mask_count: usize,
}

#[derive(Clone, Copy)]
enum TrieStepChoice {
    Exact { end: usize, syl: SyllableId },
    MultiPrefix { end: usize, mask: SyllableMask },
    SingleMask { end: usize, mask: SyllableMask },
}

fn digraph_initial_masks() -> &'static [SyllableMask; 3] {
    static MASKS: OnceLock<[SyllableMask; 3]> = OnceLock::new();
    MASKS.get_or_init(|| {
        [
            SyllableMask::from_prefix("zh"),
            SyllableMask::from_prefix("ch"),
            SyllableMask::from_prefix("sh"),
        ]
    })
}

/// Collect structured mixed/prefix syllable patterns covering `0..lattice.raw_len` for v2
/// `SyllableTrie` lookup. Collapses all T9 digit letters and multi-byte trailing prefixes into
/// single `SyllableMask` steps to avoid combinatorial fanout.
fn collect_trie_patterns(lattice: &SyllableLattice, fuzzy: FuzzyFlags) -> Vec<TriePattern> {
    let n = lattice.raw_len;
    if !(2..=10).contains(&n) {
        return Vec::new();
    }
    let bytes = lattice.clean_chars.as_bytes();
    let mut by_start: Vec<Vec<TrieStepChoice>> = vec![Vec::new(); n + 1];

    // 1) Multi-byte Exact (and Fuzzy) syllables from the lattice.
    for e in &lattice.edges {
        if matches!(e.match_kind, MatchKind::Exact | MatchKind::Fuzzy) && e.end > e.start + 1 {
            let start = e.start as usize;
            let end = e.end as usize;
            let list = &mut by_start[start];
            let dup = list.iter().any(|c| {
                matches!(c, TrieStepChoice::Exact { end: ce, syl } if *ce == end && *syl == e.syllable)
            });
            if !dup {
                list.push(TrieStepChoice::Exact {
                    end,
                    syl: e.syllable,
                });
            }
        }
    }

    // 2) Collapse all multi-byte trailing Prefix edges (`start..n`, len >= 2) into one mask per start.
    for (start, slot) in by_start.iter_mut().enumerate().take(n) {
        if n - start < 2 {
            continue;
        }
        let mut mask = SyllableMask::empty();
        for e in lattice.edges_from(start) {
            if e.match_kind == MatchKind::Prefix && e.end as usize == n {
                mask.insert(e.syllable);
            }
        }
        if !mask.is_empty() {
            slot.push(TrieStepChoice::MultiPrefix { end: n, mask });
        }
    }

    // 3) Digraph initials (`zh`, `ch`, `sh` mid-word) and single-byte initial / T9-digit mask.
    let digraphs = digraph_initial_masks();
    for (pos, slot) in by_start.iter_mut().enumerate().take(n) {
        if pos >= bytes.len() || bytes[pos] == b'\'' {
            continue;
        }
        if !lattice.is_t9 && pos + 2 < n && bytes[pos + 1] == b'h' {
            let digraph_idx = match bytes[pos] {
                b'z' => Some((0usize, FuzzyFlags::Z_ZH)),
                b'c' => Some((1usize, FuzzyFlags::C_CH)),
                b's' => Some((2usize, FuzzyFlags::S_SH)),
                _ => None,
            };
            if let Some((idx, fuzzy_flag)) = digraph_idx {
                let mut mask = digraphs[idx];
                if fuzzy.contains(fuzzy_flag) {
                    mask.union_with(&SyllableMask::from_initial_letter(bytes[pos]));
                }
                if !mask.is_empty() {
                    slot.push(TrieStepChoice::MultiPrefix {
                        end: pos + 2,
                        mask,
                    });
                }
            }
        }
        let mask = if lattice.is_t9 {
            SyllableMask::from_t9_digit(bytes[pos])
        } else if matches!(bytes[pos], b'i' | b'u' | b'v') {
            SyllableMask::empty()
        } else {
            SyllableMask::from_initial_letter(bytes[pos])
        };
        if !mask.is_empty() {
            slot.push(TrieStepChoice::SingleMask {
                end: pos + 1,
                mask,
            });
        }
    }

    // Prefer concrete longer spans first so bounded DFS explores Exact/MultiPrefix before wildcards.
    for list in &mut by_start {
        list.sort_by_key(|c| match *c {
            TrieStepChoice::Exact { end, syl } => (0u8, std::cmp::Reverse(end), syl.0),
            TrieStepChoice::MultiPrefix { end, .. } => (1u8, std::cmp::Reverse(end), 0),
            TrieStepChoice::SingleMask { end, .. } => (2u8, std::cmp::Reverse(end), 0),
        });
    }

    let mut results: Vec<TriePattern> = Vec::new();
    let mut steps: Vec<SyllableStep> = Vec::with_capacity(6);
    let mut bnds: Vec<(u16, u16)> = Vec::with_capacity(6);

    #[allow(clippy::too_many_arguments)]
    fn dfs(
        pos: usize,
        target_end: usize,
        by_start: &[Vec<TrieStepChoice>],
        apostrophes: &[usize],
        exact_count: usize,
        multi_prefix_count: usize,
        single_mask_count: usize,
        steps: &mut Vec<SyllableStep>,
        bnds: &mut Vec<(u16, u16)>,
        results: &mut Vec<TriePattern>,
    ) {
        if pos == target_end {
            if steps.len() >= 2
                && (exact_count + multi_prefix_count) >= 1
                && (multi_prefix_count + single_mask_count) >= 1
            {
                results.push(TriePattern {
                    steps: steps.clone(),
                    boundaries: bnds.clone(),
                    exact_count,
                    multi_prefix_count,
                    single_mask_count,
                });
            }
            return;
        }
        if steps.len() >= 6 || results.len() >= 64 {
            return;
        }
        let next_pos = if apostrophes.contains(&pos) {
            pos + 1
        } else {
            pos
        };
        if next_pos >= by_start.len() {
            return;
        }
        for &choice in &by_start[next_pos] {
            match choice {
                TrieStepChoice::Exact { end, syl } => {
                    steps.push(SyllableStep::Exact(syl));
                    bnds.push((next_pos as u16, end as u16));
                    dfs(
                        end,
                        target_end,
                        by_start,
                        apostrophes,
                        exact_count + 1,
                        multi_prefix_count,
                        single_mask_count,
                        steps,
                        bnds,
                        results,
                    );
                    bnds.pop();
                    steps.pop();
                }
                TrieStepChoice::MultiPrefix { end, mask } => {
                    steps.push(SyllableStep::Mask(mask));
                    bnds.push((next_pos as u16, end as u16));
                    dfs(
                        end,
                        target_end,
                        by_start,
                        apostrophes,
                        exact_count,
                        multi_prefix_count + 1,
                        single_mask_count,
                        steps,
                        bnds,
                        results,
                    );
                    bnds.pop();
                    steps.pop();
                }
                TrieStepChoice::SingleMask { end, mask } => {
                    // Limit consecutive single-byte masks to avoid wide multi-wildcard fanout.
                    if single_mask_count >= 2 {
                        continue;
                    }
                    steps.push(SyllableStep::Mask(mask));
                    bnds.push((next_pos as u16, end as u16));
                    dfs(
                        end,
                        target_end,
                        by_start,
                        apostrophes,
                        exact_count,
                        multi_prefix_count,
                        single_mask_count + 1,
                        steps,
                        bnds,
                        results,
                    );
                    bnds.pop();
                    steps.pop();
                }
            }
        }
    }

    dfs(
        0,
        n,
        &by_start,
        &lattice.apostrophes,
        0,
        0,
        0,
        &mut steps,
        &mut bnds,
        &mut results,
    );

    results.sort_by(|a, b| {
        b.exact_count
            .cmp(&a.exact_count)
            .then_with(|| b.multi_prefix_count.cmp(&a.multi_prefix_count))
            .then_with(|| a.steps.len().cmp(&b.steps.len()))
    });
    results.truncate(32);
    results
}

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
    let dfs_cap = if lattice.is_t9 { 96 } else { 16 };
    let out_cap = if lattice.is_t9 { 48 } else { 6 };
    abbrev_dfs(
        0,
        lattice.raw_len,
        &by_start,
        &lattice.apostrophes,
        dfs_cap,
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
    results.truncate(out_cap);
    results
}

/// For T9 inputs without a clean full-span decode (e.g. `4945464`), also gather 2..=4 digit
/// prefix abbreviations so users can lock high-frequency prefix words (`工作`/`关于`/`好像`)
/// instead of hitting an empty candidate bar.
fn collect_t9_prefix_abbrevs(lattice: &SyllableLattice) -> Vec<AbbrevSeq> {
    let max_prefix = lattice.raw_len.saturating_sub(1).min(4);
    if max_prefix < 2 {
        return Vec::new();
    }
    let mut by_start: Vec<Vec<AbbrevStep>> = vec![Vec::new(); lattice.raw_len + 1];
    for ae in &lattice.abbrev_edges {
        if (ae.start as usize) < max_prefix {
            by_start[ae.start as usize].push(AbbrevStep::Initial(ae.end as usize, ae.initial_letter));
        }
    }
    let mut all_results: Vec<AbbrevSeq> = Vec::new();
    let mut seq = Vec::new();
    let mut constraints = Vec::new();
    for target_end in (2..=max_prefix).rev() {
        let mut partial: Vec<AbbrevSeq> = Vec::new();
        seq.clear();
        constraints.clear();
        abbrev_dfs(
            0,
            target_end,
            &by_start,
            &lattice.apostrophes,
            24,
            &mut seq,
            &mut constraints,
            &mut partial,
        );
        partial.truncate(12);
        all_results.extend(partial);
    }
    all_results.dedup();
    all_results.truncate(24);
    all_results
}

#[allow(clippy::too_many_arguments)]
fn abbrev_dfs(
    pos: usize,
    target_end: usize,
    by_start: &[Vec<AbbrevStep>],
    apostrophes: &[usize],
    max_results: usize,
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
    if seq.len() >= 8 || results.len() >= max_results {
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
                abbrev_dfs(
                    end,
                    target_end,
                    by_start,
                    apostrophes,
                    max_results,
                    seq,
                    constraints,
                    results,
                );
                seq.pop();
            }
            AbbrevStep::Exact(end, letter, syl) => {
                let idx = seq.len();
                seq.push(letter);
                constraints.push((idx, syl));
                abbrev_dfs(
                    end,
                    target_end,
                    by_start,
                    apostrophes,
                    max_results,
                    seq,
                    constraints,
                    results,
                );
                constraints.pop();
                seq.pop();
            }
        }
    }
}

#[derive(Debug, Clone)]
struct AbbrevStepSeq {
    steps: Vec<SyllableStep>,
    initials: Vec<u8>,
    consumed: usize,
    digraph_splits: usize,
}

fn abbrev_mask_for_letter(ch: u8, fuzzy: FuzzyFlags) -> SyllableMask {
    let mut mask = SyllableMask::from_initial_letter(ch);
    if fuzzy.contains(FuzzyFlags::N_L) && matches!(ch, b'n' | b'l') {
        mask.union_with(&SyllableMask::from_initial_letter(b'n'));
        mask.union_with(&SyllableMask::from_initial_letter(b'l'));
    }
    if fuzzy.contains(FuzzyFlags::F_H) && matches!(ch, b'f' | b'h') {
        mask.union_with(&SyllableMask::from_initial_letter(b'f'));
        mask.union_with(&SyllableMask::from_initial_letter(b'h'));
    }
    if fuzzy.contains(FuzzyFlags::R_L) && matches!(ch, b'r' | b'l') {
        mask.union_with(&SyllableMask::from_initial_letter(b'r'));
        mask.union_with(&SyllableMask::from_initial_letter(b'l'));
    }
    if fuzzy.contains(FuzzyFlags::K_G) && matches!(ch, b'k' | b'g') {
        mask.union_with(&SyllableMask::from_initial_letter(b'k'));
        mask.union_with(&SyllableMask::from_initial_letter(b'g'));
    }
    mask
}

fn abbrev_mask_for_digraph(first: u8, fuzzy: FuzzyFlags) -> SyllableMask {
    let digraphs = digraph_initial_masks();
    let (idx, flag) = match first {
        b'z' => (0usize, FuzzyFlags::Z_ZH),
        b'c' => (1usize, FuzzyFlags::C_CH),
        b's' => (2usize, FuzzyFlags::S_SH),
        _ => return SyllableMask::empty(),
    };
    let mut mask = digraphs[idx];
    if fuzzy.contains(flag) {
        mask.union_with(&SyllableMask::from_initial_letter(first));
    }
    mask
}

#[derive(Clone, Copy)]
struct FullAbbrevChoice {
    end: usize,
    letter: u8,
    mask: SyllableMask,
    is_digraph_split: bool,
}

fn collect_full_abbrev_step_seqs(
    lattice: &SyllableLattice,
    fuzzy: FuzzyFlags,
) -> Vec<AbbrevStepSeq> {
    collect_abbrev_step_seqs_to(lattice, fuzzy, lattice.raw_len, 2, 8, 6)
}

fn collect_full_pinyin_prefix_abbrevs(
    lattice: &SyllableLattice,
    fuzzy: FuzzyFlags,
) -> Vec<AbbrevStepSeq> {
    let max_prefix = lattice.raw_len.saturating_sub(1).min(6);
    if max_prefix < 2 {
        return Vec::new();
    }
    let mut all = Vec::new();
    for target_end in (2..=max_prefix).rev() {
        let mut partial = collect_abbrev_step_seqs_to(lattice, fuzzy, target_end, 2, 6, 4);
        all.append(&mut partial);
    }
    all.truncate(16);
    all
}

fn collect_abbrev_step_seqs_to(
    lattice: &SyllableLattice,
    fuzzy: FuzzyFlags,
    target_end: usize,
    min_len: usize,
    max_len: usize,
    out_cap: usize,
) -> Vec<AbbrevStepSeq> {
    let bytes = lattice.clean_chars.as_bytes();
    let limit = target_end.min(bytes.len());
    if limit < 2 {
        return Vec::new();
    }
    let mut by_start: Vec<Vec<FullAbbrevChoice>> = vec![Vec::new(); limit + 1];
    for pos in 0..limit {
        let b = bytes[pos];
        if !b.is_ascii_lowercase() || matches!(b, b'i' | b'u' | b'v') {
            continue;
        }
        let has_digraph = pos + 1 < limit
            && bytes[pos + 1] == b'h'
            && matches!(b, b'z' | b'c' | b's');
        if has_digraph {
            let dmask = abbrev_mask_for_digraph(b, fuzzy);
            if !dmask.is_empty() {
                by_start[pos].push(FullAbbrevChoice {
                    end: pos + 2,
                    letter: b,
                    mask: dmask,
                    is_digraph_split: false,
                });
            }
        }
        let smask = abbrev_mask_for_letter(b, fuzzy);
        if !smask.is_empty() {
            by_start[pos].push(FullAbbrevChoice {
                end: pos + 1,
                letter: b,
                mask: smask,
                is_digraph_split: has_digraph,
            });
        }
    }

    let mut results: Vec<AbbrevStepSeq> = Vec::new();
    let mut steps: Vec<SyllableStep> = Vec::with_capacity(max_len);
    let mut initials: Vec<u8> = Vec::with_capacity(max_len);

    #[allow(clippy::too_many_arguments)]
    fn dfs(
        pos: usize,
        target_end: usize,
        min_len: usize,
        max_len: usize,
        by_start: &[Vec<FullAbbrevChoice>],
        apostrophes: &[usize],
        digraph_splits: usize,
        steps: &mut Vec<SyllableStep>,
        initials: &mut Vec<u8>,
        results: &mut Vec<AbbrevStepSeq>,
    ) {
        if pos == target_end {
            if steps.len() >= min_len {
                results.push(AbbrevStepSeq {
                    steps: steps.clone(),
                    initials: initials.clone(),
                    consumed: pos,
                    digraph_splits,
                });
            }
            return;
        }
        if steps.len() >= max_len || results.len() >= 16 {
            return;
        }
        let next_pos = if apostrophes.contains(&pos) {
            pos + 1
        } else {
            pos
        };
        if next_pos >= by_start.len() {
            return;
        }
        for &choice in &by_start[next_pos] {
            let next_splits = digraph_splits + usize::from(choice.is_digraph_split);
            if next_splits > 1 {
                continue;
            }
            steps.push(SyllableStep::Mask(choice.mask));
            initials.push(choice.letter);
            dfs(
                choice.end,
                target_end,
                min_len,
                max_len,
                by_start,
                apostrophes,
                next_splits,
                steps,
                initials,
                results,
            );
            initials.pop();
            steps.pop();
        }
    }

    dfs(
        0,
        limit,
        min_len,
        max_len,
        &by_start,
        &lattice.apostrophes,
        0,
        &mut steps,
        &mut initials,
        &mut results,
    );
    results.sort_by_key(|s| (s.digraph_splits, s.steps.len()));
    results.truncate(out_cap);
    results
}

#[derive(Clone, Copy)]
enum AbbrevToken {
    Exact {
        end: usize,
        syl: SyllableId,
    },
    Digraph {
        end: usize,
        mask: SyllableMask,
    },
    Consonant {
        end: usize,
        mask: SyllableMask,
        is_digraph_split: bool,
    },
}

impl AbbrevToken {
    #[inline]
    fn end(self) -> usize {
        match self {
            Self::Exact { end, .. } | Self::Digraph { end, .. } | Self::Consonant { end, .. } => {
                end
            }
        }
    }

    #[inline]
    fn to_step(self) -> SyllableStep {
        match self {
            Self::Exact { syl, .. } => SyllableStep::Exact(syl),
            Self::Digraph { mask, .. } | Self::Consonant { mask, .. } => SyllableStep::Mask(mask),
        }
    }
}

fn decode_abbrev_sentences(
    lattice: &SyllableLattice,
    prev_committed: Option<&str>,
    system: &SystemDict,
    user: &UserLexicon,
    tuning: &DecoderTuning,
    fuzzy: FuzzyFlags,
    now_ms: u64,
) -> Vec<Candidate> {
    let n = lattice.raw_len;
    let bytes = lattice.clean_chars.as_bytes();
    if n < 4 || bytes.len() != n {
        return Vec::new();
    }

    let mut tokens_from: Vec<Vec<AbbrevToken>> = vec![Vec::new(); n + 1];
    for e in &lattice.edges {
        if e.end > e.start + 1
            && ((e.match_kind == MatchKind::Exact && e.penalty_q8 == 0)
                || (fuzzy != FuzzyFlags::empty() && e.match_kind == MatchKind::Fuzzy))
        {
            let s = e.start as usize;
            let end = e.end as usize;
            if !tokens_from[s].iter().any(
                |t| matches!(t, AbbrevToken::Exact { end: te, syl } if *te == end && *syl == e.syllable),
            ) {
                tokens_from[s].push(AbbrevToken::Exact {
                    end,
                    syl: e.syllable,
                });
            }
        }
    }

    for pos in 0..n {
        let b = bytes[pos];
        if !b.is_ascii_lowercase() {
            continue;
        }
        let has_digraph =
            pos + 1 < n && bytes[pos + 1] == b'h' && matches!(b, b'z' | b'c' | b's');
        if has_digraph {
            let dmask = abbrev_mask_for_digraph(b, fuzzy);
            if !dmask.is_empty() {
                tokens_from[pos].push(AbbrevToken::Digraph {
                    end: pos + 2,
                    mask: dmask,
                });
            }
        }
        if !matches!(b, b'a' | b'e' | b'i' | b'o' | b'u' | b'v') {
            let smask = abbrev_mask_for_letter(b, fuzzy);
            if !smask.is_empty() {
                tokens_from[pos].push(AbbrevToken::Consonant {
                    end: pos + 1,
                    mask: smask,
                    is_digraph_split: has_digraph,
                });
            }
        }
    }

    // Quick reachability check: reject non-Abbrev words (`hello`, `window`, `apple`) in <1 us.
    let mut reachable = vec![false; n + 1];
    reachable[0] = true;
    for pos in 0..n {
        if !reachable[pos] {
            continue;
        }
        if bytes[pos] == b'\'' {
            reachable[pos + 1] = true;
            continue;
        }
        for tok in &tokens_from[pos] {
            reachable[tok.end()] = true;
        }
    }
    if !reachable[n] {
        return Vec::new();
    }

    for list in &mut tokens_from {
        list.sort_by_key(|t| match *t {
            AbbrevToken::Exact { end, syl } => (0u8, std::cmp::Reverse(end), syl.0),
            AbbrevToken::Digraph { end, .. } => (1u8, std::cmp::Reverse(end), 0),
            AbbrevToken::Consonant {
                end,
                is_digraph_split,
                ..
            } => (2u8 + u8::from(is_digraph_split), std::cmp::Reverse(end), 0),
        });
    }

    let mut word_edges: Vec<WordEdge<'_>> = Vec::with_capacity(n * 16);
    let mut sys_exact_buf: Vec<DictEntryRef<'_>> = Vec::with_capacity(8);

    for start in 0..n {
        if !reachable[start] || bytes[start] == b'\'' || tokens_from[start].is_empty() {
            continue;
        }
        struct SeqSpec {
            end: usize,
            steps: Vec<SyllableStep>,
            bnds: Vec<(u16, u16)>,
            mask_count: usize,
            digraph_count: usize,
            digraph_splits: usize,
            exact_count: usize,
        }
        let mut seqs: Vec<SeqSpec> = Vec::with_capacity(16);
        let mut steps: Vec<SyllableStep> = Vec::with_capacity(5);
        let mut bnds: Vec<(u16, u16)> = Vec::with_capacity(5);

        #[allow(clippy::too_many_arguments)]
        fn enum_token_seqs(
            pos: usize,
            tokens_from: &[Vec<AbbrevToken>],
            apostrophes: &[usize],
            mask_count: usize,
            digraph_count: usize,
            digraph_splits: usize,
            exact_count: usize,
            steps: &mut Vec<SyllableStep>,
            bnds: &mut Vec<(u16, u16)>,
            seqs: &mut Vec<SeqSpec>,
        ) {
            if steps.len() >= 5 || seqs.len() >= 20 {
                return;
            }
            let next_pos = if apostrophes.contains(&pos) {
                pos + 1
            } else {
                pos
            };
            if next_pos >= tokens_from.len() {
                return;
            }
            for &tok in &tokens_from[next_pos] {
                let (add_mask, add_digraph, add_split, add_exact) = match tok {
                    AbbrevToken::Exact { .. } => (0usize, 0usize, 0usize, 1usize),
                    AbbrevToken::Digraph { .. } => (1, 1, 0, 0),
                    AbbrevToken::Consonant {
                        is_digraph_split, ..
                    } => (1, 0, usize::from(is_digraph_split), 0),
                };
                if digraph_splits + add_split > 1 {
                    continue;
                }
                steps.push(tok.to_step());
                bnds.push((next_pos as u16, tok.end() as u16));
                seqs.push(SeqSpec {
                    end: tok.end(),
                    steps: steps.clone(),
                    bnds: bnds.clone(),
                    mask_count: mask_count + add_mask,
                    digraph_count: digraph_count + add_digraph,
                    digraph_splits: digraph_splits + add_split,
                    exact_count: exact_count + add_exact,
                });
                if steps.len() < 5 && seqs.len() < 20 {
                    enum_token_seqs(
                        tok.end(),
                        tokens_from,
                        apostrophes,
                        mask_count + add_mask,
                        digraph_count + add_digraph,
                        digraph_splits + add_split,
                        exact_count + add_exact,
                        steps,
                        bnds,
                        seqs,
                    );
                }
                bnds.pop();
                steps.pop();
            }
        }

        enum_token_seqs(
            start,
            &tokens_from,
            &lattice.apostrophes,
            0,
            0,
            0,
            0,
            &mut steps,
            &mut bnds,
            &mut seqs,
        );

        for seq in seqs {
            if seq.end < n && !reachable[seq.end] {
                continue;
            }
            let syl_len = seq.steps.len();
            let pen = (seq.mask_count as i32) * 240 - (seq.digraph_count as i32) * 30
                + (seq.digraph_splits as i32) * 120
                + if syl_len == 1 && seq.exact_count == 0 {
                    340
                } else {
                    0
                };
            let len_bonus = if syl_len > 1 {
                (syl_len as i32) * tuning.multi_char_len_bonus_q8
            } else {
                0
            };

            let mut bnd_arr = [(0u16, 0u16); MAX_EDGE_SYLS];
            bnd_arr[..syl_len].copy_from_slice(&seq.bnds[..syl_len]);

            if syl_len == 1 {
                if let SyllableStep::Exact(sid) = seq.steps[0] {
                    system.lookup_exact_into(&[sid], 4, &mut sys_exact_buf);
                    let mut syl_arr = [SyllableId::INVALID; MAX_EDGE_SYLS];
                    syl_arr[0] = sid;
                    for &entry in &sys_exact_buf {
                        if user.is_suppressed(entry.word) {
                            continue;
                        }
                        let (word_hash, first_char_hash, last_char_hash, char_len) =
                            word_hashes(entry.word);
                        let score = entry.unigram_q8 as i32 - pen;
                        word_edges.push(WordEdge {
                            start: start as u16,
                            end: seq.end as u16,
                            word: Cow::Borrowed(entry.word),
                            word_hash,
                            first_char_hash,
                            last_char_hash,
                            char_len,
                            syllables: syl_arr,
                            boundaries: bnd_arr,
                            syl_len: 1,
                            base_score: score,
                            viterbi_score: score,
                            user_boost: 0,
                            is_user: false,
                            is_used: false,
                            is_key_mru: false,
                            has_typo: false,
                            has_prefix: false,
                            has_speculative_prefix: false,
                        });
                    }
                    continue;
                }
            }

            let limit = if syl_len == 1 { 8 } else { 6 };
            let min_q8 = if syl_len == 1 { -2400 } else { -3600 };
            for entry in system.lookup_syllable_pattern(&seq.steps, limit) {
                if entry.unigram_q8 < min_q8 || user.is_suppressed(entry.word) {
                    continue;
                }
                let esyls = entry.syllables();
                if esyls.len() != syl_len {
                    continue;
                }
                let mut syl_arr = [SyllableId::INVALID; MAX_EDGE_SYLS];
                syl_arr[..syl_len].copy_from_slice(&esyls[..syl_len]);
                let (word_hash, first_char_hash, last_char_hash, char_len) =
                    word_hashes(entry.word);
                let score = entry.unigram_q8 as i32 - pen + len_bonus;
                word_edges.push(WordEdge {
                    start: start as u16,
                    end: seq.end as u16,
                    word: Cow::Borrowed(entry.word),
                    word_hash,
                    first_char_hash,
                    last_char_hash,
                    char_len,
                    syllables: syl_arr,
                    boundaries: bnd_arr,
                    syl_len: syl_len as u8,
                    base_score: score,
                    viterbi_score: score,
                    user_boost: 0,
                    is_user: false,
                    is_used: false,
                    is_key_mru: false,
                    has_typo: false,
                    has_prefix: false,
                    has_speculative_prefix: false,
                });
            }

            if syl_len >= 2 {
                for hit in user.lookup_syllable_pattern(&seq.steps, now_ms, 4) {
                    if !hit.is_used || hit.syllables.len() != syl_len {
                        continue;
                    }
                    let sys_q8 = system
                        .lookup_unigram_q8(&hit.syllables, &hit.word)
                        .map(i32::from)
                        .unwrap_or(-2800);
                    let mut syl_arr = [SyllableId::INVALID; MAX_EDGE_SYLS];
                    syl_arr[..syl_len].copy_from_slice(&hit.syllables[..syl_len]);
                    let (word_hash, first_char_hash, last_char_hash, char_len) =
                        word_hashes(&hit.word);
                    let vscore = (hit.boost as i32).min(1150) + sys_q8 - pen + len_bonus;
                    let bscore = hit.boost as i32 + (sys_q8 / 4) - pen + len_bonus;
                    word_edges.push(WordEdge {
                        start: start as u16,
                        end: seq.end as u16,
                        word: Cow::Owned(hit.word),
                        word_hash,
                        first_char_hash,
                        last_char_hash,
                        char_len,
                        syllables: syl_arr,
                        boundaries: bnd_arr,
                        syl_len: syl_len as u8,
                        base_score: bscore,
                        viterbi_score: vscore,
                        user_boost: hit.boost,
                        is_user: true,
                        is_used: true,
                        is_key_mru: hit.is_key_mru,
                        has_typo: false,
                        has_prefix: false,
                        has_speculative_prefix: false,
                    });
                }
            }
        }
    }

    if word_edges.is_empty() {
        return Vec::new();
    }

    let paths = run_beam_viterbi(
        lattice,
        &word_edges,
        prev_committed,
        system,
        user,
        tuning,
        now_ms,
    );
    let has_vowel = bytes
        .iter()
        .any(|b| matches!(b, b'a' | b'e' | b'i' | b'o' | b'u' | b'v'));

    let mut out = Vec::new();
    for path in paths {
        if path.segments.len() < 2 || path.segments.len() > 4 {
            continue;
        }
        let total_syls: usize = path.segments.iter().map(|s| s.syl_len as usize).sum();
        let multi_char_syls: usize = path
            .segments
            .iter()
            .filter(|s| s.syl_len >= 2)
            .map(|s| s.syl_len as usize)
            .sum();
        if multi_char_syls < 2 || multi_char_syls * 2 < total_syls {
            continue;
        }

        if has_vowel {
            let exact_seg_syls: usize = path
                .segments
                .iter()
                .flat_map(|s| s.boundaries_slice().iter())
                .filter(|&&(s, e)| e.saturating_sub(s) >= 2)
                .count();
            if exact_seg_syls < 2 {
                continue;
            }
        }

        let rank_adj = tuning.sentence_rank_penalty[out.len().min(2)];
        let text: String = path.segments.iter().map(|s| s.word.as_ref()).collect();
        let syls: Vec<SyllableId> = path
            .segments
            .iter()
            .flat_map(|s| s.syllables_slice().iter().copied())
            .collect();
        let first_is_exact = path.segments.first().is_some_and(|seg| {
            seg.boundaries_slice()
                .first()
                .is_some_and(|&(s, e)| e.saturating_sub(s) >= 2)
        });
        let bnds: Vec<(u16, u16)> = if first_is_exact {
            path.segments
                .iter()
                .flat_map(|s| s.boundaries_slice().iter().copied())
                .collect()
        } else {
            Vec::new()
        };
        let sent_score = path.score
            + tuning.full_span_bonus_q8
            + (n as i32 * tuning.coverage_weight_per_byte)
            + rank_adj;
        out.push(Candidate {
            text,
            comment: String::new(),
            consumed_bytes: n,
            syllables: syls,
            boundaries: bnds,
            score: sent_score,
            source: CandidateSource::Abbrev,
            has_typo: false,
        });
        if out.len() >= 3 {
            break;
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use zhuo_dict::{DictBuilder, RawWordEntry};
    use zhuo_pinyin::lookup_syllable;

    fn entry(word: &str, syls: &[&str], weight: f64) -> RawWordEntry {
        RawWordEntry {
            word: word.to_string(),
            syllables: syls.iter().map(|s| lookup_syllable(s).unwrap()).collect(),
            weight,
        }
    }

    #[test]
    fn nbest_emits_three_distinct_sentences_without_duplicating_single_segment() {
        let mut b = DictBuilder::new();
        b.add_entries([
            entry("在", &["zai"], 90_000.0),
            entry("再", &["zai"], 70_000.0),
            entry("讨论", &["tao", "lun"], 80_000.0),
            entry("逃论", &["tao", "lun"], 40_000.0),
            entry("讨", &["tao"], 5_000.0),
            entry("论", &["lun"], 5_000.0),
            entry("一下", &["yi", "xia"], 60_000.0),
            entry("测试", &["ce", "shi"], 50_000.0),
        ]);
        let sys = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let user = UserLexicon::in_memory();
        let cfg = EngineConfig {
            page_size: 7,
            ..EngineConfig::default()
        };

        let out = LatticeDecoder::decode(
            "zaitaolunyixia",
            None,
            &sys,
            &user,
            &cfg,
            1_764_050_000_000,
            480,
            false,
        );
        let sentences: Vec<&str> = out
            .candidates
            .iter()
            .take(cfg.page_size)
            .filter(|c| c.source == CandidateSource::Sentence)
            .map(|c| c.text.as_str())
            .collect();
        assert_eq!(sentences.len(), 3);
        assert_eq!(sentences[0], "在讨论一下");
        assert_eq!(sentences[1], "再讨论一下");
        assert_eq!(sentences[2], "在逃论一下");

        // Single-segment whole-span input (`ceshi` -> `测试`) must not duplicate as Sentence.
        let single_out = LatticeDecoder::decode(
            "ceshi",
            None,
            &sys,
            &user,
            &cfg,
            1_764_050_000_000,
            480,
            false,
        );
        let test_count = single_out
            .candidates
            .iter()
            .filter(|c| c.text == "测试")
            .count();
        assert_eq!(test_count, 1);
    }

    #[test]
    fn nbest_keeps_page1_single_char_fallback_english_ranking_and_user_phrase_priority() {
        let mut b = DictBuilder::new();
        b.add_entries([
            entry("是", &["shi"], 50_000.0),
            entry("事", &["shi"], 30_000.0),
            entry("好", &["hao"], 45_000.0),
            entry("号", &["hao"], 25_000.0),
            entry("你好", &["ni", "hao"], 10_000.0),
            entry("是好", &["shi", "hao"], 9_000.0),
            entry("事好", &["shi", "hao"], 8_000.0),
            entry("视好", &["shi", "hao"], 7_000.0),
            entry("市好", &["shi", "hao"], 6_000.0),
            entry("示好", &["shi", "hao"], 5_000.0),
            entry("式好", &["shi", "hao"], 4_000.0),
        ]);
        let sys = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let mut user = UserLexicon::in_memory();
        let shihao_syls = [lookup_syllable("shi").unwrap(), lookup_syllable("hao").unwrap()];
        user.record_commit("试好", &shihao_syls, None, 1_764_050_000_000);
        let cfg = EngineConfig {
            page_size: 5,
            ..EngineConfig::default()
        };

        let out = LatticeDecoder::decode(
            "shihao",
            None,
            &sys,
            &user,
            &cfg,
            1_764_050_000_000,
            480,
            false,
        );
        let page1: Vec<&Candidate> = out.candidates.iter().take(cfg.page_size).collect();
        // Full-span UserPhrase must remain on Page 1 even alongside N-best sentences.
        assert!(page1
            .iter()
            .any(|c| c.text == "试好" && c.source == CandidateSource::UserPhrase));
        // Best single char stays reachable on Page 1.
        assert!(page1.iter().any(|c| c.text.chars().count() == 1));
        // Clean pinyin without English memory must not displace Top-1 Chinese with RawAscii.
        assert_ne!(out.candidates[0].source, CandidateSource::RawAscii);
    }

    #[test]
    fn decoder_tuning_is_skipped_from_config_json() {
        let mut cfg = EngineConfig::default();
        cfg.tuning.beam_width = 16;
        let json = serde_json::to_string(&cfg).unwrap();
        assert!(!json.contains("beam_width"));
        assert!(!json.contains("sentence_rank_penalty"));
        let decoded: EngineConfig = serde_json::from_str(&json).unwrap();
        assert_eq!(decoded.tuning, DecoderTuning::default());
    }

    #[test]
    fn page1_single_character_fallback_holds_across_page_sizes_5_7_9() {
        let mut b = DictBuilder::new();
        let mut raw = vec![entry("世", &["shi"], 80_000.0), entry("好", &["hao"], 70_000.0)];
        for (idx, w) in [
            "十号", "实好", "时好", "事好", "世好", "石好", "市好", "视好", "试好", "室好",
        ]
        .iter()
        .enumerate()
        {
            raw.push(entry(w, &["shi", "hao"], 60_000.0 - idx as f64 * 1000.0));
        }
        b.add_entries(raw);
        let sys = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let user = UserLexicon::in_memory();

        for page_size in [5, 7, 9] {
            let cfg = EngineConfig {
                page_size,
                ..EngineConfig::default()
            };
            let out = LatticeDecoder::decode(
                "shihao",
                None,
                &sys,
                &user,
                &cfg,
                1_764_050_000_000,
                480,
                false,
            );
            assert!(
                out.candidates
                    .iter()
                    .take(page_size)
                    .any(|c| c.text == "世"),
                "page_size={page_size} dropped single-char fallback `世` from Page 1"
            );
        }
    }

    #[test]
    fn s2t_phrase_disambiguation_overrides_character_mapping() {
        let mut b = DictBuilder::new();
        b.add_entries([entry("头发", &["tou", "fa"], 50_000.0)]);
        b.add_s2t_chars([('头', '頭'), ('发', '發')]);
        b.add_s2t_phrases([("头发".into(), "頭髮".into())]);
        let sys = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let user = UserLexicon::in_memory();
        let cfg = EngineConfig {
            charset: CharsetMode::Traditional,
            ..EngineConfig::default()
        };
        let out = LatticeDecoder::decode("toufa", None, &sys, &user, &cfg, 1_764_050_000_000, 480, false);
        assert_eq!(out.candidates[0].text, "頭髮");
    }

    #[test]
    fn bigram_context_boosts_expected_continuation() {
        let mut b = DictBuilder::new();
        b.add_entries([
            entry("打", &["da"], 50_000.0),
            entry("大", &["da"], 50_000.0),
            entry("球", &["qiu"], 50_000.0),
            entry("求", &["qiu"], 50_000.0),
        ]);
        b.add_bigrams([("打".into(), "球".into(), 5_000.0)]);
        let sys = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let user = UserLexicon::in_memory();
        let cfg = EngineConfig::default();

        let out = LatticeDecoder::decode(
            "daqiu",
            None,
            &sys,
            &user,
            &cfg,
            1_764_050_000_000,
            480,
            false,
        );
        assert_eq!(out.candidates[0].text, "打球");
    }

    #[test]
    fn t9_head_initial_and_unsegmentable_digits_never_return_empty() {
        let mut b = DictBuilder::new();
        b.add_entries([
            entry("还", &["hai"], 80_000.0),
            entry("好", &["hao"], 90_000.0),
            entry("个", &["ge"], 95_000.0),
            entry("已经", &["yi", "jing"], 85_000.0),
            entry("关于", &["guan", "yu"], 70_000.0),
            entry("工作", &["gong", "zuo"], 75_000.0),
            entry("是", &["shi"], 99_000.0),
        ]);
        let sys = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let user = UserLexicon::in_memory();
        let cfg = EngineConfig::default();

        // `4945464` (`gwgjgmg`): `4` (g/h initial) + `945464` (`yi'jing`) must surface both
        // full-span mixed decode (`好已经`/`个已经`/`还已经`), prefix abbrev (`关于`/`工作`),
        // and single-char fallback (`个`/`好`/`还`) instead of an empty candidate list.
        let out = LatticeDecoder::decode(
            "4945464",
            Some("我"),
            &sys,
            &user,
            &cfg,
            1_764_050_000_000,
            480,
            true,
        );
        assert!(!out.candidates.is_empty(), "T9 4945464 produced zero candidates");
        assert!(
            out.candidates.iter().any(|c| c.text.ends_with("已经")),
            "expected mixed initial+full decode ending in 已经, got: {:?}",
            out.candidates.iter().map(|c| &c.text).collect::<Vec<_>>()
        );
        assert!(
            out.candidates.iter().any(|c| c.text == "个" || c.text == "好" || c.text == "工作"),
            "expected prefix fallback candidates for 4945464, got: {:?}",
            out.candidates.iter().map(|c| &c.text).collect::<Vec<_>>()
        );

        // Fully unsegmentable sequence (`7777`) must still surface prefix candidates.
        let unseg = LatticeDecoder::decode(
            "7777",
            None,
            &sys,
            &user,
            &cfg,
            1_764_050_000_000,
            480,
            true,
        );
        assert!(
            unseg.candidates.iter().any(|c| c.text == "是"),
            "T9 7777 must surface single-char prefix fallback, got: {:?}",
            unseg.candidates.iter().map(|c| &c.text).collect::<Vec<_>>()
        );
    }

    #[test]
    fn tiered_typo_recovers_prefix_masked_and_alwayson_swaps_without_displacing_valid_words() {
        let mut b = DictBuilder::new();
        b.add_entries([
            entry("检查", &["jian", "cha"], 700_000.0),
            entry("建设", &["jian", "she"], 680_000.0),
            entry("生活", &["sheng", "huo"], 800_000.0),
            entry("疑惑", &["yi", "huo"], 400_000.0),
            entry("一伙", &["yi", "huo"], 120_000.0),
            entry("以后", &["yi", "hou"], 850_000.0),
            entry("见", &["jian"], 400_000.0),
            entry("擦", &["ca"], 90_000.0),
            entry("汗", &["han"], 80_000.0),
            entry("色", &["se"], 200_000.0),
            entry("和", &["he"], 900_000.0),
            entry("生", &["sheng"], 500_000.0),
            entry("后", &["hou"], 600_000.0),
            entry("亦", &["yi"], 150_000.0),
            entry("或", &["huo"], 220_000.0),
        ]);
        let sys = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let user = UserLexicon::in_memory();
        let cfg = EngineConfig::default();

        for (raw, expected) in [
            ("jiancah", "检查"),
            ("jianseh", "建设"),
            ("shenghou", "生活"),
        ] {
            let out = LatticeDecoder::decode(
                raw,
                None,
                &sys,
                &user,
                &cfg,
                1_764_050_000_000,
                480,
                false,
            );
            assert_eq!(
                out.candidates.first().map(|c| c.text.as_str()),
                Some(expected),
                "expected `{expected}` #1 for `{raw}`, got {:?}",
                out.candidates.iter().take(5).map(|c| (&c.text, &c.comment)).collect::<Vec<_>>()
            );
            assert!(out.candidates[0].has_typo);
            assert_eq!(out.candidates[0].comment, "纠错");
        }

        // Valid words must never be displaced by vowel-swap typo alternatives.
        for (raw, expected) in [("yihuo", "疑惑"), ("yihou", "以后")] {
            let out = LatticeDecoder::decode(
                raw,
                None,
                &sys,
                &user,
                &cfg,
                1_764_050_000_000,
                480,
                false,
            );
            assert_eq!(
                out.candidates.first().map(|c| c.text.as_str()),
                Some(expected),
                "valid word `{expected}` displaced for `{raw}`: {:?}",
                out.candidates.iter().take(5).map(|c| (&c.text, &c.comment)).collect::<Vec<_>>()
            );
            assert!(!out.candidates[0].has_typo);
        }
    }

    #[test]
    fn user_hiatus_word_cannot_hijack_jiancha_and_best_boundaries_sync_with_top1() {
        let mut b = DictBuilder::new();
        b.add_entries([
            entry("检查", &["jian", "cha"], 600_000.0),
            entry("监察", &["jian", "cha"], 180_000.0),
            entry("吉安", &["ji", "an"], 5_000.0),
            entry("差", &["cha"], 90_000.0),
            entry("茶", &["cha"], 80_000.0),
        ]);
        let sys = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let ji = lookup_syllable("ji").unwrap();
        let an = lookup_syllable("an").unwrap();
        let jian = lookup_syllable("jian").unwrap();
        let cha = lookup_syllable("cha").unwrap();
        let now = 1_764_050_000_000u64;

        // 1) Heavily committed AND bulk-imported `吉安` (`ji'an`) must not hijack `jiancha`.
        let mut user = UserLexicon::in_memory();
        user.import_entries(&[("吉安".to_string(), vec![ji, an], 100)], 0);
        for i in 0..20u64 {
            user.record_commit("吉安", &[ji, an], None, now - 10_000 + i);
        }
        let cfg = EngineConfig::default();
        let out = LatticeDecoder::decode("jiancha", None, &sys, &user, &cfg, now, 480, false);
        assert_eq!(out.candidates[0].text, "检查");
        assert_eq!(out.best_boundaries, vec![(0, 4), (4, 7)]);

        // 2) When a full-span UserPhrase (`监察`) wins via fresh MRU over a competing split,
        //    `best_boundaries` must match the winning candidate's boundaries (`jian'cha`).
        let mut mru_user = UserLexicon::in_memory();
        for i in 0..20u64 {
            mru_user.record_commit("吉安", &[ji, an], None, now - 50_000 + i);
            mru_user.record_commit("差", &[cha], Some("吉安"), now - 50_000 + i);
        }
        mru_user.record_commit("监察", &[jian, cha], None, now - 1_000);
        let mru_out = LatticeDecoder::decode("jiancha", None, &sys, &mru_user, &cfg, now, 480, false);
        assert_eq!(mru_out.candidates[0].text, "监察");
        assert_eq!(mru_out.best_boundaries, vec![(0, 4), (4, 7)]);
    }

    #[test]
    fn mixed_exact_and_initial_or_digraph_beats_typo_guesses() {
        let mut b = DictBuilder::new();
        b.add_entries([
            entry("干什么", &["gan", "shen", "me"], 10_422.0),
            entry("干嘛", &["gan", "ma"], 18_341.0),
            entry("感冒", &["gan", "mao"], 11_954.0),
            entry("丧命", &["sang", "ming"], 1_441.0),
            entry("没什么", &["mei", "shen", "me"], 43_040.0),
            entry("妹妹", &["mei", "mei"], 45_000.0),
            entry("为什么", &["wei", "shen", "me"], 346_461.0),
        ]);
        let sys = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let user = UserLexicon::in_memory();
        let cfg = EngineConfig::default();
        let now = 1_764_050_000_000u64;

        for (raw, expected, expected_bnds) in [
            ("gansm", "干什么", vec![(0, 3), (3, 4), (4, 5)]),
            ("ganshm", "干什么", vec![(0, 3), (3, 5), (5, 6)]),
            ("meism", "没什么", vec![(0, 3), (3, 4), (4, 5)]),
            ("meishm", "没什么", vec![(0, 3), (3, 5), (5, 6)]),
            ("weism", "为什么", vec![(0, 3), (3, 4), (4, 5)]),
            ("weishm", "为什么", vec![(0, 3), (3, 5), (5, 6)]),
        ] {
            let out = LatticeDecoder::decode(raw, None, &sys, &user, &cfg, now, 480, false);
            assert_eq!(
                out.candidates.first().map(|c| c.text.as_str()),
                Some(expected),
                "`{raw}` expected `{expected}` #1, got {:?}",
                out.candidates
                    .iter()
                    .take(5)
                    .map(|c| (&c.text, &c.comment, c.score))
                    .collect::<Vec<_>>()
            );
            assert!(!out.candidates[0].has_typo);
            assert_eq!(out.best_boundaries, expected_bnds);
        }
    }

    #[test]
    fn pure_abbrev_digraph_filter_multi_segment_sentences_and_prefix_fallback() {
        let mut b = DictBuilder::new();
        b.add_entries([
            entry("干什么", &["gan", "shen", "me"], 100_000.0),
            entry("公司名", &["gong", "si", "ming"], 250_000.0),
            entry("中国人", &["zhong", "guo", "ren"], 200_000.0),
            entry("在个人", &["zai", "ge", "ren"], 350_000.0),
            entry("我是", &["wo", "shi"], 500_000.0),
            entry("今天晚上", &["jin", "tian", "wan", "shang"], 180_000.0),
            entry("吃什么", &["chi", "shen", "me"], 150_000.0),
            entry("他", &["ta"], 300_000.0),
            entry("他是", &["ta", "shi"], 160_000.0),
            entry("什么", &["shen", "me"], 420_000.0),
            entry("为什么", &["wei", "shen", "me"], 380_000.0),
            entry("我", &["wo"], 600_000.0),
            entry("人类的", &["ren", "lei", "de"], 150_000.0),
        ]);
        b.add_bigrams([
            ("我是".to_string(), "中国人".to_string(), 900.0),
            ("今天晚上".to_string(), "吃什么".to_string(), 800.0),
            ("他是".to_string(), "什么".to_string(), 700.0),
            ("我".to_string(), "人类的".to_string(), 600.0),
        ]);

        let sys = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let user = UserLexicon::in_memory();
        let cfg = EngineConfig::default();
        let now = 1_764_050_000_000u64;

        // 1) Digraph precision: `gshm` excludes `公司名` (`s`), `zhgr` excludes `在个人` (`z`).
        let gshm = LatticeDecoder::decode("gshm", None, &sys, &user, &cfg, now, 480, false);
        assert_eq!(gshm.candidates.first().map(|c| c.text.as_str()), Some("干什么"));
        assert!(gshm.candidates.iter().all(|c| c.text != "公司名"));

        let zhgr = LatticeDecoder::decode("zhgr", None, &sys, &user, &cfg, now, 480, false);
        assert_eq!(zhgr.candidates.first().map(|c| c.text.as_str()), Some("中国人"));
        assert!(zhgr.candidates.iter().all(|c| c.text != "在个人"));

        // 2) Multi-segment pure-abbrev & mixed-abbrev Viterbi sentences.
        for (raw, expected) in [
            ("wszgr", "我是中国人"),
            ("jtwscsm", "今天晚上吃什么"),
            ("woshizgr", "我是中国人"),
            ("tashism", "他是什么"),
        ] {
            let out = LatticeDecoder::decode(raw, None, &sys, &user, &cfg, now, 480, false);
            assert_eq!(
                out.candidates.first().map(|c| c.text.as_str()),
                Some(expected),
                "`{raw}` expected `{expected}` #1, got {:?}",
                out.candidates.iter().take(5).map(|c| &c.text).collect::<Vec<_>>()
            );
            assert!(!out.candidates[0].has_typo);
        }

        // 3) Full-Pinyin prefix progressive abbrev for unsegmentable long strings (`wsmqwert`).
        let pref = LatticeDecoder::decode("wsmqwert", None, &sys, &user, &cfg, now, 480, false);
        assert!(
            pref.candidates.iter().take(7).any(|c| c.text == "为什么" && c.consumed_bytes == 3),
            "expected `为什么` prefix on Page 1 for `wsmqwert`, got {:?}",
            pref.candidates.iter().take(7).map(|c| (&c.text, c.consumed_bytes)).collect::<Vec<_>>()
        );

        // 4) English words with vowels (`world`) must NOT be hijacked into abbrev sentences.
        let world = LatticeDecoder::decode("world", None, &sys, &user, &cfg, now, 480, false);
        assert_eq!(world.candidates.first().map(|c| c.text.as_str()), Some("world"));
    }
}

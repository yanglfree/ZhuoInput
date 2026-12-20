use crate::config::{
    ArrowKeysMode, CharsetMode, EngineConfig, InputMode, PunctuationMode, ShiftToggleAction,
};
use crate::decoder::{Candidate, CandidateSource, LatticeDecoder};
use crate::keymap::{KeyCode, KeyEvent, KeyEventKind, Modifiers};
use crate::punctuation::PunctuationState;
use rustc_hash::FxHashMap;
use std::path::Path;
use std::sync::{Arc, RwLock, RwLockReadGuard, RwLockWriteGuard};
use zhuo_handwriting::{HandwritingEngine, HandwritingError, Point, RecognizeOptions};

#[inline]
fn read_lock<T>(lock: &RwLock<T>) -> RwLockReadGuard<'_, T> {
    lock.read().unwrap_or_else(|poisoned| poisoned.into_inner())
}

#[inline]
fn write_lock<T>(lock: &RwLock<T>) -> RwLockWriteGuard<'_, T> {
    lock.write().unwrap_or_else(|poisoned| poisoned.into_inner())
}
use zhuo_dict::{
    import_auto_file, parse_custom_phrases, DictError, ImportedLexicon, SystemDict, UserLexicon,
    UserLexiconStats,
};
use zhuo_pinyin::{
    lookup_syllable, prefixes_of, t9_digit_letters, t9_digits_to_dag, MatchKind, SyllableId,
};

#[derive(Debug, Clone)]
pub struct CandidateView {
    pub index_in_page: usize,
    pub text: String,
    pub comment: String,
}

#[derive(Debug, Clone)]
pub struct KeyOutcome {
    pub consumed: bool,
    pub commit_text: Option<String>,
    pub preedit_text: String,
    pub preedit_caret_utf16: u32,
    pub candidates: Vec<CandidateView>,
    pub highlighted_in_page: usize,
    pub page_index: usize,
    pub total_pages: usize,
    pub has_prev_page: bool,
    pub has_next_page: bool,
    pub input_mode: InputMode,
    pub punctuation_mode: PunctuationMode,
    pub charset: CharsetMode,
    pub hud_badge: Option<String>,
}

#[derive(Debug, Clone)]
struct LockedSegment {
    text: String,
    raw_slice: String,
    syllables: Vec<SyllableId>,
}

#[derive(Debug, Clone)]
struct PendingLexiconCommit {
    segments: Vec<(String, Vec<SyllableId>)>,
    combined: Option<(String, Vec<SyllableId>)>,
    prev_committed_word: Option<String>,
    ts_ms: u64,
}

#[derive(Debug, Clone)]
struct LastCommitContext {
    code: String,
    text: String,
    committed_at_ms: u64,
    prev_committed_word: Option<String>,
    trailing_chars: usize,
    backspaces_seen: usize,
    demoted: bool,
    pending_lexicon: Option<PendingLexiconCommit>,
}

/// A candidate the user either dismissed without selecting or immediately deleted/undid after
/// committing, keyed by the code that produced it. Retyping the same code within the window
/// demotes it so the next candidate moves up to #1.
#[derive(Debug, Clone)]
pub struct RejectedCandidate {
    pub text: String,
    pub ts_ms: u64,
}

/// A dismissal or post-commit delete only counts when the user immediately retypes the same code.
/// Reusing the code much later means something else, so the entry expires quickly.
const REJECTION_WINDOW_MS: u64 = 10 * 1000;
const REJECTION_MAX_CODES: usize = 512;
const REJECTION_MAX_PER_CODE: usize = 16;

pub struct ZhuoEngineCore {
    pub system_dict: Arc<SystemDict>,
    pub user_lexicon: Arc<RwLock<UserLexicon>>,
    pub config: Arc<RwLock<EngineConfig>>,
    rejected: RwLock<FxHashMap<String, Vec<RejectedCandidate>>>,
    handwriting: RwLock<Option<Arc<HandwritingEngine>>>,
    handwriting_path: RwLock<Option<std::path::PathBuf>>,
}

impl ZhuoEngineCore {
    pub fn new(
        system_dict: SystemDict,
        user_lexicon: UserLexicon,
        config: EngineConfig,
    ) -> Self {
        Self {
            system_dict: Arc::new(system_dict),
            user_lexicon: Arc::new(RwLock::new(user_lexicon)),
            config: Arc::new(RwLock::new(config)),
            rejected: RwLock::new(FxHashMap::default()),
            handwriting: RwLock::new(None),
            handwriting_path: RwLock::new(None),
        }
    }

    pub fn open_from_paths<P: AsRef<std::path::Path>>(
        system_dict_path: P,
        user_dir: P,
    ) -> Result<Self, DictError> {
        let system_dict = SystemDict::open_mmap(&system_dict_path)?;
        let user_lexicon = UserLexicon::open_or_create(&user_dir)?;
        let config_path = user_dir.as_ref().join("config.json");
        let config = if config_path.exists() {
            std::fs::read_to_string(&config_path)
                .ok()
                .and_then(|s| serde_json::from_str::<EngineConfig>(&s).ok())
                .unwrap_or_default()
        } else {
            EngineConfig::default()
        };
        let core = Self::new(system_dict, user_lexicon, config);
        // Auto-probe `handwriting.zhand` adjacent to system_dict_path or inside user_dir.
        let mut probe_paths = Vec::with_capacity(2);
        if let Some(parent) = system_dict_path.as_ref().parent() {
            probe_paths.push(parent.join("handwriting.zhand"));
        }
        probe_paths.push(user_dir.as_ref().join("handwriting.zhand"));
        for candidate in probe_paths {
            if candidate.exists() && core.load_handwriting_model(&candidate).is_ok() {
                break;
            }
        }
        Ok(core)
    }

    pub fn load_handwriting_model<P: AsRef<Path>>(&self, path: P) -> Result<(), HandwritingError> {
        let path_ref = path.as_ref();
        {
            let cached = read_lock(&self.handwriting_path);
            if cached.as_deref() == Some(path_ref) && self.has_handwriting_model() {
                return Ok(());
            }
        }
        let engine = HandwritingEngine::open_mmap(path_ref)?;
        *write_lock(&self.handwriting) = Some(Arc::new(engine));
        *write_lock(&self.handwriting_path) = Some(path_ref.to_path_buf());
        Ok(())
    }

    pub fn has_handwriting_model(&self) -> bool {
        read_lock(&self.handwriting).is_some()
    }

    pub fn import_lexicon_file<P: AsRef<std::path::Path>>(
        &self,
        path: P,
        now_ms: u64,
    ) -> Result<(ImportedLexicon, usize), DictError> {
        let imported = import_auto_file(path)?;
        let rows: Vec<(String, Vec<SyllableId>, u32)> = imported
            .entries
            .iter()
            .map(|e| (e.word.clone(), e.syllables.clone(), e.weight as u32))
            .collect();
        let count = {
            let mut lex = write_lock(&self.user_lexicon);
            lex.import_entries(&rows, now_ms)
        };
        Ok((imported, count))
    }

    pub fn stats(&self) -> (u32, u32, UserLexiconStats) {
        let lex = read_lock(&self.user_lexicon);
        (
            self.system_dict.entry_count(),
            self.system_dict.bigram_count(),
            lex.stats(),
        )
    }

    pub fn reload_custom_phrases_tsv(&self, tsv: &str) {
        let phrases = parse_custom_phrases(tsv);
        let mut lex = write_lock(&self.user_lexicon);
        lex.set_custom_phrases(phrases);
    }

    pub fn flush_wal(&self) -> Result<(), DictError> {
        let mut lex = write_lock(&self.user_lexicon);
        lex.flush_wal()
    }

    pub fn shutdown(&self) -> Result<(), DictError> {
        let mut lex = write_lock(&self.user_lexicon);
        lex.shutdown_compact()
    }

    /// Remember that `text` for `code` was rejected (dismissed before commit or deleted right
    /// after commit), so retyping the same code within the window ranks it behind unseen peers.
    pub fn note_rejected_candidate(&self, code: &str, text: &str, ts_ms: u64) {
        if code.is_empty() || text.is_empty() {
            return;
        }
        let Ok(mut map) = self.rejected.write() else {
            return;
        };
        if map.len() >= REJECTION_MAX_CODES {
            map.clear();
        }
        let list = map.entry(code.to_string()).or_default();
        // Drop expired entries and refresh active ones so a multi-step correction chain
        // (`#1 -> del -> #2 -> del -> #3`) keeps earlier mistakes demoted until resolved.
        list.retain(|e| ts_ms.saturating_sub(e.ts_ms) <= REJECTION_WINDOW_MS);
        for entry in list.iter_mut() {
            entry.ts_ms = ts_ms;
        }
        if let Some(pos) = list.iter().position(|e| e.text == text) {
            let mut entry = list.remove(pos);
            entry.ts_ms = ts_ms;
            list.push(entry);
        } else {
            list.push(RejectedCandidate {
                text: text.to_string(),
                ts_ms,
            });
            if list.len() > REJECTION_MAX_PER_CODE {
                list.remove(0);
            }
        }
    }

    /// Candidates of `code` the user rejected, oldest first / newest last.
    pub fn rejected_texts(&self, code: &str, now_ms: u64) -> Vec<String> {
        let Ok(map) = self.rejected.read() else {
            return Vec::new();
        };
        let Some(list) = map.get(code) else {
            return Vec::new();
        };
        list.iter()
            .filter(|e| now_ms.saturating_sub(e.ts_ms) <= REJECTION_WINDOW_MS)
            .map(|e| e.text.clone())
            .collect()
    }

    /// The user finally picked the dismissed candidate: stop demoting it.
    pub fn clear_rejected_candidate(&self, code: &str, text: &str) {
        let Ok(mut map) = self.rejected.write() else {
            return;
        };
        if let Some(list) = map.get_mut(code) {
            list.retain(|e| e.text != text);
            if list.is_empty() {
                map.remove(code);
            }
        }
    }

    /// Clear all temporary demotions for `code` once the user accepts a commit and moves on.
    pub fn clear_rejected_code(&self, code: &str) {
        if code.is_empty() {
            return;
        }
        let Ok(mut map) = self.rejected.write() else {
            return;
        };
        map.remove(code);
    }

    /// When every candidate for `code` has been cycled through, keep only the most recently
    /// rejected candidate demoted so rotation wraps cleanly back to the earliest candidate.
    fn retain_only_latest_rejected(&self, code: &str) {
        let Ok(mut map) = self.rejected.write() else {
            return;
        };
        if let Some(list) = map.get_mut(code) {
            if list.len() > 1 {
                let latest = list.pop().unwrap();
                list.clear();
                list.push(latest);
            }
        }
    }

    pub fn create_session(self: &Arc<Self>) -> InputSession {
        InputSession::new(Arc::clone(self))
    }
}

pub struct InputSession {
    engine: Arc<ZhuoEngineCore>,
    input_mode: InputMode,
    raw_input: String,
    caret: usize,
    locked_segments: Vec<LockedSegment>,
    candidates: Vec<Candidate>,
    best_boundaries: Vec<(u16, u16)>,
    highlighted: usize,
    shift_down_alone: bool,
    shift_down_ts_ms: u64,
    caps_lock_active: bool,
    punct_state: PunctuationState,
    last_committed_word: Option<String>,
    last_commit: Option<LastCommitContext>,
    active_app_id: String,
    last_ts_ms: u64,
    last_tz_offset: i16,
    is_t9: bool,
    t9_syllable_filter: Option<String>,
}

impl InputSession {
    pub fn new(engine: Arc<ZhuoEngineCore>) -> Self {
        Self {
            engine,
            input_mode: InputMode::Chinese,
            raw_input: String::new(),
            caret: 0,
            locked_segments: Vec::new(),
            candidates: Vec::new(),
            best_boundaries: Vec::new(),
            highlighted: 0,
            shift_down_alone: false,
            shift_down_ts_ms: 0,
            caps_lock_active: false,
            punct_state: PunctuationState::default(),
            last_committed_word: None,
            last_commit: None,
            active_app_id: String::new(),
            last_ts_ms: 0,
            last_tz_offset: 0,
            is_t9: false,
            t9_syllable_filter: None,
        }
    }

    pub fn set_t9_mode(&mut self, enabled: bool) {
        self.is_t9 = enabled;
        self.reset_composition();
    }

    pub fn input_mode(&self) -> InputMode {
        self.input_mode
    }

    pub fn on_activate(&mut self, app_id: &str) -> KeyOutcome {
        self.active_app_id = app_id.to_string();
        let cfg = read_lock(&self.engine.config).clone();
        let base = app_id.rsplit(['/', '\\']).next().unwrap_or(app_id);
        if cfg
            .ascii_default_apps
            .iter()
            .any(|id| id == app_id || (!base.is_empty() && id.eq_ignore_ascii_case(base)))
        {
            self.input_mode = InputMode::Ascii;
        } else {
            self.input_mode = InputMode::Chinese;
        }
        self.finalize_last_commit_if_accepted();
        self.reset_composition();
        self.build_outcome(false, None, None)
    }

    pub fn on_deactivate(&mut self) -> Option<String> {
        let flushed = if !self.raw_input.is_empty() || !self.locked_segments.is_empty() {
            let mut text: String = self
                .locked_segments
                .iter()
                .map(|s| s.text.as_str())
                .collect();
            text.push_str(&self.raw_input);
            Some(text)
        } else {
            None
        };
        self.finalize_last_commit_if_accepted();
        self.reset_composition();
        let mut lex = write_lock(&self.engine.user_lexicon);
        let _ = lex.maybe_compact();
        flushed
    }

    pub fn reset_composition(&mut self) {
        self.raw_input.clear();
        self.caret = 0;
        self.locked_segments.clear();
        self.candidates.clear();
        self.best_boundaries.clear();
        self.highlighted = 0;
        self.t9_syllable_filter = None;
    }

    fn clamp_caret(&mut self) {
        self.caret = self.caret.min(self.raw_input.len());
        while self.caret > 0 && !self.raw_input.is_char_boundary(self.caret) {
            self.caret -= 1;
        }
    }

    fn insert_raw_char(&mut self, ch: char) {
        self.clamp_caret();
        self.raw_input.insert(self.caret, ch);
        self.caret += ch.len_utf8();
    }

    fn move_caret_char_left(&mut self) {
        self.clamp_caret();
        if self.caret > 0 {
            let mut prev = self.caret - 1;
            while prev > 0 && !self.raw_input.is_char_boundary(prev) {
                prev -= 1;
            }
            self.caret = prev;
        }
    }

    fn move_caret_char_right(&mut self) {
        self.clamp_caret();
        if self.caret < self.raw_input.len() {
            let mut next = self.caret + 1;
            while next < self.raw_input.len() && !self.raw_input.is_char_boundary(next) {
                next += 1;
            }
            self.caret = next;
        }
    }

    fn syllable_caret_stops(&self, is_shuangpin: bool) -> Vec<usize> {
        let len = self.raw_input.len();
        let mut stops = Vec::with_capacity(self.best_boundaries.len() * 2 + 2);
        stops.push(0);
        if !is_shuangpin && !self.is_v_mode_active() {
            for &(s, e) in &self.best_boundaries {
                let s = (s as usize).min(len);
                let e = (e as usize).min(len);
                if self.raw_input.is_char_boundary(s) {
                    stops.push(s);
                }
                if self.raw_input.is_char_boundary(e) {
                    stops.push(e);
                }
            }
        }
        stops.push(len);
        stops.sort_unstable();
        stops.dedup();
        stops
    }

    fn move_caret_syllable_left(&mut self, is_shuangpin: bool) {
        self.clamp_caret();
        let stops = self.syllable_caret_stops(is_shuangpin);
        if stops.len() > 2 {
            if let Some(target) = stops.iter().copied().rev().find(|&s| s < self.caret) {
                self.caret = target;
            }
        } else {
            self.move_caret_char_left();
        }
    }

    fn move_caret_syllable_right(&mut self, is_shuangpin: bool) {
        self.clamp_caret();
        let stops = self.syllable_caret_stops(is_shuangpin);
        if stops.len() > 2 {
            if let Some(target) = stops.iter().copied().find(|&s| s > self.caret) {
                self.caret = target;
            }
        } else {
            self.move_caret_char_right();
        }
    }

    fn flush_composition_raw(&mut self) -> Option<String> {
        if self.is_empty() {
            return None;
        }
        let mut out: String = self
            .locked_segments
            .iter()
            .map(|s| s.text.as_str())
            .collect();
        out.push_str(&self.raw_input);
        self.punct_state.observe_committed(&out);
        self.finalize_last_commit_if_accepted();
        self.reset_composition();
        Some(out)
    }

    pub fn toggle_input_mode(&mut self) -> KeyOutcome {
        let mut commit_text = None;
        if self.input_mode == InputMode::Chinese && !self.is_empty() {
            let action = read_lock(&self.engine.config).shift_toggle_action;
            match action {
                ShiftToggleAction::CommitRawAscii => {
                    let mut out: String = self
                        .locked_segments
                        .iter()
                        .map(|s| s.text.as_str())
                        .collect();
                    out.push_str(&self.raw_input);
                    self.remember_committed_english(&out);
                    self.last_commit = None;
                    commit_text = Some(out);
                }
                ShiftToggleAction::CommitCandidate => {
                    if let Some(c) = self.candidates.get(self.highlighted).cloned() {
                        self.finalize_last_commit_if_accepted();
                        let prev_committed = self.last_committed_word.clone();
                        let full_code = self.full_composition_code();
                        let mut out: String = self
                            .locked_segments
                            .iter()
                            .map(|s| s.text.as_str())
                            .collect();
                        out.push_str(&c.text);
                        if matches!(c.source, CandidateSource::RawAscii) {
                            if let Ok(mut lex) = self.engine.user_lexicon.write() {
                                lex.record_english_commit(&c.text, self.last_ts_ms);
                            }
                            self.last_commit = None;
                        } else {
                            let mut segments: Vec<(String, Vec<SyllableId>)> = self
                                .locked_segments
                                .iter()
                                .filter(|seg| !seg.syllables.is_empty())
                                .map(|seg| (seg.text.clone(), seg.syllables.clone()))
                                .collect();
                            if !c.syllables.is_empty() {
                                segments.push((c.text.clone(), c.syllables.clone()));
                            }
                            let pending = if segments.is_empty() {
                                None
                            } else {
                                Some(PendingLexiconCommit {
                                    segments,
                                    combined: None,
                                    prev_committed_word: prev_committed.clone(),
                                    ts_ms: self.last_ts_ms,
                                })
                            };
                            if !full_code.is_empty() {
                                self.record_last_commit(
                                    full_code,
                                    out.clone(),
                                    prev_committed,
                                    pending,
                                );
                            } else if let Some(p) = pending {
                                self.flush_pending_lexicon_commit(p);
                            }
                        }
                        self.last_committed_word = Some(c.text);
                        commit_text = Some(out);
                    }
                }
                ShiftToggleAction::DiscardPreedit => {
                    self.note_rejected_composition();
                    self.last_commit = None;
                }
            }
            self.reset_composition();
        } else {
            self.finalize_last_commit_if_accepted();
        }
        self.input_mode = match self.input_mode {
            InputMode::Chinese => InputMode::Ascii,
            InputMode::Ascii => InputMode::Chinese,
        };
        let badge = match self.input_mode {
            InputMode::Chinese => "中",
            InputMode::Ascii => "英",
        };
        self.build_outcome(true, commit_text, Some(badge.to_string()))
    }

    pub fn toggle_charset(&mut self) -> KeyOutcome {
        let new_charset = {
            let mut cfg = write_lock(&self.engine.config);
            cfg.charset = match cfg.charset {
                CharsetMode::Simplified => CharsetMode::Traditional,
                CharsetMode::Traditional => CharsetMode::Simplified,
            };
            cfg.charset
        };
        if !self.raw_input.is_empty() {
            self.redecode();
        }
        let badge = match new_charset {
            CharsetMode::Simplified => "简",
            CharsetMode::Traditional => "繁",
        };
        self.build_outcome(true, None, Some(badge.to_string()))
    }

    pub fn toggle_punctuation_mode(&mut self) -> KeyOutcome {
        let new_pm = {
            let mut cfg = write_lock(&self.engine.config);
            cfg.punctuation_mode = match cfg.punctuation_mode {
                PunctuationMode::Chinese => PunctuationMode::English,
                PunctuationMode::English => PunctuationMode::Chinese,
            };
            cfg.punctuation_mode
        };
        let badge = match new_pm {
            PunctuationMode::Chinese => "中标点",
            PunctuationMode::English => "英标点",
        };
        self.build_outcome(true, None, Some(badge.to_string()))
    }

    pub fn select_candidate_in_page(&mut self, index_in_page: usize) -> KeyOutcome {
        let page_size = read_lock(&self.engine.config).page_size.clamp(5, 9);
        let page = self.highlighted / page_size;
        let abs_idx = page * page_size + index_in_page;
        self.commit_candidate_at(abs_idx)
    }

    pub fn total_candidates(&self) -> usize {
        self.candidates.len()
    }

    pub fn candidates_range(&self, offset: usize, limit: usize) -> &[Candidate] {
        if offset >= self.candidates.len() || limit == 0 {
            return &[];
        }
        let end = offset.saturating_add(limit).min(self.candidates.len());
        &self.candidates[offset..end]
    }

    pub fn select_candidate_global(&mut self, abs_idx: usize) -> KeyOutcome {
        self.commit_candidate_at(abs_idx)
    }

    pub fn suppress_candidate_global(&mut self, abs_idx: usize) -> KeyOutcome {
        if let Some(cand) = self.candidates.get(abs_idx).cloned() {
            write_lock(&self.engine.user_lexicon).suppress_word(&cand.text);
            if self.raw_input.is_empty() {
                self.candidates.remove(abs_idx);
                if self.highlighted >= self.candidates.len() {
                    self.highlighted = self.candidates.len().saturating_sub(1);
                }
            } else {
                self.redecode();
            }
            return self.build_outcome(true, None, Some(format!("已删:{}", cand.text)));
        }
        self.build_outcome(false, None, None)
    }

    pub fn recognize_handwriting(&mut self, strokes: &[Vec<Point>]) -> KeyOutcome {
        self.raw_input.clear();
        self.caret = 0;
        self.locked_segments.clear();
        self.best_boundaries.clear();
        self.t9_syllable_filter = None;
        self.candidates.clear();
        self.highlighted = 0;

        if strokes.is_empty() {
            return self.build_outcome(true, None, None);
        }

        let hw_opt = read_lock(&self.engine.handwriting).clone();
        let Some(hw) = hw_opt else {
            return self.build_outcome(false, None, None);
        };

        let cfg = read_lock(&self.engine.config).clone();
        let prefer_traditional = cfg.charset == CharsetMode::Traditional;
        let prev_word = self.last_committed_word.clone();
        let lex = read_lock(&self.engine.user_lexicon);

        let raw_cands = hw.recognize_with_context(
            strokes,
            RecognizeOptions {
                limit: 32,
                prefer_traditional,
                include_ascii: true,
            },
            |ch_str| {
                let Some(prev) = prev_word.as_deref() else {
                    return 0.0;
                };
                let user_hits = lex.predict_next_words(prev, 8);
                if user_hits.iter().any(|w| w.starts_with(ch_str)) {
                    return 0.07;
                }
                let sys_bonus = self.engine.system_dict.bigram_bonus(prev, ch_str);
                if sys_bonus > 0 {
                    (sys_bonus as f32 / 12000.0).min(0.06)
                } else {
                    0.0
                }
            },
        );

        let mut seen_texts: Vec<String> = Vec::with_capacity(raw_cands.len());
        for cand in raw_cands {
            let display_text = if prefer_traditional {
                self.engine.system_dict.convert_s2t(&cand.text)
            } else {
                cand.text
            };
            if lex.is_suppressed(&display_text) || seen_texts.contains(&display_text) {
                continue;
            }
            seen_texts.push(display_text.clone());
            let comment = if cfg.handwriting_show_pinyin {
                cand.pinyin
            } else {
                String::new()
            };
            self.candidates.push(Candidate {
                text: display_text,
                comment,
                consumed_bytes: 0,
                syllables: Vec::new(),
                boundaries: Vec::new(),
                score: (cand.score * 10000.0) as i32,
                source: CandidateSource::Handwriting,
                has_typo: false,
            });
        }
        drop(lex);

        self.build_outcome(true, None, None)
    }

    pub fn commit_handwriting_candidate(&mut self, global_index: usize) -> KeyOutcome {
        let Some(cand) = self.candidates.get(global_index).cloned() else {
            return self.build_outcome(false, None, None);
        };
        let committed = cand.text;
        let now_ms = if self.last_ts_ms > 0 {
            self.last_ts_ms
        } else {
            1_764_050_000_000
        };
        if let Some(prev) = self.last_committed_word.as_deref() {
            if let Ok(mut lex) = self.engine.user_lexicon.write() {
                lex.record_bigram_only(prev, &committed, now_ms);
            }
        }
        self.last_committed_word = Some(committed.clone());
        self.punct_state.observe_committed(&committed);
        self.raw_input.clear();
        self.caret = 0;
        self.locked_segments.clear();
        self.best_boundaries.clear();
        self.t9_syllable_filter = None;

        self.populate_associative_candidates(&committed);
        self.build_outcome(true, Some(committed), None)
    }

    pub fn predict_next(&mut self, context_text: &str) -> KeyOutcome {
        self.raw_input.clear();
        self.caret = 0;
        self.locked_segments.clear();
        self.best_boundaries.clear();
        self.t9_syllable_filter = None;
        self.populate_associative_candidates(context_text);
        self.build_outcome(true, None, None)
    }

    fn populate_associative_candidates(&mut self, context_text: &str) {
        self.candidates.clear();
        self.highlighted = 0;
        let Some(last_ch) = context_text.chars().last() else {
            return;
        };
        let cfg = read_lock(&self.engine.config).clone();
        let prefer_traditional = cfg.charset == CharsetMode::Traditional;
        let lex = read_lock(&self.engine.user_lexicon);
        let hw_opt = read_lock(&self.engine.handwriting).clone();

        let mut seen: Vec<String> = Vec::with_capacity(24);
        let mut push_word = |raw_word: &str| -> bool {
            if seen.len() >= 24 {
                return true;
            }
            let display = if prefer_traditional {
                self.engine.system_dict.convert_s2t(raw_word)
            } else {
                raw_word.to_string()
            };
            if display.is_empty() || lex.is_suppressed(&display) || seen.contains(&display) {
                return false;
            }
            seen.push(display.clone());
            self.candidates.push(Candidate {
                text: display,
                comment: String::new(),
                consumed_bytes: 0,
                syllables: Vec::new(),
                boundaries: Vec::new(),
                score: 0,
                source: CandidateSource::Handwriting,
                has_typo: false,
            });
            seen.len() >= 24
        };

        // 1. User learned bigrams for full context or last character
        for w in lex.predict_next_words(context_text, 8) {
            if push_word(&w) {
                break;
            }
        }
        let mut ch_buf = [0u8; 4];
        let last_str = last_ch.encode_utf8(&mut ch_buf);
        if context_text != last_str {
            for w in lex.predict_next_words(last_str, 8) {
                if push_word(&w) {
                    break;
                }
            }
        }

        // 2. Precomputed associative continuations in .zhand
        if let Some(hw) = hw_opt {
            for w in hw.predict_assoc(last_ch, 16) {
                if push_word(w) {
                    break;
                }
            }
        }
        self.candidates.truncate(24);
    }

    pub fn move_caret(&mut self, delta: i32, by_syllable: bool) -> KeyOutcome {
        if self.is_empty() || delta == 0 {
            return self.build_outcome(!self.is_empty(), None, None);
        }
        let is_shuangpin = read_lock(&self.engine.config).pinyin_schema.is_shuangpin();
        let steps = delta.unsigned_abs();
        for _ in 0..steps {
            if delta < 0 {
                if by_syllable {
                    self.move_caret_syllable_left(is_shuangpin);
                } else {
                    self.move_caret_char_left();
                }
            } else if by_syllable {
                self.move_caret_syllable_right(is_shuangpin);
            } else {
                self.move_caret_char_right();
            }
        }
        self.build_outcome(true, None, None)
    }

    pub fn t9_syllables(&self) -> Vec<String> {
        if !self.is_t9 || self.raw_input.is_empty() {
            return Vec::new();
        }
        let lower = self.raw_input.to_ascii_lowercase();
        let raw_bytes = lower.as_bytes();
        let first_sep = raw_bytes.iter().position(|&b| b == b'\'').unwrap_or(raw_bytes.len());
        let head_digits = &raw_bytes[..first_sep];
        if head_digits.is_empty() {
            return Vec::new();
        }

        let mut best_rank: FxHashMap<String, usize> = FxHashMap::default();
        let mut cand_order: Vec<String> = Vec::new();
        for (rank, cand) in self.candidates.iter().enumerate() {
            if let Some(first_syl) = cand.syllables.first() {
                let matched_len = t9_matched_prefix_len(head_digits, first_syl.text().as_bytes());
                if matched_len > 0 {
                    let slice = &first_syl.text()[..matched_len];
                    if !best_rank.contains_key(slice) {
                        best_rank.insert(slice.to_string(), rank);
                        cand_order.push(slice.to_string());
                    }
                }
            }
        }

        let mut out: Vec<String> = Vec::new();
        let push_unique = |list: &mut Vec<String>, s: &str| {
            if !s.is_empty() && !list.iter().any(|x| x == s) {
                list.push(s.to_string());
            }
        };

        let cfg = read_lock(&self.engine.config);
        let lattice = t9_digits_to_dag(&lower, cfg.fuzzy_flags);

        // 1. Complete exact syllables covering the full leading segment (`0..first_sep`),
        //    ordered by their best ranked candidate (`pin`, `qin` for `746`).
        let mut full_exact: Vec<&str> = lattice
            .edges_from(0)
            .filter(|e| e.match_kind == MatchKind::Exact && e.end as usize == first_sep)
            .map(|e| e.syllable.text())
            .collect();
        full_exact.sort_by(|a, b| {
            let ra = best_rank.get(*a).copied().unwrap_or(usize::MAX);
            let rb = best_rank.get(*b).copied().unwrap_or(usize::MAX);
            ra.cmp(&rb).then_with(|| a.cmp(b))
        });
        for text in full_exact {
            push_unique(&mut out, text);
        }

        // 2. Unfinished prefix slices covering `0..first_sep` (e.g. `sho` -> `shou` for `746`),
        //    placed right after complete exact syllables so users can still tap `sho` if intended.
        if first_sep >= 2 {
            let mut full_prefix: Vec<&str> = lattice
                .edges_from(0)
                .filter(|e| e.match_kind == MatchKind::Prefix && e.end as usize == first_sep)
                .filter_map(|e| {
                    let txt = e.syllable.text();
                    (txt.len() > first_sep).then_some(&txt[..first_sep])
                })
                .collect();
            full_prefix.sort_by(|a, b| {
                let ra = best_rank.get(*a).copied().unwrap_or(usize::MAX);
                let rb = best_rank.get(*b).copied().unwrap_or(usize::MAX);
                ra.cmp(&rb).then_with(|| a.cmp(b))
            });
            full_prefix.dedup();
            for text in full_prefix {
                push_unique(&mut out, text);
            }
        }

        // 3. Shorter exact syllables at offset 0 (`pi`, `qi`, or `ni`/`mi` in multi-syllable input),
        //    ordered by best candidate rank then longest first.
        let mut shorter_exact: Vec<&str> = lattice
            .edges_from(0)
            .filter(|e| e.match_kind == MatchKind::Exact && (e.end as usize) < first_sep)
            .map(|e| e.syllable.text())
            .collect();
        shorter_exact.sort_by(|a, b| {
            let ra = best_rank.get(*a).copied().unwrap_or(usize::MAX);
            let rb = best_rank.get(*b).copied().unwrap_or(usize::MAX);
            ra.cmp(&rb)
                .then_with(|| b.len().cmp(&a.len()))
                .then_with(|| a.cmp(b))
        });
        for text in shorter_exact {
            push_unique(&mut out, text);
        }

        // 4. Any remaining candidate-derived digit-aligned prefixes (e.g. single-digit `6` -> `n`/`m`).
        for slice in &cand_order {
            push_unique(&mut out, slice);
        }

        // 5. Valid single-letter initials for the first digit so users can always disambiguate
        //    even on a single keypress (`6` -> m/n/o, `4` -> g/h).
        for &ch in t9_digit_letters(head_digits[0]) {
            if !matches!(ch, b'i' | b'u' | b'v') {
                let buf = [ch];
                if let Ok(s) = std::str::from_utf8(&buf) {
                    push_unique(&mut out, s);
                }
            }
        }
        out
    }

    pub fn filter_t9_syllable(&mut self, syllable: Option<&str>) -> KeyOutcome {
        if !self.is_t9 || self.raw_input.is_empty() {
            self.t9_syllable_filter = None;
            return self.build_outcome(false, None, None);
        }
        let next = syllable
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(|s| s.to_ascii_lowercase());
        if next == self.t9_syllable_filter {
            self.t9_syllable_filter = None;
        } else {
            self.t9_syllable_filter = next;
        }
        self.redecode();
        self.build_outcome(true, None, None)
    }

    pub fn step_page(&mut self, forward: bool) -> KeyOutcome {
        if self.candidates.is_empty() {
            return self.build_outcome(false, None, None);
        }
        let page_size = read_lock(&self.engine.config).page_size.clamp(5, 9);
        let cur_page = self.highlighted / page_size;
        let total_pages = self.candidates.len().div_ceil(page_size);
        let new_page = if forward {
            if cur_page + 1 < total_pages {
                cur_page + 1
            } else {
                cur_page
            }
        } else {
            cur_page.saturating_sub(1)
        };
        self.highlighted = new_page * page_size;
        self.build_outcome(true, None, None)
    }

    pub fn process_key(&mut self, event: KeyEvent) -> KeyOutcome {
        self.last_ts_ms = event.timestamp_ms;
        self.last_tz_offset = event.tz_offset_minutes;

        // 1. Handle Caps Lock toggles and bare Shift press/release transitions
        if event.key == KeyCode::CapsLock {
            if event.kind == KeyEventKind::KeyUp {
                return self.build_outcome(false, None, None);
            }
            let new_caps = if event.kind == KeyEventKind::FlagsChanged
                || event.modifiers.contains(Modifiers::CAPS_LOCK)
            {
                event.modifiers.contains(Modifiers::CAPS_LOCK)
            } else {
                !self.caps_lock_active
            };
            self.shift_down_alone = false;
            self.shift_down_ts_ms = 0;
            self.caps_lock_active = new_caps;
            if new_caps {
                let committed = self.flush_composition_raw();
                self.finalize_last_commit_if_accepted();
                return self.build_outcome(committed.is_some(), committed, Some("大写".to_string()));
            } else {
                let badge = match self.input_mode {
                    InputMode::Chinese => "中",
                    InputMode::Ascii => "英",
                };
                return self.build_outcome(false, None, Some(badge.to_string()));
            }
        }

        if event.kind == KeyEventKind::FlagsChanged {
            let caps_now = event.modifiers.contains(Modifiers::CAPS_LOCK);
            if caps_now != self.caps_lock_active {
                let turned_on = caps_now && !self.caps_lock_active;
                self.caps_lock_active = caps_now;
                if !matches!(
                    event.key,
                    KeyCode::ShiftLeft
                        | KeyCode::ShiftRight
                        | KeyCode::Control
                        | KeyCode::Alt
                        | KeyCode::Meta
                ) {
                    self.shift_down_alone = false;
                    self.shift_down_ts_ms = 0;
                    if caps_now {
                        let committed = self.flush_composition_raw();
                        return self.build_outcome(
                            committed.is_some(),
                            committed,
                            Some("大写".to_string()),
                        );
                    } else {
                        let badge = match self.input_mode {
                            InputMode::Chinese => "中",
                            InputMode::Ascii => "英",
                        };
                        return self.build_outcome(false, None, Some(badge.to_string()));
                    }
                } else if turned_on && !self.is_empty() {
                    self.shift_down_alone = false;
                    self.shift_down_ts_ms = 0;
                    let committed = self.flush_composition_raw();
                    return self.build_outcome(true, committed, Some("大写".to_string()));
                }
            }
            if matches!(event.key, KeyCode::ShiftLeft | KeyCode::ShiftRight) {
                let shift_now = event.modifiers.contains(Modifiers::SHIFT);
                let other_mod = event.modifiers.intersects(
                    Modifiers::CONTROL | Modifiers::ALT | Modifiers::META,
                );
                if shift_now && !other_mod {
                    self.shift_down_alone = true;
                    self.shift_down_ts_ms = event.timestamp_ms;
                } else if !shift_now {
                    let was_alone = self.shift_down_alone;
                    let held_ms = event.timestamp_ms.saturating_sub(self.shift_down_ts_ms);
                    self.shift_down_alone = false;
                    self.shift_down_ts_ms = 0;
                    if was_alone && !other_mod && held_ms <= 300 {
                        return self.toggle_input_mode();
                    }
                } else {
                    self.shift_down_alone = false;
                    self.shift_down_ts_ms = 0;
                }
            } else {
                self.shift_down_alone = false;
                self.shift_down_ts_ms = 0;
            }
            return self.build_outcome(false, None, None);
        }

        if event.kind == KeyEventKind::KeyUp {
            return self.build_outcome(false, None, None);
        }

        // Any KeyDown cancels bare-Shift status
        self.shift_down_alone = false;

        // 2. Global shortcuts (work in both Chinese and Ascii modes)
        if event.modifiers.contains(Modifiers::CONTROL)
            && event.modifiers.contains(Modifiers::SHIFT)
            && matches!(event.key, KeyCode::Char('f') | KeyCode::Char('F'))
        {
            return self.toggle_charset();
        }
        if event.modifiers.contains(Modifiers::CONTROL)
            && !event.modifiers.contains(Modifiers::SHIFT)
            && matches!(event.key, KeyCode::Char('.'))
        {
            return self.toggle_punctuation_mode();
        }

        // Delete/suppress highlighted candidate: Ctrl+Backspace only.
        // Cmd+Backspace clears the active composition without suppressing any word.
        if !self.is_empty() && event.key == KeyCode::Backspace {
            if event.modifiers.contains(Modifiers::CONTROL)
                && !event.modifiers.contains(Modifiers::META)
            {
                if let Some(cand) = self.candidates.get(self.highlighted).cloned() {
                    if let Ok(mut lex) = self.engine.user_lexicon.write() {
                        lex.suppress_word(&cand.text);
                    }
                    self.redecode();
                    return self.build_outcome(true, None, Some(format!("已删:{}", cand.text)));
                }
            } else if event.modifiers.contains(Modifiers::META)
                && !event.modifiers.contains(Modifiers::CONTROL)
            {
                self.reset_composition();
                return self.build_outcome(true, None, None);
            }
        }

        // Option+Left / Option+Right: single-letter caret navigation in both ArrowKeysModes
        if !self.is_empty()
            && self.input_mode == InputMode::Chinese
            && event.modifiers.contains(Modifiers::ALT)
            && !event
                .modifiers
                .intersects(Modifiers::CONTROL | Modifiers::META)
            && matches!(event.key, KeyCode::Left | KeyCode::Right)
        {
            match event.key {
                KeyCode::Left => self.move_caret_char_left(),
                KeyCode::Right => self.move_caret_char_right(),
                _ => {}
            }
            return self.build_outcome(true, None, None);
        }

        // Observe immediate post-commit Backspace (including Option/Ctrl+Backspace) or Undo
        // (`Cmd+Z` / `Ctrl+Z`) while idle in Chinese mode, keeping the key passthrough (`consumed = false`)
        // so the host editor still deletes or undoes the committed text.
        if self.is_empty() && self.input_mode == InputMode::Chinese {
            if event.key == KeyCode::Backspace {
                let whole_delete = event
                    .modifiers
                    .intersects(Modifiers::CONTROL | Modifiers::ALT | Modifiers::META);
                self.observe_post_commit_delete(event.timestamp_ms, whole_delete);
                self.punct_state.last_char_was_ascii_digit = false;
                return self.build_outcome(false, None, None);
            }
            let pure_undo = (event.modifiers.contains(Modifiers::META)
                || event.modifiers.contains(Modifiers::CONTROL))
                && !event.modifiers.intersects(Modifiers::SHIFT | Modifiers::ALT);
            if pure_undo && matches!(event.key, KeyCode::Char('z' | 'Z')) {
                self.observe_post_commit_delete(event.timestamp_ms, true);
                self.punct_state.last_char_was_ascii_digit = false;
                return self.build_outcome(false, None, None);
            }
        }

        // Pass through any non-Shift modifier combos (Cmd+C, Ctrl+A, etc.)
        if event
            .modifiers
            .intersects(Modifiers::CONTROL | Modifiers::ALT | Modifiers::META)
        {
            if self.is_empty() {
                self.finalize_last_commit_if_accepted();
            }
            return self.build_outcome(false, None, None);
        }

        // 3. ASCII mode: pass everything straight through
        if self.input_mode == InputMode::Ascii {
            self.finalize_last_commit_if_accepted();
            return self.build_outcome(false, None, None);
        }

        // 3b. Caps Lock active in Chinese mode: pass through uppercase ASCII directly
        // (and flush any leftover composition if FlagsChanged was bypassed).
        let caps_mod = event.modifiers.contains(Modifiers::CAPS_LOCK);
        if !caps_mod && self.caps_lock_active {
            self.caps_lock_active = false;
        }
        if caps_mod {
            self.caps_lock_active = true;
            if self.is_empty() {
                self.finalize_last_commit_if_accepted();
            }
            if let Some(mut flushed) = self.flush_composition_raw() {
                if let KeyCode::Char(ch) = event.key {
                    if !ch.is_control() {
                        let out_ch = if event.modifiers.contains(Modifiers::SHIFT) {
                            ch
                        } else {
                            ch.to_ascii_uppercase()
                        };
                        flushed.push(out_ch);
                        self.punct_state.observe_committed(&flushed);
                        return self.build_outcome(true, Some(flushed), None);
                    }
                }
                return self.build_outcome(true, Some(flushed), None);
            }
            if let KeyCode::Char(ch) = event.key {
                self.punct_state.last_char_was_ascii_digit = ch.is_ascii_digit();
            } else {
                self.punct_state.last_char_was_ascii_digit = false;
            }
            return self.build_outcome(false, None, None);
        }

        // 4. Chinese mode handling
        let is_composing = !self.is_empty();
        let cfg = read_lock(&self.engine.config).clone();

        if !is_composing {
            // Any non-delete/non-undo key after a commit means either the user accepted the commit
            // (so clear any stale demotion chain for that code) or is starting to retype right after
            // deleting it (demoted == true, so preserve the demotion list for the upcoming redecode).
            self.finalize_last_commit_if_accepted();
            if let KeyCode::Char(ch) = event.key {
                // Letters or Shuangpin ';' start composing
                let is_pinyin_start = ch.is_ascii_alphabetic()
                    || (cfg.pinyin_schema.is_shuangpin() && ch == ';' && cfg.pinyin_schema.allows_key_char(b';'))
                    || (self.is_t9 && (b'2'..=b'9').contains(&(ch as u8)));

                if is_pinyin_start {
                    // Uppercase first letter with Shift held -> check if direct ASCII or v-mode
                    self.insert_raw_char(ch);
                    self.redecode();
                    return self.build_outcome(true, None, None);
                }

                // Digits update smart numeric punctuation context and pass through
                if ch.is_ascii_digit() {
                    self.punct_state.last_char_was_ascii_digit = true;
                    return self.build_outcome(false, None, None);
                }

                // Chinese punctuation mapping
                if cfg.punctuation_mode == PunctuationMode::Chinese {
                    if let Some(mapped) = self
                        .punct_state
                        .map_chinese_punct(ch, cfg.smart_numeric_punct)
                    {
                        return self.build_outcome(true, Some(mapped.to_string()), None);
                    }
                } else {
                    self.punct_state.last_char_was_ascii_digit = false;
                }
                return self.build_outcome(false, None, None);
            }
            self.punct_state.last_char_was_ascii_digit = false;
            return self.build_outcome(false, None, None);
        }

        // 5. While composing
        match event.key {
            KeyCode::Backspace => {
                self.t9_syllable_filter = None;
                if self.raw_input.len() <= 1 && self.locked_segments.is_empty() && !self.is_empty() {
                    self.note_rejected_composition();
                }
                self.clamp_caret();
                if self.caret > 0 {
                    let mut prev = self.caret - 1;
                    while prev > 0 && !self.raw_input.is_char_boundary(prev) {
                        prev -= 1;
                    }
                    self.raw_input.remove(prev);
                    self.caret = prev;
                    if self.raw_input.is_empty() && !self.locked_segments.is_empty() {
                        // Unlock last progressive segment back into raw_input
                        if let Some(seg) = self.locked_segments.pop() {
                            self.raw_input = seg.raw_slice;
                            self.caret = self.raw_input.len();
                        }
                    }
                } else if let Some(seg) = self.locked_segments.pop() {
                    let tail = std::mem::take(&mut self.raw_input);
                    let unlocked_len = seg.raw_slice.len();
                    self.raw_input = format!("{}{}", seg.raw_slice, tail);
                    self.caret = unlocked_len;
                }
                if self.is_empty() {
                    self.reset_composition();
                } else {
                    self.redecode();
                }
                self.build_outcome(true, None, None)
            }
            KeyCode::Delete => {
                self.t9_syllable_filter = None;
                self.clamp_caret();
                if self.caret < self.raw_input.len() {
                    self.raw_input.remove(self.caret);
                }
                if self.is_empty() {
                    self.reset_composition();
                } else {
                    self.redecode();
                }
                self.build_outcome(true, None, None)
            }
            KeyCode::Escape => {
                self.note_rejected_composition();
                self.reset_composition();
                self.build_outcome(true, None, None)
            }
            KeyCode::Return => {
                let mut text: String = self
                    .locked_segments
                    .iter()
                    .map(|s| s.text.as_str())
                    .collect();
                text.push_str(&self.raw_input);
                self.remember_committed_english(&text);
                self.last_commit = None;
                self.reset_composition();
                self.punct_state.observe_committed(&text);
                self.build_outcome(true, Some(text), None)
            }
            KeyCode::Space => self.commit_candidate_at(self.highlighted),
            KeyCode::Home => {
                self.caret = 0;
                self.build_outcome(true, None, None)
            }
            KeyCode::End => {
                self.caret = self.raw_input.len();
                self.build_outcome(true, None, None)
            }
            KeyCode::Left => {
                if cfg.arrow_keys_mode == ArrowKeysMode::PreeditCaret {
                    self.move_caret_syllable_left(cfg.pinyin_schema.is_shuangpin());
                } else {
                    self.highlighted = self.highlighted.saturating_sub(1);
                }
                self.build_outcome(true, None, None)
            }
            KeyCode::Right => {
                if cfg.arrow_keys_mode == ArrowKeysMode::PreeditCaret {
                    self.move_caret_syllable_right(cfg.pinyin_schema.is_shuangpin());
                } else if self.highlighted + 1 < self.candidates.len() {
                    self.highlighted += 1;
                }
                self.build_outcome(true, None, None)
            }
            KeyCode::Up => {
                self.highlighted = self.highlighted.saturating_sub(1);
                self.build_outcome(true, None, None)
            }
            KeyCode::Down | KeyCode::Tab => {
                if self.highlighted + 1 < self.candidates.len() {
                    self.highlighted += 1;
                }
                self.build_outcome(true, None, None)
            }
            KeyCode::PageUp => self.step_page(false),
            KeyCode::PageDown => self.step_page(true),
            KeyCode::Char('-' | '[') => self.step_page(false),
            KeyCode::Char('=' | ']') => self.step_page(true),
            KeyCode::Char(ch) if ('1'..='9').contains(&ch) => {
                if self.is_t9 {
                    if ('2'..='9').contains(&ch) {
                        self.t9_syllable_filter = None;
                        self.insert_raw_char(ch);
                        self.redecode();
                        return self.build_outcome(true, None, None);
                    }
                    // '1' acts as explicit syllable separator in T9 composition
                    if !self.raw_input.is_empty() && !self.raw_input.ends_with('\'') {
                        self.t9_syllable_filter = None;
                        self.insert_raw_char('\'');
                        self.redecode();
                    }
                    return self.build_outcome(true, None, None);
                }
                // In v-mode, digits belong to the expression/number!
                if self.is_v_mode_active() {
                    self.insert_raw_char(ch);
                    self.redecode();
                    return self.build_outcome(true, None, None);
                }
                let idx_in_page = (ch as usize) - ('1' as usize);
                let page_size = cfg.page_size.clamp(5, 9);
                if idx_in_page < page_size {
                    self.select_candidate_in_page(idx_in_page)
                } else {
                    self.build_outcome(true, None, None)
                }
            }
            KeyCode::Char(ch) => {
                if self.is_v_mode_active() && !ch.is_control() {
                    self.insert_raw_char(ch);
                    self.redecode();
                    return self.build_outcome(true, None, None);
                }

                let accepts_pinyin = ch.is_ascii_alphabetic()
                    || ch == '\''
                    || (cfg.pinyin_schema.is_shuangpin() && ch == ';' && cfg.pinyin_schema.allows_key_char(b';'))
                    || (self.is_t9 && (b'2'..=b'9').contains(&(ch as u8)));

                if accepts_pinyin {
                    self.insert_raw_char(ch);
                    self.redecode();
                    return self.build_outcome(true, None, None);
                }

                // Punctuation / other char while composing: commit top candidate + mapped punct
                let committed = self.commit_candidate_at(self.highlighted).commit_text.unwrap_or_default();
                let mut combined = committed;
                let suffix_chars;
                if cfg.punctuation_mode == PunctuationMode::Chinese {
                    if let Some(mapped) = self
                        .punct_state
                        .map_chinese_punct(ch, cfg.smart_numeric_punct)
                    {
                        suffix_chars = mapped.chars().count();
                        combined.push_str(mapped);
                    } else {
                        suffix_chars = 1;
                        combined.push(ch);
                    }
                } else {
                    suffix_chars = 1;
                    combined.push(ch);
                }
                if let Some(ref mut ctx) = self.last_commit {
                    ctx.trailing_chars = suffix_chars;
                }
                self.punct_state.observe_committed(&combined);
                self.build_outcome(true, Some(combined), None)
            }
            _ => self.build_outcome(true, None, None),
        }
    }

    fn is_empty(&self) -> bool {
        self.raw_input.is_empty() && self.locked_segments.is_empty()
    }

    fn is_v_mode_active(&self) -> bool {
        let cfg = read_lock(&self.engine.config);
        cfg.enable_v_mode
            && !cfg.pinyin_schema.is_shuangpin()
            && self.locked_segments.is_empty()
            && (self.raw_input.starts_with('v') || self.raw_input.starts_with('V'))
    }

    fn redecode(&mut self) {
        if self.raw_input.is_empty() {
            self.candidates.clear();
            self.best_boundaries.clear();
            self.highlighted = 0;
            return;
        }
        let cfg = read_lock(&self.engine.config).clone();
        let prev = self
            .locked_segments
            .last()
            .map(|s| s.text.as_str())
            .or(self.last_committed_word.as_deref());

        let decoded = {
            let lex = read_lock(&self.engine.user_lexicon);
            LatticeDecoder::decode(
                &self.raw_input,
                prev,
                &self.engine.system_dict,
                &lex,
                &cfg,
                self.last_ts_ms,
                self.last_tz_offset,
                self.is_t9,
            )
        };
        self.candidates = decoded.candidates;
        self.best_boundaries = decoded.best_boundaries;
        self.highlighted = 0;
        self.apply_rejection_penalties();
        if self.is_t9 {
            if let Some(ref filter_syl) = self.t9_syllable_filter {
                let allow_prefix =
                    filter_syl.len() == 1 || lookup_syllable(filter_syl.as_str()).is_none();
                let mut exact = Vec::with_capacity(self.candidates.len());
                let mut prefixed = Vec::new();
                let mut rest = Vec::with_capacity(self.candidates.len());
                for cand in self.candidates.drain(..) {
                    if let Some(first) = cand.syllables.first() {
                        let txt = first.text();
                        if txt == filter_syl.as_str() {
                            exact.push(cand);
                        } else if allow_prefix && txt.starts_with(filter_syl.as_str()) {
                            prefixed.push(cand);
                        } else {
                            rest.push(cand);
                        }
                    } else {
                        rest.push(cand);
                    }
                }
                // Ensure every single-character homophone of the explicitly selected T9 syllable
                // (e.g. selecting `shi` in `74494264` to pick `屎`, or selecting prefix `sho` in
                // `746` to pick `手`/`受`) is reachable even if truncated from the initial top-256.
                if let Some(syl_id) = lookup_syllable(filter_syl.as_str()) {
                    let consumed = filter_syl.len().min(self.raw_input.len());
                    if consumed > 0 && !self.raw_input[..consumed].contains('\'') {
                        let lex = read_lock(&self.engine.user_lexicon);
                        let mut existing: rustc_hash::FxHashSet<String> =
                            exact.iter().map(|c| c.text.clone()).collect();
                        for entry in self.engine.system_dict.lookup_single(syl_id, 256) {
                            if lex.is_suppressed(entry.word) {
                                continue;
                            }
                            let text = if cfg.charset == CharsetMode::Traditional {
                                self.engine.system_dict.convert_s2t(entry.word)
                            } else {
                                entry.word.to_string()
                            };
                            if existing.insert(text.clone()) {
                                exact.push(Candidate {
                                    text,
                                    comment: String::new(),
                                    consumed_bytes: consumed,
                                    syllables: vec![syl_id],
                                    boundaries: vec![(0, consumed as u16)],
                                    score: entry.unigram_q8 as i32,
                                    source: CandidateSource::SingleChar,
                                    has_typo: false,
                                });
                            }
                        }
                    }
                } else if allow_prefix && filter_syl.len() >= 2 {
                    let consumed = filter_syl.len().min(self.raw_input.len());
                    if consumed > 0 && !self.raw_input[..consumed].contains('\'') {
                        let lex = read_lock(&self.engine.user_lexicon);
                        let mut existing: rustc_hash::FxHashSet<String> =
                            prefixed.iter().map(|c| c.text.clone()).collect();
                        for syl_id in prefixes_of(filter_syl.as_str()) {
                            for entry in self.engine.system_dict.lookup_single(syl_id, 64) {
                                if lex.is_suppressed(entry.word) {
                                    continue;
                                }
                                let text = if cfg.charset == CharsetMode::Traditional {
                                    self.engine.system_dict.convert_s2t(entry.word)
                                } else {
                                    entry.word.to_string()
                                };
                                if existing.insert(text.clone()) {
                                    prefixed.push(Candidate {
                                        text,
                                        comment: String::new(),
                                        consumed_bytes: consumed,
                                        syllables: vec![syl_id],
                                        boundaries: vec![(0, consumed as u16)],
                                        score: entry.unigram_q8 as i32,
                                        source: CandidateSource::SingleChar,
                                        has_typo: false,
                                    });
                                }
                            }
                        }
                    }
                }
                exact.extend(prefixed);
                exact.extend(rest);
                self.candidates = exact;
            }
        }
    }

    /// Retyping a code whose candidate the user dismissed or immediately deleted after commit must
    /// not show that candidate first again.
    ///
    /// Rejected candidates are stably anchored at the tail of Page 1 (after the first
    /// `page_size - 1` unseen candidates, or after the last unseen non-ASCII candidate when fewer
    /// exist) so the original #2 shifts to #1 and #3 to #2, while the demoted #1 remains immediately
    /// visible and recoverable on Page 1 instead of being banished behind 100+ single-character
    /// homophones.
    fn apply_rejection_penalties(&mut self) {
        let code = self.raw_input.to_ascii_lowercase();
        let rejected = self.engine.rejected_texts(&code, self.last_ts_ms);
        if rejected.is_empty() {
            return;
        }
        let mut kept: Vec<Candidate> = Vec::with_capacity(self.candidates.len());
        let mut demoted: Vec<(usize, Candidate)> = Vec::new();
        for cand in self.candidates.drain(..) {
            if let Some(rej_order) = rejected.iter().position(|r| r == &cand.text) {
                demoted.push((rej_order, cand));
            } else {
                kept.push(cand);
            }
        }
        if demoted.is_empty() {
            self.candidates = kept;
            return;
        }
        // Order demoted candidates oldest-rejected first, most-recently-rejected last so the
        // natural #1 candidate stays in the visible Page-1 tail slot even across multi-step
        // post-commit rotations.
        demoted.sort_by_key(|(rej_order, _)| *rej_order);
        let demoted_cands: Vec<Candidate> = demoted.into_iter().map(|(_, c)| c).collect();

        let last_non_ascii_kept = kept
            .iter()
            .rposition(|c| !matches!(c.source, CandidateSource::RawAscii));

        if let Some(last_pos) = last_non_ascii_kept {
            // Keep up to `page_size - 1` unseen candidates ahead of the demoted list so the first
            // demoted candidate remains reachable at the tail of Page 1 (and never ahead of all
            // unseen candidates when fewer than `page_size - 1` unseen non-ASCII candidates exist).
            let page_size = read_lock(&self.engine.config).page_size.clamp(5, 9);
            let page1_tail = page_size.saturating_sub(1).max(1);
            let insert_at = (last_pos + 1).min(page1_tail);
            let tail = kept.split_off(insert_at);
            kept.extend(demoted_cands);
            kept.extend(tail);
            self.candidates = kept;
        } else {
            // Every non-ASCII candidate has been rejected once: wrap around to the earliest
            // rejected candidate while keeping the just-deleted one at the back.
            let mut wrapped = demoted_cands;
            wrapped.extend(kept);
            self.candidates = wrapped;
            self.engine.retain_only_latest_rejected(&code);
        }
        self.highlighted = 0;
    }

    fn full_composition_code(&self) -> String {
        let mut code = String::with_capacity(
            self.locked_segments
                .iter()
                .map(|s| s.raw_slice.len())
                .sum::<usize>()
                + self.raw_input.len(),
        );
        for seg in &self.locked_segments {
            code.push_str(&seg.raw_slice);
        }
        code.push_str(&self.raw_input);
        code.to_ascii_lowercase()
    }

    fn record_last_commit(
        &mut self,
        code: String,
        text: String,
        prev_committed_word: Option<String>,
        pending_lexicon: Option<PendingLexiconCommit>,
    ) {
        self.last_commit = Some(LastCommitContext {
            code,
            text,
            committed_at_ms: self.last_ts_ms,
            prev_committed_word,
            trailing_chars: 0,
            backspaces_seen: 0,
            demoted: false,
            pending_lexicon,
        });
    }

    fn flush_pending_lexicon_commit(&self, pending: PendingLexiconCommit) {
        if let Ok(mut lex) = self.engine.user_lexicon.write() {
            let mut prev = pending.prev_committed_word.clone();
            for (word, syllables) in &pending.segments {
                if !syllables.is_empty() {
                    lex.record_commit(word, syllables, prev.as_deref(), pending.ts_ms);
                    prev = Some(word.clone());
                }
            }
            if let Some((final_text, all_syllables)) = &pending.combined {
                if !all_syllables.is_empty() && all_syllables.len() <= 8 {
                    lex.record_commit(
                        final_text,
                        all_syllables,
                        pending.prev_committed_word.as_deref(),
                        pending.ts_ms,
                    );
                }
            }
        }
    }

    fn observe_post_commit_delete(&mut self, ts_ms: u64, whole_delete_or_undo: bool) {
        let Some(ref mut ctx) = self.last_commit else {
            return;
        };
        if ctx.demoted {
            return;
        }
        if ts_ms.saturating_sub(ctx.committed_at_ms) > REJECTION_WINDOW_MS {
            self.finalize_last_commit_if_accepted();
            return;
        }
        let should_demote = if whole_delete_or_undo {
            true
        } else {
            ctx.backspaces_seen += 1;
            ctx.backspaces_seen > ctx.trailing_chars
        };
        if should_demote {
            ctx.demoted = true;
            // Cancel deferred UserLexicon learning so mistaken picks never pollute word frequency.
            ctx.pending_lexicon = None;
            self.engine
                .note_rejected_candidate(&ctx.code, &ctx.text, ts_ms);
            // Restore pre-commit bigram context so retyping does not condition on the deleted error.
            self.last_committed_word = ctx.prev_committed_word.clone();
        }
    }

    fn finalize_last_commit_if_accepted(&mut self) {
        if let Some(ctx) = self.last_commit.take() {
            if !ctx.demoted {
                if let Some(pending) = ctx.pending_lexicon {
                    self.flush_pending_lexicon_commit(pending);
                }
                self.engine.clear_rejected_code(&ctx.code);
            }
        }
    }

    /// The composition is being dropped without a selection: the head candidate was wrong.
    ///
    /// Only triggers from a clean state (no active rejection for this code). Pressing `Esc` or
    /// discarding preedit when a rejection is already active must neither stack more demotions nor
    /// extend the existing rejection timer, preventing a death spiral when retyping a common word.
    fn note_rejected_composition(&mut self) {
        if self.raw_input.is_empty() {
            return;
        }
        let Some(top) = self.candidates.first() else {
            return;
        };
        // The English candidate is governed by the English memory, not by rejection learning.
        if matches!(top.source, CandidateSource::RawAscii) {
            return;
        }
        let code = self.raw_input.to_ascii_lowercase();
        if !self.engine.rejected_texts(&code, self.last_ts_ms).is_empty() {
            return;
        }
        let top = top.text.clone();
        self.engine
            .note_rejected_candidate(&code, &top, self.last_ts_ms);
    }

    /// Committing the raw composition (`Enter`, bare `Shift`) still teaches the English word, but
    /// only when the IME itself offered it — a half-typed pinyin tail must not become a vocabulary
    /// entry.
    fn remember_committed_english(&mut self, text: &str) {
        if !self.locked_segments.is_empty() || text != self.raw_input {
            return;
        }
        let ascii_word = text.len() >= 2 && text.bytes().all(|b| b.is_ascii_alphabetic());
        if !ascii_word {
            return;
        }
        let offered = self.candidates.iter().any(|c| {
            matches!(c.source, CandidateSource::RawAscii) && c.text.eq_ignore_ascii_case(text)
        });
        if offered {
            if let Ok(mut lex) = self.engine.user_lexicon.write() {
                lex.record_english_commit(text, self.last_ts_ms);
            }
        }
    }

    fn commit_candidate_at(&mut self, abs_idx: usize) -> KeyOutcome {
        let Some(cand) = self.candidates.get(abs_idx).cloned() else {
            return self.build_outcome(true, None, None);
        };
        self.engine
            .clear_rejected_candidate(&self.raw_input.to_ascii_lowercase(), &cand.text);
        let consumed = cand.consumed_bytes.min(self.raw_input.len());
        let raw_slice = self.raw_input[..consumed].to_string();
        let remaining = self.raw_input[consumed..].trim_start_matches('\'').to_string();

        if !remaining.is_empty() {
            // Progressive segment lock!
            self.locked_segments.push(LockedSegment {
                text: cand.text,
                raw_slice,
                syllables: cand.syllables,
            });
            self.raw_input = remaining;
            self.caret = self.raw_input.len();
            self.t9_syllable_filter = None;
            self.redecode();
            return self.build_outcome(true, None, None);
        }

        // Complete commit!
        self.finalize_last_commit_if_accepted();
        let full_code = self.full_composition_code();
        let prev_committed_word = self.last_committed_word.clone();
        let mut final_text = String::new();
        let mut all_syllables = Vec::new();
        let mut segments: Vec<(String, Vec<SyllableId>)> = Vec::new();
        for seg in &self.locked_segments {
            final_text.push_str(&seg.text);
            all_syllables.extend(seg.syllables.iter().copied());
            if !seg.syllables.is_empty() {
                segments.push((seg.text.clone(), seg.syllables.clone()));
            }
        }
        final_text.push_str(&cand.text);
        all_syllables.extend(cand.syllables.iter().copied());
        if !cand.syllables.is_empty() {
            segments.push((cand.text.clone(), cand.syllables.clone()));
        }

        let combined = if !self.locked_segments.is_empty()
            && !all_syllables.is_empty()
            && all_syllables.len() <= 8
        {
            Some((final_text.clone(), all_syllables))
        } else {
            None
        };

        if matches!(cand.source, CandidateSource::RawAscii) {
            if let Ok(mut lex) = self.engine.user_lexicon.write() {
                // ASCII words carry no syllables: remember them separately so the next `wind*`
                // composition can offer them straight away.
                lex.record_english_commit(&cand.text, self.last_ts_ms);
            }
            self.last_commit = None;
        } else {
            let pending = if segments.is_empty() && combined.is_none() {
                None
            } else {
                Some(PendingLexiconCommit {
                    segments,
                    combined,
                    prev_committed_word: prev_committed_word.clone(),
                    ts_ms: self.last_ts_ms,
                })
            };
            if !full_code.is_empty() {
                self.record_last_commit(
                    full_code,
                    final_text.clone(),
                    prev_committed_word,
                    pending,
                );
            } else if let Some(p) = pending {
                self.flush_pending_lexicon_commit(p);
            }
        }

        self.last_committed_word = Some(cand.text);
        self.punct_state.observe_committed(&final_text);
        self.reset_composition();
        self.build_outcome(true, Some(final_text), None)
    }

    fn build_outcome(
        &self,
        consumed: bool,
        commit_text: Option<String>,
        hud_badge: Option<String>,
    ) -> KeyOutcome {
        let cfg = read_lock(&self.engine.config);
        let page_size = cfg.page_size.clamp(5, 9);
        let total_pages = if self.candidates.is_empty() {
            0
        } else {
            self.candidates.len().div_ceil(page_size)
        };
        let page_index = if total_pages == 0 {
            0
        } else {
            self.highlighted / page_size
        };
        let start = page_index * page_size;
        let end = (start + page_size).min(self.candidates.len());
        let candidates: Vec<CandidateView> = self.candidates[start..end]
            .iter()
            .enumerate()
            .map(|(i, c)| CandidateView {
                index_in_page: i,
                text: c.text.clone(),
                comment: c.comment.clone(),
            })
            .collect();

        let mut preedit = String::new();
        for seg in &self.locked_segments {
            preedit.push_str(&seg.text);
        }
        let locked_utf16 = preedit.encode_utf16().count();
        let tail_caret_utf16 = if !self.raw_input.is_empty() {
            let had_locked = !preedit.is_empty();
            if had_locked {
                preedit.push(' ');
            }
            let clamped_caret = self.caret.min(self.raw_input.len());
            let (formatted_tail, caret_in_tail) = if self.is_t9 {
                format_t9_preedit_with_caret(
                    &self.raw_input,
                    self.candidates.first().map(|c| c.syllables.as_slice()).unwrap_or(&[]),
                    self.t9_syllable_filter.as_deref(),
                    clamped_caret,
                )
            } else if self.is_v_mode_active() || cfg.pinyin_schema.is_shuangpin() {
                (
                    self.raw_input.clone(),
                    self.raw_input[..clamped_caret].encode_utf16().count(),
                )
            } else {
                format_preedit_with_caret(&self.raw_input, &self.best_boundaries, clamped_caret)
            };
            preedit.push_str(&formatted_tail);
            usize::from(had_locked) + caret_in_tail
        } else {
            0
        };
        let preedit_caret_utf16 = (locked_utf16 + tail_caret_utf16) as u32;

        KeyOutcome {
            consumed,
            commit_text,
            preedit_text: preedit,
            preedit_caret_utf16,
            candidates,
            highlighted_in_page: self.highlighted.saturating_sub(start),
            page_index,
            total_pages,
            has_prev_page: page_index > 0,
            has_next_page: page_index + 1 < total_pages,
            input_mode: self.input_mode,
            punctuation_mode: cfg.punctuation_mode,
            charset: cfg.charset,
            hud_badge,
        }
    }
}

impl Drop for InputSession {
    fn drop(&mut self) {
        self.finalize_last_commit_if_accepted();
    }
}

fn format_preedit_with_caret(
    raw: &str,
    boundaries: &[(u16, u16)],
    caret: usize,
) -> (String, usize) {
    let caret = caret.min(raw.len());
    if boundaries.is_empty() {
        return (raw.to_string(), raw[..caret].encode_utf16().count());
    }
    let mut out = String::with_capacity(raw.len() + boundaries.len());
    let mut last_end = 0usize;
    let mut caret_utf16: Option<usize> = None;

    let push_slice = |out: &mut String, caret_utf16: &mut Option<usize>, from: usize, to: usize| {
        if caret_utf16.is_none() && caret >= from && caret < to {
            *caret_utf16 = Some(out.encode_utf16().count() + raw[from..caret].encode_utf16().count());
        }
        out.push_str(&raw[from..to]);
    };

    for (idx, &(start, end)) in boundaries.iter().enumerate() {
        let s = start as usize;
        let e = end as usize;
        if s > last_end && s <= raw.len() {
            let gap = &raw[last_end..s];
            if gap != "'" {
                push_slice(&mut out, &mut caret_utf16, last_end, s);
            } else if caret_utf16.is_none() && caret >= last_end && caret < s {
                caret_utf16 = Some(out.encode_utf16().count());
            }
        }
        if idx > 0 && !out.ends_with('\'') && !out.is_empty() {
            out.push('\'');
        }
        if e <= raw.len() && s < e {
            push_slice(&mut out, &mut caret_utf16, s, e);
            last_end = e;
        }
    }
    if last_end < raw.len() {
        let tail = &raw[last_end..];
        if tail != "'" && !out.ends_with('\'') && !out.is_empty() {
            out.push('\'');
        }
        push_slice(&mut out, &mut caret_utf16, last_end, raw.len());
    }
    let resolved = caret_utf16.unwrap_or_else(|| out.encode_utf16().count());
    (out, resolved)
}

/// Count how many leading bytes of `digits` match the corresponding ASCII letters of `syl`
/// under the standard T9 keypad mapping. Stops at any `'` separator or mismatch.
fn t9_matched_prefix_len(digits: &[u8], syl: &[u8]) -> usize {
    let limit = digits.len().min(syl.len());
    let mut matched = 0usize;
    while matched < limit {
        let d = digits[matched];
        if d == b'\'' {
            break;
        }
        let letters = t9_digit_letters(d);
        if letters.contains(&syl[matched]) {
            matched += 1;
        } else {
            break;
        }
    }
    matched
}

/// Primary readable pinyin letter for an unmatched T9 digit when falling back during preedit
/// display (prefers valid syllable-initial letters over `i`/`u`/`v`).
fn t9_primary_letter(digit: u8) -> char {
    let letters = t9_digit_letters(digit);
    for &ch in letters {
        if !matches!(ch, b'i' | b'u' | b'v') {
            return ch as char;
        }
    }
    letters.first().map(|&b| b as char).unwrap_or(digit as char)
}

/// Render T9 raw digits (e.g. `"6"`, `"644"`, `"64426"`, `"94'26"`) as readable pinyin
/// (`"n"` / `"o"`, `"ni'h"`, `"ni'hao"`, `"xi'an"`) aligned to the top candidate's syllables.
fn format_t9_preedit_with_caret(
    raw: &str,
    top_syllables: &[SyllableId],
    active_filter: Option<&str>,
    caret: usize,
) -> (String, usize) {
    let bytes = raw.as_bytes();
    let caret = caret.min(bytes.len());
    let mut out = String::with_capacity(bytes.len() + top_syllables.len());
    let mut pos = 0usize;
    let mut caret_utf16: Option<usize> = None;

    let mut syl_iter = top_syllables.iter().peekable();
    // If the user explicitly selected a T9 syllable filter (e.g. "m" or "mi") and the top
    // candidate didn't start with it, honor the filter prefix at offset 0.
    if let Some(filter) = active_filter {
        let filter_bytes = filter.as_bytes();
        let matched = t9_matched_prefix_len(bytes, filter_bytes);
        let top_matches_filter = top_syllables
            .first()
            .is_some_and(|s| s.text().starts_with(filter));
        if matched > 0 && !top_matches_filter {
            for &ch in &filter_bytes[..matched] {
                if caret_utf16.is_none() && pos == caret {
                    caret_utf16 = Some(out.encode_utf16().count());
                }
                out.push(ch as char);
                pos += 1;
            }
            // Clear syllable alignment for the rest since top candidate diverged.
            while syl_iter.next().is_some() {}
        }
    }

    for syl in syl_iter {
        while pos < bytes.len() && bytes[pos] == b'\'' {
            if caret_utf16.is_none() && pos == caret {
                caret_utf16 = Some(out.encode_utf16().count());
            }
            if !out.is_empty() && !out.ends_with('\'') {
                out.push('\'');
            }
            pos += 1;
        }
        if pos >= bytes.len() {
            break;
        }
        let syl_bytes = syl.text().as_bytes();
        let matched = t9_matched_prefix_len(&bytes[pos..], syl_bytes);
        if matched == 0 {
            break;
        }
        if !out.is_empty() && !out.ends_with('\'') {
            out.push('\'');
        }
        for &ch in &syl_bytes[..matched] {
            if caret_utf16.is_none() && pos == caret {
                caret_utf16 = Some(out.encode_utf16().count());
            }
            out.push(ch as char);
            pos += 1;
        }
    }

    // Map any remaining trailing digits cleanly so raw digits never leak into T9 preedit.
    if pos < bytes.len() {
        let mut need_sep = !out.is_empty() && !out.ends_with('\'') && bytes[pos] != b'\'';
        while pos < bytes.len() {
            if caret_utf16.is_none() && pos == caret {
                caret_utf16 = Some(out.encode_utf16().count());
            }
            let b = bytes[pos];
            if b == b'\'' {
                if !out.is_empty() && !out.ends_with('\'') {
                    out.push('\'');
                }
                need_sep = false;
            } else {
                if need_sep {
                    out.push('\'');
                    need_sep = false;
                }
                out.push(t9_primary_letter(b));
            }
            pos += 1;
        }
    }

    let resolved = caret_utf16.unwrap_or_else(|| out.encode_utf16().count());
    (out, resolved)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;
    use zhuo_dict::{parse_bigrams, parse_s2t_phrases, parse_tsv_entries, DictBuilder};
    use zhuo_pinyin::lookup_syllable;

    fn test_engine() -> Arc<ZhuoEngineCore> {
        let seed = include_str!("../../../data/seed/seed_chars_words.tsv");
        let bigrams = include_str!("../../../data/seed/bigrams.tsv");
        let s2t = include_str!("../../../data/seed/s2t_phrases.tsv");
        let mut b = DictBuilder::new();
        b.add_entries(parse_tsv_entries(seed));
        b.add_bigrams(parse_bigrams(bigrams));
        b.add_s2t_phrases(parse_s2t_phrases(s2t));
        b.add_s2t_chars([('气', '氣'), ('天', '天'), ('错', '錯'), ('真', '真')]);
        let dict = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let user = UserLexicon::in_memory();
        Arc::new(ZhuoEngineCore::new(dict, user, EngineConfig::default()))
    }

    fn type_chars(session: &mut InputSession, text: &str) -> KeyOutcome {
        let mut last = session.process_key(KeyEvent {
            kind: KeyEventKind::KeyUp,
            key: KeyCode::Space,
            unicode: None,
            modifiers: Modifiers::empty(),
            timestamp_ms: 1_764_050_000_000,
            tz_offset_minutes: 480,
        });
        for ch in text.chars() {
            last = session.process_key(KeyEvent {
                kind: KeyEventKind::KeyDown,
                key: KeyCode::Char(ch),
                unicode: Some(ch),
                modifiers: Modifiers::empty(),
                timestamp_ms: 1_764_050_000_000,
                tz_offset_minutes: 480,
            });
        }
        last
    }

    fn press_key(session: &mut InputSession, key: KeyCode) -> KeyOutcome {
        session.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key,
            unicode: None,
            modifiers: Modifiers::empty(),
            timestamp_ms: 1_764_050_000_000,
            tz_offset_minutes: 480,
        })
    }

    #[test]
    fn sentence_decoding_and_progressive_segment_locking() {
        let eng = test_engine();
        let mut s = eng.create_session();

        let out = type_chars(&mut s, "jintiantianqizhenbucuo");
        assert_eq!(out.candidates[0].text, "今天天气真不错");
        let space = press_key(&mut s, KeyCode::Space);
        assert_eq!(space.commit_text.as_deref(), Some("今天天气真不错"));

        // Progressive selection: type jintiantianqi, select "今天", verify remaining tian'qi
        let out2 = type_chars(&mut s, "jintiantianqi");
        let idx_jintian = out2
            .candidates
            .iter()
            .position(|c| c.text == "今天")
            .expect("今天 should be in candidates");
        let locked = s.select_candidate_in_page(idx_jintian);
        assert!(locked.commit_text.is_none());
        assert!(locked.preedit_text.starts_with("今天 "));
        assert_eq!(locked.candidates[0].text, "天气");
        // Verify UTF-16 caret equals preedit UTF-16 count
        assert_eq!(
            locked.preedit_caret_utf16 as usize,
            locked.preedit_text.encode_utf16().count()
        );
    }

    #[test]
    fn bare_shift_toggles_and_commits_ascii_preedit() {
        let eng = test_engine();
        let mut s = eng.create_session();

        type_chars(&mut s, "hello");
        // Press Shift down
        s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::ShiftLeft,
            unicode: None,
            modifiers: Modifiers::SHIFT,
            timestamp_ms: 1000,
            tz_offset_minutes: 480,
        });
        // Release Shift without pressing other key
        let res = s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::ShiftLeft,
            unicode: None,
            modifiers: Modifiers::empty(),
            timestamp_ms: 1050,
            tz_offset_minutes: 480,
        });
        assert_eq!(res.commit_text.as_deref(), Some("hello"));
        assert_eq!(res.input_mode, InputMode::Ascii);
        assert_eq!(res.hud_badge.as_deref(), Some("英"));

        // Shift+A does NOT toggle mode
        s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::ShiftLeft,
            unicode: None,
            modifiers: Modifiers::SHIFT,
            timestamp_ms: 1100,
            tz_offset_minutes: 480,
        });
        s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Char('A'),
            unicode: Some('A'),
            modifiers: Modifiers::SHIFT,
            timestamp_ms: 1120,
            tz_offset_minutes: 480,
        });
        let rel = s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::ShiftLeft,
            unicode: None,
            modifiers: Modifiers::empty(),
            timestamp_ms: 1150,
            tz_offset_minutes: 480,
        });
        assert_eq!(rel.input_mode, InputMode::Ascii);
    }

    #[test]
    fn smart_numeric_dot_and_per_app_ascii() {
        let eng = test_engine();
        let mut s = eng.create_session();

        let d3 = type_chars(&mut s, "3");
        assert!(!d3.consumed);
        let dot = type_chars(&mut s, ".");
        assert!(!dot.consumed); // stays ASCII '.'

        // Per-app auto-ASCII
        let act = s.on_activate("com.apple.Terminal");
        assert_eq!(act.input_mode, InputMode::Ascii);
        let act2 = s.on_activate("com.apple.Notes");
        assert_eq!(act2.input_mode, InputMode::Chinese);
    }

    #[test]
    fn long_shift_hold_does_not_toggle_mode() {
        let eng = test_engine();
        let mut s = eng.create_session();
        assert_eq!(s.input_mode(), InputMode::Chinese);

        s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::ShiftLeft,
            unicode: None,
            modifiers: Modifiers::SHIFT,
            timestamp_ms: 1000,
            tz_offset_minutes: 480,
        });
        let rel = s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::ShiftLeft,
            unicode: None,
            modifiers: Modifiers::empty(),
            timestamp_ms: 1450,
            tz_offset_minutes: 480,
        });
        assert_eq!(rel.input_mode, InputMode::Chinese);
    }

    #[test]
    fn typo_prefix_and_mru_session_workflows() {
        let eng = test_engine();
        let mut s = eng.create_session();

        // 1) Typo recovery: `ygno` -> `用`
        let res = type_chars(&mut s, "ygno");
        assert!(
            res.candidates.iter().any(|c| c.text == "用"),
            "expected 用 for ygno, got {:?}",
            res.candidates.iter().map(|c| &c.text).collect::<Vec<_>>()
        );
        s.reset_composition();

        // 2) Prefix & mixed phrase: `meiy` -> `没有`, `meiyoud` -> `没有的`
        let res_meiy = type_chars(&mut s, "meiy");
        assert!(
            res_meiy.candidates.iter().any(|c| c.text == "没有"),
            "expected 没有 for meiy"
        );
        s.reset_composition();

        let res_meiyoud = type_chars(&mut s, "meiyoud");
        assert!(
            res_meiyoud.candidates.iter().any(|c| c.text == "没有的"),
            "expected 没有的 for meiyoud"
        );
        s.reset_composition();

        // 3) MRU promotion: commit `来` 3 times, then select `了` on `l`, then `l` ranks `了` #1
        for _ in 0..3 {
            let _ = type_chars(&mut s, "lai");
            let space_res = s.process_key(KeyEvent {
                kind: KeyEventKind::KeyDown,
                key: KeyCode::Space,
                unicode: Some(' '),
                modifiers: Modifiers::empty(),
                timestamp_ms: 1500,
                tz_offset_minutes: 480,
            });
            assert_eq!(space_res.commit_text.as_deref(), Some("来"));
        }
        let l_before = type_chars(&mut s, "l");
        let le_idx = l_before
            .candidates
            .iter()
            .position(|c| c.text == "了")
            .expect("expected 了 in candidates for l");
        let sel_le = s.select_candidate_in_page(le_idx);
        assert_eq!(sel_le.commit_text.as_deref(), Some("了"));

        let l_after = type_chars(&mut s, "l");
        assert_eq!(
            l_after.candidates.first().map(|c| c.text.as_str()),
            Some("了")
        );
        s.reset_composition();

        // 4) Enter commits raw ASCII while staying in Chinese input mode
        let _ = type_chars(&mut s, "l");
        let enter_res = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Return,
            unicode: Some('\r'),
            modifiers: Modifiers::empty(),
            timestamp_ms: 2000,
            tz_offset_minutes: 480,
        });
        assert_eq!(enter_res.commit_text.as_deref(), Some("l"));
        assert_eq!(enter_res.input_mode, InputMode::Chinese);
    }

    #[test]
    fn trailing_nasal_keeps_the_intended_word_while_typing() {
        let eng = test_engine();
        let mut s = eng.create_session();

        // The `gongn` in the middle of `gongneng` must not be read as a typo of `gong`: the nasal
        // tail keeps completing into 能 so 功能 stays selectable the whole time.
        for typed in ["gongn", "gongne", "gongnen", "gongneng"] {
            s.reset_composition();
            let res = type_chars(&mut s, typed);
            assert_eq!(
                res.candidates.first().map(|c| c.text.as_str()),
                Some("功能"),
                "expected 功能 first for `{typed}`, got {:?}",
                res.candidates
                    .iter()
                    .map(|c| (&c.text, &c.comment))
                    .collect::<Vec<_>>()
            );
            assert!(
                res.candidates.iter().all(|c| c.comment != "纠错"),
                "expected no typo correction for `{typed}`"
            );
        }

        // A stuck/doubled key is still typo-corrected, not treated as an unfinished syllable.
        s.reset_composition();
        let res = type_chars(&mut s, "tiann");
        assert!(
            res.candidates.iter().any(|c| c.comment == "纠错" && c.text == "天"),
            "expected 天 typo correction for tiann, got {:?}",
            res.candidates
                .iter()
                .map(|c| (&c.text, &c.comment))
                .collect::<Vec<_>>()
        );
    }

    #[test]
    fn english_word_typing_keeps_every_letter_in_the_preedit() {
        let eng = test_engine();
        let mut s = eng.create_session();

        // `wi` used to hit an off-by-one in the typo index (`wi` -> `wu`, the last syllable):
        // the panic was swallowed by the FFI, the keystroke went unconsumed and the client dropped
        // the marked text, so the leading `w` of "window" vanished.
        let mut expected = String::new();
        for ch in "window".chars() {
            expected.push(ch);
            let res = type_chars(&mut s, &ch.to_string());
            let letters: String = res
                .preedit_text
                .chars()
                .filter(|c| c.is_ascii_alphabetic())
                .collect();
            assert_eq!(
                letters, expected,
                "preedit after `{expected}`: {:?}",
                res.preedit_text
            );
            assert!(res.consumed, "key `{ch}` must stay inside the IME");
        }
        let commit = press_key(&mut s, KeyCode::Return);
        assert_eq!(commit.commit_text.as_deref(), Some("window"));
    }

    #[test]
    fn english_word_is_offered_and_remembered_without_hijacking_pinyin() {
        let eng = test_engine();
        let mut s = eng.create_session();

        // Nothing decodes `hello` as pinyin with the seed dict, so the typed word leads.
        let typed = type_chars(&mut s, "hello");
        assert_eq!(
            typed.candidates.first().map(|c| c.text.as_str()),
            Some("hello"),
            "candidates: {:?}",
            typed.candidates.iter().map(|c| (&c.text, &c.comment)).collect::<Vec<_>>()
        );
        assert_eq!(typed.candidates[0].comment, "英文");

        // Committing it must learn the word (no syllables, English memory).
        let committed = press_key(&mut s, KeyCode::Space);
        assert_eq!(committed.commit_text.as_deref(), Some("hello"));
        assert!(eng
            .user_lexicon
            .read()
            .unwrap()
            .lookup_english_exact("hello", 1_764_050_000_000)
            .is_some());

        // Typing it again puts the word first, and a bare prefix recalls it.
        let again = type_chars(&mut s, "hello");
        assert_eq!(again.candidates[0].text, "hello");
        s.reset_composition();
        let prefix = type_chars(&mut s, "hell");
        assert_eq!(prefix.candidates[0].text, "hell");
        assert!(
            prefix.candidates.iter().any(|c| c.text == "hello"),
            "expected hello completion, got {:?}",
            prefix.candidates.iter().map(|c| c.text.as_str()).collect::<Vec<_>>()
        );

        // `nihao` is clean pinyin: no English candidate is injected and 你好 stays first.
        s.reset_composition();
        let chinese = type_chars(&mut s, "nihao");
        assert_eq!(chinese.candidates[0].text, "你好");
        assert!(chinese.candidates.iter().all(|c| c.text != "nihao"));

        // A typo correction still leads; the ASCII word is only one digit away.
        s.reset_composition();
        let typo = type_chars(&mut s, "tiann");
        assert_eq!(typo.candidates[0].text, "天");
        assert!(typo.candidates.iter().any(|c| c.text == "tiann"));
        assert!(
            eng.user_lexicon
                .read()
                .unwrap()
                .lookup_english_exact("tiann", 1_764_050_000_000)
                .is_none(),
            "typing alone must not remember anything"
        );

        // Enter (raw ASCII commit) also remembers the word when the IME offered it.
        s.reset_composition();
        type_chars(&mut s, "world");
        let enter = press_key(&mut s, KeyCode::Return);
        assert_eq!(enter.commit_text.as_deref(), Some("world"));
        assert!(eng
            .user_lexicon
            .read()
            .unwrap()
            .lookup_english_exact("world", 1_764_050_000_000)
            .is_some());
    }

    #[test]
    fn remembered_english_word_never_displaces_clean_pinyin() {
        let eng = test_engine();
        {
            let mut lex = eng.user_lexicon.write().unwrap();
            lex.record_english_commit("he", 1_764_050_000_000);
        }
        let mut s = eng.create_session();
        let out = type_chars(&mut s, "he");
        assert_eq!(out.candidates[0].text, "和");
        assert_eq!(out.candidates[1].text, "he");

        // With the feature off the ASCII word disappears entirely.
        eng.config.write().unwrap().enable_english_candidates = false;
        let mut s2 = eng.create_session();
        let off = type_chars(&mut s2, "hello");
        assert!(off.candidates.iter().all(|c| c.text != "hello"));
    }

    #[test]
    fn a_dismissal_only_counts_for_an_immediate_retype() {
        let eng = test_engine();
        let mut s = eng.create_session();
        assert_eq!(type_chars(&mut s, "nihao").candidates[0].text, "你好");
        press_key(&mut s, KeyCode::Escape);

        // A minute later the same code is a different word: keep the natural ranking.
        let mut last = None;
        for ch in "nihao".chars() {
            last = Some(s.process_key(KeyEvent {
                kind: KeyEventKind::KeyDown,
                key: KeyCode::Char(ch),
                unicode: Some(ch),
                modifiers: Modifiers::empty(),
                timestamp_ms: 1_764_050_060_000,
                tz_offset_minutes: 480,
            }));
        }
        assert_eq!(last.unwrap().candidates[0].text, "你好");
    }

    #[test]
    fn whole_syllable_stays_a_single_character_even_after_learning_a_split() {
        let eng = test_engine();
        {
            let gan = lookup_syllable("gan").unwrap();
            let gang = lookup_syllable("gang").unwrap();
            let mut lex = eng.user_lexicon.write().unwrap();
            // Typing 干 a lot used to make `gang` decode as `gan` + a guessed `g` (干干).
            for i in 0..6 {
                lex.record_commit("干", &[gan], None, 1_000_000 + i);
            }
            lex.record_commit("刚", &[gang], None, 2_000_000);
        }
        let mut s = eng.create_session();
        let out = type_chars(&mut s, "gang");
        assert_eq!(
            out.candidates.first().map(|c| c.text.as_str()),
            Some("刚"),
            "candidates: {:?}",
            out.candidates.iter().map(|c| c.text.as_str()).collect::<Vec<_>>()
        );
        assert!(out
            .candidates
            .iter()
            .take(7)
            .all(|c| c.text.chars().count() == 1));
    }

    #[test]
    fn first_page_keeps_single_characters_visible() {
        let eng = test_engine();
        {
            let shi = lookup_syllable("shi").unwrap();
            let mut lex = eng.user_lexicon.write().unwrap();
            // Enough remembered two-character words to fill the whole first page.
            let words = ["事实", "实施", "试试", "实时", "适时", "时时", "实事", "十时"];
            for (i, w) in words.iter().enumerate() {
                lex.record_commit(w, &[shi, shi], None, 1_000_000 + i as u64);
            }
        }
        let mut s = eng.create_session();
        let out = type_chars(&mut s, "shishi");
        assert!(
            out.candidates
                .iter()
                .take(7)
                .any(|c| c.text.chars().count() == 1),
            "expected a single character on page 1, got {:?}",
            out.candidates.iter().take(8).map(|c| c.text.as_str()).collect::<Vec<_>>()
        );
        // Words still lead the page; the character is only promoted into the last slot.
        assert!(out.candidates[0].text.chars().count() > 1);
    }

    #[test]
    fn retyping_a_dismissed_composition_demotes_the_head_candidate() {
        let eng = test_engine();
        let mut s = eng.create_session();

        let first = type_chars(&mut s, "nihao");
        let dismissed = first.candidates[0].text.clone();
        let runner_up = first.candidates[1].text.clone();
        assert_eq!(dismissed, "你好");

        // Drop the composition without choosing anything, then retype the same code.
        press_key(&mut s, KeyCode::Escape);
        let retyped = type_chars(&mut s, "nihao");
        assert_ne!(retyped.candidates[0].text, dismissed);
        assert_eq!(retyped.candidates[0].text, runner_up);

        // Other codes keep their own order.
        s.reset_composition();
        assert_eq!(type_chars(&mut s, "jintiantianqizhenbucuo").candidates[0].text, "今天天气真不错");

        // Picking the dismissed candidate again proves it was wanted: the demotion is cleared.
        s.reset_composition();
        let retyped = type_chars(&mut s, "nihao");
        let idx = retyped
            .candidates
            .iter()
            .position(|c| c.text == dismissed)
            .expect("dismissed candidate must stay in the list");
        let picked = s.select_candidate_in_page(idx);
        assert_eq!(picked.commit_text.as_deref(), Some("你好"));

        s.reset_composition();
        assert_eq!(type_chars(&mut s, "nihao").candidates[0].text, "你好");
    }

    #[test]
    fn imported_personal_word_does_not_shadow_a_common_word() {
        let eng = test_engine();
        {
            let ni = lookup_syllable("ni").unwrap();
            let hao = lookup_syllable("hao").unwrap();
            let mut lex = eng.user_lexicon.write().unwrap();
            let rows = vec![("尼豪".to_string(), vec![ni, hao], 100u32)];
            // Imported twice (re-import must not stack) and absent from the system dictionary.
            lex.import_entries(&rows, 1_764_049_000_000);
            lex.import_entries(&rows, 1_764_049_001_000);
        }
        let mut s = eng.create_session();
        let out = type_chars(&mut s, "nihao");
        assert_eq!(
            out.candidates.first().map(|c| c.text.as_str()),
            Some("你好"),
            "imported word shadowed a common word: {:?}",
            out.candidates.iter().map(|c| c.text.as_str()).collect::<Vec<_>>()
        );
        assert!(out.candidates.iter().any(|c| c.text == "尼豪"));

        // Deliberately picking the imported word still promotes it.
        let idx = out
            .candidates
            .iter()
            .position(|c| c.text == "尼豪")
            .expect("imported word must stay selectable");
        s.select_candidate_in_page(idx);
        s.reset_composition();
        assert_eq!(type_chars(&mut s, "nihao").candidates[0].text, "尼豪");
    }

    #[test]
    fn caps_lock_idle_and_composing_and_shift_uppercase() {
        let eng = test_engine();
        let mut s = eng.create_session();
        assert_eq!(s.input_mode(), InputMode::Chinese);

        // 1) Idle in Chinese mode: press Caps Lock -> HUD "大写", stays in Chinese mode
        let caps_on = s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::CapsLock,
            unicode: None,
            modifiers: Modifiers::CAPS_LOCK,
            timestamp_ms: 1000,
            tz_offset_minutes: 480,
        });
        assert!(!caps_on.consumed);
        assert_eq!(caps_on.hud_badge.as_deref(), Some("大写"));
        assert_eq!(caps_on.input_mode, InputMode::Chinese);

        // Typing uppercase letter while Caps Lock is active passes straight through
        let upper_a = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Char('A'),
            unicode: Some('A'),
            modifiers: Modifiers::CAPS_LOCK,
            timestamp_ms: 1020,
            tz_offset_minutes: 480,
        });
        assert!(!upper_a.consumed);
        assert!(upper_a.preedit_text.is_empty());

        // Turn Caps Lock off -> HUD "中", Chinese pinyin works immediately
        let caps_off = s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::CapsLock,
            unicode: None,
            modifiers: Modifiers::empty(),
            timestamp_ms: 1040,
            tz_offset_minutes: 480,
        });
        assert!(!caps_off.consumed);
        assert_eq!(caps_off.hud_badge.as_deref(), Some("中"));

        let _ = type_chars(&mut s, "nihao");
        let space1 = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Space,
            unicode: Some(' '),
            modifiers: Modifiers::empty(),
            timestamp_ms: 1100,
            tz_offset_minutes: 480,
        });
        assert_eq!(space1.commit_text.as_deref(), Some("你好"));

        // 2) While actively composing "mac", pressing Caps Lock flushes preedit raw and clears panel
        let mac_res = type_chars(&mut s, "mac");
        assert_eq!(mac_res.preedit_text, "ma'c");
        let caps_during = s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::CapsLock,
            unicode: None,
            modifiers: Modifiers::CAPS_LOCK,
            timestamp_ms: 1200,
            tz_offset_minutes: 480,
        });
        assert!(caps_during.consumed);
        assert_eq!(caps_during.commit_text.as_deref(), Some("mac"));
        assert!(caps_during.preedit_text.is_empty());
        assert_eq!(caps_during.hud_badge.as_deref(), Some("大写"));

        let upper_o = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Char('O'),
            unicode: Some('O'),
            modifiers: Modifiers::CAPS_LOCK,
            timestamp_ms: 1220,
            tz_offset_minutes: 480,
        });
        assert!(!upper_o.consumed);

        // Reset Caps Lock off
        s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::CapsLock,
            unicode: None,
            modifiers: Modifiers::empty(),
            timestamp_ms: 1240,
            tz_offset_minutes: 480,
        });

        // 3) Fallback when FlagsChanged is missed while composing "mac" and KeyDown 'O' arrives with CAPS_LOCK
        let _ = type_chars(&mut s, "mac");
        let fallback_res = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Char('o'),
            unicode: Some('o'),
            modifiers: Modifiers::CAPS_LOCK,
            timestamp_ms: 1300,
            tz_offset_minutes: 480,
        });
        assert!(fallback_res.consumed);
        assert_eq!(fallback_res.commit_text.as_deref(), Some("macO"));
        assert!(fallback_res.preedit_text.is_empty());

        // Turn Caps Lock off
        s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::CapsLock,
            unicode: None,
            modifiers: Modifiers::empty(),
            timestamp_ms: 1320,
            tz_offset_minutes: 480,
        });

        // 4) Shift + Uppercase without Caps Lock promotes exact-case English to Candidate #1
        let shift_a = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Char('A'),
            unicode: Some('A'),
            modifiers: Modifiers::SHIFT,
            timestamp_ms: 1400,
            tz_offset_minutes: 480,
        });
        assert_eq!(shift_a.candidates.first().map(|c| c.text.as_str()), Some("A"));
        let commit_a = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Space,
            unicode: Some(' '),
            modifiers: Modifiers::empty(),
            timestamp_ms: 1410,
            tz_offset_minutes: 480,
        });
        assert_eq!(commit_a.commit_text.as_deref(), Some("A"));

        s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Char('H'),
            unicode: Some('H'),
            modifiers: Modifiers::SHIFT,
            timestamp_ms: 1420,
            tz_offset_minutes: 480,
        });
        let hello_res = type_chars(&mut s, "ello");
        assert_eq!(
            hello_res.candidates.first().map(|c| c.text.as_str()),
            Some("Hello")
        );
        let commit_hello = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Space,
            unicode: Some(' '),
            modifiers: Modifiers::empty(),
            timestamp_ms: 1430,
            tz_offset_minutes: 480,
        });
        assert_eq!(commit_hello.commit_text.as_deref(), Some("Hello"));
    }

    #[test]
    fn deactivate_and_single_commit_latency_with_large_lexicon() {
        use std::time::Instant;
        use zhuo_dict::{parse_tsv_entries, DictBuilder};
        use zhuo_pinyin::lookup_syllable;

        let dir = std::env::temp_dir().join(format!("zhuo_large_lex_bench_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();

        let dict_path = dir.join("sys.zdict");
        let mut b = DictBuilder::new();
        b.add_entries(parse_tsv_entries(include_str!(
            "../../../data/seed/seed_chars_words.tsv"
        )));
        b.write_to_file(&dict_path).unwrap();

        let eng = Arc::new(ZhuoEngineCore::open_from_paths(&dict_path, &dir).unwrap());
        let syl_pool: Vec<_> = ["ni", "hao", "zhuo", "shu", "ru", "fa", "zhong", "wen"]
            .into_iter()
            .filter_map(lookup_syllable)
            .collect();

        // Populate 10,000 English words first (fast before bulk Chinese import) + 200,000 Chinese entries
        // and compact once to establish a realistic large `.zusr` baseline.
        let mut bulk = Vec::with_capacity(200_000);
        for i in 0..200_000usize {
            let s1 = syl_pool[i % syl_pool.len()];
            let s2 = syl_pool[(i / syl_pool.len()) % syl_pool.len()];
            bulk.push((format!("词{i}"), vec![s1, s2], 1));
        }
        {
            let mut lex = eng.user_lexicon.write().unwrap_or_else(|p| p.into_inner());
            for i in 0..10_000usize {
                let mut w = String::from("eng");
                let mut n = i;
                for _ in 0..5 {
                    w.push((b'a' + (n % 26) as u8) as char);
                    n /= 26;
                }
                lex.record_english_commit(&w, 1_100_000 + i as u64);
            }
            let inserted = lex.import_entries(&bulk, 1_000_000);
            assert_eq!(inserted, 200_000);
        }

        // Measure 1,000 consecutive `record_commit` calls + `on_deactivate()` WAL rotation over 210k entries.
        let mut commit_latencies_ns = Vec::with_capacity(1_000);
        {
            let mut lex = eng.user_lexicon.write().unwrap_or_else(|p| p.into_inner());
            let pair = [syl_pool[0], syl_pool[1]];
            for i in 0..1_000u64 {
                let t0 = Instant::now();
                lex.record_commit(&format!("热词{i}"), &pair, None, 2_000_000 + i);
                commit_latencies_ns.push(t0.elapsed().as_nanos());
            }
        }
        commit_latencies_ns.sort_unstable();
        let p999_ms = (commit_latencies_ns[999] as f64) / 1_000_000.0;

        let mut sess = InputSession::new(Arc::clone(&eng));
        let t_deact = Instant::now();
        let _ = sess.on_deactivate();
        let deact_ms = (t_deact.elapsed().as_nanos() as f64) / 1_000_000.0;

        eng.shutdown().unwrap();

        if cfg!(not(debug_assertions)) {
            assert!(
                deact_ms < 2.0,
                "on_deactivate took {deact_ms:.3} ms (>= 2.0 ms target) on 210k lexicon"
            );
            assert!(
                p999_ms < 2.0,
                "record_commit P99.9 took {p999_ms:.3} ms (>= 2.0 ms target)"
            );
        } else {
            assert!(deact_ms < 200.0, "debug on_deactivate unexpectedly slow: {deact_ms:.3} ms");
            assert!(p999_ms < 200.0, "debug record_commit P99.9 unexpectedly slow: {p999_ms:.3} ms");
        }

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn preedit_caret_navigation_and_mid_string_editing() {
        let eng = test_engine();
        let mut s = InputSession::new(Arc::clone(&eng));
        s.on_activate("com.apple.TextEdit");

        // 1) Default CandidateHighlight mode: Option+Left moves 1 char left, inserts, Backspace, Delete
        let res = type_chars(&mut s, "nhao");
        assert_eq!(res.preedit_text, "nhao");
        assert_eq!(res.preedit_caret_utf16, 4);

        // Home moves to start (`|nhao`), Option+Right steps past `'n'` (`n|hao`, index 1)
        let r_home = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Home,
            unicode: None,
            modifiers: Modifiers::empty(),
            timestamp_ms: 2000,
            tz_offset_minutes: 480,
        });
        assert_eq!(r_home.preedit_caret_utf16, 0);

        let r_opt_right = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Right,
            unicode: None,
            modifiers: Modifiers::ALT,
            timestamp_ms: 2010,
            tz_offset_minutes: 480,
        });
        assert_eq!(r_opt_right.preedit_caret_utf16, 1);

        // Insert `'i'` -> raw becomes `"nihao"`, preedit becomes `"ni'hao"`, caret right after `'ni'` -> index 3 (`ni'|hao`)
        let r_ins = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Char('i'),
            unicode: Some('i'),
            modifiers: Modifiers::empty(),
            timestamp_ms: 2020,
            tz_offset_minutes: 480,
        });
        assert_eq!(r_ins.preedit_text, "ni'hao");
        assert_eq!(r_ins.candidates.first().map(|c| c.text.as_str()), Some("你好"));
        assert_eq!(r_ins.preedit_caret_utf16, 3);

        // End jumps to end (UTF-16 = 6), Option+Left steps back 1 char (`ni'ha|o`, UTF-16 = 5),
        // Delete removes `'o'` -> `"ni'ha"`, Backspace removes `'a'` -> `"ni'h"`
        let r_end = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::End,
            unicode: None,
            modifiers: Modifiers::empty(),
            timestamp_ms: 2030,
            tz_offset_minutes: 480,
        });
        assert_eq!(r_end.preedit_caret_utf16, 6);

        let r_opt_left = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Left,
            unicode: None,
            modifiers: Modifiers::ALT,
            timestamp_ms: 2040,
            tz_offset_minutes: 480,
        });
        assert_eq!(r_opt_left.preedit_caret_utf16, 5);

        let r_del = press_key(&mut s, KeyCode::Delete);
        assert_eq!(r_del.preedit_text, "ni'ha");
        assert_eq!(r_del.preedit_caret_utf16, 5);

        let r_bs = press_key(&mut s, KeyCode::Backspace);
        assert_eq!(r_bs.preedit_text, "ni'h");
        assert_eq!(r_bs.preedit_caret_utf16, 4);

        press_key(&mut s, KeyCode::Escape);

        // 2) PreeditCaret mode: plain Left/Right step by syllable boundaries & stop at locked prefix
        let mut cfg = read_lock(&eng.config).clone();
        cfg.arrow_keys_mode = ArrowKeysMode::PreeditCaret;
        *write_lock(&eng.config) = cfg;

        let r_full = type_chars(&mut s, "jintiantianqi");
        assert_eq!(r_full.preedit_text, "jin'tian'tian'qi");

        // Lock first word `"今天"` (`jintian`), remaining raw `"tianqi"`, caret resets to end (`"今天 tian'qi|"`)
        let jt_idx = r_full.candidates.iter().position(|c| c.text == "今天").unwrap();
        let digit = char::from_digit((jt_idx + 1) as u32, 10).unwrap();
        let r_locked = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Char(digit),
            unicode: Some(digit),
            modifiers: Modifiers::empty(),
            timestamp_ms: 2050,
            tz_offset_minutes: 480,
        });
        assert_eq!(r_locked.preedit_text, "今天 tian'qi");
        assert_eq!(r_locked.preedit_caret_utf16, "今天 tian'qi".encode_utf16().count() as u32);

        // One Left syllable step -> stops between `tian'` and `qi` (`"今天 tian'|qi"`)
        let r_step1 = press_key(&mut s, KeyCode::Left);
        assert_eq!(r_step1.preedit_caret_utf16, "今天 tian'".encode_utf16().count() as u32);

        // Second Left syllable step -> stops at locked boundary (`"今天 |tian'qi"`), further Left cannot cross into `"今天"`
        let r_step2 = press_key(&mut s, KeyCode::Left);
        let locked_boundary = "今天 ".encode_utf16().count() as u32;
        assert_eq!(r_step2.preedit_caret_utf16, locked_boundary);
        let r_step3 = press_key(&mut s, KeyCode::Left);
        assert_eq!(r_step3.preedit_caret_utf16, locked_boundary);

        // Right syllable step -> jumps to `"今天 tian'|qi"` then `"今天 tian'qi|"`
        let r_right1 = press_key(&mut s, KeyCode::Right);
        assert_eq!(r_right1.preedit_caret_utf16, "今天 tian'".encode_utf16().count() as u32);
        let r_right2 = press_key(&mut s, KeyCode::Right);
        assert_eq!(r_right2.preedit_caret_utf16, "今天 tian'qi".encode_utf16().count() as u32);

        // Verify format_preedit_with_caret matches zhuo_pinyin::format_preedit_with_apostrophes
        assert_eq!(
            format_preedit_with_caret("xi'an", &[(0, 2), (3, 5)], 3).0,
            zhuo_pinyin::format_preedit_with_apostrophes("xi'an", &[(0, 2), (3, 5)])
        );
    }

    #[test]
    fn shift_toggle_commit_candidate_and_discard_preedit_actions() {
        let eng = test_engine();
        let mut s = InputSession::new(Arc::clone(&eng));

        // CommitCandidate action: bare Shift commits top candidate & toggles to Ascii
        {
            let mut cfg = write_lock(&eng.config);
            cfg.shift_toggle_action = ShiftToggleAction::CommitCandidate;
        }
        let _ = type_chars(&mut s, "ni");
        s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::ShiftLeft,
            unicode: None,
            modifiers: Modifiers::SHIFT,
            timestamp_ms: 1000,
            tz_offset_minutes: 480,
        });
        let r_cand = s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::ShiftLeft,
            unicode: None,
            modifiers: Modifiers::empty(),
            timestamp_ms: 1080,
            tz_offset_minutes: 480,
        });
        assert_eq!(r_cand.commit_text.as_deref(), Some("你"));
        assert_eq!(r_cand.input_mode, InputMode::Ascii);

        // Toggle back to Chinese, then test DiscardPreedit action
        {
            let mut cfg = write_lock(&eng.config);
            cfg.shift_toggle_action = ShiftToggleAction::DiscardPreedit;
        }
        s.toggle_input_mode();
        let _ = type_chars(&mut s, "hao");
        s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::ShiftLeft,
            unicode: None,
            modifiers: Modifiers::SHIFT,
            timestamp_ms: 2000,
            tz_offset_minutes: 480,
        });
        let r_disc = s.process_key(KeyEvent {
            kind: KeyEventKind::FlagsChanged,
            key: KeyCode::ShiftLeft,
            unicode: None,
            modifiers: Modifiers::empty(),
            timestamp_ms: 2060,
            tz_offset_minutes: 480,
        });
        assert!(r_disc.commit_text.is_none());
        assert!(r_disc.preedit_text.is_empty());
        assert_eq!(r_disc.input_mode, InputMode::Ascii);
    }

    #[test]
    fn rejection_demotion_window_boundary_9900ms_vs_10100ms() {
        let eng = test_engine();
        let mut s = InputSession::new(Arc::clone(&eng));

        // Note a rejection for `"nihao"` -> `"你好"` at t=10_000ms
        eng.note_rejected_candidate("nihao", "你好", 10_000);

        // Inside 10s window (9.9s later -> t=19_900ms): `你好` must still be demoted
        let mut inside_out = None;
        for ch in "nihao".chars() {
            inside_out = Some(s.process_key(KeyEvent {
                kind: KeyEventKind::KeyDown,
                key: KeyCode::Char(ch),
                unicode: Some(ch),
                modifiers: Modifiers::empty(),
                timestamp_ms: 19_900,
                tz_offset_minutes: 480,
            }));
        }
        assert_ne!(
            inside_out.unwrap().candidates.first().map(|c| c.text.as_str()),
            Some("你好")
        );
        s.reset_composition();

        // Past 10s window (10.1s later -> t=20_100ms): expiry clears rejection so `你好` returns #1
        let mut expired_out = None;
        for ch in "nihao".chars() {
            expired_out = Some(s.process_key(KeyEvent {
                kind: KeyEventKind::KeyDown,
                key: KeyCode::Char(ch),
                unicode: Some(ch),
                modifiers: Modifiers::empty(),
                timestamp_ms: 20_100,
                tz_offset_minutes: 480,
            }));
        }
        assert_eq!(
            expired_out.unwrap().candidates.first().map(|c| c.text.as_str()),
            Some("你好")
        );
    }

    #[test]
    fn per_app_ascii_restores_chinese_mode_on_chat_app_switch() {
        let eng = test_engine();
        let mut s = InputSession::new(Arc::clone(&eng));

        let term = s.on_activate("com.apple.Terminal");
        assert_eq!(term.input_mode, InputMode::Ascii);

        let chat = s.on_activate("com.apple.TextEdit");
        assert_eq!(chat.input_mode, InputMode::Chinese);
    }

    #[test]
    fn ctrl_shift_f_and_ctrl_dot_shortcuts_work_in_both_modes() {
        let eng = test_engine();
        let mut s = InputSession::new(Arc::clone(&eng));

        let r1 = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Char('f'),
            unicode: Some('f'),
            modifiers: Modifiers::CONTROL | Modifiers::SHIFT,
            timestamp_ms: 1000,
            tz_offset_minutes: 480,
        });
        assert_eq!(r1.charset, CharsetMode::Traditional);

        let r2 = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Char('.'),
            unicode: Some('.'),
            modifiers: Modifiers::CONTROL,
            timestamp_ms: 1050,
            tz_offset_minutes: 480,
        });
        assert_eq!(r2.punctuation_mode, PunctuationMode::English);
    }

    #[test]
    fn ctrl_backspace_suppresses_candidate_on_the_fly() {
        let eng = test_engine();
        let mut s = InputSession::new(Arc::clone(&eng));
        let before = type_chars(&mut s, "ni");
        let head = before.candidates[0].text.clone();

        let after = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Backspace,
            unicode: None,
            modifiers: Modifiers::CONTROL,
            timestamp_ms: 1500,
            tz_offset_minutes: 480,
        });
        assert!(after.consumed);
        assert!(after.hud_badge.as_deref().unwrap_or("").contains(&head));
        assert!(after.candidates.iter().all(|c| c.text != head));
    }

    #[test]
    fn cmd_backspace_clears_composition_without_suppressing_candidate() {
        let eng = test_engine();
        let mut s = InputSession::new(Arc::clone(&eng));
        let before = type_chars(&mut s, "ni");
        let head = before.candidates[0].text.clone();

        let cleared = s.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key: KeyCode::Backspace,
            unicode: None,
            modifiers: Modifiers::META,
            timestamp_ms: 1500,
            tz_offset_minutes: 480,
        });
        assert!(cleared.consumed);
        assert!(cleared.preedit_text.is_empty());
        assert!(cleared.hud_badge.is_none());

        let retyped = type_chars(&mut s, "ni");
        assert_eq!(
            retyped.candidates.first().map(|c| c.text.as_str()),
            Some(head.as_str())
        );
    }

    #[test]
    fn v_mode_digits_append_instead_of_selecting_candidates() {
        let eng = test_engine();
        let mut s = InputSession::new(Arc::clone(&eng));
        let res = type_chars(&mut s, "v2+3*4");
        assert_eq!(res.preedit_text, "v2+3*4");
        assert!(res.commit_text.is_none());
        assert_eq!(res.candidates[0].text, "14");
    }

    #[test]
    fn t9_multi_digit_separator_syllable_filter_and_touch_helpers() {
        let eng = test_engine();
        let mut s = InputSession::new(Arc::clone(&eng));
        s.set_t9_mode(true);

        // Multi-digit T9 input: 64426 -> ni'hao ("你好")
        let res = type_chars(&mut s, "64426");
        assert!(res.consumed);
        assert!(res.commit_text.is_none());
        assert_eq!(res.candidates.first().map(|c| c.text.as_str()), Some("你好"));
        assert!(s.total_candidates() >= 1);

        // T9 syllable rail lists options for "64426" (e.g. "ni", "mi")
        let syls = s.t9_syllables();
        assert!(syls.iter().any(|x| x == "ni"));
        if syls.iter().any(|x| x == "mi") {
            let filtered = s.filter_t9_syllable(Some("mi"));
            assert!(!filtered.candidates.is_empty());
            let cleared = s.filter_t9_syllable(Some("mi"));
            assert_eq!(
                cleared.candidates.first().map(|c| c.text.as_str()),
                Some("你好")
            );
        }

        // Touch caret movement & global suppress/select
        let moved_left = s.move_caret(-1, false);
        assert!(moved_left.consumed);
        assert!(moved_left.preedit_caret_utf16 < res.preedit_caret_utf16);
        let moved_right = s.move_caret(1, false);
        assert_eq!(moved_right.preedit_caret_utf16, res.preedit_caret_utf16);

        let suppressed = s.suppress_candidate_global(0);
        assert!(suppressed.hud_badge.as_deref().unwrap_or("").contains("已删:你好"));
        assert!(s
            .candidates_range(0, 10)
            .iter()
            .all(|c| c.text != "你好"));

        let committed = s.select_candidate_global(0);
        assert!(committed.commit_text.is_some());

        // T9 '1' inserts explicit syllable separator: 94126 -> 94'26 ("xi'an" / 西安)
        let split_res = type_chars(&mut s, "94126");
        assert_eq!(split_res.preedit_text, "xi'an");
        assert_eq!(
            split_res.candidates.first().map(|c| c.text.as_str()),
            Some("西安")
        );
    }

    #[test]
    fn t9_single_digit_and_partial_prefix_produce_candidates_and_pinyin_preedit() {
        let eng = test_engine();
        let mut s = InputSession::new(Arc::clone(&eng));
        s.set_t9_mode(true);

        // Single digit '6' (mno) must yield real Chinese candidates and a letter preedit (not "6")
        let r6 = type_chars(&mut s, "6");
        assert!(r6.consumed);
        assert!(r6.commit_text.is_none());
        assert!(
            !r6.candidates.is_empty(),
            "T9 single digit '6' must produce candidates"
        );
        assert!(
            !r6.preedit_text.chars().any(|c| c.is_ascii_digit()),
            "T9 preedit must render pinyin letters, got {:?}",
            r6.preedit_text
        );
        let syls6 = s.t9_syllables();
        assert!(syls6.iter().all(|x| x.len() == 1));
        assert!(syls6.iter().any(|x| x == "m"));
        assert!(syls6.iter().any(|x| x == "n"));

        // Filtering by single initial 'm' must promote m-initial candidates (e.g. 没/吗/们)
        let fm = s.filter_t9_syllable(Some("m"));
        assert!(!fm.candidates.is_empty());
        assert_eq!(fm.preedit_text, "m");
        s.reset_composition();

        // Single digit '4' (ghi, no standalone 1-letter syllable) must also yield candidates
        let r4 = type_chars(&mut s, "4");
        assert!(!r4.candidates.is_empty());
        assert!(matches!(r4.preedit_text.as_str(), "g" | "h"));
        let syls4 = s.t9_syllables();
        assert!(syls4.iter().any(|x| x == "g"));
        assert!(syls4.iter().any(|x| x == "h"));
        assert!(!syls4.iter().any(|x| x == "i"));
        s.reset_composition();

        // Partial multi-digit '644' -> "ni'h" with "你好"
        let r644 = type_chars(&mut s, "644");
        assert!(r644.candidates.iter().any(|c| c.text == "你好"));
        assert_eq!(r644.preedit_text, "ni'h");
        s.reset_composition();

        // Unfinished 4-digit syllable '9466' (zhon -> zhong) must yield candidates
        let r9466 = type_chars(&mut s, "9466");
        assert!(
            !r9466.candidates.is_empty(),
            "T9 unfinished prefix '9466' (zhon) must produce candidates"
        );
    }

    #[test]
    fn t9_multi_syllable_high_fanout_phrases_like_ganshenme_and_zhongguo() {
        let sys_path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../data/compiled/system.zdict");
        if !sys_path.exists() {
            return;
        }
        let sys = zhuo_dict::SystemDict::open_mmap(&sys_path).unwrap();
        let tmp = std::env::temp_dir().join(format!(
            "zhuo_t9_sys_{}_{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let user = zhuo_dict::UserLexicon::open_or_create(&tmp).unwrap();
        let eng = Arc::new(ZhuoEngineCore::new(sys, user, EngineConfig::default()));
        let mut s = InputSession::new(eng);
        s.set_t9_mode(true);

        // Full T9: 426743663 = gan(426) + shen(7436) + me(63) -> 干什么
        let r_gsm = type_chars(&mut s, "426743663");
        let gsm_cands: Vec<&str> = r_gsm.candidates.iter().map(|c| c.text.as_str()).collect();
        assert!(
            gsm_cands.contains(&"干什么"),
            "T9 '426743663' must surface '干什么', got {:?} (preedit={:?})",
            gsm_cands,
            r_gsm.preedit_text
        );
        s.reset_composition();

        // Abbrev T9: 476 = g(4) + s(7) + m(6) -> 干什么
        let _ = type_chars(&mut s, "476");
        let abbr_all: Vec<String> = s
            .candidates_range(0, 20)
            .iter()
            .map(|c| c.text.clone())
            .collect();
        assert!(
            abbr_all.iter().any(|w| w == "干什么"),
            "T9 abbrev '476' must include '干什么', got {:?}",
            abbr_all
        );
        s.reset_composition();

        // 743663 = shen(7436) + me(63) -> 什么 (shen is 4-letter syllable behind pi/qi/ri/si/pie/qie/she)
        let r_sm = type_chars(&mut s, "743663");
        assert_eq!(
            r_sm.candidates.first().map(|c| c.text.as_str()),
            Some("什么"),
            "T9 '743663' must rank '什么' #1, got {:?}",
            r_sm.candidates.iter().map(|c| &c.text).collect::<Vec<_>>()
        );
        s.reset_composition();

        // 94664486 = zhong(94664) + guo(486) -> 中国
        let r_zg = type_chars(&mut s, "94664486");
        assert_eq!(
            r_zg.candidates.first().map(|c| c.text.as_str()),
            Some("中国"),
            "T9 '94664486' must rank '中国' #1, got {:?}",
            r_zg.candidates.iter().map(|c| &c.text).collect::<Vec<_>>()
        );
        s.reset_composition();

        // 64924426743663 = ni'zai'gan'shen'me -> 你在干什么
        let r_sent = type_chars(&mut s, "64924426743663");
        assert_eq!(
            r_sent.candidates.first().map(|c| c.text.as_str()),
            Some("你在干什么"),
            "T9 sentence '64924426743663' must decode '你在干什么', got {:?}",
            r_sent.candidates.iter().map(|c| &c.text).collect::<Vec<_>>()
        );

        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    fn t9_746_prefers_exact_pin_qin_over_unfinished_sho_prefix() {
        let sys_path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../data/compiled/system.zdict");
        if !sys_path.exists() {
            return;
        }
        let sys = zhuo_dict::SystemDict::open_mmap(&sys_path).unwrap();
        let eng = Arc::new(ZhuoEngineCore::new(
            sys,
            UserLexicon::in_memory(),
            EngineConfig::default(),
        ));
        let mut s = InputSession::new(eng);
        s.set_t9_mode(true);

        // Typing `746` must prefer exact 3-letter syllables (`pin`, `qin`) over unfinished
        // prefixes (`sho` -> `shou`, `qio` -> `qiong`) and junk `qi+o`/`pi+o` splits.
        let r746 = type_chars(&mut s, "746");
        let page1: Vec<&str> = r746.candidates.iter().map(|c| c.text.as_str()).collect();
        assert!(
            matches!(r746.preedit_text.as_str(), "pin" | "qin"),
            "T9 '746' preedit must be exact syllable pin/qin, got {:?} (page1={:?})",
            r746.preedit_text,
            page1
        );
        assert!(
            page1.contains(&"拼") && page1.contains(&"品") && page1.contains(&"亲"),
            "T9 '746' page1 must surface 拼/品/亲, got {:?}",
            page1
        );
        for unwanted in ["手", "受", "寿", "弃哦", "批哦"] {
            assert!(
                !page1.contains(&unwanted),
                "T9 '746' page1 must not be polluted by {:?}, got {:?}",
                unwanted,
                page1
            );
        }

        // Left syllable rail lists exact full-span syllables (`pin`/`qin`) first, then `sho`, then `pi`/`qi`.
        let syls = s.t9_syllables();
        assert!(
            syls.len() >= 3
                && (syls[0] == "pin" || syls[0] == "qin")
                && (syls[1] == "pin" || syls[1] == "qin")
                && syls[0] != syls[1],
            "T9 '746' syllable rail must lead with pin & qin, got {:?}",
            syls
        );
        let sho_pos = syls
            .iter()
            .position(|x| x == "sho")
            .expect("T9 '746' rail must retain 'sho' after pin/qin");
        assert!(
            sho_pos >= 2,
            "T9 '746' rail must place 'sho' after pin/qin, got {:?}",
            syls
        );

        // Explicitly tapping `sho` in the left rail promotes `shou` candidates (`手`) and updates preedit.
        let filtered_sho = s.filter_t9_syllable(Some("sho"));
        assert_eq!(filtered_sho.preedit_text, "sho");
        assert_eq!(
            filtered_sho.candidates.first().map(|c| c.text.as_str()),
            Some("手"),
            "filtering T9 '746' by 'sho' must promote 手, got {:?}",
            filtered_sho
                .candidates
                .iter()
                .map(|c| c.text.as_str())
                .collect::<Vec<_>>()
        );
    }

    #[test]
    fn lower_ranked_candidate_promotes_to_top1_across_peers_sentences_and_abbrev() {
        let mut b = DictBuilder::new();
        let mut raw = vec![
            zhuo_dict::RawWordEntry {
                word: "测试".into(),
                syllables: vec![lookup_syllable("ce").unwrap(), lookup_syllable("shi").unwrap()],
                weight: 90_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "测".into(),
                syllables: vec![lookup_syllable("ce").unwrap()],
                weight: 85_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "试".into(),
                syllables: vec![lookup_syllable("shi").unwrap()],
                weight: 85_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "先".into(),
                syllables: vec![lookup_syllable("xian").unwrap()],
                weight: 80_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "你".into(),
                syllables: vec![lookup_syllable("ni").unwrap()],
                weight: 90_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "来".into(),
                syllables: vec![lookup_syllable("lai").unwrap()],
                weight: 70_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "了".into(),
                syllables: vec![lookup_syllable("le").unwrap()],
                weight: 75_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "城市".into(),
                syllables: vec![lookup_syllable("cheng").unwrap(), lookup_syllable("shi").unwrap()],
                weight: 80_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "超市".into(),
                syllables: vec![lookup_syllable("chao").unwrap(), lookup_syllable("shi").unwrap()],
                weight: 75_000.0,
            },
        ];
        // Add 14 filler `ce shi` homophones so `侧视` falls past `sys_buf`'s top-12 truncation.
        for (i, w) in [
            "策士", "册诗", "测时", "侧室", "厕室", "策事", "测室", "侧石", "策时", "册史",
            "测史", "侧史", "策石", "册石",
        ]
        .iter()
        .enumerate()
        {
            raw.push(zhuo_dict::RawWordEntry {
                word: (*w).into(),
                syllables: vec![lookup_syllable("ce").unwrap(), lookup_syllable("shi").unwrap()],
                weight: 20_000.0 - (i as f64) * 500.0,
            });
        }
        raw.push(zhuo_dict::RawWordEntry {
            word: "侧视".into(),
            syllables: vec![lookup_syllable("ce").unwrap(), lookup_syllable("shi").unwrap()],
            weight: 100.0,
        });
        b.add_entries(raw);
        // Strong bigrams favoring multi-segment `测` + `试` and `先` -> `测`.
        b.add_bigrams([
            ("测".into(), "试".into(), 50_000.0),
            ("先".into(), "测".into(), 50_000.0),
        ]);
        let dict = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let mut user = UserLexicon::in_memory();
        let ce = lookup_syllable("ce").unwrap();
        let shi = lookup_syllable("shi").unwrap();
        let base_ts = 1_764_050_000_000u64;
        // High-frequency peer + both constituent single chars already in UserLexicon.
        for i in 0..80u64 {
            user.record_commit("测试", &[ce, shi], None, base_ts - 60_000 + i);
        }
        user.record_commit("测", &[ce], None, base_ts - 10_000);
        user.record_commit("试", &[shi], Some("测"), base_ts - 9_000);
        // Also seed `侧视` as a previously imported word so it is selectable on Page 1/2.
        user.import_entries(&[("侧视".to_string(), vec![ce, shi], 10)], 0);

        let eng = Arc::new(ZhuoEngineCore::new(dict, user, EngineConfig::default()));
        let mut s = eng.create_session();

        // 1) Type `ceshi`: `测试` leads; locate `侧视` (lower-ranked) and select it.
        let _ = type_chars(&mut s, "ceshi");
        let all_before = s.candidates_range(0, 64).to_vec();
        assert_eq!(all_before[0].text, "测试");
        let ce_shi_idx = all_before
            .iter()
            .position(|c| c.text == "侧视")
            .expect("侧视 should be in candidates");
        assert!(ce_shi_idx > 0);
        let committed = s.select_candidate_global(ce_shi_idx);
        assert_eq!(committed.commit_text.as_deref(), Some("侧视"));

        // 2) Type 8 unrelated words + `先` (which has a strong bigram to `测`) to push global seq_gap > 5
        //    and trigger strong `prev_committed` Sentence competition.
        for _ in 0..8 {
            let _ = type_chars(&mut s, "ni");
            let _ = press_key(&mut s, KeyCode::Space);
        }
        let _ = type_chars(&mut s, "xian");
        let _ = press_key(&mut s, KeyCode::Space);

        // Retype `ceshi`: `侧视` MUST still be #1!
        let after = type_chars(&mut s, "ceshi");
        assert_eq!(
            after.candidates.first().map(|c| c.text.as_str()),
            Some("侧视"),
            "expected 侧视 at #1 after intervening commits & bigram context, got {:?}",
            after.candidates.iter().map(|c| &c.text).collect::<Vec<_>>()
        );
        s.reset_composition();

        // 3) Single-letter MRU toggle back & forth between two user-learned words (`l`: 了 <-> 来).
        for _ in 0..3 {
            let _ = type_chars(&mut s, "lai");
            let _ = press_key(&mut s, KeyCode::Space);
        }
        let l1 = type_chars(&mut s, "l");
        let le_idx = l1.candidates.iter().position(|c| c.text == "了").unwrap();
        let _ = s.select_candidate_in_page(le_idx);
        let l2 = type_chars(&mut s, "l");
        assert_eq!(l2.candidates[0].text, "了");
        // Now select `来` (which comes from `user.lookup_initials` at rank #2): must promote back to #1!
        let lai_idx = l2.candidates.iter().position(|c| c.text == "来").unwrap();
        assert!(lai_idx > 0);
        let _ = s.select_candidate_in_page(lai_idx);
        let l3 = type_chars(&mut s, "l");
        assert_eq!(
            l3.candidates.first().map(|c| c.text.as_str()),
            Some("来"),
            "selecting #2 user candidate on single-letter `l` must promote it back to #1"
        );
        s.reset_composition();

        // 4) Abbreviated pinyin (`cs`): selecting #2 user candidate promotes it to #1.
        let _ = type_chars(&mut s, "chengshi");
        let _ = press_key(&mut s, KeyCode::Space);
        let _ = type_chars(&mut s, "chaoshi");
        let _ = press_key(&mut s, KeyCode::Space);

        let ab1 = type_chars(&mut s, "cs");
        assert_eq!(ab1.candidates[0].text, "超市");
        let chengshi_idx = ab1.candidates.iter().position(|c| c.text == "城市").unwrap();
        assert!(chengshi_idx > 0);
        let _ = s.select_candidate_in_page(chengshi_idx);

        let ab2 = type_chars(&mut s, "cs");
        assert_eq!(
            ab2.candidates.first().map(|c| c.text.as_str()),
            Some("城市"),
            "selecting #2 user candidate on abbrev `cs` must promote it to #1, got {:?}",
            ab2.candidates.iter().map(|c| &c.text).collect::<Vec<_>>()
        );
    }

    fn type_chars_at(session: &mut InputSession, text: &str, ts_ms: u64) -> KeyOutcome {
        let mut last = session.process_key(KeyEvent {
            kind: KeyEventKind::KeyUp,
            key: KeyCode::Space,
            unicode: None,
            modifiers: Modifiers::empty(),
            timestamp_ms: ts_ms,
            tz_offset_minutes: 480,
        });
        for ch in text.chars() {
            last = session.process_key(KeyEvent {
                kind: KeyEventKind::KeyDown,
                key: KeyCode::Char(ch),
                unicode: Some(ch),
                modifiers: Modifiers::empty(),
                timestamp_ms: ts_ms,
                tz_offset_minutes: 480,
            });
        }
        last
    }

    fn press_key_at(
        session: &mut InputSession,
        key: KeyCode,
        modifiers: Modifiers,
        ts_ms: u64,
    ) -> KeyOutcome {
        let unicode = match key {
            KeyCode::Char(c) => Some(c),
            KeyCode::Space => Some(' '),
            _ => None,
        };
        session.process_key(KeyEvent {
            kind: KeyEventKind::KeyDown,
            key,
            unicode,
            modifiers,
            timestamp_ms: ts_ms,
            tz_offset_minutes: 480,
        })
    }

    fn rotation_test_engine() -> Arc<ZhuoEngineCore> {
        let mut b = DictBuilder::new();
        let shi = lookup_syllable("shi").unwrap();
        let ha = lookup_syllable("ha").unwrap();
        let ce = lookup_syllable("ce").unwrap();
        let wo = lookup_syllable("wo").unwrap();
        b.add_entries([
            zhuo_dict::RawWordEntry {
                word: "是".into(),
                syllables: vec![shi],
                weight: 90_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "时".into(),
                syllables: vec![shi],
                weight: 70_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "十".into(),
                syllables: vec![shi],
                weight: 50_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "事".into(),
                syllables: vec![shi],
                weight: 30_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "哈".into(),
                syllables: vec![ha],
                weight: 80_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "蛤".into(),
                syllables: vec![ha],
                weight: 40_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "测试".into(),
                syllables: vec![ce, shi],
                weight: 90_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "侧视".into(),
                syllables: vec![ce, shi],
                weight: 60_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "策士".into(),
                syllables: vec![ce, shi],
                weight: 40_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "我".into(),
                syllables: vec![wo],
                weight: 85_000.0,
            },
        ]);
        let dict = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let user = UserLexicon::in_memory();
        Arc::new(ZhuoEngineCore::new(dict, user, EngineConfig::default()))
    }

    #[test]
    fn backspace_after_commit_rotates_candidates_sequentially_and_protects_reduplication() {
        let eng = rotation_test_engine();
        let mut s = eng.create_session();

        // 1) Normal reduplication (`哈哈`) without Backspace MUST keep #1 unchanged.
        let r_ha1 = type_chars_at(&mut s, "ha", 10_000);
        assert_eq!(r_ha1.candidates[0].text, "哈");
        assert_eq!(
            press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 10_100)
                .commit_text
                .as_deref(),
            Some("哈")
        );
        let r_ha2 = type_chars_at(&mut s, "ha", 10_300);
        assert_eq!(r_ha2.candidates[0].text, "哈");
        assert_eq!(
            press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 10_400)
                .commit_text
                .as_deref(),
            Some("哈")
        );

        // 2) Sequential wrong-pick + Backspace + retype rotates #1 -> #2 -> #3 -> #4 cleanly,
        //    and rejected words sink behind unseen Chinese peers instead of cluttering #2/#3.
        let s1 = type_chars_at(&mut s, "shi", 20_000);
        assert_eq!(s1.candidates[0].text, "是");
        assert_eq!(s1.candidates[1].text, "时");
        assert_eq!(s1.candidates[2].text, "十");
        assert_eq!(s1.candidates[3].text, "事");
        assert_eq!(
            press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 20_100)
                .commit_text
                .as_deref(),
            Some("是")
        );
        let bs1 = press_key_at(&mut s, KeyCode::Backspace, Modifiers::empty(), 20_500);
        assert!(!bs1.consumed, "idle Backspace must still pass through to host editor");

        let s2 = type_chars_at(&mut s, "shi", 21_000);
        let texts2: Vec<&str> = s2.candidates.iter().map(|c| c.text.as_str()).collect();
        assert_eq!(texts2[0], "时", "expected #2 candidate promoted to #1, got {texts2:?}");
        assert_eq!(texts2[1], "十", "expected #3 candidate shifted to #2, got {texts2:?}");
        assert_eq!(texts2[2], "事", "expected #4 candidate shifted to #3, got {texts2:?}");

        assert_eq!(
            press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 21_100)
                .commit_text
                .as_deref(),
            Some("时")
        );
        assert!(!press_key_at(&mut s, KeyCode::Backspace, Modifiers::empty(), 21_500).consumed);

        let s3 = type_chars_at(&mut s, "shi", 22_000);
        let texts3: Vec<&str> = s3.candidates.iter().map(|c| c.text.as_str()).collect();
        assert_eq!(texts3[0], "十", "expected #3 candidate promoted to #1, got {texts3:?}");
        assert_eq!(texts3[1], "事", "expected #4 candidate shifted to #2, got {texts3:?}");

        assert_eq!(
            press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 22_100)
                .commit_text
                .as_deref(),
            Some("十")
        );
        assert!(!press_key_at(&mut s, KeyCode::Backspace, Modifiers::empty(), 22_500).consumed);

        let s4 = type_chars_at(&mut s, "shi", 23_000);
        assert_eq!(s4.candidates[0].text, "事");
        assert_eq!(
            press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 23_100)
                .commit_text
                .as_deref(),
            Some("事")
        );

        // 3) Accepting `事` and moving on to another word clears the temporary demotion list for
        //    `shi`, so `是` is no longer banished to the tail when retyping `shi` next.
        let _ = type_chars_at(&mut s, "ha", 23_500);
        let _ = press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 23_600);
        assert!(eng.rejected_texts("shi", 24_000).is_empty());
        let s_after = type_chars_at(&mut s, "shi", 24_000);
        assert_eq!(s_after.candidates[0].text, "事");
        assert_eq!(s_after.candidates[1].text, "是");
        s.reset_composition();

        // 4) Exhausting all Chinese candidates for a 2-option code wraps cleanly without getting stuck.
        let _ = type_chars_at(&mut s, "ha", 40_000);
        assert_eq!(
            press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 40_100)
                .commit_text
                .as_deref(),
            Some("哈")
        );
        let _ = press_key_at(&mut s, KeyCode::Backspace, Modifiers::empty(), 40_200);
        let wrap1 = type_chars_at(&mut s, "ha", 40_400);
        assert_eq!(wrap1.candidates[0].text, "蛤");
        assert_eq!(
            press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 40_500)
                .commit_text
                .as_deref(),
            Some("蛤")
        );
        let _ = press_key_at(&mut s, KeyCode::Backspace, Modifiers::empty(), 40_600);
        let wrap2 = type_chars_at(&mut s, "ha", 40_800);
        assert_eq!(wrap2.candidates[0].text, "哈");
    }

    #[test]
    fn post_commit_undo_word_delete_punct_refresh_and_expiry_edges() {
        let eng = rotation_test_engine();
        let mut s = eng.create_session();

        // 1) Multi-char word: repeated Backspaces + Option+Backspace word delete + Cmd+Z undo.
        let _ = type_chars_at(&mut s, "wo", 10_000);
        let _ = press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 10_100);
        assert_eq!(s.last_committed_word.as_deref(), Some("我"));

        let _ = type_chars_at(&mut s, "ceshi", 10_500);
        assert_eq!(
            press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 10_600)
                .commit_text
                .as_deref(),
            Some("测试")
        );
        // Press Backspace twice for the 2-char phrase; pre-commit context restores to "我".
        assert!(!press_key_at(&mut s, KeyCode::Backspace, Modifiers::empty(), 10_800).consumed);
        assert!(!press_key_at(&mut s, KeyCode::Backspace, Modifiers::empty(), 10_900).consumed);
        assert_eq!(s.last_committed_word.as_deref(), Some("我"));

        let c2 = type_chars_at(&mut s, "ceshi", 11_200);
        assert_eq!(c2.candidates[0].text, "侧视");
        assert_eq!(
            press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 11_300)
                .commit_text
                .as_deref(),
            Some("侧视")
        );
        // Option+Backspace (macOS word delete) triggers demotion in a single keypress.
        assert!(!press_key_at(&mut s, KeyCode::Backspace, Modifiers::ALT, 11_500).consumed);
        let c3 = type_chars_at(&mut s, "ceshi", 11_800);
        assert_eq!(c3.candidates[0].text, "策士");
        s.reset_composition();

        // Cmd+Z undo also demotes the just-committed word while passing through to host.
        let eng_undo = rotation_test_engine();
        let mut su = eng_undo.create_session();
        let _ = type_chars_at(&mut su, "ceshi", 20_000);
        assert_eq!(
            press_key_at(&mut su, KeyCode::Space, Modifiers::empty(), 20_100)
                .commit_text
                .as_deref(),
            Some("测试")
        );
        let undo_res = press_key_at(&mut su, KeyCode::Char('z'), Modifiers::META, 20_400);
        assert!(!undo_res.consumed);
        let after_undo = type_chars_at(&mut su, "ceshi", 20_800);
        assert_eq!(after_undo.candidates[0].text, "侧视");

        // 2) Punctuation-triggered commit (`shi,` -> `是，`): 1 Backspace only deletes `，`
        //    (no demotion); 2 Backspaces delete `是` too (triggers demotion).
        let eng_p = rotation_test_engine();
        let mut sp = eng_p.create_session();
        let _ = type_chars_at(&mut sp, "shi", 30_000);
        let p_commit = press_key_at(&mut sp, KeyCode::Char(','), Modifiers::empty(), 30_100);
        assert_eq!(p_commit.commit_text.as_deref(), Some("是，"));
        let _ = press_key_at(&mut sp, KeyCode::Backspace, Modifiers::empty(), 30_300);
        let p_retype1 = type_chars_at(&mut sp, "shi", 30_500);
        assert_eq!(p_retype1.candidates[0].text, "是");
        let p_commit2 = press_key_at(&mut sp, KeyCode::Char(','), Modifiers::empty(), 30_600);
        assert_eq!(p_commit2.commit_text.as_deref(), Some("是，"));
        let _ = press_key_at(&mut sp, KeyCode::Backspace, Modifiers::empty(), 30_800);
        let _ = press_key_at(&mut sp, KeyCode::Backspace, Modifiers::empty(), 30_900);
        let p_retype2 = type_chars_at(&mut sp, "shi", 31_100);
        assert_eq!(p_retype2.candidates[0].text, "时");

        // 3) Multi-step correction refreshes earlier rejected entries so step 1 doesn't expire
        //    mid-chain, while a stale Backspace past REJECTION_WINDOW_MS (10s) does not demote.
        let eng_t = rotation_test_engine();
        let mut st = eng_t.create_session();
        let _ = type_chars_at(&mut st, "shi", 50_000);
        let _ = press_key_at(&mut st, KeyCode::Space, Modifiers::empty(), 50_100); // 是
        let _ = press_key_at(&mut st, KeyCode::Backspace, Modifiers::empty(), 50_500);
        let _ = type_chars_at(&mut st, "shi", 56_000); // 时
        let _ = press_key_at(&mut st, KeyCode::Space, Modifiers::empty(), 56_100);
        let _ = press_key_at(&mut st, KeyCode::Backspace, Modifiers::empty(), 56_500);
        // At t=62_000, >10s elapsed since first delete (50_500) but <10s since second (56_500).
        let mid_chain = type_chars_at(&mut st, "shi", 62_000);
        assert_eq!(mid_chain.candidates[0].text, "十");
        st.reset_composition();

        // Stale Backspace (>10s after commit) must not demote.
        let eng_exp = rotation_test_engine();
        let mut se = eng_exp.create_session();
        let _ = type_chars_at(&mut se, "shi", 80_000);
        let _ = press_key_at(&mut se, KeyCode::Space, Modifiers::empty(), 80_100);
        let _ = press_key_at(&mut se, KeyCode::Backspace, Modifiers::empty(), 90_500);
        let after_stale = type_chars_at(&mut se, "shi", 91_000);
        assert_eq!(after_stale.candidates[0].text, "是");
    }

    #[test]
    fn trailing_complete_syllable_in_phrase_not_hijacked_by_learned_prefix_split() {
        let mut b = DictBuilder::new();
        let jin = lookup_syllable("jin").unwrap();
        let rong = lookup_syllable("rong").unwrap();
        let gang = lookup_syllable("gang").unwrap();
        let gan = lookup_syllable("gan").unwrap();
        let guo = lookup_syllable("guo").unwrap();
        let ga = lookup_syllable("ga").unwrap();
        let yi = lookup_syllable("yi").unwrap();
        let ge = lookup_syllable("ge").unwrap();
        let fang = lookup_syllable("fang").unwrap();
        let fan = lookup_syllable("fan").unwrap();
        b.add_entries([
            zhuo_dict::RawWordEntry {
                word: "金融".into(),
                syllables: vec![jin, rong],
                weight: 90_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "港".into(),
                syllables: vec![gang],
                weight: 40_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "刚".into(),
                syllables: vec![gang],
                weight: 35_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "坩埚".into(),
                syllables: vec![gan, guo],
                weight: 70_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "尴尬".into(),
                syllables: vec![gan, ga],
                weight: 85_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "一个".into(),
                syllables: vec![yi, ge],
                weight: 95_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "方".into(),
                syllables: vec![fang],
                weight: 50_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "反感".into(),
                syllables: vec![fan, gan],
                weight: 85_000.0,
            },
        ]);
        let dict = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let mut user = UserLexicon::in_memory();
        // Heavily boost `坩埚` and `尴尬` in UserLexicon to mirror the reported scenario.
        for i in 0..5u64 {
            user.record_commit("坩埚", &[gan, guo], None, 1_000_000 + i);
            user.record_commit("尴尬", &[gan, ga], None, 1_000_010 + i);
        }
        let eng = Arc::new(ZhuoEngineCore::new(dict, user, EngineConfig::default()));
        let mut s = eng.create_session();

        // `jinronggang` must keep `gang` intact as `jin'rong'gang`, not `jin'rong'gan'g`.
        let out = type_chars_at(&mut s, "jinronggang", 2_000_000);
        assert_eq!(out.preedit_text, "jin'rong'gang");
        assert_eq!(out.candidates[0].text, "金融港");
        assert!(
            out.candidates
                .iter()
                .all(|c| c.text != "金融坩埚" && c.text != "金融尴尬"),
            "unexpected gan+g prefix split in jinronggang: {:?}",
            out.candidates.iter().map(|c| &c.text).collect::<Vec<_>>()
        );

        // Typing the next vowel `a` (`jinrongganga`) immediately resolves to `金融尴尬`.
        let out_a = press_key_at(&mut s, KeyCode::Char('a'), Modifiers::empty(), 2_000_100);
        assert_eq!(out_a.candidates[0].text, "金融尴尬");
        s.reset_composition();

        // Explicit apostrophe (`jinronggan'g`) still produces `金融坩埚`.
        let out_apos = type_chars_at(&mut s, "jinronggan'g", 2_000_200);
        assert!(
            out_apos
                .candidates
                .iter()
                .any(|c| c.text == "金融坩埚" || c.text == "金融尴尬"),
            "expected gan'g completion with explicit apostrophe, got {:?}",
            out_apos.candidates.iter().map(|c| &c.text).collect::<Vec<_>>()
        );
        s.reset_composition();

        // `yigefang` keeps `fang` intact (`一个方`), and `yigefanga` shifts to `一个反感`.
        let out_fang = type_chars_at(&mut s, "yigefang", 2_000_300);
        assert_eq!(out_fang.preedit_text, "yi'ge'fang");
        assert_eq!(out_fang.candidates[0].text, "一个方");
        let out_fanga = press_key_at(&mut s, KeyCode::Char('a'), Modifiers::empty(), 2_000_400);
        assert_eq!(out_fanga.candidates[0].text, "一个反感");
    }

    #[test]
    fn quanzhuan_prefers_exact_syllables_over_cross_word_hiatus_and_speculative_zhuang() {
        let mut b = DictBuilder::new();
        let ci = lookup_syllable("ci").unwrap();
        let xi = lookup_syllable("xi").unwrap();
        let quan = lookup_syllable("quan").unwrap();
        let zhuan = lookup_syllable("zhuan").unwrap();
        let zhuang = lookup_syllable("zhuang").unwrap();
        let qu = lookup_syllable("qu").unwrap();
        let an = lookup_syllable("an").unwrap();
        let zhu = lookup_syllable("zhu").unwrap();
        let xian = lookup_syllable("xian").unwrap();
        b.add_entries([
            zhuo_dict::RawWordEntry {
                word: "慈禧".into(),
                syllables: vec![ci, xi],
                weight: 85_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "全".into(),
                syllables: vec![quan],
                weight: 90_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "圈".into(),
                syllables: vec![quan],
                weight: 50_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "转".into(),
                syllables: vec![zhuan],
                weight: 88_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "传".into(),
                syllables: vec![zhuan],
                weight: 70_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "去".into(),
                syllables: vec![qu],
                weight: 120_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "安装".into(),
                syllables: vec![an, zhuang],
                weight: 110_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "圈住".into(),
                syllables: vec![quan, zhu],
                weight: 80_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "按".into(),
                syllables: vec![an],
                weight: 95_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "全装".into(),
                syllables: vec![quan, zhuang],
                weight: 45_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "西安".into(),
                syllables: vec![xi, an],
                weight: 180_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "先".into(),
                syllables: vec![xian],
                weight: 80_000.0,
            },
        ]);
        // Strong bigram favoring `去` -> `安装` to mirror real-world system bigrams.
        b.add_bigrams([("去".into(), "安装".into(), 90_000.0)]);
        let dict = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let mut user = UserLexicon::in_memory();
        for i in 0..5u64 {
            user.record_commit("去", &[qu], None, 1_000_000 + i);
            user.record_commit("安装", &[an, zhuang], Some("去"), 1_000_010 + i);
            user.record_commit("圈住", &[quan, zhu], None, 1_000_020 + i);
            user.record_commit("按", &[an], None, 1_000_030 + i);
        }
        let eng = Arc::new(ZhuoEngineCore::new(dict, user, EngineConfig::default()));
        let mut s = eng.create_session();

        // 1) Locking `慈禧` then decoding remaining `quanzhuan` must keep `quan'zhuan` intact,
        //    not split into `qu'an'zhuan` (`去安装`) or `quan'zhu'an` (`圈住按`) or `全装`.
        let full = type_chars_at(&mut s, "cixiquanzhuan", 2_000_000);
        let cx_idx = full
            .candidates
            .iter()
            .position(|c| c.text == "慈禧")
            .expect("慈禧 should be selectable");
        let after_lock = s.select_candidate_in_page(cx_idx);
        assert_eq!(after_lock.preedit_text, "慈禧 quan'zhuan");
        assert!(
            matches!(
                after_lock.candidates.first().map(|c| c.text.as_str()),
                Some("全转") | Some("全传")
            ),
            "expected exact quan'zhuan candidate #1, got {:?}",
            after_lock.candidates.iter().map(|c| &c.text).collect::<Vec<_>>()
        );
        s.reset_composition();

        // 2) Explicit apostrophe `qu'anzhuang` still produces `去安装`.
        let explicit = type_chars_at(&mut s, "qu'anzhuang", 2_000_100);
        assert_eq!(explicit.candidates[0].text, "去安装");
        s.reset_composition();

        // 3) Typing `quanzhuang` in full immediately produces `全装`.
        let qzg = type_chars_at(&mut s, "quanzhuang", 2_000_200);
        assert_eq!(qzg.candidates[0].text, "全装");
        s.reset_composition();

        // 4) Intra-word vowel hiatus (`xian` -> `西安`) remains intact.
        let xian_out = type_chars_at(&mut s, "xian", 2_000_300);
        assert_eq!(xian_out.candidates[0].text, "西安");
    }

    #[test]
    fn leading_syllable_recalls_beyond_24_chars_including_yashixiang_and_t9_filter() {
        let mut b = DictBuilder::new();
        let ya = lookup_syllable("ya").unwrap();
        let shi = lookup_syllable("shi").unwrap();
        let xiang = lookup_syllable("xiang").unwrap();
        let pi = lookup_syllable("pi").unwrap();

        let mut entries = vec![
            zhuo_dict::RawWordEntry {
                word: "鸭".into(),
                syllables: vec![ya],
                weight: 90_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "香".into(),
                syllables: vec![xiang],
                weight: 95_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "皮".into(),
                syllables: vec![pi],
                weight: 90_000.0,
            },
        ];
        // Add 44 higher-frequency `shi` chars before `屎` (#45) plus 5 lower-frequency chars.
        let shi_chars = [
            "是", "时", "市", "使", "式", "饰", "事", "石", "氏", "史", "十", "士", "师", "世",
            "诗", "食", "实", "施", "室", "试", "视", "始", "识", "失", "势", "湿", "狮", "仕",
            "尸", "释", "矢", "拾", "侍", "适", "示", "谥", "逝", "嗜", "誓", "驶", "匙", "柿",
            "蚀", "恃", "屎", "弑", "拭", "虱", "噬", "舐",
        ];
        for (i, ch) in shi_chars.iter().enumerate() {
            entries.push(zhuo_dict::RawWordEntry {
                word: (*ch).into(),
                syllables: vec![shi],
                weight: 90_000.0 - (i as f64) * 1_500.0,
            });
        }
        for (i, w) in ["是想", "市长", "事项", "师长", "是像", "试想", "失向", "石像", "十项"]
            .iter()
            .enumerate()
        {
            entries.push(zhuo_dict::RawWordEntry {
                word: (*w).into(),
                syllables: vec![shi, xiang],
                weight: 80_000.0 - (i as f64) * 2_000.0,
            });
        }
        b.add_entries(entries);
        let dict = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let eng = Arc::new(ZhuoEngineCore::new(
            dict,
            UserLexicon::in_memory(),
            EngineConfig::default(),
        ));
        let mut s = eng.create_session();

        // 1) Standalone `shi` must recall all 50 characters including #45 `屎`.
        let _ = type_chars_at(&mut s, "shi", 10_000);
        assert!(s.total_candidates() >= 50);
        assert!(
            s.candidates_range(0, 256).iter().any(|c| c.text == "屎"),
            "expected 屎 in standalone `shi` candidates"
        );
        s.reset_composition();

        // 2) Progressive selection for `yashixiang`: lock `鸭`, then pick `屎` from `shi'xiang`,
        //    then commit `香` -> `鸭屎香`.
        let _ = type_chars_at(&mut s, "yashixiang", 10_100);
        let ya_idx = s
            .candidates_range(0, 256)
            .iter()
            .position(|c| c.text == "鸭")
            .expect("鸭 should be selectable in yashixiang");
        let after_ya = s.select_candidate_global(ya_idx);
        assert!(after_ya.commit_text.is_none());
        assert!(after_ya.preedit_text.starts_with("鸭 "));
        let shi_idx = s
            .candidates_range(0, 256)
            .iter()
            .position(|c| c.text == "屎")
            .expect("屎 must be reachable inside remaining `shixiang` candidates");
        let after_shi = s.select_candidate_global(shi_idx);
        assert!(after_shi.commit_text.is_none());
        assert!(after_shi.preedit_text.starts_with("鸭屎 "));
        let committed = press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 10_200);
        assert_eq!(committed.commit_text.as_deref(), Some("鸭屎香"));

        // 3) T9 mode: type `74494264` (`shi'xiang`), filter left rail by `shi` -> `屎` is
        //    reachable and selecting it locks `屎 ` with remaining `94264` -> `香`.
        s.set_t9_mode(true);
        let _ = type_chars_at(&mut s, "74494264", 10_300);
        let _ = s.filter_t9_syllable(Some("shi"));
        let t9_shi_idx = s
            .candidates_range(0, 256)
            .iter()
            .position(|c| c.text == "屎")
            .expect("屎 must be reachable in T9 when filtered by `shi`");
        let t9_after_shi = s.select_candidate_global(t9_shi_idx);
        assert!(t9_after_shi.commit_text.is_none());
        assert!(t9_after_shi.preedit_text.starts_with("屎 "));
        let t9_committed = press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 10_400);
        assert_eq!(t9_committed.commit_text.as_deref(), Some("屎香"));
    }

    #[test]
    fn demoted_common_word_stays_on_page1_tail_and_esc_does_not_spiral() {
        let mut b = zhuo_dict::DictBuilder::new();
        let suo = lookup_syllable("suo").unwrap();
        let yi = lookup_syllable("yi").unwrap();
        let mut entries = Vec::new();
        for (i, w) in [
            "所以", "索引", "所一", "所已", "所依", "所宜", "蓑衣", "琐议", "缩影", "索赔",
        ]
        .iter()
        .enumerate()
        {
            entries.push(zhuo_dict::RawWordEntry {
                word: (*w).into(),
                syllables: vec![suo, yi],
                weight: 500_000.0 - (i as f64) * 20_000.0,
            });
        }
        for (i, ch) in [
            "所", "索", "锁", "缩", "莎", "唆", "梭", "琐", "嗦", "蓑", "娑", "唢", "羧", "溹",
            "葰", "嗍",
        ]
        .iter()
        .enumerate()
        {
            entries.push(zhuo_dict::RawWordEntry {
                word: (*ch).into(),
                syllables: vec![suo],
                weight: 90_000.0 - (i as f64) * 2_000.0,
            });
        }
        entries.push(zhuo_dict::RawWordEntry {
            word: "一".into(),
            syllables: vec![yi],
            weight: 90_000.0,
        });
        b.add_entries(entries);
        let dict = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let eng = Arc::new(ZhuoEngineCore::new(
            dict,
            UserLexicon::in_memory(),
            EngineConfig::default(), // page_size = 7
        ));
        let mut s = eng.create_session();

        // 1) Commit `所以`, delete it with Backspace, and retype `suoyi`.
        let r0 = type_chars_at(&mut s, "suoyi", 10_000);
        assert_eq!(r0.candidates[0].text, "所以");
        assert_eq!(r0.candidates[1].text, "索引");
        assert_eq!(
            press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 10_100)
                .commit_text
                .as_deref(),
            Some("所以")
        );
        assert!(!press_key_at(&mut s, KeyCode::Backspace, Modifiers::empty(), 10_400).consumed);

        let r1 = type_chars_at(&mut s, "suoyi", 11_000);
        assert_eq!(r1.candidates[0].text, "索引", "runner-up must promote to #1");
        assert_eq!(
            r1.candidates.get(6).map(|c| c.text.as_str()),
            Some("所以"),
            "demoted #1 word must stay visible at the tail of Page 1, got {:?}",
            r1.candidates.iter().map(|c| c.text.as_str()).collect::<Vec<_>>()
        );

        // 2) Pressing `Esc` while already demoted must NOT spiral (neither add `索引` nor refresh
        //    `所以`'s expiration timer).
        let _ = press_key_at(&mut s, KeyCode::Escape, Modifiers::empty(), 16_000);
        let r2 = type_chars_at(&mut s, "suoyi", 17_000);
        assert_eq!(
            r2.candidates[0].text, "索引",
            "Esc during an active demotion must not stack a second rejection"
        );
        assert_eq!(
            r2.candidates.get(6).map(|c| c.text.as_str()),
            Some("所以"),
            "所以 must remain at Page 1 tail after Esc"
        );
        let _ = press_key_at(&mut s, KeyCode::Escape, Modifiers::empty(), 18_000);

        // 3) Because Esc at t=16_000 / 18_000 did not refresh the timer from t=10_400, by t=21_000
        //    (> 10_400 + 10_000) `所以` naturally expires back to #1.
        let r3 = type_chars_at(&mut s, "suoyi", 21_000);
        assert_eq!(r3.candidates[0].text, "所以");
        s.reset_composition();

        // 4) Explicitly picking `所以` from slot #7 clears its demotion immediately.
        let _ = type_chars_at(&mut s, "suoyi", 30_000);
        let _ = press_key_at(&mut s, KeyCode::Space, Modifiers::empty(), 30_100);
        let _ = press_key_at(&mut s, KeyCode::Backspace, Modifiers::empty(), 30_400);
        let r4 = type_chars_at(&mut s, "suoyi", 31_000);
        assert_eq!(r4.candidates.get(6).map(|c| c.text.as_str()), Some("所以"));
        let picked = s.select_candidate_in_page(6);
        assert_eq!(picked.commit_text.as_deref(), Some("所以"));
        let r5 = type_chars_at(&mut s, "suoyi", 31_500);
        assert_eq!(r5.candidates[0].text, "所以");
    }

    #[test]
    fn load_handwriting_model_caches_path_and_flush_wal_succeeds() {
        let dir = std::env::temp_dir().join(format!("zhuo_core_hw_cache_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();

        let dict_path = dir.join("sys.zdict");
        let mut db = DictBuilder::new();
        db.add_entries(parse_tsv_entries(include_str!(
            "../../../data/seed/seed_chars_words.tsv"
        )));
        db.write_to_file(&dict_path).unwrap();

        let hw_path = dir.join("hw.zhand");
        let mut hb = zhuo_handwriting::HandwritingBuilder::new();
        hb.add_templates(zhuo_handwriting::parse_makemeahanzi_jsonl(include_str!(
            "../../../data/seed/handwriting_seed.jsonl"
        )));
        hb.write_to_file(&hw_path).unwrap();

        let core = Arc::new(ZhuoEngineCore::open_from_paths(&dict_path, &dir).unwrap());
        assert!(!core.has_handwriting_model());
        assert!(core.load_handwriting_model(&hw_path).is_ok());
        assert!(core.has_handwriting_model());

        // Removing the file proves a second call with the same path is an O(1) cached no-op.
        std::fs::remove_file(&hw_path).unwrap();
        assert!(core.load_handwriting_model(&hw_path).is_ok());

        let mut sess = core.create_session();
        let _ = type_chars_at(&mut sess, "nihao", 1_764_050_000_000);
        let _ = sess.select_candidate_in_page(0);
        assert!(core.flush_wal().is_ok());

        drop(sess);
        core.shutdown().unwrap();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn session_typo_recovers_jiancah_and_common_transpositions_while_keeping_valid_words() {
        // 1) Verify `jiancah` ranks `检查` #1 with `"纠错"` and preedit `"jian'cah"`, matching Sogou.
        let mut b = DictBuilder::new();
        b.add_entries(parse_tsv_entries(include_str!(
            "../../../data/seed/seed_chars_words.tsv"
        )));
        b.add_entries(parse_tsv_entries(
            "检查\tjian cha\t650000\n见\tjian\t400000\n擦\tca\t80000\n汗\than\t70000\n",
        ));
        let dict = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let custom_eng = Arc::new(ZhuoEngineCore::new(
            dict,
            UserLexicon::in_memory(),
            EngineConfig::default(),
        ));
        let mut custom_sess = custom_eng.create_session();
        let jiancah_out = type_chars(&mut custom_sess, "jiancah");
        assert_eq!(jiancah_out.preedit_text, "jian'cah");
        assert_eq!(
            jiancah_out.candidates.first().map(|c| c.text.as_str()),
            Some("检查")
        );
        assert_eq!(jiancah_out.candidates[0].comment, "纠错");

        // 2) Verify Tier 2 & Tier 3 positives and negatives on `test_engine()`.
        let eng = test_engine();
        let mut s = eng.create_session();
        for (raw, expected) in [
            ("kaisih", "开始"),
            ("xihuam", "喜欢"),
            ("zhonggou", "中国"),
            ("gongzou", "工作"),
            ("mingtina", "明天"),
            ("xianzia", "现在"),
        ] {
            s.reset_composition();
            let out = type_chars(&mut s, raw);
            assert_eq!(
                out.candidates.first().map(|c| c.text.as_str()),
                Some(expected),
                "expected `{expected}` #1 for `{raw}`, got {:?}",
                out.candidates.iter().take(5).map(|c| (&c.text, &c.comment)).collect::<Vec<_>>()
            );
            assert_eq!(out.candidates[0].comment, "纠错");
        }

        for (raw, expected) in [
            ("toufa", "头发"),
            ("gongn", "功能"),
            ("meiy", "没有"),
        ] {
            s.reset_composition();
            let out = type_chars(&mut s, raw);
            assert_eq!(
                out.candidates.first().map(|c| c.text.as_str()),
                Some(expected),
                "expected valid `{expected}` #1 for `{raw}`, got {:?}",
                out.candidates.iter().take(5).map(|c| (&c.text, &c.comment)).collect::<Vec<_>>()
            );
            assert_ne!(out.candidates[0].comment, "纠错");
        }
    }

    #[test]
    fn t9_and_full_pinyin_syllable_trie_recalls_mixed_and_prefix_words() {
        let mut b = zhuo_dict::DictBuilder::new();
        // Saturate the flat `ws` initials bucket with 20 higher-weight `wo/wei/wang/wu + s*`
        // words so only the v2 SyllableTrie can recall `晚上` for `9267` / `wans`.
        for (i, &(w, s1, s2)) in [
            ("我是", "wo", "shi"),
            ("我说", "wo", "shuo"),
            ("网上", "wang", "shang"),
            ("卫生", "wei", "sheng"),
            ("无数", "wu", "shu"),
            ("为啥", "wei", "sha"),
            ("无视", "wu", "shi"),
            ("往事", "wang", "shi"),
            ("尾声", "wei", "sheng"),
            ("卧室", "wo", "shi"),
            ("微商", "wei", "shang"),
            ("外省", "wai", "sheng"),
            ("武术", "wu", "shu"),
            ("物色", "wu", "se"),
            ("无私", "wu", "si"),
            ("文史", "wen", "shi"),
            ("温室", "wen", "shi"),
            ("稳缩", "wen", "suo"),
            ("无所", "wu", "suo"),
            ("往生", "wang", "sheng"),
        ]
        .iter()
        .enumerate()
        {
            b.add_entries([zhuo_dict::RawWordEntry {
                word: w.into(),
                syllables: vec![lookup_syllable(s1).unwrap(), lookup_syllable(s2).unwrap()],
                weight: 500_000.0 - (i as f64) * 5_000.0,
            }]);
        }
        b.add_entries([
            zhuo_dict::RawWordEntry {
                word: "要".into(),
                syllables: vec![lookup_syllable("yao").unwrap()],
                weight: 450_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "玩".into(),
                syllables: vec![lookup_syllable("wan").unwrap()],
                weight: 300_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "晚上".into(),
                syllables: vec![lookup_syllable("wan").unwrap(), lookup_syllable("shang").unwrap()],
                weight: 180_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "完善".into(),
                syllables: vec![lookup_syllable("wan").unwrap(), lookup_syllable("shan").unwrap()],
                weight: 90_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "工作".into(),
                syllables: vec![lookup_syllable("gong").unwrap(), lookup_syllable("zuo").unwrap()],
                weight: 220_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "为什么".into(),
                syllables: vec![
                    lookup_syllable("wei").unwrap(),
                    lookup_syllable("shen").unwrap(),
                    lookup_syllable("me").unwrap(),
                ],
                weight: 260_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "没有的".into(),
                syllables: vec![
                    lookup_syllable("mei").unwrap(),
                    lookup_syllable("you").unwrap(),
                    lookup_syllable("de").unwrap(),
                ],
                weight: 120_000.0,
            },
            zhuo_dict::RawWordEntry {
                word: "延期".into(),
                syllables: vec![lookup_syllable("yan").unwrap(), lookup_syllable("qi").unwrap()],
                weight: 40_000.0,
            },
        ]);
        let dict = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
        let eng = Arc::new(ZhuoEngineCore::new(
            dict,
            UserLexicon::in_memory(),
            EngineConfig::default(),
        ));
        let mut s = eng.create_session();

        // 1) Full Pinyin mixed & prefix inputs (`wans`, `wansh`, `weism`, `meiyde`)
        for (raw, expected) in [
            ("wans", "晚上"),
            ("wansh", "晚上"),
            ("weism", "为什么"),
            ("meiyde", "没有的"),
        ] {
            s.reset_composition();
            let out = type_chars(&mut s, raw);
            assert_eq!(
                out.candidates.first().map(|c| c.text.as_str()),
                Some(expected),
                "Full Pinyin `{raw}` expected `{expected}` #1, got {:?}",
                out.candidates.iter().take(5).map(|c| c.text.as_str()).collect::<Vec<_>>()
            );
        }

        // 2) T9 9-key progressive & mixed inputs (`9267`, `92674`, `46649`, `93476`)
        s.reset_composition();
        s.set_t9_mode(true);
        let r_9267 = type_chars(&mut s, "9267");
        assert_eq!(
            r_9267.candidates.first().map(|c| c.text.as_str()),
            Some("晚上"),
            "T9 `9267` expected `晚上` #1, got {:?}",
            r_9267.candidates.iter().take(7).map(|c| c.text.as_str()).collect::<Vec<_>>()
        );
        assert_eq!(r_9267.preedit_text, "wan's");

        // Continuing to `92674` (`wan'sh*`) keeps `晚上` on Page 1 alongside exact `yan'qi` (`延期`).
        s.reset_composition();
        let r_92674 = type_chars(&mut s, "92674");
        assert!(
            r_92674.candidates.iter().take(7).any(|c| c.text == "晚上"),
            "T9 `92674` must keep `晚上` on Page 1, got {:?}",
            r_92674.candidates.iter().take(7).map(|c| c.text.as_str()).collect::<Vec<_>>()
        );

        s.reset_composition();
        let r_46649 = type_chars(&mut s, "46649");
        assert_eq!(
            r_46649.candidates.first().map(|c| c.text.as_str()),
            Some("工作"),
            "T9 `46649` expected `工作` #1, got {:?}",
            r_46649.candidates.iter().take(5).map(|c| c.text.as_str()).collect::<Vec<_>>()
        );

        s.reset_composition();
        let r_93476 = type_chars(&mut s, "93476");
        assert_eq!(
            r_93476.candidates.first().map(|c| c.text.as_str()),
            Some("为什么"),
            "T9 `93476` expected `为什么` #1, got {:?}",
            r_93476.candidates.iter().take(5).map(|c| c.text.as_str()).collect::<Vec<_>>()
        );
    }

    #[test]
    fn real_system_dict_v2_t9_and_full_pinyin_mixed_recall() {
        let sys_path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../data/compiled/system.zdict");
        if !sys_path.exists() {
            return;
        }
        let sys = zhuo_dict::SystemDict::open_mmap(&sys_path).unwrap();
        if !sys.has_syllable_trie() {
            return;
        }
        let eng = Arc::new(ZhuoEngineCore::new(
            sys,
            UserLexicon::in_memory(),
            EngineConfig::default(),
        ));
        let mut s = InputSession::new(eng);

        // Full Pinyin mixed recall on the real 666k-entry v2 dictionary.
        for (raw, expected) in [
            ("wans", "晚上"),
            ("wansh", "晚上"),
            ("weism", "为什么"),
            ("weishm", "为什么"),
            ("gansm", "干什么"),
            ("ganshm", "干什么"),
            ("meism", "没什么"),
            ("meishm", "没什么"),
        ] {
            s.reset_composition();
            let out = type_chars(&mut s, raw);
            let page1: Vec<&str> = out.candidates.iter().take(7).map(|c| c.text.as_str()).collect();
            assert_eq!(
                page1.first().copied(),
                Some(expected),
                "real-dict Full Pinyin `{raw}` expected `{expected}` #1, got {page1:?}"
            );
        }

        // T9 9-key progressive/mixed recall on the real 666k-entry v2 dictionary.
        s.reset_composition();
        s.set_t9_mode(true);
        for (digits, expected) in [
            ("9267", "晚上"),
            ("92674", "晚上"),
            ("46649", "工作"),
            ("93476", "为什么"),
            ("644", "你好"),
            ("946644", "中国"),
        ] {
            s.reset_composition();
            let out = type_chars(&mut s, digits);
            let page1: Vec<&str> = out.candidates.iter().take(7).map(|c| c.text.as_str()).collect();
            assert!(
                page1.contains(&expected),
                "real-dict T9 `{digits}` must surface `{expected}` on Page 1 (preedit={:?}), got {page1:?}",
                out.preedit_text
            );
        }

        // Verify `9267` surfaces `晚上` in top 3 (not buried behind single chars `要`/`玩`).
        s.reset_composition();
        let r9267 = type_chars(&mut s, "9267");
        let top3: Vec<&str> = r9267.candidates.iter().take(3).map(|c| c.text.as_str()).collect();
        assert!(
            top3.contains(&"晚上"),
            "real-dict T9 `9267` must rank `晚上` in top 3 (preedit={:?}), got {:?}",
            r9267.preedit_text,
            r9267.candidates.iter().take(7).map(|c| c.text.as_str()).collect::<Vec<_>>()
        );
    }

    #[test]
    fn real_system_dict_pure_abbrev_sentences_and_prefixes() {
        let sys_path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../data/compiled/system.zdict");
        if !sys_path.exists() {
            return;
        }
        let sys = zhuo_dict::SystemDict::open_mmap(&sys_path).unwrap();
        if !sys.has_syllable_trie() {
            return;
        }
        let eng = Arc::new(ZhuoEngineCore::new(
            sys,
            UserLexicon::in_memory(),
            EngineConfig::default(),
        ));
        let mut s = InputSession::new(eng);

        for (raw, expected) in [
            ("wszgr", "我是中国人"),
            ("jtwscsm", "今天晚上吃什么"),
            ("wfcxhn", "我非常喜欢你"),
            ("wsmzyd", "为什么这样的"),
            ("wzjtml", "我最近太忙了"),
            ("tashism", "他是什么"),
            ("woshizgr", "我是中国人"),
            ("jintianwsm", "今天为什么"),
            ("world", "world"),
        ] {
            s.reset_composition();
            let out = type_chars(&mut s, raw);
            let page1: Vec<&str> = out.candidates.iter().take(7).map(|c| c.text.as_str()).collect();
            assert_eq!(
                page1.first().copied(),
                Some(expected),
                "real-dict pure/mixed abbrev `{raw}` expected `{expected}` #1, got {page1:?}"
            );
        }

        // Digraph precision (`zhgr` must not surface `z*` `在个人`).
        s.reset_composition();
        let zhgr = type_chars(&mut s, "zhgr");
        assert_eq!(zhgr.candidates.first().map(|c| c.text.as_str()), Some("中国人"));
        assert!(zhgr.candidates.iter().all(|c| c.text != "在个人"));

        // Long unsegmentable abbrev (`wsmqwert`) surfaces `为什么` on Page 1 for progressive lock.
        s.reset_composition();
        let pref = type_chars(&mut s, "wsmqwert");
        assert!(
            pref.candidates.iter().take(7).any(|c| c.text == "为什么"),
            "expected `为什么` on Page 1 for `wsmqwert`, got {:?}",
            pref.candidates.iter().take(7).map(|c| c.text.as_str()).collect::<Vec<_>>()
        );
    }
}

// All `extern "C"` entrypoints validate null pointers and wrap execution in `catch_unwind`.
#![allow(clippy::missing_safety_doc)]

use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::panic::catch_unwind;
use std::ptr;
use std::sync::{Arc, RwLock, RwLockReadGuard, RwLockWriteGuard};
use zhuo_core::{
    from_harmony_keycode, from_macos_keycode, from_mobile_keycode, from_windows_vk, CharsetMode,
    EngineConfig, InputMode, InputSession, KeyEvent, KeyEventKind, KeyOutcome, Modifiers,
    PunctuationMode, ZhuoEngineCore,
};

#[inline]
fn read_lock<T>(lock: &RwLock<T>) -> RwLockReadGuard<'_, T> {
    lock.read().unwrap_or_else(|poisoned| poisoned.into_inner())
}

#[inline]
fn write_lock<T>(lock: &RwLock<T>) -> RwLockWriteGuard<'_, T> {
    lock.write().unwrap_or_else(|poisoned| poisoned.into_inner())
}

pub struct ZhuoEngine {
    core: Arc<ZhuoEngineCore>,
}

struct ScratchArena {
    bytes: Vec<u8>,
    offsets: Vec<u32>,
}

impl ScratchArena {
    fn with_capacity(bytes_cap: usize, offsets_cap: usize) -> Self {
        Self {
            bytes: Vec::with_capacity(bytes_cap),
            offsets: Vec::with_capacity(offsets_cap),
        }
    }

    #[inline]
    fn clear(&mut self) {
        self.bytes.clear();
        self.offsets.clear();
    }

    #[inline]
    fn push_str(&mut self, s: &str) -> usize {
        let slot = self.offsets.len();
        self.offsets.push(self.bytes.len() as u32);
        let raw = s.as_bytes();
        if !raw.contains(&0) {
            self.bytes.extend_from_slice(raw);
        } else {
            for &b in raw {
                if b != 0 {
                    self.bytes.push(b);
                }
            }
        }
        self.bytes.push(0);
        slot
    }

    #[inline]
    fn ptr_at(&self, slot: usize) -> *const c_char {
        // SAFETY: `slot` was pushed since the last `clear()`, and pointers are only taken in
        // Phase 2 after all `push_str` calls for the current batch have completed.
        unsafe { self.bytes.as_ptr().add(self.offsets[slot] as usize) as *const c_char }
    }
}

pub struct ZhuoSession {
    inner: InputSession,
    result_arena: ScratchArena,
    cands: Vec<ZhuoCandidateC>,
    peek_arena: ScratchArena,
    peek_cands: Vec<ZhuoCandidateC>,
    t9_arena: ScratchArena,
    t9_ptrs: Vec<*const c_char>,
    hw_strokes: Vec<Vec<(f32, f32)>>,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct ZhuoKeyEvent {
    pub platform: u8,
    pub kind: u8,
    pub raw_keycode: u32,
    pub unicode: u32,
    pub modifiers: u32,
    pub timestamp_ms: u64,
    pub tz_offset_minutes: i16,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct ZhuoCandidateC {
    pub text: *const c_char,
    pub comment: *const c_char,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct ZhuoKeyResult {
    pub consumed: bool,
    pub has_commit: bool,
    pub commit_text: *const c_char,
    pub preedit_text: *const c_char,
    pub preedit_caret_utf16: u32,
    pub candidates: *const ZhuoCandidateC,
    pub candidate_count: u32,
    pub highlighted_index: u32,
    pub page_index: u32,
    pub total_pages: u32,
    pub has_prev_page: bool,
    pub has_next_page: bool,
    pub input_mode: u8,
    pub punctuation_mode: u8,
    pub charset_mode: u8,
    pub hud_badge: *const c_char,
}

impl Default for ZhuoKeyResult {
    fn default() -> Self {
        Self {
            consumed: false,
            has_commit: false,
            commit_text: ptr::null(),
            preedit_text: ptr::null(),
            preedit_caret_utf16: 0,
            candidates: ptr::null(),
            candidate_count: 0,
            highlighted_index: 0,
            page_index: 0,
            total_pages: 0,
            has_prev_page: false,
            has_next_page: false,
            input_mode: 0,
            punctuation_mode: 0,
            charset_mode: 0,
            hud_badge: ptr::null(),
        }
    }
}

impl ZhuoSession {
    fn fill_result(&mut self, outcome: KeyOutcome, out: &mut ZhuoKeyResult) {
        self.result_arena.clear();
        self.cands.clear();

        // Phase 1: push all strings into contiguous arena before taking any pointers.
        let commit_slot = outcome
            .commit_text
            .as_deref()
            .map(|t| self.result_arena.push_str(t));
        let preedit_slot = self.result_arena.push_str(&outcome.preedit_text);
        let hud_slot = outcome
            .hud_badge
            .as_deref()
            .map(|b| self.result_arena.push_str(b));
        let cand_base_slot = self.result_arena.offsets.len();
        for c in &outcome.candidates {
            self.result_arena.push_str(&c.text);
            self.result_arena.push_str(&c.comment);
        }

        // Phase 2: resolve pointers now that `result_arena.bytes` will not reallocate.
        let commit_ptr = commit_slot.map_or(ptr::null(), |s| self.result_arena.ptr_at(s));
        let preedit_ptr = self.result_arena.ptr_at(preedit_slot);
        let hud_ptr = hud_slot.map_or(ptr::null(), |s| self.result_arena.ptr_at(s));

        for i in 0..outcome.candidates.len() {
            self.cands.push(ZhuoCandidateC {
                text: self.result_arena.ptr_at(cand_base_slot + i * 2),
                comment: self.result_arena.ptr_at(cand_base_slot + i * 2 + 1),
            });
        }

        *out = ZhuoKeyResult {
            consumed: outcome.consumed,
            has_commit: outcome.commit_text.is_some(),
            commit_text: commit_ptr,
            preedit_text: preedit_ptr,
            preedit_caret_utf16: outcome.preedit_caret_utf16,
            candidates: if self.cands.is_empty() {
                ptr::null()
            } else {
                self.cands.as_ptr()
            },
            candidate_count: self.cands.len() as u32,
            highlighted_index: outcome.highlighted_in_page as u32,
            page_index: outcome.page_index as u32,
            total_pages: outcome.total_pages as u32,
            has_prev_page: outcome.has_prev_page,
            has_next_page: outcome.has_next_page,
            input_mode: match outcome.input_mode {
                InputMode::Chinese => 0,
                InputMode::Ascii => 1,
            },
            punctuation_mode: match outcome.punctuation_mode {
                PunctuationMode::Chinese => 0,
                PunctuationMode::English => 1,
            },
            charset_mode: match outcome.charset {
                CharsetMode::Simplified => 0,
                CharsetMode::Traditional => 1,
            },
            hud_badge: hud_ptr,
        };
    }
}

unsafe fn cstr_to_str<'a>(ptr: *const c_char) -> Option<&'a str> {
    if ptr.is_null() {
        return None;
    }
    CStr::from_ptr(ptr).to_str().ok()
}

fn into_c_string(s: String) -> *mut c_char {
    CString::new(s)
        .map(CString::into_raw)
        .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_engine_new(
    system_dict_path: *const c_char,
    user_data_dir: *const c_char,
) -> *mut ZhuoEngine {
    catch_unwind(|| {
        let Some(dict_path) = cstr_to_str(system_dict_path) else {
            return ptr::null_mut();
        };
        let Some(user_dir) = cstr_to_str(user_data_dir) else {
            return ptr::null_mut();
        };
        match ZhuoEngineCore::open_from_paths(dict_path, user_dir) {
            Ok(core) => Box::into_raw(Box::new(ZhuoEngine {
                core: Arc::new(core),
            })),
            Err(_) => ptr::null_mut(),
        }
    })
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_engine_free(engine: *mut ZhuoEngine) {
    let _ = catch_unwind(|| {
        if !engine.is_null() {
            let boxed = Box::from_raw(engine);
            let _ = boxed.core.shutdown();
            drop(boxed);
        }
    });
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_engine_get_config_json(engine: *const ZhuoEngine) -> *mut c_char {
    catch_unwind(|| {
        if engine.is_null() {
            return ptr::null_mut();
        }
        let eng = &*engine;
        let cfg = read_lock(&eng.core.config).clone();
        serde_json::to_string(&cfg)
            .map(into_c_string)
            .unwrap_or(ptr::null_mut())
    })
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_engine_set_config_json(
    engine: *mut ZhuoEngine,
    json: *const c_char,
) -> bool {
    catch_unwind(|| {
        if engine.is_null() {
            return false;
        }
        let Some(j) = cstr_to_str(json) else {
            return false;
        };
        let Ok(parsed) = serde_json::from_str::<EngineConfig>(j) else {
            return false;
        };
        let eng = &*engine;
        *write_lock(&eng.core.config) = parsed;
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_engine_reload_custom_phrases(
    engine: *mut ZhuoEngine,
    tsv_content: *const c_char,
) -> bool {
    catch_unwind(|| {
        if engine.is_null() {
            return false;
        }
        let Some(tsv) = cstr_to_str(tsv_content) else {
            return false;
        };
        let eng = &*engine;
        eng.core.reload_custom_phrases_tsv(tsv);
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_engine_import_file(
    engine: *mut ZhuoEngine,
    file_path: *const c_char,
    now_ms: u64,
) -> *mut c_char {
    catch_unwind(|| {
        if engine.is_null() {
            return ptr::null_mut();
        }
        let Some(path) = cstr_to_str(file_path) else {
            return ptr::null_mut();
        };
        let eng = &*engine;
        match eng.core.import_lexicon_file(path, now_ms) {
            Ok((info, count)) => {
                let val = serde_json::json!({
                    "ok": true,
                    "title": info.title,
                    "category": info.category,
                    "importedCount": count,
                });
                into_c_string(val.to_string())
            }
            Err(e) => {
                let val = serde_json::json!({
                    "ok": false,
                    "error": e.to_string(),
                });
                into_c_string(val.to_string())
            }
        }
    })
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_engine_get_stats_json(engine: *const ZhuoEngine) -> *mut c_char {
    catch_unwind(|| {
        if engine.is_null() {
            return ptr::null_mut();
        }
        let eng = &*engine;
        let (sys_entries, sys_bigrams, user_stats) = eng.core.stats();
        let val = serde_json::json!({
            "systemEntries": sys_entries,
            "systemBigrams": sys_bigrams,
            "userWords": user_stats.unique_words,
            "userCommits": user_stats.total_commits,
            "userBigrams": user_stats.bigram_count,
            "suppressedWords": user_stats.suppressed_count,
            "customPhrases": user_stats.custom_phrases,
        });
        into_c_string(val.to_string())
    })
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_engine_export_user_tsv(engine: *const ZhuoEngine) -> *mut c_char {
    catch_unwind(|| {
        if engine.is_null() {
            return ptr::null_mut();
        }
        let eng = &*engine;
        let tsv = read_lock(&eng.core.user_lexicon).export_tsv();
        into_c_string(tsv)
    })
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_engine_reset_user_dict(engine: *mut ZhuoEngine) -> bool {
    catch_unwind(|| {
        if engine.is_null() {
            return false;
        }
        let eng = &*engine;
        write_lock(&eng.core.user_lexicon).reset().is_ok()
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_engine_flush_user_dict(engine: *mut ZhuoEngine) -> bool {
    catch_unwind(|| {
        if engine.is_null() {
            return false;
        }
        let eng = &*engine;
        write_lock(&eng.core.user_lexicon).compact().is_ok()
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_engine_flush_wal(engine: *mut ZhuoEngine) -> bool {
    catch_unwind(|| {
        if engine.is_null() {
            return false;
        }
        (&*engine).core.flush_wal().is_ok()
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_string_free(ptr: *mut c_char) {
    let _ = catch_unwind(|| {
        if !ptr.is_null() {
            drop(CString::from_raw(ptr));
        }
    });
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_new(engine: *mut ZhuoEngine) -> *mut ZhuoSession {
    catch_unwind(|| {
        if engine.is_null() {
            return ptr::null_mut();
        }
        let eng = &*engine;
        Box::into_raw(Box::new(ZhuoSession {
            inner: eng.core.create_session(),
            result_arena: ScratchArena::with_capacity(1024, 32),
            cands: Vec::with_capacity(16),
            peek_arena: ScratchArena::with_capacity(2048, 64),
            peek_cands: Vec::with_capacity(32),
            t9_arena: ScratchArena::with_capacity(512, 32),
            t9_ptrs: Vec::with_capacity(32),
            hw_strokes: Vec::with_capacity(16),
        }))
    })
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_free(session: *mut ZhuoSession) {
    let _ = catch_unwind(|| {
        if !session.is_null() {
            drop(Box::from_raw(session));
        }
    });
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_process_key(
    session: *mut ZhuoSession,
    event: *const ZhuoKeyEvent,
    out_result: *mut ZhuoKeyResult,
) -> bool {
    catch_unwind(|| {
        if session.is_null() || event.is_null() || out_result.is_null() {
            return false;
        }
        let sess = &mut *session;
        let ev = &*event;
        let kind = match ev.kind {
            1 => KeyEventKind::KeyUp,
            2 => KeyEventKind::FlagsChanged,
            _ => KeyEventKind::KeyDown,
        };
        let key = match ev.platform {
            1 => from_windows_vk(ev.raw_keycode, ev.unicode),
            2 => from_harmony_keycode(ev.raw_keycode as i32, ev.unicode),
            3 => from_mobile_keycode(ev.raw_keycode, ev.unicode),
            _ => from_macos_keycode(ev.raw_keycode as u16, ev.unicode),
        };
        let outcome = sess.inner.process_key(KeyEvent {
            kind,
            key,
            unicode: char::from_u32(ev.unicode),
            modifiers: Modifiers::from_bits_truncate(ev.modifiers),
            timestamp_ms: ev.timestamp_ms,
            tz_offset_minutes: ev.tz_offset_minutes,
        });
        sess.fill_result(outcome, &mut *out_result);
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_activate(
    session: *mut ZhuoSession,
    app_id: *const c_char,
    out_result: *mut ZhuoKeyResult,
) -> bool {
    catch_unwind(|| {
        if session.is_null() || out_result.is_null() {
            return false;
        }
        let sess = &mut *session;
        let app = cstr_to_str(app_id).unwrap_or("");
        let outcome = sess.inner.on_activate(app);
        sess.fill_result(outcome, &mut *out_result);
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_deactivate(session: *mut ZhuoSession) -> *mut c_char {
    catch_unwind(|| {
        if session.is_null() {
            return ptr::null_mut();
        }
        let sess = &mut *session;
        match sess.inner.on_deactivate() {
            Some(text) => into_c_string(text),
            None => ptr::null_mut(),
        }
    })
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_reset(session: *mut ZhuoSession) {
    let _ = catch_unwind(|| {
        if !session.is_null() {
            (&mut *session).inner.reset_composition();
        }
    });
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_select_candidate(
    session: *mut ZhuoSession,
    index_in_page: u32,
    out_result: *mut ZhuoKeyResult,
) -> bool {
    catch_unwind(|| {
        if session.is_null() || out_result.is_null() {
            return false;
        }
        let sess = &mut *session;
        let outcome = sess.inner.select_candidate_in_page(index_in_page as usize);
        sess.fill_result(outcome, &mut *out_result);
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_step_page(
    session: *mut ZhuoSession,
    forward: bool,
    out_result: *mut ZhuoKeyResult,
) -> bool {
    catch_unwind(|| {
        if session.is_null() || out_result.is_null() {
            return false;
        }
        let sess = &mut *session;
        let outcome = sess.inner.step_page(forward);
        sess.fill_result(outcome, &mut *out_result);
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_toggle_input_mode(
    session: *mut ZhuoSession,
    out_result: *mut ZhuoKeyResult,
) -> bool {
    catch_unwind(|| {
        if session.is_null() || out_result.is_null() {
            return false;
        }
        let sess = &mut *session;
        let outcome = sess.inner.toggle_input_mode();
        sess.fill_result(outcome, &mut *out_result);
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_toggle_charset(
    session: *mut ZhuoSession,
    out_result: *mut ZhuoKeyResult,
) -> bool {
    catch_unwind(|| {
        if session.is_null() || out_result.is_null() {
            return false;
        }
        let sess = &mut *session;
        let outcome = sess.inner.toggle_charset();
        sess.fill_result(outcome, &mut *out_result);
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_toggle_punctuation(
    session: *mut ZhuoSession,
    out_result: *mut ZhuoKeyResult,
) -> bool {
    catch_unwind(|| {
        if session.is_null() || out_result.is_null() {
            return false;
        }
        let sess = &mut *session;
        let outcome = sess.inner.toggle_punctuation_mode();
        sess.fill_result(outcome, &mut *out_result);
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_set_t9(session: *mut ZhuoSession, enabled: bool) {
    let _ = catch_unwind(|| {
        if !session.is_null() {
            (&mut *session).inner.set_t9_mode(enabled);
        }
    });
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_total_candidates(session: *const ZhuoSession) -> u32 {
    catch_unwind(|| {
        if session.is_null() {
            return 0;
        }
        (&*session).inner.total_candidates() as u32
    })
    .unwrap_or(0)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_peek_candidates(
    session: *mut ZhuoSession,
    offset: u32,
    limit: u32,
    out_count: *mut u32,
) -> *const ZhuoCandidateC {
    catch_unwind(|| {
        if !out_count.is_null() {
            *out_count = 0;
        }
        if session.is_null() || limit == 0 {
            return ptr::null();
        }
        let sess = &mut *session;
        sess.peek_arena.clear();
        sess.peek_cands.clear();
        let count = {
            let slice = sess.inner.candidates_range(offset as usize, limit as usize);
            for c in slice {
                sess.peek_arena.push_str(&c.text);
                sess.peek_arena.push_str(&c.comment);
            }
            slice.len()
        };
        for i in 0..count {
            sess.peek_cands.push(ZhuoCandidateC {
                text: sess.peek_arena.ptr_at(i * 2),
                comment: sess.peek_arena.ptr_at(i * 2 + 1),
            });
        }
        if !out_count.is_null() {
            *out_count = sess.peek_cands.len() as u32;
        }
        if sess.peek_cands.is_empty() {
            ptr::null()
        } else {
            sess.peek_cands.as_ptr()
        }
    })
    .unwrap_or(ptr::null())
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_select_candidate_at(
    session: *mut ZhuoSession,
    global_index: u32,
    out_result: *mut ZhuoKeyResult,
) -> bool {
    catch_unwind(|| {
        if session.is_null() || out_result.is_null() {
            return false;
        }
        let sess = &mut *session;
        let outcome = sess.inner.select_candidate_global(global_index as usize);
        sess.fill_result(outcome, &mut *out_result);
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_suppress_candidate_at(
    session: *mut ZhuoSession,
    global_index: u32,
    out_result: *mut ZhuoKeyResult,
) -> bool {
    catch_unwind(|| {
        if session.is_null() || out_result.is_null() {
            return false;
        }
        let sess = &mut *session;
        let outcome = sess.inner.suppress_candidate_global(global_index as usize);
        sess.fill_result(outcome, &mut *out_result);
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_move_caret(
    session: *mut ZhuoSession,
    delta: i32,
    by_syllable: bool,
    out_result: *mut ZhuoKeyResult,
) -> bool {
    catch_unwind(|| {
        if session.is_null() || out_result.is_null() {
            return false;
        }
        let sess = &mut *session;
        let outcome = sess.inner.move_caret(delta, by_syllable);
        sess.fill_result(outcome, &mut *out_result);
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_get_t9_syllables_json(
    session: *const ZhuoSession,
) -> *mut c_char {
    catch_unwind(|| {
        if session.is_null() {
            return ptr::null_mut();
        }
        let syls = (&*session).inner.t9_syllables();
        serde_json::to_string(&syls)
            .map(into_c_string)
            .unwrap_or(ptr::null_mut())
    })
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_peek_t9_syllables(
    session: *mut ZhuoSession,
    out_count: *mut u32,
) -> *const *const c_char {
    catch_unwind(|| {
        if !out_count.is_null() {
            *out_count = 0;
        }
        if session.is_null() {
            return ptr::null();
        }
        let sess = &mut *session;
        sess.t9_arena.clear();
        sess.t9_ptrs.clear();
        let syls = sess.inner.t9_syllables();
        if syls.is_empty() {
            return ptr::null();
        }
        for s in &syls {
            sess.t9_arena.push_str(s);
        }
        for i in 0..syls.len() {
            sess.t9_ptrs.push(sess.t9_arena.ptr_at(i));
        }
        if !out_count.is_null() {
            *out_count = sess.t9_ptrs.len() as u32;
        }
        sess.t9_ptrs.as_ptr()
    })
    .unwrap_or(ptr::null())
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_filter_t9_syllable(
    session: *mut ZhuoSession,
    syllable: *const c_char,
    out_result: *mut ZhuoKeyResult,
) -> bool {
    catch_unwind(|| {
        if session.is_null() || out_result.is_null() {
            return false;
        }
        let sess = &mut *session;
        let syl = cstr_to_str(syllable);
        let outcome = sess.inner.filter_t9_syllable(syl);
        sess.fill_result(outcome, &mut *out_result);
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_engine_load_handwriting_model(
    engine: *mut ZhuoEngine,
    model_path: *const c_char,
) -> bool {
    catch_unwind(|| {
        if engine.is_null() {
            return false;
        }
        let Some(path) = cstr_to_str(model_path) else {
            return false;
        };
        (&*engine).core.load_handwriting_model(path).is_ok()
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_engine_has_handwriting_model(engine: *const ZhuoEngine) -> bool {
    catch_unwind(|| {
        if engine.is_null() {
            return false;
        }
        (&*engine).core.has_handwriting_model()
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_recognize_handwriting(
    session: *mut ZhuoSession,
    xy_points: *const f32,
    stroke_lengths: *const u32,
    stroke_count: u32,
    out_result: *mut ZhuoKeyResult,
) -> bool {
    catch_unwind(|| {
        if session.is_null() || out_result.is_null() {
            return false;
        }
        let sess = &mut *session;
        if stroke_count == 0 {
            let outcome = sess.inner.recognize_handwriting(&[]);
            sess.fill_result(outcome, &mut *out_result);
            return true;
        }
        if xy_points.is_null() || stroke_lengths.is_null() {
            return false;
        }
        let sc = (stroke_count as usize).min(256);
        let lengths = std::slice::from_raw_parts(stroke_lengths, sc);
        let total_pts: usize = lengths.iter().map(|&l| l as usize).sum();
        if total_pts == 0 || total_pts > 100_000 {
            let outcome = sess.inner.recognize_handwriting(&[]);
            sess.fill_result(outcome, &mut *out_result);
            return true;
        }
        let coords = std::slice::from_raw_parts(xy_points, total_pts * 2);
        if sess.hw_strokes.len() < sc {
            sess.hw_strokes.resize_with(sc, Vec::new);
        }
        let mut offset = 0usize;
        for (slot, &len) in sess.hw_strokes[..sc].iter_mut().zip(lengths.iter()) {
            let n = len as usize;
            slot.clear();
            for k in 0..n {
                let idx = (offset + k) * 2;
                slot.push((coords[idx], coords[idx + 1]));
            }
            offset += n;
        }
        let outcome = sess.inner.recognize_handwriting(&sess.hw_strokes[..sc]);
        sess.fill_result(outcome, &mut *out_result);
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_commit_handwriting_candidate(
    session: *mut ZhuoSession,
    global_index: u32,
    out_result: *mut ZhuoKeyResult,
) -> bool {
    catch_unwind(|| {
        if session.is_null() || out_result.is_null() {
            return false;
        }
        let sess = &mut *session;
        let outcome = sess.inner.commit_handwriting_candidate(global_index as usize);
        sess.fill_result(outcome, &mut *out_result);
        true
    })
    .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn zhuo_session_predict_next(
    session: *mut ZhuoSession,
    context_text: *const c_char,
    out_result: *mut ZhuoKeyResult,
) -> bool {
    catch_unwind(|| {
        if session.is_null() || out_result.is_null() {
            return false;
        }
        let sess = &mut *session;
        let ctx = cstr_to_str(context_text).unwrap_or("");
        let outcome = sess.inner.predict_next(ctx);
        sess.fill_result(outcome, &mut *out_result);
        true
    })
    .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;
    use zhuo_dict::{parse_tsv_entries, DictBuilder};

    #[test]
    fn ffi_end_to_end_session_and_utf16_caret() {
        let tmp_dir = std::env::temp_dir().join(format!("zhuo_ffi_test_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp_dir);
        std::fs::create_dir_all(&tmp_dir).unwrap();

        let dict_path = tmp_dir.join("test.zdict");
        let mut b = DictBuilder::new();
        b.add_entries(parse_tsv_entries(include_str!(
            "../../../data/seed/seed_chars_words.tsv"
        )));
        b.write_to_file(&dict_path).unwrap();

        let c_dict = CString::new(dict_path.to_str().unwrap()).unwrap();
        let c_dir = CString::new(tmp_dir.to_str().unwrap()).unwrap();

        unsafe {
            let eng = zhuo_engine_new(c_dict.as_ptr(), c_dir.as_ptr());
            assert!(!eng.is_null());

            let sess = zhuo_session_new(eng);
            assert!(!sess.is_null());

            let mut res = ZhuoKeyResult::default();
            for ch in ['n', 'i', 'h', 'a', 'o'] {
                let ev = ZhuoKeyEvent {
                    platform: 0,
                    kind: 0,
                    raw_keycode: 0,
                    unicode: ch as u32,
                    modifiers: 0,
                    timestamp_ms: 1_764_050_000_000,
                    tz_offset_minutes: 480,
                };
                assert!(zhuo_session_process_key(sess, &ev, &mut res));
            }
            assert!(res.candidate_count >= 1);
            let first = CStr::from_ptr((*res.candidates).text).to_str().unwrap();
            assert_eq!(first, "你好");
            assert_eq!(res.preedit_caret_utf16, 6);

            let space_ev = ZhuoKeyEvent {
                platform: 0,
                kind: 0,
                raw_keycode: 49,
                unicode: b' ' as u32,
                modifiers: 0,
                timestamp_ms: 1_764_050_000_000,
                tz_offset_minutes: 480,
            };
            assert!(zhuo_session_process_key(sess, &space_ev, &mut res));
            assert!(res.has_commit);
            assert_eq!(CStr::from_ptr(res.commit_text).to_str().unwrap(), "你好");

            let stats_ptr = zhuo_engine_get_stats_json(eng);
            assert!(!stats_ptr.is_null());
            let stats_str = CStr::from_ptr(stats_ptr).to_str().unwrap().to_string();
            assert!(stats_str.contains("systemEntries"));
            zhuo_string_free(stats_ptr);

            zhuo_session_free(sess);
            zhuo_engine_free(eng);
        }

        let _ = std::fs::remove_dir_all(&tmp_dir);
    }

    #[test]
    fn poisoned_rwlock_recovers_across_ffi() {
        let tmp_dir = std::env::temp_dir().join(format!("zhuo_ffi_poison_test_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp_dir);
        std::fs::create_dir_all(&tmp_dir).unwrap();

        let dict_path = tmp_dir.join("test.zdict");
        let mut b = DictBuilder::new();
        b.add_entries(parse_tsv_entries(include_str!(
            "../../../data/seed/seed_chars_words.tsv"
        )));
        b.write_to_file(&dict_path).unwrap();

        let c_dict = CString::new(dict_path.to_str().unwrap()).unwrap();
        let c_dir = CString::new(tmp_dir.to_str().unwrap()).unwrap();

        unsafe {
            let eng = zhuo_engine_new(c_dict.as_ptr(), c_dir.as_ptr());
            assert!(!eng.is_null());

            // Poison the `user_lexicon` RwLock intentionally inside a caught panic.
            let core_arc = Arc::clone(&(*eng).core);
            let panicked = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                let _guard = core_arc.user_lexicon.write().unwrap();
                panic!("simulated panic while holding user_lexicon write lock");
            }));
            assert!(panicked.is_err());
            assert!(core_arc.user_lexicon.is_poisoned());

            // Subsequent FFI stats, flush, session key processing, and shutdown must recover cleanly.
            let stats_ptr = zhuo_engine_get_stats_json(eng);
            assert!(!stats_ptr.is_null());
            let stats_str = CStr::from_ptr(stats_ptr).to_str().unwrap().to_string();
            assert!(stats_str.contains("systemEntries"));
            zhuo_string_free(stats_ptr);

            assert!(zhuo_engine_flush_user_dict(eng));

            let sess = zhuo_session_new(eng);
            assert!(!sess.is_null());
            let mut res = ZhuoKeyResult::default();
            let ev = ZhuoKeyEvent {
                platform: 0,
                kind: 0,
                raw_keycode: 0,
                unicode: b'n' as u32,
                modifiers: 0,
                timestamp_ms: 1_764_050_000_000,
                tz_offset_minutes: 480,
            };
            assert!(zhuo_session_process_key(sess, &ev, &mut res));

            zhuo_session_free(sess);
            zhuo_engine_free(eng);
        }

        let _ = std::fs::remove_dir_all(&tmp_dir);
    }

    #[test]
    fn null_pointer_inputs_are_safe_across_all_engine_and_session_apis() {
        unsafe {
            assert!(zhuo_engine_new(ptr::null(), ptr::null()).is_null());
            zhuo_engine_free(ptr::null_mut());
            assert!(zhuo_engine_get_config_json(ptr::null()).is_null());
            assert!(!zhuo_engine_set_config_json(ptr::null_mut(), ptr::null()));
            assert!(!zhuo_engine_reload_custom_phrases(ptr::null_mut(), ptr::null()));
            assert!(zhuo_engine_import_file(ptr::null_mut(), ptr::null(), 0).is_null());
            assert!(zhuo_engine_get_stats_json(ptr::null()).is_null());
            assert!(zhuo_engine_export_user_tsv(ptr::null()).is_null());
            assert!(!zhuo_engine_reset_user_dict(ptr::null_mut()));
            assert!(!zhuo_engine_flush_user_dict(ptr::null_mut()));
            zhuo_string_free(ptr::null_mut());

            assert!(zhuo_session_new(ptr::null_mut()).is_null());
            zhuo_session_free(ptr::null_mut());
            let mut res = ZhuoKeyResult::default();
            let ev = ZhuoKeyEvent {
                platform: 0,
                kind: 0,
                raw_keycode: 0,
                unicode: 0,
                modifiers: 0,
                timestamp_ms: 0,
                tz_offset_minutes: 0,
            };
            assert!(!zhuo_session_process_key(ptr::null_mut(), &ev, &mut res));
            assert!(!zhuo_session_activate(ptr::null_mut(), ptr::null(), &mut res));
            assert!(zhuo_session_deactivate(ptr::null_mut()).is_null());
            zhuo_session_reset(ptr::null_mut());
            assert!(!zhuo_session_select_candidate(ptr::null_mut(), 0, &mut res));
            assert!(!zhuo_session_step_page(ptr::null_mut(), true, &mut res));
            assert!(!zhuo_session_toggle_input_mode(ptr::null_mut(), &mut res));
            assert!(!zhuo_session_toggle_charset(ptr::null_mut(), &mut res));
            assert!(!zhuo_session_toggle_punctuation(ptr::null_mut(), &mut res));
            zhuo_session_set_t9(ptr::null_mut(), true);

            let mut peek_count: u32 = 99;
            assert_eq!(zhuo_session_total_candidates(ptr::null()), 0);
            assert!(zhuo_session_peek_candidates(ptr::null_mut(), 0, 10, &mut peek_count).is_null());
            assert_eq!(peek_count, 0);
            assert!(!zhuo_session_select_candidate_at(ptr::null_mut(), 0, &mut res));
            assert!(!zhuo_session_suppress_candidate_at(ptr::null_mut(), 0, &mut res));
            assert!(!zhuo_session_move_caret(ptr::null_mut(), -1, false, &mut res));
            assert!(zhuo_session_get_t9_syllables_json(ptr::null()).is_null());
            assert!(!zhuo_session_filter_t9_syllable(ptr::null_mut(), ptr::null(), &mut res));
        }
    }

    #[test]
    fn invalid_utf8_cstrings_fail_gracefully_without_panicking() {
        let tmp_dir = std::env::temp_dir().join(format!("zhuo_ffi_utf8_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp_dir);
        std::fs::create_dir_all(&tmp_dir).unwrap();

        let dict_path = tmp_dir.join("test.zdict");
        let mut b = DictBuilder::new();
        b.add_entries(parse_tsv_entries(include_str!(
            "../../../data/seed/seed_chars_words.tsv"
        )));
        b.write_to_file(&dict_path).unwrap();

        let bad_bytes: [u8; 3] = [0xFF, 0xFE, 0x00];
        let bad_ptr = bad_bytes.as_ptr() as *const c_char;
        let c_dict = CString::new(dict_path.to_str().unwrap()).unwrap();
        let c_dir = CString::new(tmp_dir.to_str().unwrap()).unwrap();

        unsafe {
            assert!(zhuo_engine_new(bad_ptr, c_dir.as_ptr()).is_null());
            let eng = zhuo_engine_new(c_dict.as_ptr(), c_dir.as_ptr());
            assert!(!eng.is_null());
            assert!(!zhuo_engine_set_config_json(eng, bad_ptr));
            assert!(!zhuo_engine_reload_custom_phrases(eng, bad_ptr));
            assert!(zhuo_engine_import_file(eng, bad_ptr, 0).is_null());

            let sess = zhuo_session_new(eng);
            let mut res = ZhuoKeyResult::default();
            // Invalid UTF-8 app_id safely falls back to "" without panicking and resets to default Chinese mode.
            assert!(zhuo_session_activate(sess, bad_ptr, &mut res));
            assert_eq!(res.input_mode, 0);
            zhuo_session_free(sess);
            zhuo_engine_free(eng);
        }
        let _ = std::fs::remove_dir_all(&tmp_dir);
    }

    #[test]
    fn malformed_json_in_set_config_returns_false_and_preserves_config() {
        let tmp_dir = std::env::temp_dir().join(format!("zhuo_ffi_badjson_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp_dir);
        std::fs::create_dir_all(&tmp_dir).unwrap();

        let dict_path = tmp_dir.join("test.zdict");
        let mut b = DictBuilder::new();
        b.add_entries(parse_tsv_entries(include_str!(
            "../../../data/seed/seed_chars_words.tsv"
        )));
        b.write_to_file(&dict_path).unwrap();

        let c_dict = CString::new(dict_path.to_str().unwrap()).unwrap();
        let c_dir = CString::new(tmp_dir.to_str().unwrap()).unwrap();

        unsafe {
            let eng = zhuo_engine_new(c_dict.as_ptr(), c_dir.as_ptr());
            let before_ptr = zhuo_engine_get_config_json(eng);
            let before = CStr::from_ptr(before_ptr).to_str().unwrap().to_string();
            zhuo_string_free(before_ptr);

            let bad_json = CString::new("{not_valid_json").unwrap();
            assert!(!zhuo_engine_set_config_json(eng, bad_json.as_ptr()));

            let after_ptr = zhuo_engine_get_config_json(eng);
            let after = CStr::from_ptr(after_ptr).to_str().unwrap().to_string();
            zhuo_string_free(after_ptr);
            assert_eq!(before, after);

            zhuo_engine_free(eng);
        }
        let _ = std::fs::remove_dir_all(&tmp_dir);
    }

    #[test]
    fn import_file_custom_phrases_export_and_reset_roundtrip() {
        let tmp_dir = std::env::temp_dir().join(format!("zhuo_ffi_import_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp_dir);
        std::fs::create_dir_all(&tmp_dir).unwrap();

        let dict_path = tmp_dir.join("test.zdict");
        let mut b = DictBuilder::new();
        b.add_entries(parse_tsv_entries(include_str!(
            "../../../data/seed/seed_chars_words.tsv"
        )));
        b.write_to_file(&dict_path).unwrap();

        let import_tsv = tmp_dir.join("extra.tsv");
        std::fs::write(&import_tsv, "量子跃迁\tliang'zi'yue'qian\t900\n").unwrap();

        let c_dict = CString::new(dict_path.to_str().unwrap()).unwrap();
        let c_dir = CString::new(tmp_dir.to_str().unwrap()).unwrap();
        let c_imp = CString::new(import_tsv.to_str().unwrap()).unwrap();
        let c_cp = CString::new("yx\tme@youdroid.top\t1\n").unwrap();

        unsafe {
            let eng = zhuo_engine_new(c_dict.as_ptr(), c_dir.as_ptr());
            assert!(zhuo_engine_reload_custom_phrases(eng, c_cp.as_ptr()));

            let imp_ptr = zhuo_engine_import_file(eng, c_imp.as_ptr(), 1_764_050_000_000);
            assert!(!imp_ptr.is_null());
            let imp_json = CStr::from_ptr(imp_ptr).to_str().unwrap().to_string();
            assert!(imp_json.contains("\"importedCount\":1"));
            zhuo_string_free(imp_ptr);

            let exp_ptr = zhuo_engine_export_user_tsv(eng);
            assert!(!exp_ptr.is_null());
            let exp_str = CStr::from_ptr(exp_ptr).to_str().unwrap().to_string();
            assert!(exp_str.contains("量子跃迁"));
            zhuo_string_free(exp_ptr);

            assert!(zhuo_engine_reset_user_dict(eng));
            let exp_ptr2 = zhuo_engine_export_user_tsv(eng);
            let exp_str2 = CStr::from_ptr(exp_ptr2).to_str().unwrap().to_string();
            assert!(!exp_str2.contains("量子跃迁"));
            zhuo_string_free(exp_ptr2);

            zhuo_engine_free(eng);
        }
        let _ = std::fs::remove_dir_all(&tmp_dir);
    }

    #[test]
    fn session_toggle_page_select_and_reset_ffi_apis() {
        let tmp_dir = std::env::temp_dir().join(format!("zhuo_ffi_session_ops_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp_dir);
        std::fs::create_dir_all(&tmp_dir).unwrap();

        let dict_path = tmp_dir.join("test.zdict");
        let mut b = DictBuilder::new();
        b.add_entries(parse_tsv_entries(include_str!(
            "../../../data/seed/seed_chars_words.tsv"
        )));
        b.write_to_file(&dict_path).unwrap();

        let c_dict = CString::new(dict_path.to_str().unwrap()).unwrap();
        let c_dir = CString::new(tmp_dir.to_str().unwrap()).unwrap();
        let c_app = CString::new("com.apple.Terminal").unwrap();
        let c_chat = CString::new("com.apple.TextEdit").unwrap();

        unsafe {
            let eng = zhuo_engine_new(c_dict.as_ptr(), c_dir.as_ptr());
            let sess = zhuo_session_new(eng);
            let mut res = ZhuoKeyResult::default();

            assert!(zhuo_session_activate(sess, c_app.as_ptr(), &mut res));
            assert_eq!(res.input_mode, 1); // Ascii
            assert!(zhuo_session_activate(sess, c_chat.as_ptr(), &mut res));
            assert_eq!(res.input_mode, 0); // Chinese

            assert!(zhuo_session_toggle_input_mode(sess, &mut res));
            assert_eq!(res.input_mode, 1);
            assert!(zhuo_session_toggle_input_mode(sess, &mut res));
            assert_eq!(res.input_mode, 0);

            assert!(zhuo_session_toggle_charset(sess, &mut res));
            assert_eq!(res.charset_mode, 1);
            assert!(zhuo_session_toggle_punctuation(sess, &mut res));
            assert_eq!(res.punctuation_mode, 1);

            for ch in ['s', 'h', 'i'] {
                let ev = ZhuoKeyEvent {
                    platform: 0,
                    kind: 0,
                    raw_keycode: 0,
                    unicode: ch as u32,
                    modifiers: 0,
                    timestamp_ms: 1_764_050_000_000,
                    tz_offset_minutes: 480,
                };
                assert!(zhuo_session_process_key(sess, &ev, &mut res));
            }
            if res.has_next_page {
                assert!(zhuo_session_step_page(sess, true, &mut res));
                assert_eq!(res.page_index, 1);
                assert!(zhuo_session_step_page(sess, false, &mut res));
                assert_eq!(res.page_index, 0);
            }
            assert!(zhuo_session_select_candidate(sess, 0, &mut res));
            assert!(res.has_commit);

            zhuo_session_set_t9(sess, true);
            for ch in ['6', '4', '4', '2', '6'] {
                let ev = ZhuoKeyEvent {
                    platform: 3, // ZHUO_PLATFORM_MOBILE
                    kind: 0,
                    raw_keycode: 0,
                    unicode: ch as u32,
                    modifiers: 0,
                    timestamp_ms: 1_764_050_000_000,
                    tz_offset_minutes: 480,
                };
                assert!(zhuo_session_process_key(sess, &ev, &mut res));
            }
            assert!(zhuo_session_total_candidates(sess) >= 1);
            let mut peek_count: u32 = 0;
            let peek_ptr = zhuo_session_peek_candidates(sess, 0, 10, &mut peek_count);
            assert!(!peek_ptr.is_null() && peek_count >= 1);
            let peek_first = CStr::from_ptr((*peek_ptr).text).to_str().unwrap();
            assert_eq!(peek_first, "你好");

            let syls_ptr = zhuo_session_get_t9_syllables_json(sess);
            assert!(!syls_ptr.is_null());
            let syls_json = CStr::from_ptr(syls_ptr).to_str().unwrap().to_string();
            assert!(syls_json.contains("\"ni\""));
            zhuo_string_free(syls_ptr);

            let c_ni = CString::new("ni").unwrap();
            assert!(zhuo_session_filter_t9_syllable(sess, c_ni.as_ptr(), &mut res));
            assert!(zhuo_session_move_caret(sess, -1, false, &mut res));
            assert!(zhuo_session_suppress_candidate_at(sess, 0, &mut res));
            assert!(zhuo_session_select_candidate_at(sess, 0, &mut res));
            assert!(res.has_commit);

            zhuo_session_reset(sess);
            assert!(zhuo_session_deactivate(sess).is_null());

            zhuo_session_free(sess);
            zhuo_engine_free(eng);
        }
        let _ = std::fs::remove_dir_all(&tmp_dir);
    }

    #[test]
    fn handwriting_ffi_lifecycle_recognition_and_associative_commit() {
        let tmp_dir = std::env::temp_dir().join(format!("zhuo_ffi_hw_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp_dir);
        std::fs::create_dir_all(&tmp_dir).unwrap();

        let dict_path = tmp_dir.join("test.zdict");
        let mut b = DictBuilder::new();
        b.add_entries(parse_tsv_entries(include_str!(
            "../../../data/seed/seed_chars_words.tsv"
        )));
        b.add_bigrams(zhuo_dict::parse_bigrams("十\t分\t900\n十\t月\t800\n"));
        b.write_to_file(&dict_path).unwrap();

        let hw_path = tmp_dir.join("handwriting.zhand");
        let mut hb = zhuo_handwriting::HandwritingBuilder::new();
        hb.add_templates(zhuo_handwriting::parse_makemeahanzi_jsonl(include_str!(
            "../../../data/seed/handwriting_seed.jsonl"
        )));
        hb.load_rime_8105("十\tshi\t50000\n");
        hb.load_bigrams_tsv("十\t分\t900\n十\t月\t800\n");
        hb.write_to_file(&hw_path).unwrap();

        let c_dict = CString::new(dict_path.to_str().unwrap()).unwrap();
        let c_dir = CString::new(tmp_dir.to_str().unwrap()).unwrap();

        unsafe {
            assert!(!zhuo_engine_load_handwriting_model(ptr::null_mut(), ptr::null()));
            assert!(!zhuo_engine_has_handwriting_model(ptr::null()));

            let eng = zhuo_engine_new(c_dict.as_ptr(), c_dir.as_ptr());
            assert!(!eng.is_null());
            // Auto-loaded from sibling handwriting.zhand
            assert!(zhuo_engine_has_handwriting_model(eng));

            let sess = zhuo_session_new(eng);
            let mut res = ZhuoKeyResult::default();
            let xy: [f32; 8] = [10.0, 52.0, 90.0, 47.0, 50.0, 10.0, 50.0, 90.0];
            let lens: [u32; 2] = [2, 2];
            assert!(zhuo_session_recognize_handwriting(
                sess,
                xy.as_ptr(),
                lens.as_ptr(),
                2,
                &mut res
            ));
            assert!(res.candidate_count >= 1);
            let first_text = CStr::from_ptr((*res.candidates).text).to_str().unwrap();
            let first_comment = CStr::from_ptr((*res.candidates).comment).to_str().unwrap();
            assert_eq!(first_text, "十");
            assert_eq!(first_comment, "shi");
            assert_eq!(CStr::from_ptr(res.preedit_text).to_str().unwrap(), "");

            assert!(zhuo_session_commit_handwriting_candidate(sess, 0, &mut res));
            assert!(res.has_commit);
            assert_eq!(CStr::from_ptr(res.commit_text).to_str().unwrap(), "十");
            assert!(res.candidate_count >= 1);
            let assoc_first = CStr::from_ptr((*res.candidates).text).to_str().unwrap();
            assert!(assoc_first == "分" || assoc_first == "月");

            let c_ctx = CString::new("十").unwrap();
            assert!(zhuo_session_predict_next(sess, c_ctx.as_ptr(), &mut res));
            assert!(res.candidate_count >= 1);

            zhuo_session_free(sess);
            zhuo_engine_free(eng);
        }
        let _ = std::fs::remove_dir_all(&tmp_dir);
    }

    #[test]
    fn scratch_arena_isolates_peek_and_t9_syllables_and_flush_wal() {
        let tmp_dir = std::env::temp_dir().join(format!("zhuo_ffi_arena_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp_dir);
        std::fs::create_dir_all(&tmp_dir).unwrap();

        let dict_path = tmp_dir.join("test.zdict");
        let mut b = DictBuilder::new();
        b.add_entries(parse_tsv_entries(include_str!(
            "../../../data/seed/seed_chars_words.tsv"
        )));
        b.write_to_file(&dict_path).unwrap();

        let c_dict = CString::new(dict_path.to_str().unwrap()).unwrap();
        let c_dir = CString::new(tmp_dir.to_str().unwrap()).unwrap();

        unsafe {
            assert!(!zhuo_engine_flush_wal(ptr::null_mut()));
            let mut nil_count: u32 = 77;
            assert!(zhuo_session_peek_t9_syllables(ptr::null_mut(), &mut nil_count).is_null());
            assert_eq!(nil_count, 0);

            let eng = zhuo_engine_new(c_dict.as_ptr(), c_dir.as_ptr());
            assert!(!eng.is_null());
            let sess = zhuo_session_new(eng);
            assert!(!sess.is_null());

            let mut res = ZhuoKeyResult::default();
            zhuo_session_set_t9(sess, true);
            for ch in ['6', '4', '4', '2', '6'] {
                let ev = ZhuoKeyEvent {
                    platform: 3,
                    kind: 0,
                    raw_keycode: 0,
                    unicode: ch as u32,
                    modifiers: 0,
                    timestamp_ms: 1_764_050_000_000,
                    tz_offset_minutes: 480,
                };
                assert!(zhuo_session_process_key(sess, &ev, &mut res));
            }
            assert!(res.candidate_count >= 1);
            let res_preedit_before = CStr::from_ptr(res.preedit_text).to_str().unwrap().to_string();
            let res_cand0_before = CStr::from_ptr((*res.candidates).text).to_str().unwrap().to_string();

            // Peek candidates and peek T9 syllables must NOT overwrite `result_arena` pointers.
            let mut peek_count: u32 = 0;
            let peek_ptr = zhuo_session_peek_candidates(sess, 0, 16, &mut peek_count);
            assert!(!peek_ptr.is_null() && peek_count >= 1);

            let mut t9_count: u32 = 0;
            let t9_ptr = zhuo_session_peek_t9_syllables(sess, &mut t9_count);
            assert!(!t9_ptr.is_null() && t9_count >= 1);
            let t9_slice = std::slice::from_raw_parts(t9_ptr, t9_count as usize);
            let t9_vec: Vec<String> = t9_slice
                .iter()
                .map(|&p| CStr::from_ptr(p).to_str().unwrap().to_string())
                .collect();

            let json_ptr = zhuo_session_get_t9_syllables_json(sess);
            let json_vec: Vec<String> =
                serde_json::from_str(CStr::from_ptr(json_ptr).to_str().unwrap()).unwrap();
            zhuo_string_free(json_ptr);
            assert_eq!(t9_vec, json_vec);

            // Result pointers from before peek calls must still read identically.
            assert_eq!(
                CStr::from_ptr(res.preedit_text).to_str().unwrap(),
                res_preedit_before
            );
            assert_eq!(
                CStr::from_ptr((*res.candidates).text).to_str().unwrap(),
                res_cand0_before
            );

            assert!(zhuo_session_select_candidate(sess, 0, &mut res));
            assert!(res.has_commit);
            assert!(zhuo_engine_flush_wal(eng));

            zhuo_session_free(sess);
            zhuo_engine_free(eng);
        }
        let _ = std::fs::remove_dir_all(&tmp_dir);
    }
}

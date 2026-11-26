use std::sync::Arc;
use zhuo_core::{
    from_windows_vk, CharsetMode, EngineConfig, InputMode, InputSession, KeyCode, KeyEvent,
    KeyEventKind, Modifiers, PunctuationMode, ZhuoEngineCore,
};
use zhuo_dict::{parse_s2t_phrases, parse_tsv_entries, DictBuilder, SystemDict, UserLexicon};

fn test_engine() -> Arc<ZhuoEngineCore> {
    let seed = include_str!("../../../data/seed/seed_chars_words.tsv");
    let s2t = include_str!("../../../data/seed/s2t_phrases.tsv");
    let mut b = DictBuilder::new();
    b.add_entries(parse_tsv_entries(seed));
    b.add_s2t_phrases(parse_s2t_phrases(s2t));
    b.add_s2t_chars([('气', '氣'), ('天', '天'), ('错', '錯'), ('真', '真')]);
    let dict = SystemDict::from_bytes(b.build_bytes().unwrap()).unwrap();
    Arc::new(ZhuoEngineCore::new(
        dict,
        UserLexicon::in_memory(),
        EngineConfig::default(),
    ))
}

#[test]
fn windows_vk_fallbacks_handle_modifier_control_chords() {
    // Ctrl+Shift+F on Windows yields ToUnicodeEx control byte 0x06
    assert_eq!(from_windows_vk(0x46, 0x06), KeyCode::Char('f'));
    // Ctrl+. yields unicode 0
    assert_eq!(from_windows_vk(0xBE, 0), KeyCode::Char('.'));
    // Ctrl+Backspace yields unicode 0x7F
    assert_eq!(from_windows_vk(0x08, 0x7F), KeyCode::Backspace);
    // Page/nav/OEM fallbacks
    assert_eq!(from_windows_vk(0xBC, 0), KeyCode::Char(','));
    assert_eq!(from_windows_vk(0xBD, 0), KeyCode::Char('-'));
    assert_eq!(from_windows_vk(0xBB, 0), KeyCode::Char('='));
    assert_eq!(from_windows_vk(0xDB, 0), KeyCode::Char('['));
    assert_eq!(from_windows_vk(0xDD, 0), KeyCode::Char(']'));
    assert_eq!(from_windows_vk(0xBA, 0), KeyCode::Char(';'));
    assert_eq!(from_windows_vk(0xDE, 0), KeyCode::Char('\''));
    assert_eq!(from_windows_vk(0x35, 0), KeyCode::Char('5'));
}

#[test]
fn windows_shortcuts_and_bare_shift_work_via_windows_vk() {
    let eng = test_engine();
    let mut s = InputSession::new(eng);

    // Ctrl+Shift+F with Windows control unicode 0x06 toggles Traditional Chinese
    let r_trad = s.process_key(KeyEvent {
        kind: KeyEventKind::KeyDown,
        key: from_windows_vk(0x46, 0x06),
        unicode: Some('\u{0006}'),
        modifiers: Modifiers::CONTROL | Modifiers::SHIFT,
        timestamp_ms: 1000,
        tz_offset_minutes: 480,
    });
    assert_eq!(r_trad.charset, CharsetMode::Traditional);

    // Ctrl+. with unicode 0 toggles English punctuation
    let r_punct = s.process_key(KeyEvent {
        kind: KeyEventKind::KeyDown,
        key: from_windows_vk(0xBE, 0),
        unicode: None,
        modifiers: Modifiers::CONTROL,
        timestamp_ms: 1050,
        tz_offset_minutes: 480,
    });
    assert_eq!(r_punct.punctuation_mode, PunctuationMode::English);

    // Bare VK_LSHIFT / VK_RSHIFT tap toggles InputMode
    s.process_key(KeyEvent {
        kind: KeyEventKind::FlagsChanged,
        key: from_windows_vk(0xA0, 0),
        unicode: None,
        modifiers: Modifiers::SHIFT,
        timestamp_ms: 1100,
        tz_offset_minutes: 480,
    });
    let r_shift = s.process_key(KeyEvent {
        kind: KeyEventKind::FlagsChanged,
        key: from_windows_vk(0xA0, 0),
        unicode: None,
        modifiers: Modifiers::empty(),
        timestamp_ms: 1140,
        tz_offset_minutes: 480,
    });
    assert_eq!(r_shift.input_mode, InputMode::Ascii);

    s.process_key(KeyEvent {
        kind: KeyEventKind::FlagsChanged,
        key: from_windows_vk(0xA1, 0),
        unicode: None,
        modifiers: Modifiers::SHIFT,
        timestamp_ms: 1200,
        tz_offset_minutes: 480,
    });
    let r_rshift = s.process_key(KeyEvent {
        kind: KeyEventKind::FlagsChanged,
        key: from_windows_vk(0xA1, 0),
        unicode: None,
        modifiers: Modifiers::empty(),
        timestamp_ms: 1240,
        tz_offset_minutes: 480,
    });
    assert_eq!(r_rshift.input_mode, InputMode::Chinese);
}

#[test]
fn windows_per_app_ascii_matches_exe_basename_case_insensitively() {
    let eng = test_engine();
    let mut s = InputSession::new(eng);

    let r1 = s.on_activate(r"C:\Program Files\Microsoft VS Code\code.exe");
    assert_eq!(r1.input_mode, InputMode::Ascii);

    let r2 = s.on_activate("WindowsTerminal.exe");
    assert_eq!(r2.input_mode, InputMode::Ascii);

    let r3 = s.on_activate("notepad.exe");
    assert_eq!(r3.input_mode, InputMode::Chinese);
}

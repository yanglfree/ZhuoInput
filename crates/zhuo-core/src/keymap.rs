use bitflags::bitflags;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[repr(u8)]
pub enum KeyEventKind {
    KeyDown = 0,
    KeyUp = 1,
    FlagsChanged = 2,
}

bitflags! {
    #[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
    #[repr(transparent)]
    pub struct Modifiers: u32 {
        const SHIFT     = 1 << 0;
        const CONTROL   = 1 << 1;
        const ALT       = 1 << 2;
        const META      = 1 << 3;
        const CAPS_LOCK = 1 << 4;
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeyCode {
    Char(char),
    Backspace,
    Delete,
    Return,
    Escape,
    Tab,
    Space,
    Left,
    Right,
    Up,
    Down,
    Home,
    End,
    PageUp,
    PageDown,
    ShiftLeft,
    ShiftRight,
    Control,
    Alt,
    Meta,
    CapsLock,
    Unknown(u32),
}

#[derive(Debug, Clone, Copy)]
pub struct KeyEvent {
    pub kind: KeyEventKind,
    pub key: KeyCode,
    pub unicode: Option<char>,
    pub modifiers: Modifiers,
    pub timestamp_ms: u64,
    pub tz_offset_minutes: i16,
}

/// Translate macOS `CGKeyCode` + unicode scalar into normalized `KeyCode`.
pub fn from_macos_keycode(cg_keycode: u16, unicode: u32) -> KeyCode {
    match cg_keycode {
        56 => KeyCode::ShiftLeft,
        60 => KeyCode::ShiftRight,
        59 | 62 => KeyCode::Control,
        58 | 61 => KeyCode::Alt,
        55 | 54 => KeyCode::Meta,
        57 => KeyCode::CapsLock,
        36 | 76 => KeyCode::Return,
        48 => KeyCode::Tab,
        49 => KeyCode::Space,
        51 => KeyCode::Backspace,
        117 => KeyCode::Delete,
        53 => KeyCode::Escape,
        123 => KeyCode::Left,
        124 => KeyCode::Right,
        126 => KeyCode::Up,
        125 => KeyCode::Down,
        115 => KeyCode::Home,
        119 => KeyCode::End,
        116 => KeyCode::PageUp,
        121 => KeyCode::PageDown,
        _ => {
            if let Some(ch) = char::from_u32(unicode) {
                if !ch.is_control() {
                    return KeyCode::Char(ch);
                }
            }
            KeyCode::Unknown(cg_keycode as u32)
        }
    }
}

/// Translate Windows Win32 `VK_*` + UTF-16/UTF-32 char into normalized `KeyCode`.
pub fn from_windows_vk(vk: u32, unicode: u32) -> KeyCode {
    match vk {
        0x10 | 0xA0 => KeyCode::ShiftLeft,
        0xA1 => KeyCode::ShiftRight,
        0x11 | 0xA2 | 0xA3 => KeyCode::Control,
        0x12 | 0xA4 | 0xA5 => KeyCode::Alt,
        0x5B | 0x5C => KeyCode::Meta,
        0x14 => KeyCode::CapsLock,
        0x0D => KeyCode::Return,
        0x09 => KeyCode::Tab,
        0x20 => KeyCode::Space,
        0x08 => KeyCode::Backspace,
        0x2E => KeyCode::Delete,
        0x1B => KeyCode::Escape,
        0x25 => KeyCode::Left,
        0x27 => KeyCode::Right,
        0x26 => KeyCode::Up,
        0x28 => KeyCode::Down,
        0x24 => KeyCode::Home,
        0x23 => KeyCode::End,
        0x21 => KeyCode::PageUp,
        0x22 => KeyCode::PageDown,
        _ => {
            if let Some(ch) = char::from_u32(unicode) {
                if !ch.is_control() {
                    return KeyCode::Char(ch);
                }
            }
            // Fallback when modifier chords (e.g. Ctrl+Shift+F, Ctrl+.) yield control chars or 0.
            match vk {
                0x41..=0x5A => KeyCode::Char((vk as u8 + 32) as char),
                0x30..=0x39 => KeyCode::Char(vk as u8 as char),
                0xBE => KeyCode::Char('.'),
                0xBC => KeyCode::Char(','),
                0xBD => KeyCode::Char('-'),
                0xBB => KeyCode::Char('='),
                0xDB => KeyCode::Char('['),
                0xDD => KeyCode::Char(']'),
                0xBA => KeyCode::Char(';'),
                0xDE => KeyCode::Char('\''),
                _ => KeyCode::Unknown(vk),
            }
        }
    }
}

/// Translate HarmonyOS `@ohos.multimodalInput.keyCode` into normalized `KeyCode`.
pub fn from_harmony_keycode(code: i32, unicode: u32) -> KeyCode {
    match code {
        2047 => KeyCode::ShiftLeft,
        2048 => KeyCode::ShiftRight,
        2072 | 2073 => KeyCode::Control,
        2045 | 2046 => KeyCode::Alt,
        2076 | 2077 => KeyCode::Meta,
        2074 => KeyCode::CapsLock,
        2054 | 2119 => KeyCode::Return,
        2049 => KeyCode::Tab,
        2050 => KeyCode::Space,
        2055 => KeyCode::Backspace,
        2071 => KeyCode::Delete,
        2070 => KeyCode::Escape,
        2014 => KeyCode::Left,
        2015 => KeyCode::Right,
        2012 => KeyCode::Up,
        2013 => KeyCode::Down,
        2081 => KeyCode::Home,
        2082 => KeyCode::End,
        2068 => KeyCode::PageUp,
        2069 => KeyCode::PageDown,
        _ => {
            if let Some(ch) = char::from_u32(unicode) {
                if !ch.is_control() {
                    return KeyCode::Char(ch);
                }
            }
            KeyCode::Unknown(code as u32)
        }
    }
}

/// Translate mobile virtual/touch key codes (`ZHUO_PLATFORM_MOBILE = 3`) + Unicode scalar into `KeyCode`.
pub fn from_mobile_keycode(code: u32, unicode: u32) -> KeyCode {
    match code {
        1 => KeyCode::Backspace,
        2 => KeyCode::Delete,
        3 => KeyCode::Return,
        4 => KeyCode::Escape,
        5 => KeyCode::Tab,
        6 => KeyCode::Space,
        7 => KeyCode::Left,
        8 => KeyCode::Right,
        9 => KeyCode::Up,
        10 => KeyCode::Down,
        11 => KeyCode::Home,
        12 => KeyCode::End,
        13 => KeyCode::PageUp,
        14 => KeyCode::PageDown,
        15 => KeyCode::ShiftLeft,
        16 => KeyCode::CapsLock,
        _ => {
            if let Some(ch) = char::from_u32(unicode) {
                if !ch.is_control() {
                    return KeyCode::Char(ch);
                }
            }
            KeyCode::Unknown(code)
        }
    }
}

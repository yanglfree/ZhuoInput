use crate::syllable::{lookup_syllable, SyllableId};
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum PinyinSchema {
    #[default]
    FullPinyin,
    Xiaohe,
    Ziranma,
    Sogou,
    Microsoft,
    ZhinengAbc,
}

impl PinyinSchema {
    pub fn is_shuangpin(self) -> bool {
        !matches!(self, PinyinSchema::FullPinyin)
    }

    pub fn display_name(self) -> &'static str {
        match self {
            PinyinSchema::FullPinyin => "全拼",
            PinyinSchema::Xiaohe => "小鹤双拼",
            PinyinSchema::Ziranma => "自然码双拼",
            PinyinSchema::Sogou => "搜狗双拼",
            PinyinSchema::Microsoft => "微软双拼",
            PinyinSchema::ZhinengAbc => "智能ABC双拼",
        }
    }

    pub fn allows_key_char(self, ch: u8) -> bool {
        ch.is_ascii_lowercase()
            || (matches!(self, PinyinSchema::Sogou | PinyinSchema::Microsoft) && ch == b';')
    }
}

/// Decode a 2-key Double Pinyin sequence into all valid Mandarin `SyllableId`s.
pub fn decode_shuangpin_pair(schema: PinyinSchema, k1: u8, k2: u8) -> Vec<SyllableId> {
    if !schema.is_shuangpin() {
        return Vec::new();
    }
    let k1 = k1.to_ascii_lowercase();
    let k2 = k2.to_ascii_lowercase();
    if !schema.allows_key_char(k1) || !schema.allows_key_char(k2) {
        return Vec::new();
    }

    let mut results = Vec::new();

    // 1. Check zero-initial syllables (a, o, e, er, ai, an, ang, ao, ei, en, eng, ou)
    if let Some(zero_syl) = decode_zero_initial(schema, k1, k2) {
        if let Some(id) = lookup_syllable(zero_syl) {
            results.push(id);
        }
    }

    // 2. Check consonant initial + final
    let initials = map_initial_key(schema, k1);
    let finals = map_final_key(schema, k2);
    for &init in initials {
        for &fin in finals {
            // Standardize spelling:
            // - j/q/x/y + v/ve/van/vn -> u/ue/uan/un
            // - l/n + v/ve stays nv/nve/lv/lve
            // - sh/ch/zh/r/z/c/s + u/v -> only u is valid unless special
            let candidate = format_initial_final(init, fin);
            if let Some(id) = lookup_syllable(&candidate) {
                if !results.contains(&id) {
                    results.push(id);
                }
            }
        }
    }

    results
}

fn format_initial_final(init: &str, fin: &str) -> String {
    if matches!(init, "j" | "q" | "x" | "y") {
        let mapped_fin = match fin {
            "v" => "u",
            "ve" => "ue",
            "van" => "uan",
            "vn" => "un",
            other => other,
        };
        return format!("{init}{mapped_fin}");
    }
    format!("{init}{fin}")
}

fn decode_zero_initial(schema: PinyinSchema, k1: u8, k2: u8) -> Option<&'static str> {
    match schema {
        PinyinSchema::Xiaohe => match (k1, k2) {
            (b'a', b'a') => Some("a"),
            (b'a', b'i') => Some("ai"),
            (b'a', b'n') => Some("an"),
            (b'a', b'h') => Some("ang"),
            (b'a', b'o') => Some("ao"),
            (b'e', b'e') => Some("e"),
            (b'e', b'i') => Some("ei"),
            (b'e', b'n') => Some("en"),
            (b'e', b'g') => Some("eng"),
            (b'e', b'r') => Some("er"),
            (b'o', b'o') => Some("o"),
            (b'o', b'u') => Some("ou"),
            _ => None,
        },
        PinyinSchema::Ziranma | PinyinSchema::Sogou | PinyinSchema::Microsoft => match (k1, k2) {
            (b'a', b'a') => Some("a"),
            (b'a', b'i') => Some("ai"),
            (b'a', b'n') => Some("an"),
            (b'a', b'h') => Some("ang"),
            (b'a', b'o') => Some("ao"),
            (b'e', b'e') => Some("e"),
            (b'e', b'i') => Some("ei"),
            (b'e', b'n') => Some("en"),
            (b'e', b'g') => Some("eng"),
            (b'e', b'r') => Some("er"),
            (b'o', b'o') => Some("o"),
            (b'o', b'u') => Some("ou"),
            // Microsoft/Sogou also allow o + final key for zero initials
            (b'o', b'a') => Some("a"),
            (b'o', b'i') => Some("ai"),
            (b'o', b'j') => Some("an"),
            (b'o', b'h') => Some("ang"),
            (b'o', b'k') => Some("ao"),
            (b'o', b'e') => Some("e"),
            (b'o', b'z') => Some("ei"),
            (b'o', b'f') => Some("en"),
            (b'o', b'g') => Some("eng"),
            (b'o', b'r') => Some("er"),
            (b'o', b'b') => Some("ou"),
            _ => None,
        },
        PinyinSchema::ZhinengAbc => match (k1, k2) {
            (b'o', b'a') => Some("a"),
            (b'o', b'l') => Some("ai"),
            (b'o', b'j') => Some("an"),
            (b'o', b'h') => Some("ang"),
            (b'o', b'k') => Some("ao"),
            (b'o', b'e') => Some("e"),
            (b'o', b'q') => Some("ei"),
            (b'o', b'f') => Some("en"),
            (b'o', b'g') => Some("eng"),
            (b'o', b'r') => Some("er"),
            (b'o', b'o') => Some("o"),
            (b'o', b'b') => Some("ou"),
            _ => None,
        },
        PinyinSchema::FullPinyin => None,
    }
}

fn map_initial_key(schema: PinyinSchema, k: u8) -> &'static [&'static str] {
    match schema {
        PinyinSchema::Xiaohe | PinyinSchema::Ziranma | PinyinSchema::Sogou | PinyinSchema::Microsoft => {
            match k {
                b'b' => &["b"],
                b'p' => &["p"],
                b'm' => &["m"],
                b'f' => &["f"],
                b'd' => &["d"],
                b't' => &["t"],
                b'n' => &["n"],
                b'l' => &["l"],
                b'g' => &["g"],
                b'k' => &["k"],
                b'h' => &["h"],
                b'j' => &["j"],
                b'q' => &["q"],
                b'x' => &["x"],
                b'r' => &["r"],
                b'z' => &["z"],
                b'c' => &["c"],
                b's' => &["s"],
                b'y' => &["y"],
                b'w' => &["w"],
                b'u' => &["sh"],
                b'i' => &["ch"],
                b'v' => &["zh"],
                _ => &[],
            }
        }
        PinyinSchema::ZhinengAbc => match k {
            b'b' => &["b"],
            b'p' => &["p"],
            b'm' => &["m"],
            b'f' => &["f"],
            b'd' => &["d"],
            b't' => &["t"],
            b'n' => &["n"],
            b'l' => &["l"],
            b'g' => &["g"],
            b'k' => &["k"],
            b'h' => &["h"],
            b'j' => &["j"],
            b'q' => &["q"],
            b'x' => &["x"],
            b'r' => &["r"],
            b'z' => &["z"],
            b'c' => &["c"],
            b's' => &["s"],
            b'y' => &["y"],
            b'w' => &["w"],
            b'a' => &["zh"],
            b'e' => &["ch"],
            b'v' => &["sh"],
            _ => &[],
        },
        PinyinSchema::FullPinyin => &[],
    }
}

fn map_final_key(schema: PinyinSchema, k: u8) -> &'static [&'static str] {
    match schema {
        PinyinSchema::Xiaohe => match k {
            b'a' => &["a"],
            b'o' => &["o", "uo"],
            b'e' => &["e"],
            b'i' => &["i"],
            b'u' => &["u"],
            b'v' => &["v", "ui"],
            b'q' => &["iu"],
            b'w' => &["ei"],
            b'r' => &["uan", "van"],
            b't' => &["ve", "ue"],
            b'y' => &["un", "vn"],
            b'p' => &["ie"],
            b's' => &["iong", "ong"],
            b'd' => &["ai"],
            b'f' => &["en"],
            b'g' => &["eng"],
            b'h' => &["ang"],
            b'j' => &["an"],
            b'k' => &["ing", "uai"],
            b'l' => &["iang", "uang"],
            b'z' => &["ou"],
            b'x' => &["ia", "ua"],
            b'c' => &["ao"],
            b'b' => &["in"],
            b'n' => &["iao"],
            b'm' => &["ian"],
            _ => &[],
        },
        PinyinSchema::Ziranma => match k {
            b'a' => &["a"],
            b'o' => &["o", "uo"],
            b'e' => &["e"],
            b'i' => &["i"],
            b'u' => &["u"],
            b'v' => &["v", "ui"],
            b'q' => &["iu"],
            b'w' => &["ia", "ua"],
            b'r' => &["uan", "van"],
            b't' => &["ve", "ue"],
            b'y' => &["ing", "uai"],
            b'p' => &["un", "vn"],
            b's' => &["iong", "ong"],
            b'd' => &["iang", "uang"],
            b'f' => &["en"],
            b'g' => &["eng"],
            b'h' => &["ang"],
            b'j' => &["an"],
            b'k' => &["ao"],
            b'l' => &["ai"],
            b'z' => &["ei"],
            b'x' => &["ie"],
            b'c' => &["iao"],
            b'b' => &["ou"],
            b'n' => &["in"],
            b'm' => &["ian"],
            _ => &[],
        },
        PinyinSchema::Sogou => match k {
            b'a' => &["a"],
            b'o' => &["o", "uo"],
            b'e' => &["e"],
            b'i' => &["i"],
            b'u' => &["u"],
            b'v' => &["v", "ui"],
            b'q' => &["iu"],
            b'w' => &["ia", "ua"],
            b'r' => &["uan", "van"],
            b't' => &["ve", "ue"],
            b'y' => &["uai", "v"],
            b'p' => &["un", "vn"],
            b's' => &["iong", "ong"],
            b'd' => &["iang", "uang"],
            b'f' => &["en"],
            b'g' => &["eng"],
            b'h' => &["ang"],
            b'j' => &["an"],
            b'k' => &["ao"],
            b'l' => &["ai"],
            b';' => &["ing"],
            b'z' => &["ei"],
            b'x' => &["ie"],
            b'c' => &["iao"],
            b'b' => &["ou"],
            b'n' => &["in"],
            b'm' => &["ian"],
            _ => &[],
        },
        PinyinSchema::Microsoft => match k {
            b'a' => &["a"],
            b'o' => &["o", "uo"],
            b'e' => &["e"],
            b'i' => &["i"],
            b'u' => &["u"],
            b'v' => &["ui", "ue", "ve"],
            b'y' => &["v", "uai"],
            b'q' => &["iu"],
            b'w' => &["ia", "ua"],
            b'r' => &["uan", "van"],
            b't' => &["ue", "ve"],
            b'p' => &["un", "vn"],
            b's' => &["iong", "ong"],
            b'd' => &["iang", "uang"],
            b'f' => &["en"],
            b'g' => &["eng"],
            b'h' => &["ang"],
            b'j' => &["an"],
            b'k' => &["ao"],
            b'l' => &["ai"],
            b';' => &["ing"],
            b'z' => &["ei"],
            b'x' => &["ie"],
            b'c' => &["iao"],
            b'b' => &["ou"],
            b'n' => &["in"],
            b'm' => &["ian"],
            _ => &[],
        },
        PinyinSchema::ZhinengAbc => match k {
            b'a' => &["a"],
            b'o' => &["o", "uo"],
            b'e' => &["e"],
            b'i' => &["i"],
            b'u' => &["u"],
            b'v' => &["v", "ve", "ue"],
            b'q' => &["ei"],
            b'w' => &["ian"],
            b'r' => &["iu", "er"],
            b't' => &["iang", "uang"],
            b'y' => &["ing"],
            b'p' => &["uan", "van"],
            b's' => &["iong", "ong"],
            b'd' => &["ia", "ua"],
            b'f' => &["en"],
            b'g' => &["eng"],
            b'h' => &["ang"],
            b'j' => &["an"],
            b'k' => &["ao"],
            b'l' => &["ai"],
            b'z' => &["iao"],
            b'x' => &["ie"],
            b'c' => &["in", "uai"],
            b'b' => &["ou"],
            b'n' => &["un", "vn"],
            b'm' => &["ui", "ue", "ve"],
            _ => &[],
        },
        PinyinSchema::FullPinyin => &[],
    }
}

/// First key of a Shuangpin pair can also serve as an initial abbreviation.
pub fn shuangpin_initial_letter(schema: PinyinSchema, k: u8) -> Option<u8> {
    let inits = map_initial_key(schema, k.to_ascii_lowercase());
    inits.first().and_then(|s| s.as_bytes().first().copied())
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ShuangpinKeyLayout {
    pub key: String,
    pub initial: String,
    pub finals: Vec<String>,
    pub enabled: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ShuangpinSchemaLayout {
    pub id: String,
    pub name: String,
    pub zero_initial_rule: String,
    pub zero_initial_examples: Vec<String>,
    pub keys: Vec<ShuangpinKeyLayout>,
}

const KEYBOARD_KEYS: &[u8] = b"QWERTYUIOPASDFGHJKL;ZXCVBNM";

/// Export all 5 Shuangpin keyboard layouts and zero-initial rules directly from
/// the engine's canonical mapping tables.
pub fn export_shuangpin_layouts() -> Vec<ShuangpinSchemaLayout> {
    let specs = [
        (
            PinyinSchema::Xiaohe,
            "xiaohe",
            "小鹤双拼",
            "零声母规则：单字母韵母双写（a→aa, e→ee, o→oo）；双字母及鼻韵母直拼（ai→ai, an→an, ang→ah, ei→ei, en→en, eng→eg, er→er, ou→ou）。",
            vec!["a→aa", "ang→ah", "e→ee", "eng→eg", "o→oo", "ou→ou"],
        ),
        (
            PinyinSchema::Ziranma,
            "ziranma",
            "自然码",
            "零声母规则：单字母韵母双写（aa/ee/oo）；双字母韵母直拼（ai/an/ah/ao/ei/en/eg/er/ou），亦支持以 o 为零声母引导键（如 ang→oh, ou→ob）。",
            vec!["a→aa/oa", "ang→ah/oh", "e→ee/oe", "ou→ou/ob"],
        ),
        (
            PinyinSchema::Sogou,
            "sogou",
            "搜狗双拼",
            "零声母规则：支持直拼（aa/ee/oo/ah/eg/ou 等），或统一以 o 作为零声母引导键（a→oa, ai→oi, an→oj, ang→oh, ao→ok, e→oe, ei→oz, en→of, eng→og, er→or, ou→ob）。分号 ; 键对应 ing。",
            vec!["a→aa/oa", "ang→ah/oh", "ei→ei/oz", "ing→;", "ou→ou/ob"],
        ),
        (
            PinyinSchema::Microsoft,
            "microsoft",
            "微软双拼",
            "零声母规则：支持直拼（aa/ee/oo/ah/eg/ou 等），或统一以 o 作为零声母引导键（a→oa, ai→oi, an→oj, ang→oh, ao→ok, e→oe, ei→oz, en→of, eng→og, er→or, ou→ob）。分号 ; 键对应 ing。",
            vec!["a→aa/oa", "ang→ah/oh", "ei→ei/oz", "ing→;", "ou→ou/ob"],
        ),
        (
            PinyinSchema::ZhinengAbc,
            "zhinengabc",
            "智能 ABC",
            "零声母规则：全部零声母音节统一以 o 键引导 + 对应韵母键（a→oa, ai→ol, an→oj, ang→oh, ao→ok, e→oe, ei→oq, en→of, eng→og, er→or, o→oo, ou→ob）。",
            vec!["a→oa", "ai→ol", "ang→oh", "e→oe", "ei→oq", "ou→ob"],
        ),
    ];

    specs
        .into_iter()
        .map(|(schema, id, name, rule, examples)| {
            let keys = KEYBOARD_KEYS
                .iter()
                .map(|&ch| {
                    let lower = ch.to_ascii_lowercase();
                    let enabled = schema.allows_key_char(lower);
                    let initial = if enabled {
                        map_initial_key(schema, lower).join("/")
                    } else {
                        String::new()
                    };
                    let finals: Vec<String> = if enabled {
                        map_final_key(schema, lower)
                            .iter()
                            .map(|s| (*s).to_string())
                            .collect()
                    } else {
                        Vec::new()
                    };
                    ShuangpinKeyLayout {
                        key: (ch as char).to_string(),
                        initial,
                        finals,
                        enabled,
                    }
                })
                .collect();

            ShuangpinSchemaLayout {
                id: id.to_string(),
                name: name.to_string(),
                zero_initial_rule: rule.to_string(),
                zero_initial_examples: examples.into_iter().map(str::to_string).collect(),
                keys,
            }
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn has_syl(schema: PinyinSchema, k1: u8, k2: u8, expected: &str) -> bool {
        decode_shuangpin_pair(schema, k1, k2)
            .into_iter()
            .any(|id| id.text() == expected)
    }

    #[test]
    fn verify_25_syllables_across_all_5_shuangpin_schemas() {
        // Xiaohe
        let xh = [
            ("vs", "zhong"),
            ("go", "guo"),
            ("ul", "shuang"),
            ("pb", "pin"),
            ("ai", "ai"),
            ("ah", "ang"),
            ("er", "er"),
            ("yt", "yue"),
            ("xs", "xiong"),
            ("nv", "nv"),
            ("lt", "lve"),
            ("kk", "kuai"),
            ("qs", "qiong"),
            ("vl", "zhuang"),
            ("iv", "chui"),
            ("aa", "a"),
            ("ee", "e"),
            ("oo", "o"),
            ("ou", "ou"),
            ("lq", "liu"),
            ("uv", "shui"),
            ("ly", "lun"),
            ("jn", "jiao"),
            ("xm", "xian"),
            ("bg", "beng"),
        ];
        for (pair, exp) in xh {
            let b = pair.as_bytes();
            assert!(
                has_syl(PinyinSchema::Xiaohe, b[0], b[1], exp),
                "Xiaohe failed for {pair} -> {exp}"
            );
        }

        // Ziranma
        let zr = [
            ("vs", "zhong"),
            ("go", "guo"),
            ("ud", "shuang"),
            ("pn", "pin"),
            ("ai", "ai"),
            ("ah", "ang"),
            ("er", "er"),
            ("yt", "yue"),
            ("xs", "xiong"),
            ("nv", "nv"),
            ("lt", "lve"),
            ("ky", "kuai"),
            ("qs", "qiong"),
            ("vd", "zhuang"),
            ("iv", "chui"),
            ("aa", "a"),
            ("ee", "e"),
            ("oo", "o"),
            ("ob", "ou"),
            ("lq", "liu"),
            ("uv", "shui"),
            ("lp", "lun"),
            ("jc", "jiao"),
            ("xm", "xian"),
            ("bg", "beng"),
        ];
        for (pair, exp) in zr {
            let b = pair.as_bytes();
            assert!(
                has_syl(PinyinSchema::Ziranma, b[0], b[1], exp),
                "Ziranma failed for {pair} -> {exp}"
            );
        }

        // Sogou
        let sg = [
            ("vs", "zhong"),
            ("go", "guo"),
            ("ud", "shuang"),
            ("pn", "pin"),
            ("ai", "ai"),
            ("ah", "ang"),
            ("er", "er"),
            ("yt", "yue"),
            ("xs", "xiong"),
            ("nv", "nv"),
            ("lt", "lve"),
            ("ky", "kuai"),
            ("qs", "qiong"),
            ("vd", "zhuang"),
            ("iv", "chui"),
            ("aa", "a"),
            ("ee", "e"),
            ("oo", "o"),
            ("ob", "ou"),
            ("lq", "liu"),
            ("uv", "shui"),
            ("lp", "lun"),
            ("jc", "jiao"),
            ("xm", "xian"),
            ("b;", "bing"),
        ];
        for (pair, exp) in sg {
            let b = pair.as_bytes();
            assert!(
                has_syl(PinyinSchema::Sogou, b[0], b[1], exp),
                "Sogou failed for {pair} -> {exp}"
            );
        }

        // Microsoft
        let ms = [
            ("vs", "zhong"),
            ("go", "guo"),
            ("ud", "shuang"),
            ("pn", "pin"),
            ("ai", "ai"),
            ("ah", "ang"),
            ("er", "er"),
            ("yt", "yue"),
            ("xs", "xiong"),
            ("ny", "nv"),
            ("lv", "lve"),
            ("ky", "kuai"),
            ("qs", "qiong"),
            ("vd", "zhuang"),
            ("iv", "chui"),
            ("aa", "a"),
            ("ee", "e"),
            ("oo", "o"),
            ("ob", "ou"),
            ("lq", "liu"),
            ("uv", "shui"),
            ("lp", "lun"),
            ("jc", "jiao"),
            ("xm", "xian"),
            ("b;", "bing"),
        ];
        for (pair, exp) in ms {
            let b = pair.as_bytes();
            assert!(
                has_syl(PinyinSchema::Microsoft, b[0], b[1], exp),
                "Microsoft failed for {pair} -> {exp}"
            );
        }

        // ZhinengABC
        let abc = [
            ("as", "zhong"),
            ("go", "guo"),
            ("vt", "shuang"),
            ("pc", "pin"),
            ("ol", "ai"),
            ("oh", "ang"),
            ("or", "er"),
            ("yv", "yue"),
            ("xs", "xiong"),
            ("nv", "nv"),
            ("lv", "lve"),
            ("kc", "kuai"),
            ("qs", "qiong"),
            ("at", "zhuang"),
            ("em", "chui"),
            ("oa", "a"),
            ("oe", "e"),
            ("oo", "o"),
            ("ob", "ou"),
            ("lr", "liu"),
            ("vm", "shui"),
            ("ln", "lun"),
            ("jz", "jiao"),
            ("xw", "xian"),
            ("by", "bing"),
        ];
        for (pair, exp) in abc {
            let b = pair.as_bytes();
            assert!(
                has_syl(PinyinSchema::ZhinengAbc, b[0], b[1], exp),
                "ZhinengAbc failed for {pair} -> {exp}"
            );
        }
    }

    #[test]
    fn all_five_shuangpin_schemas_cover_full_syllable_table() {
        let schemas = [
            PinyinSchema::Xiaohe,
            PinyinSchema::Ziranma,
            PinyinSchema::Sogou,
            PinyinSchema::Microsoft,
            PinyinSchema::ZhinengAbc,
        ];
        let keys: Vec<u8> = (b'a'..=b'z').chain(std::iter::once(b';')).collect();
        for schema in schemas {
            let mut decoded = std::collections::HashSet::new();
            for &k1 in &keys {
                if !schema.allows_key_char(k1) {
                    continue;
                }
                for &k2 in &keys {
                    if !schema.allows_key_char(k2) {
                        continue;
                    }
                    for syl in decode_shuangpin_pair(schema, k1, k2) {
                        decoded.insert(syl);
                    }
                }
            }
            for info in crate::syllable::all_syllables() {
                if info.final_part == crate::syllable::Final::Special {
                    continue;
                }
                assert!(
                    decoded.contains(&info.id),
                    "Schema {:?} cannot encode canonical syllable {}",
                    schema,
                    info.text
                );
            }
        }
    }

    #[test]
    fn shuangpin_allows_semicolon_only_on_sogou_and_microsoft() {
        assert!(PinyinSchema::Sogou.allows_key_char(b';'));
        assert!(PinyinSchema::Microsoft.allows_key_char(b';'));
        assert!(!PinyinSchema::Xiaohe.allows_key_char(b';'));
        assert!(!PinyinSchema::Ziranma.allows_key_char(b';'));
        assert!(!PinyinSchema::ZhinengAbc.allows_key_char(b';'));
        assert!(!PinyinSchema::FullPinyin.is_shuangpin());
    }

    #[test]
    fn shuangpin_invalid_keys_produce_empty_decodes() {
        assert!(decode_shuangpin_pair(PinyinSchema::Xiaohe, b'1', b'2').is_empty());
        assert!(decode_shuangpin_pair(PinyinSchema::FullPinyin, b'n', b'i').is_empty());
    }

    #[test]
    fn shuangpin_initial_letter_maps_special_initials() {
        assert_eq!(shuangpin_initial_letter(PinyinSchema::Xiaohe, b'v'), Some(b'z'));
        assert_eq!(shuangpin_initial_letter(PinyinSchema::Xiaohe, b'u'), Some(b's'));
        assert_eq!(shuangpin_initial_letter(PinyinSchema::Xiaohe, b'i'), Some(b'c'));
        assert_eq!(shuangpin_initial_letter(PinyinSchema::ZhinengAbc, b'e'), Some(b'c'));
    }

    #[test]
    fn xiaohe_zero_initial_two_key_sequences_decode_cleanly() {
        for (pair, expected) in [
            ("aa", "a"),
            ("ee", "e"),
            ("oo", "o"),
            ("ai", "ai"),
            ("an", "an"),
            ("ah", "ang"),
            ("ou", "ou"),
            ("er", "er"),
        ] {
            let b = pair.as_bytes();
            assert!(
                has_syl(PinyinSchema::Xiaohe, b[0], b[1], expected),
                "zero-initial {pair} -> {expected} failed"
            );
        }
    }

    #[test]
    fn export_shuangpin_layouts_matches_decoder_and_covers_all_schemas() {
        let layouts = export_shuangpin_layouts();
        assert_eq!(layouts.len(), 5);
        for layout in &layouts {
            assert_eq!(layout.keys.len(), 27);
            assert!(!layout.zero_initial_rule.is_empty());
            assert!(!layout.zero_initial_examples.is_empty());
            let schema = match layout.id.as_str() {
                "xiaohe" => PinyinSchema::Xiaohe,
                "ziranma" => PinyinSchema::Ziranma,
                "sogou" => PinyinSchema::Sogou,
                "microsoft" => PinyinSchema::Microsoft,
                "zhinengabc" => PinyinSchema::ZhinengAbc,
                other => panic!("unexpected schema id {other}"),
            };
            for key_layout in &layout.keys {
                let b = key_layout.key.as_bytes()[0].to_ascii_lowercase();
                assert_eq!(key_layout.enabled, schema.allows_key_char(b));
                if key_layout.enabled {
                    assert_eq!(key_layout.initial, map_initial_key(schema, b).join("/"));
                    let expected_finals: Vec<String> =
                        map_final_key(schema, b).iter().map(|s| (*s).to_string()).collect();
                    assert_eq!(key_layout.finals, expected_finals);
                } else {
                    assert!(key_layout.initial.is_empty());
                    assert!(key_layout.finals.is_empty());
                }
            }
            for ex in &layout.zero_initial_examples {
                let Some((syl, rhs)) = ex.split_once("→") else {
                    continue;
                };
                if rhs.starts_with(';') {
                    continue;
                }
                for code in rhs.split('/') {
                    let bytes = code.as_bytes();
                    if bytes.len() == 2 {
                        assert!(
                            has_syl(schema, bytes[0], bytes[1], syl),
                            "zero-initial example {ex} failed on {}",
                            layout.id
                        );
                    }
                }
            }
        }
    }
}

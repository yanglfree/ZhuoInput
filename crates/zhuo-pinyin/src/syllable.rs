use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::OnceLock;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[repr(transparent)]
pub struct SyllableId(pub u16);

impl SyllableId {
    pub const INVALID: SyllableId = SyllableId(0);

    #[inline]
    pub fn index(self) -> usize {
        self.0 as usize
    }

    #[inline]
    pub fn text(self) -> &'static str {
        syllable_info(self).map(|s| s.text).unwrap_or("")
    }

    #[inline]
    pub fn initial(self) -> Initial {
        syllable_info(self).map(|s| s.initial).unwrap_or(Initial::Zero)
    }

    #[inline]
    pub fn final_part(self) -> Final {
        syllable_info(self).map(|s| s.final_part).unwrap_or(Final::A)
    }

    #[inline]
    pub fn initial_letter(self) -> u8 {
        syllable_info(self).map(|s| s.initial_letter).unwrap_or(b'a')
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum Initial {
    Zero,
    B,
    P,
    M,
    F,
    D,
    T,
    N,
    L,
    G,
    K,
    H,
    J,
    Q,
    X,
    Zh,
    Ch,
    Sh,
    R,
    Z,
    C,
    S,
    Y,
    W,
}

impl Initial {
    pub fn as_str(self) -> &'static str {
        match self {
            Initial::Zero => "",
            Initial::B => "b",
            Initial::P => "p",
            Initial::M => "m",
            Initial::F => "f",
            Initial::D => "d",
            Initial::T => "t",
            Initial::N => "n",
            Initial::L => "l",
            Initial::G => "g",
            Initial::K => "k",
            Initial::H => "h",
            Initial::J => "j",
            Initial::Q => "q",
            Initial::X => "x",
            Initial::Zh => "zh",
            Initial::Ch => "ch",
            Initial::Sh => "sh",
            Initial::R => "r",
            Initial::Z => "z",
            Initial::C => "c",
            Initial::S => "s",
            Initial::Y => "y",
            Initial::W => "w",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum Final {
    A,
    O,
    E,
    Er,
    Ai,
    Ei,
    Ao,
    Ou,
    An,
    En,
    Ang,
    Eng,
    Ong,
    I,
    Ia,
    Ie,
    Iao,
    Iu, // iou
    Ian,
    In,
    Iang,
    Ing,
    Iong,
    U,
    Ua,
    Uo,
    Uai,
    Ui, // uei
    Uan,
    Un, // uen
    Uang,
    V,
    Ve,
    Van,
    Vn,
    Special, // hm, hng, ng, m, n
}

#[derive(Debug, Clone, Copy)]
pub struct SyllableInfo {
    pub id: SyllableId,
    pub text: &'static str,
    pub initial: Initial,
    pub final_part: Final,
    pub initial_letter: u8,
}

#[inline]
pub fn initial_letter_to_bit(letter: u8) -> u8 {
    if letter.is_ascii_lowercase() {
        (letter - b'a') + 1
    } else {
        0
    }
}

pub fn normalize_pinyin_token(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    let lower = raw.trim().to_lowercase();
    let bytes = lower.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        let ch = lower[i..].chars().next().unwrap_or('\0');
        let ch_len = ch.len_utf8();
        if ch == 'ü' || ch == 'ǖ' || ch == 'ǘ' || ch == 'ǚ' || ch == 'ǜ' {
            out.push('v');
            i += ch_len;
            continue;
        }
        if bytes[i] == b'u' && i + 1 < bytes.len() && bytes[i + 1] == b':' {
            out.push('v');
            i += 2;
            continue;
        }
        if ch.is_ascii_alphabetic() {
            out.push(ch);
        }
        i += ch_len;
    }

    // Standardize jv/qv/xv/yv -> ju/qu/xu/yu and nue/lue -> nve/lve
    if let Some(rest) = out.strip_prefix("jv") {
        return format!("ju{rest}");
    }
    if let Some(rest) = out.strip_prefix("qv") {
        return format!("qu{rest}");
    }
    if let Some(rest) = out.strip_prefix("xv") {
        return format!("xu{rest}");
    }
    if let Some(rest) = out.strip_prefix("yv") {
        return format!("yu{rest}");
    }
    if out == "nue" {
        return "nve".to_string();
    }
    if out == "lue" {
        return "lve".to_string();
    }
    out
}

const RAW_SYLLABLES: &[(&str, Initial, Final)] = &[
    // Zero-initial (a, o, e, er, m, n, ng, hm, hng)
    ("a", Initial::Zero, Final::A),
    ("ai", Initial::Zero, Final::Ai),
    ("an", Initial::Zero, Final::An),
    ("ang", Initial::Zero, Final::Ang),
    ("ao", Initial::Zero, Final::Ao),
    ("e", Initial::Zero, Final::E),
    ("ei", Initial::Zero, Final::Ei),
    ("en", Initial::Zero, Final::En),
    ("eng", Initial::Zero, Final::Eng),
    ("er", Initial::Zero, Final::Er),
    ("o", Initial::Zero, Final::O),
    ("ou", Initial::Zero, Final::Ou),
    ("hm", Initial::Zero, Final::Special),
    ("hng", Initial::Zero, Final::Special),
    ("m", Initial::Zero, Final::Special),
    ("n", Initial::Zero, Final::Special),
    ("ng", Initial::Zero, Final::Special),
    // b
    ("ba", Initial::B, Final::A),
    ("bai", Initial::B, Final::Ai),
    ("ban", Initial::B, Final::An),
    ("bang", Initial::B, Final::Ang),
    ("bao", Initial::B, Final::Ao),
    ("bei", Initial::B, Final::Ei),
    ("ben", Initial::B, Final::En),
    ("beng", Initial::B, Final::Eng),
    ("bi", Initial::B, Final::I),
    ("bian", Initial::B, Final::Ian),
    ("biao", Initial::B, Final::Iao),
    ("bie", Initial::B, Final::Ie),
    ("bin", Initial::B, Final::In),
    ("bing", Initial::B, Final::Ing),
    ("bo", Initial::B, Final::O),
    ("bu", Initial::B, Final::U),
    // p
    ("pa", Initial::P, Final::A),
    ("pai", Initial::P, Final::Ai),
    ("pan", Initial::P, Final::An),
    ("pang", Initial::P, Final::Ang),
    ("pao", Initial::P, Final::Ao),
    ("pei", Initial::P, Final::Ei),
    ("pen", Initial::P, Final::En),
    ("peng", Initial::P, Final::Eng),
    ("pi", Initial::P, Final::I),
    ("pian", Initial::P, Final::Ian),
    ("piao", Initial::P, Final::Iao),
    ("pie", Initial::P, Final::Ie),
    ("pin", Initial::P, Final::In),
    ("ping", Initial::P, Final::Ing),
    ("po", Initial::P, Final::O),
    ("pou", Initial::P, Final::Ou),
    ("pu", Initial::P, Final::U),
    // m
    ("ma", Initial::M, Final::A),
    ("mai", Initial::M, Final::Ai),
    ("man", Initial::M, Final::An),
    ("mang", Initial::M, Final::Ang),
    ("mao", Initial::M, Final::Ao),
    ("me", Initial::M, Final::E),
    ("mei", Initial::M, Final::Ei),
    ("men", Initial::M, Final::En),
    ("meng", Initial::M, Final::Eng),
    ("mi", Initial::M, Final::I),
    ("mian", Initial::M, Final::Ian),
    ("miao", Initial::M, Final::Iao),
    ("mie", Initial::M, Final::Ie),
    ("min", Initial::M, Final::In),
    ("ming", Initial::M, Final::Ing),
    ("miu", Initial::M, Final::Iu),
    ("mo", Initial::M, Final::O),
    ("mou", Initial::M, Final::Ou),
    ("mu", Initial::M, Final::U),
    // f
    ("fa", Initial::F, Final::A),
    ("fan", Initial::F, Final::An),
    ("fang", Initial::F, Final::Ang),
    ("fei", Initial::F, Final::Ei),
    ("fen", Initial::F, Final::En),
    ("feng", Initial::F, Final::Eng),
    ("fiao", Initial::F, Final::Iao),
    ("fo", Initial::F, Final::O),
    ("fou", Initial::F, Final::Ou),
    ("fu", Initial::F, Final::U),
    // d
    ("da", Initial::D, Final::A),
    ("dai", Initial::D, Final::Ai),
    ("dan", Initial::D, Final::An),
    ("dang", Initial::D, Final::Ang),
    ("dao", Initial::D, Final::Ao),
    ("de", Initial::D, Final::E),
    ("dei", Initial::D, Final::Ei),
    ("den", Initial::D, Final::En),
    ("deng", Initial::D, Final::Eng),
    ("di", Initial::D, Final::I),
    ("dia", Initial::D, Final::Ia),
    ("dian", Initial::D, Final::Ian),
    ("diao", Initial::D, Final::Iao),
    ("die", Initial::D, Final::Ie),
    ("ding", Initial::D, Final::Ing),
    ("diu", Initial::D, Final::Iu),
    ("dong", Initial::D, Final::Ong),
    ("dou", Initial::D, Final::Ou),
    ("du", Initial::D, Final::U),
    ("duan", Initial::D, Final::Uan),
    ("dui", Initial::D, Final::Ui),
    ("dun", Initial::D, Final::Un),
    ("duo", Initial::D, Final::Uo),
    // t
    ("ta", Initial::T, Final::A),
    ("tai", Initial::T, Final::Ai),
    ("tan", Initial::T, Final::An),
    ("tang", Initial::T, Final::Ang),
    ("tao", Initial::T, Final::Ao),
    ("te", Initial::T, Final::E),
    ("tei", Initial::T, Final::Ei),
    ("teng", Initial::T, Final::Eng),
    ("ti", Initial::T, Final::I),
    ("tian", Initial::T, Final::Ian),
    ("tiao", Initial::T, Final::Iao),
    ("tie", Initial::T, Final::Ie),
    ("ting", Initial::T, Final::Ing),
    ("tong", Initial::T, Final::Ong),
    ("tou", Initial::T, Final::Ou),
    ("tu", Initial::T, Final::U),
    ("tuan", Initial::T, Final::Uan),
    ("tui", Initial::T, Final::Ui),
    ("tun", Initial::T, Final::Un),
    ("tuo", Initial::T, Final::Uo),
    // n
    ("na", Initial::N, Final::A),
    ("nai", Initial::N, Final::Ai),
    ("nan", Initial::N, Final::An),
    ("nang", Initial::N, Final::Ang),
    ("nao", Initial::N, Final::Ao),
    ("ne", Initial::N, Final::E),
    ("nei", Initial::N, Final::Ei),
    ("nen", Initial::N, Final::En),
    ("neng", Initial::N, Final::Eng),
    ("ni", Initial::N, Final::I),
    ("nian", Initial::N, Final::Ian),
    ("niang", Initial::N, Final::Iang),
    ("niao", Initial::N, Final::Iao),
    ("nie", Initial::N, Final::Ie),
    ("nin", Initial::N, Final::In),
    ("ning", Initial::N, Final::Ing),
    ("niu", Initial::N, Final::Iu),
    ("nong", Initial::N, Final::Ong),
    ("nou", Initial::N, Final::Ou),
    ("nu", Initial::N, Final::U),
    ("nuan", Initial::N, Final::Uan),
    ("nun", Initial::N, Final::Un),
    ("nuo", Initial::N, Final::Uo),
    ("nv", Initial::N, Final::V),
    ("nve", Initial::N, Final::Ve),
    // l
    ("la", Initial::L, Final::A),
    ("lai", Initial::L, Final::Ai),
    ("lan", Initial::L, Final::An),
    ("lang", Initial::L, Final::Ang),
    ("lao", Initial::L, Final::Ao),
    ("le", Initial::L, Final::E),
    ("lei", Initial::L, Final::Ei),
    ("leng", Initial::L, Final::Eng),
    ("li", Initial::L, Final::I),
    ("lia", Initial::L, Final::Ia),
    ("lian", Initial::L, Final::Ian),
    ("liang", Initial::L, Final::Iang),
    ("liao", Initial::L, Final::Iao),
    ("lie", Initial::L, Final::Ie),
    ("lin", Initial::L, Final::In),
    ("ling", Initial::L, Final::Ing),
    ("liu", Initial::L, Final::Iu),
    ("lo", Initial::L, Final::O),
    ("long", Initial::L, Final::Ong),
    ("lou", Initial::L, Final::Ou),
    ("lu", Initial::L, Final::U),
    ("luan", Initial::L, Final::Uan),
    ("lun", Initial::L, Final::Un),
    ("luo", Initial::L, Final::Uo),
    ("lv", Initial::L, Final::V),
    ("lve", Initial::L, Final::Ve),
    // g
    ("ga", Initial::G, Final::A),
    ("gai", Initial::G, Final::Ai),
    ("gan", Initial::G, Final::An),
    ("gang", Initial::G, Final::Ang),
    ("gao", Initial::G, Final::Ao),
    ("ge", Initial::G, Final::E),
    ("gei", Initial::G, Final::Ei),
    ("gen", Initial::G, Final::En),
    ("geng", Initial::G, Final::Eng),
    ("gong", Initial::G, Final::Ong),
    ("gou", Initial::G, Final::Ou),
    ("gu", Initial::G, Final::U),
    ("gua", Initial::G, Final::Ua),
    ("guai", Initial::G, Final::Uai),
    ("guan", Initial::G, Final::Uan),
    ("guang", Initial::G, Final::Uang),
    ("gui", Initial::G, Final::Ui),
    ("gun", Initial::G, Final::Un),
    ("guo", Initial::G, Final::Uo),
    // k
    ("ka", Initial::K, Final::A),
    ("kai", Initial::K, Final::Ai),
    ("kan", Initial::K, Final::An),
    ("kang", Initial::K, Final::Ang),
    ("kao", Initial::K, Final::Ao),
    ("ke", Initial::K, Final::E),
    ("kei", Initial::K, Final::Ei),
    ("ken", Initial::K, Final::En),
    ("keng", Initial::K, Final::Eng),
    ("kong", Initial::K, Final::Ong),
    ("kou", Initial::K, Final::Ou),
    ("ku", Initial::K, Final::U),
    ("kua", Initial::K, Final::Ua),
    ("kuai", Initial::K, Final::Uai),
    ("kuan", Initial::K, Final::Uan),
    ("kuang", Initial::K, Final::Uang),
    ("kui", Initial::K, Final::Ui),
    ("kun", Initial::K, Final::Un),
    ("kuo", Initial::K, Final::Uo),
    // h
    ("ha", Initial::H, Final::A),
    ("hai", Initial::H, Final::Ai),
    ("han", Initial::H, Final::An),
    ("hang", Initial::H, Final::Ang),
    ("hao", Initial::H, Final::Ao),
    ("he", Initial::H, Final::E),
    ("hei", Initial::H, Final::Ei),
    ("hen", Initial::H, Final::En),
    ("heng", Initial::H, Final::Eng),
    ("hong", Initial::H, Final::Ong),
    ("hou", Initial::H, Final::Ou),
    ("hu", Initial::H, Final::U),
    ("hua", Initial::H, Final::Ua),
    ("huai", Initial::H, Final::Uai),
    ("huan", Initial::H, Final::Uan),
    ("huang", Initial::H, Final::Uang),
    ("hui", Initial::H, Final::Ui),
    ("hun", Initial::H, Final::Un),
    ("huo", Initial::H, Final::Uo),
    // j
    ("ji", Initial::J, Final::I),
    ("jia", Initial::J, Final::Ia),
    ("jian", Initial::J, Final::Ian),
    ("jiang", Initial::J, Final::Iang),
    ("jiao", Initial::J, Final::Iao),
    ("jie", Initial::J, Final::Ie),
    ("jin", Initial::J, Final::In),
    ("jing", Initial::J, Final::Ing),
    ("jiong", Initial::J, Final::Iong),
    ("jiu", Initial::J, Final::Iu),
    ("ju", Initial::J, Final::V),
    ("juan", Initial::J, Final::Van),
    ("jue", Initial::J, Final::Ve),
    ("jun", Initial::J, Final::Vn),
    // q
    ("qi", Initial::Q, Final::I),
    ("qia", Initial::Q, Final::Ia),
    ("qian", Initial::Q, Final::Ian),
    ("qiang", Initial::Q, Final::Iang),
    ("qiao", Initial::Q, Final::Iao),
    ("qie", Initial::Q, Final::Ie),
    ("qin", Initial::Q, Final::In),
    ("qing", Initial::Q, Final::Ing),
    ("qiong", Initial::Q, Final::Iong),
    ("qiu", Initial::Q, Final::Iu),
    ("qu", Initial::Q, Final::V),
    ("quan", Initial::Q, Final::Van),
    ("que", Initial::Q, Final::Ve),
    ("qun", Initial::Q, Final::Vn),
    // x
    ("xi", Initial::X, Final::I),
    ("xia", Initial::X, Final::Ia),
    ("xian", Initial::X, Final::Ian),
    ("xiang", Initial::X, Final::Iang),
    ("xiao", Initial::X, Final::Iao),
    ("xie", Initial::X, Final::Ie),
    ("xin", Initial::X, Final::In),
    ("xing", Initial::X, Final::Ing),
    ("xiong", Initial::X, Final::Iong),
    ("xiu", Initial::X, Final::Iu),
    ("xu", Initial::X, Final::V),
    ("xuan", Initial::X, Final::Van),
    ("xue", Initial::X, Final::Ve),
    ("xun", Initial::X, Final::Vn),
    // zh
    ("zha", Initial::Zh, Final::A),
    ("zhai", Initial::Zh, Final::Ai),
    ("zhan", Initial::Zh, Final::An),
    ("zhang", Initial::Zh, Final::Ang),
    ("zhao", Initial::Zh, Final::Ao),
    ("zhe", Initial::Zh, Final::E),
    ("zhei", Initial::Zh, Final::Ei),
    ("zhen", Initial::Zh, Final::En),
    ("zheng", Initial::Zh, Final::Eng),
    ("zhi", Initial::Zh, Final::I),
    ("zhong", Initial::Zh, Final::Ong),
    ("zhou", Initial::Zh, Final::Ou),
    ("zhu", Initial::Zh, Final::U),
    ("zhua", Initial::Zh, Final::Ua),
    ("zhuai", Initial::Zh, Final::Uai),
    ("zhuan", Initial::Zh, Final::Uan),
    ("zhuang", Initial::Zh, Final::Uang),
    ("zhui", Initial::Zh, Final::Ui),
    ("zhun", Initial::Zh, Final::Un),
    ("zhuo", Initial::Zh, Final::Uo),
    // ch
    ("cha", Initial::Ch, Final::A),
    ("chai", Initial::Ch, Final::Ai),
    ("chan", Initial::Ch, Final::An),
    ("chang", Initial::Ch, Final::Ang),
    ("chao", Initial::Ch, Final::Ao),
    ("che", Initial::Ch, Final::E),
    ("chen", Initial::Ch, Final::En),
    ("cheng", Initial::Ch, Final::Eng),
    ("chi", Initial::Ch, Final::I),
    ("chong", Initial::Ch, Final::Ong),
    ("chou", Initial::Ch, Final::Ou),
    ("chu", Initial::Ch, Final::U),
    ("chua", Initial::Ch, Final::Ua),
    ("chuai", Initial::Ch, Final::Uai),
    ("chuan", Initial::Ch, Final::Uan),
    ("chuang", Initial::Ch, Final::Uang),
    ("chui", Initial::Ch, Final::Ui),
    ("chun", Initial::Ch, Final::Un),
    ("chuo", Initial::Ch, Final::Uo),
    // sh
    ("sha", Initial::Sh, Final::A),
    ("shai", Initial::Sh, Final::Ai),
    ("shan", Initial::Sh, Final::An),
    ("shang", Initial::Sh, Final::Ang),
    ("shao", Initial::Sh, Final::Ao),
    ("she", Initial::Sh, Final::E),
    ("shei", Initial::Sh, Final::Ei),
    ("shen", Initial::Sh, Final::En),
    ("sheng", Initial::Sh, Final::Eng),
    ("shi", Initial::Sh, Final::I),
    ("shou", Initial::Sh, Final::Ou),
    ("shu", Initial::Sh, Final::U),
    ("shua", Initial::Sh, Final::Ua),
    ("shuai", Initial::Sh, Final::Uai),
    ("shuan", Initial::Sh, Final::Uan),
    ("shuang", Initial::Sh, Final::Uang),
    ("shui", Initial::Sh, Final::Ui),
    ("shun", Initial::Sh, Final::Un),
    ("shuo", Initial::Sh, Final::Uo),
    // r
    ("ran", Initial::R, Final::An),
    ("rang", Initial::R, Final::Ang),
    ("rao", Initial::R, Final::Ao),
    ("re", Initial::R, Final::E),
    ("ren", Initial::R, Final::En),
    ("reng", Initial::R, Final::Eng),
    ("ri", Initial::R, Final::I),
    ("rong", Initial::R, Final::Ong),
    ("rou", Initial::R, Final::Ou),
    ("ru", Initial::R, Final::U),
    ("rua", Initial::R, Final::Ua),
    ("ruan", Initial::R, Final::Uan),
    ("rui", Initial::R, Final::Ui),
    ("run", Initial::R, Final::Un),
    ("ruo", Initial::R, Final::Uo),
    // z
    ("za", Initial::Z, Final::A),
    ("zai", Initial::Z, Final::Ai),
    ("zan", Initial::Z, Final::An),
    ("zang", Initial::Z, Final::Ang),
    ("zao", Initial::Z, Final::Ao),
    ("ze", Initial::Z, Final::E),
    ("zei", Initial::Z, Final::Ei),
    ("zen", Initial::Z, Final::En),
    ("zeng", Initial::Z, Final::Eng),
    ("zi", Initial::Z, Final::I),
    ("zong", Initial::Z, Final::Ong),
    ("zou", Initial::Z, Final::Ou),
    ("zu", Initial::Z, Final::U),
    ("zuan", Initial::Z, Final::Uan),
    ("zui", Initial::Z, Final::Ui),
    ("zun", Initial::Z, Final::Un),
    ("zuo", Initial::Z, Final::Uo),
    // c
    ("ca", Initial::C, Final::A),
    ("cai", Initial::C, Final::Ai),
    ("can", Initial::C, Final::An),
    ("cang", Initial::C, Final::Ang),
    ("cao", Initial::C, Final::Ao),
    ("ce", Initial::C, Final::E),
    ("cen", Initial::C, Final::En),
    ("ceng", Initial::C, Final::Eng),
    ("ci", Initial::C, Final::I),
    ("cong", Initial::C, Final::Ong),
    ("cou", Initial::C, Final::Ou),
    ("cu", Initial::C, Final::U),
    ("cuan", Initial::C, Final::Uan),
    ("cui", Initial::C, Final::Ui),
    ("cun", Initial::C, Final::Un),
    ("cuo", Initial::C, Final::Uo),
    // s
    ("sa", Initial::S, Final::A),
    ("sai", Initial::S, Final::Ai),
    ("san", Initial::S, Final::An),
    ("sang", Initial::S, Final::Ang),
    ("sao", Initial::S, Final::Ao),
    ("se", Initial::S, Final::E),
    ("sen", Initial::S, Final::En),
    ("seng", Initial::S, Final::Eng),
    ("si", Initial::S, Final::I),
    ("song", Initial::S, Final::Ong),
    ("sou", Initial::S, Final::Ou),
    ("su", Initial::S, Final::U),
    ("suan", Initial::S, Final::Uan),
    ("sui", Initial::S, Final::Ui),
    ("sun", Initial::S, Final::Un),
    ("suo", Initial::S, Final::Uo),
    // y
    ("ya", Initial::Y, Final::A),
    ("yan", Initial::Y, Final::Ian),
    ("yang", Initial::Y, Final::Iang),
    ("yao", Initial::Y, Final::Iao),
    ("ye", Initial::Y, Final::Ie),
    ("yi", Initial::Y, Final::I),
    ("yin", Initial::Y, Final::In),
    ("ying", Initial::Y, Final::Ing),
    ("yo", Initial::Y, Final::O),
    ("yong", Initial::Y, Final::Iong),
    ("you", Initial::Y, Final::Iu),
    ("yu", Initial::Y, Final::V),
    ("yuan", Initial::Y, Final::Van),
    ("yue", Initial::Y, Final::Ve),
    ("yun", Initial::Y, Final::Vn),
    // w
    ("wa", Initial::W, Final::Ua),
    ("wai", Initial::W, Final::Uai),
    ("wan", Initial::W, Final::Uan),
    ("wang", Initial::W, Final::Uang),
    ("wei", Initial::W, Final::Ui),
    ("wen", Initial::W, Final::Un),
    ("weng", Initial::W, Final::Eng),
    ("wo", Initial::W, Final::Uo),
    ("wu", Initial::W, Final::U),
];

struct SyllableTables {
    infos: Vec<SyllableInfo>,
    by_text: HashMap<&'static str, SyllableId>,
}

fn tables() -> &'static SyllableTables {
    static TABLES: OnceLock<SyllableTables> = OnceLock::new();
    TABLES.get_or_init(|| {
        let mut infos = Vec::with_capacity(RAW_SYLLABLES.len() + 1);
        let mut by_text = HashMap::with_capacity(RAW_SYLLABLES.len() * 2);
        // Reserve index 0 for INVALID
        infos.push(SyllableInfo {
            id: SyllableId::INVALID,
            text: "",
            initial: Initial::Zero,
            final_part: Final::A,
            initial_letter: b'a',
        });
        for (idx, &(text, initial, final_part)) in RAW_SYLLABLES.iter().enumerate() {
            let id = SyllableId((idx + 1) as u16);
            let initial_letter = text.as_bytes()[0];
            infos.push(SyllableInfo {
                id,
                text,
                initial,
                final_part,
                initial_letter,
            });
            by_text.insert(text, id);
        }
        assert!(infos.len() < 512, "syllable table must fit in 512 slots");
        SyllableTables { infos, by_text }
    })
}

/// Syllable table without the reserved INVALID slot, i.e. index 0 holds [`SyllableId(1)`].
///
/// A `SyllableId` is 1-based, so it must never be used directly as an index into this slice
/// (`id 418` = `wu` would be one past the end); look ids up with [`syllable_info`] or
/// [`SyllableId::text`] instead.
pub fn all_syllables() -> &'static [SyllableInfo] {
    &tables().infos[1..]
}

#[inline]
pub fn syllable_info(id: SyllableId) -> Option<&'static SyllableInfo> {
    let idx = id.0 as usize;
    if idx == 0 {
        return None;
    }
    tables().infos.get(idx)
}

#[inline]
pub fn lookup_syllable(raw: &str) -> Option<SyllableId> {
    let tbl = tables();
    if let Some(&id) = tbl.by_text.get(raw) {
        return Some(id);
    }
    let norm = normalize_pinyin_token(raw);
    tbl.by_text.get(norm.as_str()).copied()
}

/// Stand-alone nasal syllables (`m`, `n`, `ng`, `hm`, `hng`).
///
/// They are real Mandarin syllables (嗯/呣/哼), but while typing they almost always stand for an
/// unfinished syllable (`gongn` -> `gong` + `nèng`), so the lattice still offers prefix completions
/// for them instead of treating the input as a typo.
#[inline]
pub fn is_nasal_syllable(text: &str) -> bool {
    matches!(text, "m" | "n" | "ng" | "hm" | "hng")
}

pub fn prefixes_of(prefix: &str) -> Vec<SyllableId> {
    if prefix.is_empty() {
        return Vec::new();
    }
    let norm = normalize_pinyin_token(prefix);
    all_syllables()
        .iter()
        .filter(|s| s.text.starts_with(norm.as_str()))
        .map(|s| s.id)
        .collect()
}

pub fn lookup_initial_final(initial: Initial, final_part: Final) -> Option<SyllableId> {
    all_syllables()
        .iter()
        .find(|s| s.initial == initial && s.final_part == final_part)
        .map(|s| s.id)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn syllable_table_sanity() {
        assert!(all_syllables().len() >= 400);
        assert!(all_syllables().len() < 511);
        assert_eq!(lookup_syllable("zhong").unwrap().text(), "zhong");
        assert_eq!(lookup_syllable("nüe").unwrap().text(), "nve");
        assert_eq!(lookup_syllable("lüe").unwrap().text(), "lve");
        assert_eq!(lookup_syllable("jv").unwrap().text(), "ju");
        assert_eq!(lookup_syllable("xiong").unwrap().text(), "xiong");
        assert_eq!(lookup_syllable("er").unwrap().text(), "er");
    }

    #[test]
    fn normalization_handles_uppercase_umlaut_and_whitespace() {
        assert_eq!(normalize_pinyin_token("  ZHONG "), "zhong");
        assert_eq!(normalize_pinyin_token("LüE"), "lve");
        assert_eq!(normalize_pinyin_token("NÜ"), "nv");
        assert_eq!(normalize_pinyin_token("Jv"), "ju");
        assert_eq!(normalize_pinyin_token("QüAn"), "quan");
    }

    #[test]
    fn zero_initial_syllables_lookup_cleanly() {
        for s in ["a", "o", "e", "er", "ai", "ei", "ao", "ou", "an", "en", "ang", "eng"] {
            let id = lookup_syllable(s).unwrap_or_else(|| panic!("missing zero-initial {s}"));
            assert_eq!(id.text(), s);
            assert_eq!(id.initial(), Initial::Zero);
        }
    }

    #[test]
    fn non_canonical_syllable_combinations_return_none() {
        for bad in ["", "fi", "fong", "tiang", "vu", "zuang", "ki", "gi", "xua", "biang", "zv"] {
            assert!(lookup_syllable(bad).is_none(), "{bad} unexpectedly matched");
        }
    }

    #[test]
    fn prefixes_of_filters_partial_syllables() {
        let zh = prefixes_of("zh");
        assert!(zh.iter().any(|s| s.text() == "zhong"));
        assert!(zh.iter().any(|s| s.text() == "zhang"));
        assert!(zh.iter().all(|s| s.text().starts_with("zh")));

        assert!(prefixes_of("xyz").is_empty());
    }

    #[test]
    fn lookup_initial_final_roundtrips_all_canonical_syllables() {
        for info in all_syllables() {
            if info.final_part == Final::Special {
                continue;
            }
            let found = lookup_initial_final(info.initial, info.final_part);
            assert_eq!(found, Some(info.id), "roundtrip failed for {}", info.text);
        }
    }

    #[test]
    fn is_nasal_syllable_identifies_front_and_back_nasals() {
        for nasal in ["m", "n", "ng", "hm", "hng"] {
            assert!(is_nasal_syllable(nasal), "{nasal} should be nasal interjection");
        }
        assert!(!is_nasal_syllable("ni"));
        assert!(!is_nasal_syllable("zhuo"));
    }
}

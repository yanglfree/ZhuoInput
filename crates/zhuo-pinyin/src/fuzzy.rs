use crate::syllable::{lookup_syllable, syllable_info, SyllableId};
use bitflags::bitflags;
use serde::{Deserialize, Serialize};

bitflags! {
    #[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, Default)]
    #[serde(transparent)]
    pub struct FuzzyFlags: u32 {
        const Z_ZH     = 1 << 0;
        const C_CH     = 1 << 1;
        const S_SH     = 1 << 2;
        const N_L      = 1 << 3;
        const F_H      = 1 << 4;
        const R_L      = 1 << 5;
        const K_G      = 1 << 6;
        const AN_ANG   = 1 << 7;
        const EN_ENG   = 1 << 8;
        const IN_ING   = 1 << 9;
        const IAN_IANG = 1 << 10;
        const UAN_UANG = 1 << 11;
    }
}

pub fn expand_syllable_with_fuzzy(syl: SyllableId, flags: FuzzyFlags) -> Vec<SyllableId> {
    if flags.is_empty() {
        return Vec::new();
    }
    let Some(info) = syllable_info(syl) else {
        return Vec::new();
    };
    let text = info.text;

    let mut initial_variants: Vec<String> = vec![text.to_string()];

    // Initial swaps
    let add_initial_swap = |variants: &mut Vec<String>, a: &str, b: &str| {
        let mut extra = Vec::new();
        for v in variants.iter() {
            if let Some(rest) = v.strip_prefix(a) {
                if a.len() == 1 && v.starts_with(b) {
                    continue;
                }
                extra.push(format!("{b}{rest}"));
            } else if let Some(rest) = v.strip_prefix(b) {
                extra.push(format!("{a}{rest}"));
            }
        }
        variants.extend(extra);
    };

    if flags.contains(FuzzyFlags::Z_ZH) {
        add_initial_swap(&mut initial_variants, "z", "zh");
    }
    if flags.contains(FuzzyFlags::C_CH) {
        add_initial_swap(&mut initial_variants, "c", "ch");
    }
    if flags.contains(FuzzyFlags::S_SH) {
        add_initial_swap(&mut initial_variants, "s", "sh");
    }
    if flags.contains(FuzzyFlags::N_L) {
        add_initial_swap(&mut initial_variants, "n", "l");
    }
    if flags.contains(FuzzyFlags::F_H) {
        add_initial_swap(&mut initial_variants, "f", "h");
    }
    if flags.contains(FuzzyFlags::R_L) {
        add_initial_swap(&mut initial_variants, "r", "l");
    }
    if flags.contains(FuzzyFlags::K_G) {
        add_initial_swap(&mut initial_variants, "k", "g");
    }

    // Final swaps
    let add_final_swap = |variants: &mut Vec<String>, a: &str, b: &str| {
        let mut extra = Vec::new();
        for v in variants.iter() {
            if let Some(stem) = v.strip_suffix(b) {
                extra.push(format!("{stem}{a}"));
            } else if let Some(stem) = v.strip_suffix(a) {
                extra.push(format!("{stem}{b}"));
            }
        }
        variants.extend(extra);
    };

    if flags.contains(FuzzyFlags::IAN_IANG) {
        add_final_swap(&mut initial_variants, "ian", "iang");
    }
    if flags.contains(FuzzyFlags::UAN_UANG) {
        add_final_swap(&mut initial_variants, "uan", "uang");
    }
    if flags.contains(FuzzyFlags::AN_ANG) {
        add_final_swap(&mut initial_variants, "an", "ang");
    }
    if flags.contains(FuzzyFlags::EN_ENG) {
        add_final_swap(&mut initial_variants, "en", "eng");
    }
    if flags.contains(FuzzyFlags::IN_ING) {
        add_final_swap(&mut initial_variants, "in", "ing");
    }

    let mut out = Vec::new();
    for cand in initial_variants {
        if let Some(id) = lookup_syllable(&cand) {
            if id != syl && !out.contains(&id) {
                out.push(id);
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fuzzy_z_zh_and_in_ing() {
        let zong = lookup_syllable("zong").unwrap();
        let res = expand_syllable_with_fuzzy(zong, FuzzyFlags::Z_ZH);
        assert!(res.contains(&lookup_syllable("zhong").unwrap()));

        let ping = lookup_syllable("ping").unwrap();
        let res2 = expand_syllable_with_fuzzy(ping, FuzzyFlags::IN_ING);
        assert!(res2.contains(&lookup_syllable("pin").unwrap()));
    }
}

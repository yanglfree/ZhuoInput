#[derive(Debug, Clone, Default)]
pub struct PunctuationState {
    pub double_quote_open: bool,
    pub single_quote_open: bool,
    pub last_char_was_ascii_digit: bool,
}

impl PunctuationState {
    pub fn reset(&mut self) {
        self.double_quote_open = false;
        self.single_quote_open = false;
        self.last_char_was_ascii_digit = false;
    }

    pub fn observe_committed(&mut self, committed: &str) {
        self.last_char_was_ascii_digit = committed
            .chars()
            .last()
            .is_some_and(|c| c.is_ascii_digit());
    }

    /// Map an ASCII punctuation key in Chinese punctuation mode.
    /// Returns `None` if it should fall through as ASCII (e.g. `.` or `:` right after a digit).
    pub fn map_chinese_punct(&mut self, ch: char, smart_numeric: bool) -> Option<&'static str> {
        if smart_numeric && self.last_char_was_ascii_digit && (ch == '.' || ch == ':') {
            self.last_char_was_ascii_digit = false;
            return None;
        }
        self.last_char_was_ascii_digit = false;

        let mapped = match ch {
            ',' => "，",
            '.' => "。",
            '?' => "？",
            '!' => "！",
            ':' => "：",
            ';' => "；",
            '(' => "（",
            ')' => "）",
            '[' => "【",
            ']' => "】",
            '<' => "《",
            '>' => "》",
            '\\' => "、",
            '^' => "……",
            '_' => "——",
            '~' => "～",
            '$' => "￥",
            '"' => {
                let q = if self.double_quote_open { "”" } else { "“" };
                self.double_quote_open = !self.double_quote_open;
                q
            }
            '\'' => {
                let q = if self.single_quote_open { "’" } else { "‘" };
                self.single_quote_open = !self.single_quote_open;
                q
            }
            _ => return None,
        };
        Some(mapped)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn smart_numeric_dot_and_paired_quotes() {
        let mut st = PunctuationState::default();
        st.observe_committed("3");
        assert_eq!(st.map_chinese_punct('.', true), None);
        st.observe_committed("14");
        assert_eq!(st.map_chinese_punct(':', true), None);

        st.observe_committed("好");
        assert_eq!(st.map_chinese_punct('.', true), Some("。"));
        assert_eq!(st.map_chinese_punct('"', true), Some("“"));
        assert_eq!(st.map_chinese_punct('"', true), Some("”"));
    }

    #[test]
    fn punctuation_alternates_single_quotes_independently_of_double() {
        let mut st = PunctuationState::default();
        assert_eq!(st.map_chinese_punct('\'', true), Some("‘"));
        assert_eq!(st.map_chinese_punct('"', true), Some("“"));
        assert_eq!(st.map_chinese_punct('\'', true), Some("’"));
        assert_eq!(st.map_chinese_punct('"', true), Some("”"));
    }

    #[test]
    fn punctuation_smart_numeric_disabled_maps_dot_and_colon_to_fullwidth() {
        let mut st = PunctuationState::default();
        st.observe_committed("3");
        assert_eq!(st.map_chinese_punct('.', false), Some("。"));
        st.observe_committed("14");
        assert_eq!(st.map_chinese_punct(':', false), Some("："));
    }

    #[test]
    fn punctuation_maps_standard_chinese_symbols() {
        let mut st = PunctuationState::default();
        let pairs = [
            (',', "，"),
            ('.', "。"),
            ('?', "？"),
            ('!', "！"),
            (':', "："),
            (';', "；"),
            ('(', "（"),
            (')', "）"),
            ('[', "【"),
            (']', "】"),
            ('<', "《"),
            ('>', "》"),
            ('\\', "、"),
            ('^', "……"),
            ('_', "——"),
            ('~', "～"),
            ('$', "￥"),
        ];
        for (ch, expected) in pairs {
            assert_eq!(st.map_chinese_punct(ch, true), Some(expected));
        }
        assert_eq!(st.map_chinese_punct(' ', true), None);
    }

    #[test]
    fn punctuation_reset_restores_opening_quotes_and_clears_digit_state() {
        let mut st = PunctuationState::default();
        assert_eq!(st.map_chinese_punct('"', true), Some("“"));
        st.observe_committed("9");
        st.reset();
        assert_eq!(st.map_chinese_punct('"', true), Some("“"));
        assert_eq!(st.map_chinese_punct('.', true), Some("。"));
    }
}

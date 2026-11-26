use crate::decoder::{Candidate, CandidateSource};

/// Evaluate Sogou-style `v` mode inputs (called when raw starts with `v` and len > 1).
pub fn evaluate_v_mode(raw: &str) -> Vec<Candidate> {
    let Some(body) = raw.strip_prefix('v').or_else(|| raw.strip_prefix('V')) else {
        return Vec::new();
    };
    if body.is_empty() {
        return Vec::new();
    }

    let mut out = Vec::new();

    // 1. Arithmetic expression evaluator
    if let Some(val) = eval_arithmetic(body) {
        let formatted = format_number(val);
        out.push(Candidate {
            text: formatted.clone(),
            comment: "计算结果".to_string(),
            consumed_bytes: raw.len(),
            syllables: Vec::new(),
            boundaries: Vec::new(),
            score: 10_000,
            source: CandidateSource::VMode,
            has_typo: false,
        });
        if body.chars().any(|c| "+-*/%^()".contains(c)) {
            out.push(Candidate {
                text: format!("{body}={formatted}"),
                comment: "算式".to_string(),
                consumed_bytes: raw.len(),
                syllables: Vec::new(),
                boundaries: Vec::new(),
                score: 9_800,
                source: CandidateSource::VMode,
                has_typo: false,
            });
        }
    }

    // 2. Numeric RMB uppercase & Chinese numerals
    if let Ok(num) = body.parse::<f64>() {
        if num.is_finite() && (0.0..1e12).contains(&num) {
            if let Some(rmb) = to_rmb_uppercase(num) {
                out.push(Candidate {
                    text: rmb,
                    comment: "大写金额".to_string(),
                    consumed_bytes: raw.len(),
                    syllables: Vec::new(),
                    boundaries: Vec::new(),
                    score: 9_600,
                    source: CandidateSource::VMode,
                    has_typo: false,
                });
            }
            if num.fract().abs() < 1e-9 && num <= 9999_9999.0 {
                out.push(Candidate {
                    text: int_to_chinese_lower(num.round() as u64),
                    comment: "中文数字".to_string(),
                    consumed_bytes: raw.len(),
                    syllables: Vec::new(),
                    boundaries: Vec::new(),
                    score: 9_400,
                    source: CandidateSource::VMode,
                    has_typo: false,
                });
            }
        }
    }

    // 3. Date helper: `v2026.11.25` or `v2026-11-25`
    if let Some((y, m, d)) = parse_date_literal(body) {
        out.push(Candidate {
            text: format!("{y}年{m}月{d}日"),
            comment: "日期".to_string(),
            consumed_bytes: raw.len(),
            syllables: Vec::new(),
            boundaries: Vec::new(),
            score: 9_500,
            source: CandidateSource::VMode,
            has_typo: false,
        });
    }

    // 4. Raw English / mixed passthrough (always available in v-mode)
    if !out.iter().any(|c| c.text == body) {
        out.push(Candidate {
            text: body.to_string(),
            comment: "英文直通".to_string(),
            consumed_bytes: raw.len(),
            syllables: Vec::new(),
            boundaries: Vec::new(),
            score: 9_000,
            source: CandidateSource::VMode,
            has_typo: false,
        });
    }

    out
}

fn format_number(val: f64) -> String {
    if (val - val.round()).abs() < 1e-9 && val.abs() < 1e15 {
        return format!("{}", val.round() as i64);
    }
    let s = format!("{val:.6}");
    s.trim_end_matches('0').trim_end_matches('.').to_string()
}

fn parse_date_literal(body: &str) -> Option<(u32, u32, u32)> {
    let sep = if body.contains('.') {
        '.'
    } else if body.contains('-') {
        '-'
    } else {
        return None;
    };
    let parts: Vec<&str> = body.split(sep).collect();
    if parts.len() != 3 {
        return None;
    }
    let y: u32 = parts[0].parse().ok()?;
    let m: u32 = parts[1].parse().ok()?;
    let d: u32 = parts[2].parse().ok()?;
    if (1900..=2200).contains(&y) && (1..=12).contains(&m) && (1..=31).contains(&d) {
        Some((y, m, d))
    } else {
        None
    }
}

fn to_rmb_uppercase(amount: f64) -> Option<String> {
    let cents = (amount * 100.0).round() as u64;
    if cents == 0 {
        return Some("零元整".to_string());
    }
    let yuan = cents / 100;
    let jiao = (cents / 10) % 10;
    let fen = cents % 10;

    const DIGITS: [&str; 10] = ["零", "壹", "贰", "叁", "肆", "伍", "陆", "柒", "捌", "玖"];
    let mut out = String::new();
    if yuan > 0 {
        out.push_str(&int_to_rmb(yuan));
        out.push('元');
    }
    if jiao == 0 && fen == 0 {
        out.push('整');
    } else {
        if jiao > 0 {
            out.push_str(DIGITS[jiao as usize]);
            out.push('角');
        } else if yuan > 0 {
            out.push('零');
        }
        if fen > 0 {
            out.push_str(DIGITS[fen as usize]);
            out.push('分');
        }
    }
    Some(out)
}

fn int_to_rmb(mut n: u64) -> String {
    if n == 0 {
        return "零".to_string();
    }
    const DIGITS: [&str; 10] = ["零", "壹", "贰", "叁", "肆", "伍", "陆", "柒", "捌", "玖"];
    const SMALL_UNITS: [&str; 4] = ["", "拾", "佰", "仟"];
    const BIG_UNITS: [&str; 3] = ["", "万", "亿"];

    let mut groups = Vec::new();
    while n > 0 {
        groups.push((n % 10000) as u32);
        n /= 10000;
    }

    let mut out = String::new();
    let mut need_zero = false;
    for (g_idx, &g) in groups.iter().enumerate().rev() {
        if g == 0 {
            need_zero = true;
            continue;
        }
        if need_zero || (g < 1000 && !out.is_empty()) {
            out.push('零');
        }
        need_zero = false;

        let d = [
            (g / 1000) % 10,
            (g / 100) % 10,
            (g / 10) % 10,
            g % 10,
        ];
        let mut inner_zero = false;
        let mut started = false;
        for pos in 0..4 {
            let val = d[pos];
            if val == 0 {
                if started {
                    inner_zero = true;
                }
            } else {
                if inner_zero {
                    out.push('零');
                    inner_zero = false;
                }
                out.push_str(DIGITS[val as usize]);
                out.push_str(SMALL_UNITS[3 - pos]);
                started = true;
            }
        }
        out.push_str(BIG_UNITS[g_idx]);
    }
    out
}

fn int_to_chinese_lower(n: u64) -> String {
    if n == 0 {
        return "零".to_string();
    }
    const DIGITS: [&str; 10] = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九"];
    const UNITS: [&str; 4] = ["", "十", "百", "千"];
    let mut out = String::new();
    let wan = n / 10000;
    let rem = n % 10000;
    let fmt_group = |g: u64| -> String {
        let mut s = String::new();
        let d = [(g / 1000) % 10, (g / 100) % 10, (g / 10) % 10, g % 10];
        let mut started = false;
        let mut z = false;
        for pos in 0..4 {
            if d[pos] == 0 {
                if started {
                    z = true;
                }
            } else {
                if z {
                    s.push('零');
                    z = false;
                }
                if !(pos == 2 && !started && d[pos] == 1) {
                    s.push_str(DIGITS[d[pos] as usize]);
                }
                s.push_str(UNITS[3 - pos]);
                started = true;
            }
        }
        s
    };
    if wan > 0 {
        out.push_str(&fmt_group(wan));
        out.push('万');
        if rem > 0 && rem < 1000 {
            out.push('零');
        }
    }
    if rem > 0 {
        out.push_str(&fmt_group(rem));
    }
    out
}

#[derive(Debug, Clone, PartialEq)]
enum Tok {
    Num(f64),
    Plus,
    Minus,
    Mul,
    Div,
    Mod,
    Pow,
    LParen,
    RParen,
}

fn eval_arithmetic(expr: &str) -> Option<f64> {
    let has_op = expr
        .chars()
        .any(|c| matches!(c, '+' | '-' | '*' | '/' | '%' | '^'));
    if !has_op {
        return None;
    }
    let tokens = tokenize(expr)?;
    let mut p = Parser { toks: &tokens, pos: 0 };
    let v = p.parse_expr()?;
    if p.pos != tokens.len() || !v.is_finite() {
        return None;
    }
    Some(v)
}

fn tokenize(expr: &str) -> Option<Vec<Tok>> {
    let bytes = expr.as_bytes();
    let mut i = 0;
    let mut toks = Vec::new();
    while i < bytes.len() {
        let ch = bytes[i] as char;
        if ch.is_ascii_whitespace() {
            i += 1;
            continue;
        }
        if ch.is_ascii_digit() || ch == '.' {
            let start = i;
            let mut dots = 0;
            while i < bytes.len() && (bytes[i].is_ascii_digit() || bytes[i] == b'.') {
                if bytes[i] == b'.' {
                    dots += 1;
                }
                i += 1;
            }
            if dots > 1 {
                return None;
            }
            let num: f64 = expr[start..i].parse().ok()?;
            toks.push(Tok::Num(num));
            continue;
        }
        if expr[i..].starts_with("pi") {
            toks.push(Tok::Num(std::f64::consts::PI));
            i += 2;
            continue;
        }
        let tok = match ch {
            '+' => Tok::Plus,
            '-' => Tok::Minus,
            '*' => Tok::Mul,
            '/' => Tok::Div,
            '%' => Tok::Mod,
            '^' => Tok::Pow,
            '(' => Tok::LParen,
            ')' => Tok::RParen,
            _ => return None,
        };
        toks.push(tok);
        i += 1;
    }
    Some(toks)
}

struct Parser<'a> {
    toks: &'a [Tok],
    pos: usize,
}

impl<'a> Parser<'a> {
    fn peek(&self) -> Option<&Tok> {
        self.toks.get(self.pos)
    }

    fn parse_expr(&mut self) -> Option<f64> {
        let mut lhs = self.parse_term()?;
        while let Some(t) = self.peek() {
            match t {
                Tok::Plus => {
                    self.pos += 1;
                    lhs += self.parse_term()?;
                }
                Tok::Minus => {
                    self.pos += 1;
                    lhs -= self.parse_term()?;
                }
                _ => break,
            }
        }
        Some(lhs)
    }

    fn parse_term(&mut self) -> Option<f64> {
        let mut lhs = self.parse_power()?;
        while let Some(t) = self.peek() {
            match t {
                Tok::Mul => {
                    self.pos += 1;
                    lhs *= self.parse_power()?;
                }
                Tok::Div => {
                    self.pos += 1;
                    let rhs = self.parse_power()?;
                    if rhs.abs() < 1e-15 {
                        return None;
                    }
                    lhs /= rhs;
                }
                Tok::Mod => {
                    self.pos += 1;
                    let rhs = self.parse_power()?;
                    if rhs.abs() < 1e-15 {
                        return None;
                    }
                    lhs %= rhs;
                }
                _ => break,
            }
        }
        Some(lhs)
    }

    fn parse_power(&mut self) -> Option<f64> {
        let base = self.parse_unary()?;
        if matches!(self.peek(), Some(Tok::Pow)) {
            self.pos += 1;
            let exp = self.parse_power()?;
            return Some(base.powf(exp));
        }
        Some(base)
    }

    fn parse_unary(&mut self) -> Option<f64> {
        match self.peek() {
            Some(Tok::Plus) => {
                self.pos += 1;
                self.parse_unary()
            }
            Some(Tok::Minus) => {
                self.pos += 1;
                Some(-self.parse_unary()?)
            }
            _ => self.parse_primary(),
        }
    }

    fn parse_primary(&mut self) -> Option<f64> {
        match self.peek()?.clone() {
            Tok::Num(n) => {
                self.pos += 1;
                Some(n)
            }
            Tok::LParen => {
                self.pos += 1;
                let v = self.parse_expr()?;
                if !matches!(self.peek(), Some(Tok::RParen)) {
                    return None;
                }
                self.pos += 1;
                Some(v)
            }
            _ => None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn v_mode_arithmetic_rmb_and_passthrough() {
        let calc = evaluate_v_mode("v(12+34)*5");
        assert_eq!(calc[0].text, "230");

        let rmb = evaluate_v_mode("v1234.56");
        assert!(rmb.iter().any(|c| c.text == "壹仟贰佰叁拾肆元伍角陆分"));

        let passthrough = evaluate_v_mode("vGitHub");
        assert_eq!(passthrough[0].text, "GitHub");
    }

    #[test]
    fn v_mode_operator_precedence_and_nested_parens() {
        let res = evaluate_v_mode("v2+3*(4+5)/3-1");
        assert_eq!(res[0].text, "10");
        assert_eq!(res[1].text, "2+3*(4+5)/3-1=10");
    }

    #[test]
    fn v_mode_division_by_zero_and_empty_fall_back_gracefully() {
        let div0 = evaluate_v_mode("v10/0");
        assert_eq!(div0[0].text, "10/0");
        assert!(evaluate_v_mode("v").is_empty());
        assert!(evaluate_v_mode("nihao").is_empty());
    }

    #[test]
    fn v_mode_numeric_overflow_is_safe() {
        let huge = evaluate_v_mode("v99999999999999999999*99999999999999999999");
        assert!(!huge.is_empty());
    }

    #[test]
    fn v_mode_rmb_zero_cents_jiao_and_chinese_lower() {
        let exact = evaluate_v_mode("v10000");
        assert!(exact.iter().any(|c| c.text == "壹万元整"));
        assert!(exact.iter().any(|c| c.text == "一万"));

        let jiao = evaluate_v_mode("v10.5");
        assert!(jiao.iter().any(|c| c.text == "壹拾元伍角"));
    }

    #[test]
    fn v_mode_date_dot_and_dash_formats_and_invalid_dates() {
        assert!(evaluate_v_mode("v2026.11.25")
            .iter()
            .any(|c| c.text == "2026年11月25日"));
        assert!(evaluate_v_mode("v2026-02-28")
            .iter()
            .any(|c| c.text == "2026年2月28日"));
        assert!(!evaluate_v_mode("v2026-13-40")
            .iter()
            .any(|c| c.comment == "日期"));
    }

    #[test]
    fn v_mode_uppercase_prefix_triggers_evaluation() {
        let res = evaluate_v_mode("V15*4");
        assert_eq!(res[0].text, "60");
    }
}

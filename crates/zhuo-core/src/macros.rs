use crate::decoder::{Candidate, CandidateSource};

#[derive(Debug, Clone, Copy)]
pub struct LocalDateTime {
    pub year: i32,
    pub month: u8,
    pub day: u8,
    pub weekday_sun0: u8,
    pub hour: u8,
    pub minute: u8,
    pub second: u8,
}

/// Convert Unix epoch milliseconds + timezone offset minutes into civil local date/time.
pub fn civil_from_timestamp(timestamp_ms: u64, tz_offset_minutes: i16) -> LocalDateTime {
    let total_secs = (timestamp_ms / 1000) as i64 + (tz_offset_minutes as i64) * 60;
    let days = total_secs.div_euclid(86_400);
    let secs_of_day = total_secs.rem_euclid(86_400);

    let hour = (secs_of_day / 3600) as u8;
    let minute = ((secs_of_day % 3600) / 60) as u8;
    let second = (secs_of_day % 60) as u8;

    // 1970-01-01 was Thursday (4 with Sunday=0)
    let weekday_sun0 = (days + 4).rem_euclid(7) as u8;

    // Howard Hinnant civil-from-days
    let z = days + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = (y + if m <= 2 { 1 } else { 0 }) as i32;

    LocalDateTime {
        year,
        month: m as u8,
        day: d as u8,
        weekday_sun0,
        hour,
        minute,
        second,
    }
}

pub fn dynamic_macro_candidates(
    raw: &str,
    timestamp_ms: u64,
    tz_offset_minutes: i16,
) -> Vec<Candidate> {
    if timestamp_ms == 0 {
        return Vec::new();
    }
    let dt = civil_from_timestamp(timestamp_ms, tz_offset_minutes);
    const WEEKDAYS: [&str; 7] = ["日", "一", "二", "三", "四", "五", "六"];
    let wd = WEEKDAYS[dt.weekday_sun0 as usize % 7];

    let items: Vec<(&str, String)> = match raw {
        "rq" => vec![
            (
                "日期",
                format!("{}年{}月{}日", dt.year, dt.month, dt.day),
            ),
            (
                "ISO",
                format!("{:04}-{:02}-{:02}", dt.year, dt.month, dt.day),
            ),
        ],
        "sj" => vec![
            ("时间", format!("{:02}:{:02}", dt.hour, dt.minute)),
            (
                "精确",
                format!("{:02}:{:02}:{:02}", dt.hour, dt.minute, dt.second),
            ),
        ],
        "xq" => vec![
            ("星期", format!("星期{wd}")),
            ("周", format!("周{wd}")),
        ],
        _ => return Vec::new(),
    };

    items
        .into_iter()
        .enumerate()
        .map(|(idx, (comment, text))| Candidate {
            text,
            comment: comment.to_string(),
            consumed_bytes: raw.len(),
            syllables: Vec::new(),
            boundaries: Vec::new(),
            score: 4000 - (idx as i32 * 50),
            source: CandidateSource::Macro,
            has_typo: false,
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn macro_civil_time_matches_known_epoch() {
        // 2026-11-25 14:30:00 +08:00 -> UTC 2026-11-25 06:30:00
        // Let's verify 2026-01-01 00:00:00 UTC = 1767225600s
        let dt = civil_from_timestamp(1_767_225_600_000, 480);
        assert_eq!(dt.year, 2026);
        assert_eq!(dt.month, 1);
        assert_eq!(dt.day, 1);
        assert_eq!(dt.hour, 8);
        assert_eq!(dt.weekday_sun0, 4); // Thursday
    }

    #[test]
    fn macro_positive_and_negative_timezone_crosses_date_boundary() {
        // 2026-01-01 00:00:00 UTC + 480 min (+08:00) -> 2026-01-01 08:00
        // 2026-01-01 00:00:00 UTC - 300 min (-05:00) -> 2025-12-31 19:00
        let west = civil_from_timestamp(1_767_225_600_000, -300);
        assert_eq!((west.year, west.month, west.day, west.hour), (2025, 12, 31, 19));

        // 2026-01-01 23:30:00 UTC + 480 min -> 2026-01-02 07:30
        let east = civil_from_timestamp(1_767_225_600_000 + 23 * 3_600_000 + 30 * 60_000, 480);
        assert_eq!((east.year, east.month, east.day, east.hour, east.minute), (2026, 1, 2, 7, 30));
    }

    #[test]
    fn macro_leap_year_feb_29_and_non_leap_year_march_1() {
        // 2024-02-29 12:00:00 UTC = 1709208000s
        let leap = civil_from_timestamp(1_709_208_000_000, 0);
        assert_eq!((leap.year, leap.month, leap.day), (2024, 2, 29));

        // 2025-03-01 00:00:00 UTC = 1740787200s
        let non_leap = civil_from_timestamp(1_740_787_200_000, 0);
        assert_eq!((non_leap.year, non_leap.month, non_leap.day), (2025, 3, 1));
    }

    #[test]
    fn macro_rq_sj_xq_generate_expected_formats() {
        let ts = 1_767_225_600_000; // 2026-01-01 08:00:00 +08:00 (Thu)
        let rq = dynamic_macro_candidates("rq", ts, 480);
        assert!(rq.iter().any(|c| c.text == "2026年1月1日"));
        assert!(rq.iter().any(|c| c.text == "2026-01-01"));

        let sj = dynamic_macro_candidates("sj", ts, 480);
        assert!(sj.iter().any(|c| c.text == "08:00"));

        let xq = dynamic_macro_candidates("xq", ts, 480);
        assert!(xq.iter().any(|c| c.text == "星期四"));
    }

    #[test]
    fn macro_non_matching_codes_return_empty() {
        assert!(dynamic_macro_candidates("nihao", 1_767_225_600_000, 480).is_empty());
        assert!(dynamic_macro_candidates("", 1_767_225_600_000, 480).is_empty());
    }
}

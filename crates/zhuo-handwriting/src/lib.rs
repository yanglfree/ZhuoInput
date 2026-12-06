pub mod builder;
pub mod features;
pub mod format;
pub mod recognizer;

pub use builder::{
    generate_ascii_and_punct_templates, parse_animcjk_jsonl, parse_makemeahanzi_jsonl,
    HandwritingBuilder, RawTemplateSource,
};
pub use features::{extract_features, Point, Stroke};
pub use format::{
    encode_zhand_bytes, write_zhand_file, HandwritingError, FLAG_ASCII, FLAG_DIGIT, FLAG_PUNCT,
    FLAG_SIMPLIFIED, FLAG_TRADITIONAL,
};
pub use recognizer::{HandwritingCandidate, HandwritingEngine, HandwritingModel, RecognizeOptions};

#[cfg(test)]
mod tests {
    use super::*;
    use crate::format::{encode_zhand_bytes, FLAG_SIMPLIFIED};

    const SEED_JSONL: &str = include_str!("../../../data/seed/handwriting_seed.jsonl");

    fn build_seed_engine() -> HandwritingEngine {
        let mut builder = HandwritingBuilder::new();
        builder.add_templates(parse_makemeahanzi_jsonl(SEED_JSONL));
        builder.add_templates(generate_ascii_and_punct_templates());
        builder.load_rime_8105("十\tshi\t50000\n你\tni\t50000\n中\tzhong\t50000\n");
        builder.load_bigrams_tsv("你\t好\t800\n你\t们\t650\n中\t国\t900\n");
        let bytes = encode_zhand_bytes(builder.build_encoded());
        HandwritingEngine::from_bytes(bytes).expect("valid seed zhand")
    }

    #[test]
    fn single_point_dot_never_panics_or_nans() {
        let feat = extract_features(&[vec![(100.0, 200.0)]]).expect("dot features");
        assert_eq!(feat.strokes.len(), 1);
        assert!(feat.grid.iter().any(|&v| v > 0));
    }

    #[test]
    fn seed_model_roundtrip_and_canonical_recognition() {
        let engine = build_seed_engine();
        assert!(engine.template_count() >= 50);

        // Recognize "十" (horizontal + vertical)
        let shi = vec![
            vec![(10.0, 52.0), (90.0, 47.0)],
            vec![(50.0, 10.0), (50.0, 90.0)],
        ];
        let cands = engine.recognize(&shi, RecognizeOptions::default());
        assert!(!cands.is_empty());
        assert_eq!(cands[0].text, "十");
        assert_eq!(cands[0].pinyin, "shi");

        // Out-of-order strokes (vertical first, horizontal second) should still find "十" in Top 3
        let shi_reversed = vec![shi[1].clone(), shi[0].clone()];
        let cands_rev = engine.recognize(&shi_reversed, RecognizeOptions::default());
        assert!(cands_rev.iter().take(3).any(|c| c.text == "十"));
    }

    #[test]
    fn recognizes_ascii_and_digits_and_associative_next() {
        let engine = build_seed_engine();
        let letter_a = vec![
            vec![(50.0, 14.0), (22.0, 86.0)],
            vec![(50.0, 14.0), (78.0, 86.0)],
            vec![(32.0, 58.0), (68.0, 58.0)],
        ];
        let cands = engine.recognize(&letter_a, RecognizeOptions::default());
        assert!(cands.iter().take(3).any(|c| c.text == "A"));

        let assocs = engine.predict_assoc('你', 5);
        assert!(assocs.contains(&"好"));
        assert!(assocs.contains(&"们"));
    }

    #[test]
    fn animcjk_orientation_assertion_with_ding() {
        let ding_json = r#"{"character":"丁","strokes":["M 100 200 L 900 200","M 500 200 L 500 900"],"medians":[[[145,646],[213,628],[798,707],[898,677]],[[476,647],[519,610],[516,95],[484,43],[369,111]]]}"#;
        let parsed = parse_animcjk_jsonl(ding_json, FLAG_SIMPLIFIED);
        assert_eq!(parsed.len(), 1);
        assert!(parsed[0].strokes[0][0].1 < 400.0);
        assert!(parsed[0].strokes[1][2].1 > 700.0);
    }

    #[test]
    fn connected_strokes_recognizes_cursive_hanzi() {
        let engine = build_seed_engine();
        // Write "工" (3 strokes: top bar, vertical, bottom bar) in 2 connected strokes (top+vertical connected, then bottom bar)
        let gong_cursive = vec![
            vec![(24.0, 22.0), (76.0, 22.0), (50.0, 22.0), (50.0, 80.0)],
            vec![(16.0, 80.0), (84.0, 80.0)],
        ];
        let cands = engine.recognize(&gong_cursive, RecognizeOptions::default());
        assert!(
            cands.iter().take(3).any(|c| c.text == "工"),
            "got {:?}",
            cands.iter().take(5).map(|c| &c.text).collect::<Vec<_>>()
        );
    }
}

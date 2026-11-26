use serde::Serialize;
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{Instant, SystemTime, UNIX_EPOCH};
use zhuo_core::{CandidateSource, EngineConfig, LatticeDecoder};
use zhuo_dict::{
    parse_bigrams, parse_rime_yaml, parse_s2t_chars, parse_s2t_phrases, parse_scel_bytes,
    parse_sogou_userdict_words, parse_tsv_entries, DictBuilder, SystemDict,
    UserLexicon, DEFAULT_MAX_CHARS, DEFAULT_MIN_CHARS,
};
use zhuo_pinyin::SyllableId;

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    if args.is_empty() {
        print_usage();
        std::process::exit(1);
    }

    match args[0].as_str() {
        "build-dict" => cmd_build_dict(&args[1..]),
        "import-scel" => cmd_import_scel(&args[1..]),
        "import-sogou-udict" => cmd_import_sogou_udict(&args[1..]),
        "query" => cmd_query(&args[1..]),
        "eval" => cmd_eval(&args[1..]),
        _ => {
            print_usage();
            std::process::exit(1);
        }
    }
}

fn print_usage() {
    eprintln!("Usage:");
    eprintln!("  zhuo-cli build-dict --out <system.zdict> [--rime <file> ...] [--tsv <file> ...] [--bigrams <file> ...] [--s2t-chars <file> ...] [--s2t-phrases <file> ...]");
    eprintln!("  zhuo-cli import-scel <input.scel> [--out-tsv <out.tsv>]");
    eprintln!("  zhuo-cli import-sogou-udict <input.bin> --dict <system.zdict> [--out-tsv <out.tsv>] [--user-lexicon <dir>] [--min-chars <n>] [--max-chars <n>] [--weight <n>]");
    eprintln!("  zhuo-cli query --dict <system.zdict> [--user-lexicon <dir>] <pinyin>");
    eprintln!("  zhuo-cli eval --dict <system.zdict> [--corpus <file> ...] [--json <out.json>] [--max-misses <n>] [--quiet-misses]");
}

fn cmd_build_dict(args: &[String]) {
    let mut out_path: Option<PathBuf> = None;
    let mut rime_files = Vec::new();
    let mut tsv_files = Vec::new();
    let mut bigram_files = Vec::new();
    let mut s2t_char_files = Vec::new();
    let mut s2t_phrase_files = Vec::new();

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--out" if i + 1 < args.len() => {
                out_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--rime" if i + 1 < args.len() => {
                rime_files.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--tsv" if i + 1 < args.len() => {
                tsv_files.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--bigrams" if i + 1 < args.len() => {
                bigram_files.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--s2t-chars" if i + 1 < args.len() => {
                s2t_char_files.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--s2t-phrases" if i + 1 < args.len() => {
                s2t_phrase_files.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            other => {
                eprintln!("Unknown argument: {other}");
                std::process::exit(1);
            }
        }
    }

    let out = out_path.expect("--out is required");
    let t0 = Instant::now();
    let mut builder = DictBuilder::new();

    for p in &rime_files {
        let text = fs::read_to_string(p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let entries = parse_rime_yaml(&text);
        println!("[build-dict] rime {} -> {} entries", p.display(), entries.len());
        builder.add_entries(entries);
    }

    for p in &tsv_files {
        let text = fs::read_to_string(p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let entries = parse_tsv_entries(&text);
        println!("[build-dict] tsv {} -> {} entries", p.display(), entries.len());
        builder.add_entries(entries);
    }

    for p in &bigram_files {
        let text = fs::read_to_string(p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let bis = parse_bigrams(&text);
        println!("[build-dict] bigrams {} -> {} pairs", p.display(), bis.len());
        builder.add_bigrams(bis);
    }

    for p in &s2t_char_files {
        let text = fs::read_to_string(p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let chars = parse_s2t_chars(&text);
        println!("[build-dict] s2t chars {} -> {} pairs", p.display(), chars.len());
        builder.add_s2t_chars(chars);
    }

    for p in &s2t_phrase_files {
        let text = fs::read_to_string(p).unwrap_or_else(|e| panic!("read {}: {e}", p.display()));
        let phrases = parse_s2t_phrases(&text);
        println!(
            "[build-dict] s2t phrases {} -> {} pairs",
            p.display(),
            phrases.len()
        );
        builder.add_s2t_phrases(phrases);
    }

    let dict = builder
        .write_to_file(&out)
        .unwrap_or_else(|e| panic!("write {}: {e}", out.display()));
    println!(
        "[build-dict] wrote {} entries, {} bigrams to {} in {:.2}s",
        dict.entry_count(),
        dict.bigram_count(),
        out.display(),
        t0.elapsed().as_secs_f64()
    );
}

fn cmd_import_scel(args: &[String]) {
    let mut input: Option<PathBuf> = None;
    let mut out_tsv: Option<PathBuf> = None;
    let mut user_dir: Option<PathBuf> = None;
    let mut i = 0;
    while i < args.len() {
        let flag = args[i].as_str();
        let next = args.get(i + 1);
        match (flag, next) {
            ("--out-tsv", Some(v)) => {
                out_tsv = Some(PathBuf::from(v));
                i += 2;
            }
            ("--user-lexicon", Some(v)) => {
                user_dir = Some(PathBuf::from(v));
                i += 2;
            }
            (f, _) if f.starts_with("--") => {
                eprintln!("{f} requires a value");
                std::process::exit(1);
            }
            (f, _) => {
                input = Some(PathBuf::from(f));
                i += 1;
            }
        }
    }

    let input = input.expect("import-scel requires <input.scel>");
    let bytes = fs::read(&input).expect("failed to read .scel");
    let imported = parse_scel_bytes(&bytes).expect("failed to parse .scel");
    println!(
        "Title: {} | Category: {} | Entries: {}",
        imported.title,
        imported.category,
        imported.entries.len()
    );

    if let Some(path) = out_tsv {
        let mut out = String::new();
        for e in &imported.entries {
            let py: Vec<&str> = e.syllables.iter().map(|s| s.text()).collect();
            out.push_str(&format!("{}\t{}\t{}\n", e.word, py.join(" "), e.weight as u64));
        }
        fs::write(&path, out).expect("failed to write tsv");
    }

    if let Some(dir) = user_dir {
        let rows: Vec<(String, Vec<SyllableId>, u32)> = imported
            .entries
            .iter()
            .map(|e| (e.word.clone(), e.syllables.clone(), e.weight.round() as u32))
            .collect();
        let mut lex = UserLexicon::open_or_create(&dir).expect("open user lexicon");
        let imported_count = lex.import_entries(&rows, now_ms());
        lex.compact().expect("compact user lexicon");
        println!(
            "[import-scel] imported {imported_count} entries into {}",
            dir.display()
        );
    }
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn cmd_import_sogou_udict(args: &[String]) {
    let mut input: Option<PathBuf> = None;
    let mut dict_path: Option<PathBuf> = None;
    let mut out_tsv: Option<PathBuf> = None;
    let mut user_dir: Option<PathBuf> = None;
    let mut min_chars = DEFAULT_MIN_CHARS;
    let mut max_chars = DEFAULT_MAX_CHARS;
    let mut weight: u32 = 10;

    let mut i = 0;
    while i < args.len() {
        let flag = args[i].as_str();
        let next = args.get(i + 1);
        match (flag, next) {
            ("--dict", Some(v)) => {
                dict_path = Some(PathBuf::from(v));
                i += 2;
            }
            ("--out-tsv", Some(v)) => {
                out_tsv = Some(PathBuf::from(v));
                i += 2;
            }
            ("--user-lexicon", Some(v)) => {
                user_dir = Some(PathBuf::from(v));
                i += 2;
            }
            ("--min-chars", Some(v)) => {
                min_chars = v.parse().expect("--min-chars expects an integer");
                i += 2;
            }
            ("--max-chars", Some(v)) => {
                max_chars = v.parse().expect("--max-chars expects an integer");
                i += 2;
            }
            ("--weight", Some(v)) => {
                weight = v.parse().expect("--weight expects an integer");
                i += 2;
            }
            (f, _) if f.starts_with("--") => {
                eprintln!("{f} requires a value");
                std::process::exit(1);
            }
            (f, _) => {
                input = Some(PathBuf::from(f));
                i += 1;
            }
        }
    }

    let input = input.expect("import-sogou-udict requires <input.bin>");
    let dict_path = dict_path.expect("--dict <system.zdict> is required");
    let bytes = fs::read(&input).expect("failed to read Sogou user dictionary");
    let parsed = parse_sogou_userdict_words(&bytes, min_chars, max_chars)
        .expect("failed to parse Sogou user dictionary");
    let system = SystemDict::open_mmap(&dict_path).expect("open system dict");

    let (resolved, exact_hits) = resolve_word_pinyin(&system, &parsed.words);
    let mut rows: Vec<(String, Vec<SyllableId>, u32)> = Vec::with_capacity(parsed.words.len());
    let mut skipped = 0usize;
    for (word, syls) in parsed.words.iter().zip(resolved) {
        match syls {
            Some(s) if s.len() == word.chars().count() => rows.push((word.clone(), s, weight)),
            _ => skipped += 1,
        }
    }

    println!(
        "[import-sogou-udict] {} | source matches: {} | unique words: {} | exact pinyin: {} | segmented pinyin: {} | skipped: {}",
        parsed_file_label(&input),
        parsed.raw_matches,
        parsed.words.len(),
        exact_hits,
        rows.len().saturating_sub(exact_hits),
        skipped
    );

    if let Some(path) = out_tsv {
        let mut tsv = String::from("# ZhuoInput Sogou user dictionary dump (word\tpinyin\tweight)\n");
        for (word, syls, w) in &rows {
            let py: Vec<&str> = syls.iter().map(|s| s.text()).collect();
            tsv.push_str(&format!("{word}\t{}\t{w}\n", py.join(" ")));
        }
        fs::write(&path, tsv).expect("failed to write tsv");
        println!("[import-sogou-udict] wrote TSV to {}", path.display());
    }

    if let Some(dir) = user_dir {
        let mut lex = UserLexicon::open_or_create(&dir).expect("open user lexicon");
        let imported = lex.import_entries(&rows, now_ms());
        lex.compact().expect("compact user lexicon");
        println!(
            "[import-sogou-udict] imported {imported} entries into {}",
            dir.display()
        );
    }
}

fn parsed_file_label(path: &Path) -> String {
    path.file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("dictionary")
        .to_string()
}

const MAX_SEGMENT_CHARS: usize = 4;

/// Re-derive canonical pinyin for `words` from the system dictionary.
///
/// Whole-word hits win. Otherwise the word is segmented by longest match against
/// system words of 2..=`MAX_SEGMENT_CHARS` characters, and single characters
/// fall back to their most frequent reading. Returns per-word syllables plus the
/// number of whole-word hits.
fn resolve_word_pinyin(
    system: &SystemDict,
    words: &[String],
) -> (Vec<Option<Vec<SyllableId>>>, usize) {
    let wanted: HashSet<&str> = words.iter().map(String::as_str).collect();

    let mut exact: HashMap<String, (i16, Vec<SyllableId>)> = HashMap::new();
    for entry_id in 0..system.entry_count() {
        let Some(entry) = system.get_entry(entry_id) else {
            continue;
        };
        if !wanted.contains(entry.word) {
            continue;
        }
        let better = exact
            .get(entry.word)
            .is_none_or(|(q8, _)| entry.unigram_q8 > *q8);
        if better {
            exact.insert(entry.word.to_string(), (entry.unigram_q8, entry.syllables()));
        }
    }

    let unresolved: Vec<&String> = words
        .iter()
        .filter(|w| !exact.contains_key(w.as_str()))
        .collect();
    let mut segments: HashSet<String> = HashSet::new();
    let mut needed_chars: HashSet<char> = HashSet::new();
    for word in &unresolved {
        let chars: Vec<char> = word.chars().collect();
        needed_chars.extend(chars.iter().copied());
        for start in 0..chars.len() {
            for take in 2..=MAX_SEGMENT_CHARS.min(chars.len() - start) {
                segments.insert(chars[start..start + take].iter().collect());
            }
        }
    }

    let mut seg_map: HashMap<String, (i16, Vec<SyllableId>)> = HashMap::new();
    let mut char_map: HashMap<char, (i16, Vec<SyllableId>)> = HashMap::new();
    for entry_id in 0..system.entry_count() {
        let Some(entry) = system.get_entry(entry_id) else {
            continue;
        };
        let mut chars = entry.word.chars();
        let (Some(c), None) = (chars.next(), chars.next()) else {
            if segments.contains(entry.word) {
                let better = seg_map
                    .get(entry.word)
                    .is_none_or(|(q8, _)| entry.unigram_q8 > *q8);
                if better {
                    seg_map.insert(entry.word.to_string(), (entry.unigram_q8, entry.syllables()));
                }
            }
            continue;
        };
        if needed_chars.contains(&c) {
            let better = char_map.get(&c).is_none_or(|(q8, _)| entry.unigram_q8 > *q8);
            if better {
                char_map.insert(c, (entry.unigram_q8, entry.syllables()));
            }
        }
    }

    let mut out = Vec::with_capacity(words.len());
    let mut exact_hits = 0usize;
    for word in words {
        if let Some((_, syls)) = exact.get(word) {
            exact_hits += 1;
            out.push(Some(syls.clone()));
            continue;
        }
        let chars: Vec<char> = word.chars().collect();
        let mut syls: Vec<SyllableId> = Vec::with_capacity(chars.len());
        let mut idx = 0usize;
        let mut ok = true;
        while idx < chars.len() {
            let remaining = chars.len() - idx;
            let mut matched = false;
            for take in (2..=MAX_SEGMENT_CHARS.min(remaining)).rev() {
                let key: String = chars[idx..idx + take].iter().collect();
                if let Some((_, s)) = seg_map.get(&key) {
                    if s.len() == take {
                        syls.extend_from_slice(s);
                        idx += take;
                        matched = true;
                        break;
                    }
                }
            }
            if matched {
                continue;
            }
            match char_map.get(&chars[idx]) {
                Some((_, s)) if s.len() == 1 => {
                    syls.push(s[0]);
                    idx += 1;
                }
                _ => {
                    ok = false;
                    break;
                }
            }
        }
        out.push(if ok && !syls.is_empty() { Some(syls) } else { None });
    }
    (out, exact_hits)
}

fn cmd_query(args: &[String]) {
    let mut dict_path: Option<PathBuf> = None;
    let mut user_dir: Option<PathBuf> = None;
    let mut query = None;
    let mut i = 0;
    while i < args.len() {
        if args[i] == "--dict" && i + 1 < args.len() {
            dict_path = Some(PathBuf::from(&args[i + 1]));
            i += 2;
        } else if args[i] == "--user-lexicon" && i + 1 < args.len() {
            user_dir = Some(PathBuf::from(&args[i + 1]));
            i += 2;
        } else {
            query = Some(args[i].clone());
            i += 1;
        }
    }
    let dict = SystemDict::open_mmap(dict_path.expect("--dict required")).expect("open dict");
    let user = match user_dir {
        Some(dir) => UserLexicon::open_or_create(dir).expect("open user lexicon"),
        None => UserLexicon::in_memory(),
    };
    let cfg = EngineConfig::default();
    let q = query.expect("pinyin required");
    let out = LatticeDecoder::decode(&q, None, &dict, &user, &cfg, 1_764_050_000_000, 480, false);
    for (idx, c) in out.candidates.iter().take(10).enumerate() {
        println!("{}. {} [{}]", idx + 1, c.text, c.comment);
    }
}

#[derive(Serialize)]
struct EvalMissRecord {
    pinyin: String,
    expected: String,
    got: String,
    rank: Option<usize>,
}

#[derive(Serialize)]
struct EvalCorpusReport {
    corpus: String,
    cases: usize,
    keystrokes: usize,
    top1_hits: usize,
    top3_hits: usize,
    top5_hits: usize,
    top1_pct: f64,
    top3_pct: f64,
    top5_pct: f64,
    p50_us: f64,
    p95_us: f64,
    p99_us: f64,
    english_interference_empty_pct: f64,
    english_interference_200_pct: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    misses: Option<Vec<EvalMissRecord>>,
}

#[derive(Serialize)]
struct EvalJsonOutput {
    system_entries: u32,
    system_bigrams: u32,
    latency_methodology: &'static str,
    corpora: Vec<EvalCorpusReport>,
}

const COMMON_200_ENGLISH_WORDS: [&str; 200] = [
    "he", "me", "an", "in", "on", "we", "do", "go", "no", "so",
    "to", "by", "my", "up", "as", "at", "is", "it", "of", "or",
    "be", "if", "man", "men", "pan", "pen", "pin", "fan", "sun", "win",
    "wan", "can", "dan", "han", "lan", "min", "ran", "ren", "san", "sen",
    "tan", "ten", "wen", "yan", "ban", "bin", "bun", "din", "don", "dun",
    "fun", "gan", "gen", "gin", "gun", "hen", "jin", "ken", "kin", "len",
    "lin", "lun", "nan", "non", "nun", "pun", "run", "sin", "son", "tin",
    "ton", "van", "zen", "zone", "window", "windows", "hello", "world", "github", "python",
    "rust", "swift", "linux", "macos", "docker", "server", "client", "config", "debug", "build",
    "release", "version", "update", "status", "error", "index", "cache", "token", "query", "table",
    "field", "value", "input", "output", "format", "string", "number", "array", "object", "struct",
    "module", "import", "export", "commit", "branch", "merge", "issue", "review", "report", "memory",
    "thread", "async", "await", "stream", "buffer", "socket", "packet", "header", "footer", "button",
    "dialog", "screen", "cursor", "layout", "render", "widget", "theme", "color", "image", "audio",
    "video", "search", "filter", "sorted", "random", "secure", "policy", "access", "admin", "login",
    "logout", "signup", "profile", "option", "select", "delete", "create", "remove", "rename", "backup",
    "restore", "verify", "launch", "reboot", "desktop", "mobile", "tablet", "laptop", "kernel", "driver",
    "engine", "plugin", "script", "binary", "static", "shared", "global", "public", "private", "helper",
    "worker", "logger", "metric", "budget", "target", "device", "record", "result", "detail", "summary",
    "manual", "notice", "folder", "upload", "domain", "studio", "vscode", "xcode", "chrome", "safari",
];

fn percentile(sorted: &[f64], pct: usize) -> f64 {
    if sorted.is_empty() {
        return 0.0;
    }
    let idx = ((sorted.len().saturating_sub(1)) * pct) / 100;
    sorted[idx]
}

fn load_eval_cases(path: &Path) -> Vec<(String, String)> {
    let text = fs::read_to_string(path).unwrap_or_else(|e| {
        if path == Path::new("data/seed/golden_sentences.tsv") {
            fs::read_to_string(
                Path::new(env!("CARGO_MANIFEST_DIR")).join("../../data/seed/golden_sentences.tsv"),
            )
            .expect("missing golden corpus")
        } else {
            panic!("failed to read corpus {}: {e}", path.display());
        }
    });
    let mut cases = Vec::new();
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if let Some((py, exp)) = trimmed.split_once('\t') {
            let py = py.trim();
            let exp = exp.trim();
            if !py.is_empty() && !exp.is_empty() {
                cases.push((py.to_string(), exp.to_string()));
            }
        }
    }
    cases
}

fn cmd_eval(args: &[String]) {
    let mut dict_path: Option<PathBuf> = None;
    let mut corpus_paths: Vec<PathBuf> = Vec::new();
    let mut json_out: Option<PathBuf> = None;
    let mut max_misses: usize = 15;
    let mut quiet_misses = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--dict" if i + 1 < args.len() => {
                dict_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--corpus" if i + 1 < args.len() => {
                corpus_paths.push(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--json" if i + 1 < args.len() => {
                json_out = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--max-misses" if i + 1 < args.len() => {
                max_misses = args[i + 1].parse().expect("--max-misses expects integer");
                i += 2;
            }
            "--quiet-misses" => {
                quiet_misses = true;
                i += 1;
            }
            other => {
                eprintln!("Unknown eval argument: {other}");
                std::process::exit(1);
            }
        }
    }

    if corpus_paths.is_empty() {
        corpus_paths.push(PathBuf::from("data/seed/golden_sentences.tsv"));
    }

    let dpath = dict_path.expect("--dict required");
    let dict = SystemDict::open_mmap(&dpath).expect("open dict");
    let empty_user = UserLexicon::in_memory();
    let mut eng200_user = UserLexicon::in_memory();
    for (idx, word) in COMMON_200_ENGLISH_WORDS.iter().enumerate() {
        eng200_user.record_english_commit(word, 1_764_040_000_000 + (idx as u64) * 100);
    }
    let cfg = EngineConfig::default();

    println!("=== ZhuoInput Dictionary & Decoder Evaluation ===");
    println!("SystemDict entries : {}", dict.entry_count());
    println!("SystemDict bigrams : {}", dict.bigram_count());
    println!("Latency method     : keystroke-progressive (per-prefix decode)");

    let mut reports = Vec::with_capacity(corpus_paths.len());
    for corpus_path in &corpus_paths {
        let cases = load_eval_cases(corpus_path);
        let total = cases.len().max(1);
        let mut top1 = 0usize;
        let mut top3 = 0usize;
        let mut top5 = 0usize;
        let mut eng_empty_hits = 0usize;
        let mut eng_200_hits = 0usize;
        let mut misses: Vec<EvalMissRecord> = Vec::new();

        for (py, exp) in &cases {
            let out = LatticeDecoder::decode(
                py,
                None,
                &dict,
                &empty_user,
                &cfg,
                1_764_050_000_000,
                480,
                false,
            );
            if out
                .candidates
                .first()
                .is_some_and(|c| c.source == CandidateSource::RawAscii)
            {
                eng_empty_hits += 1;
            }
            let pos = out.candidates.iter().position(|c| c.text == *exp);
            match pos {
                Some(0) => {
                    top1 += 1;
                    top3 += 1;
                    top5 += 1;
                }
                Some(p) if p < 3 => {
                    top3 += 1;
                    top5 += 1;
                }
                Some(p) if p < 5 => {
                    top5 += 1;
                }
                _ => {}
            }
            if pos != Some(0) && !quiet_misses {
                let got = out
                    .candidates
                    .first()
                    .map(|c| c.text.as_str())
                    .unwrap_or("<none>")
                    .to_string();
                misses.push(EvalMissRecord {
                    pinyin: py.clone(),
                    expected: exp.clone(),
                    got,
                    rank: pos.map(|p| p + 1),
                });
            }

            let out200 = LatticeDecoder::decode(
                py,
                None,
                &dict,
                &eng200_user,
                &cfg,
                1_764_050_000_000,
                480,
                false,
            );
            if out200
                .candidates
                .first()
                .is_some_and(|c| c.source == CandidateSource::RawAscii)
            {
                eng_200_hits += 1;
            }
        }

        // Warmup before keystroke-progressive latency timing
        for (py, _) in cases.iter().take(20) {
            for end in 1..=py.len() {
                if py.is_char_boundary(end) {
                    let _ = LatticeDecoder::decode(
                        &py[..end],
                        None,
                        &dict,
                        &empty_user,
                        &cfg,
                        1_764_050_000_000,
                        480,
                        false,
                    );
                }
            }
        }

        let mut samples_us = Vec::with_capacity(cases.len() * 24);
        for (py, _) in &cases {
            for end in 1..=py.len() {
                if !py.is_char_boundary(end) {
                    continue;
                }
                let prefix = &py[..end];
                let t0 = Instant::now();
                let _ = LatticeDecoder::decode(
                    prefix,
                    None,
                    &dict,
                    &empty_user,
                    &cfg,
                    1_764_050_000_000,
                    480,
                    false,
                );
                samples_us.push(t0.elapsed().as_nanos() as f64 / 1000.0);
            }
        }
        samples_us.sort_by(|a, b| a.partial_cmp(b).unwrap());
        let p50 = percentile(&samples_us, 50);
        let p95 = percentile(&samples_us, 95);
        let p99 = percentile(&samples_us, 99);

        let top1_pct = (top1 as f64 / total as f64) * 100.0;
        let top3_pct = (top3 as f64 / total as f64) * 100.0;
        let top5_pct = (top5 as f64 / total as f64) * 100.0;
        let eng_empty_pct = (eng_empty_hits as f64 / total as f64) * 100.0;
        let eng_200_pct = (eng_200_hits as f64 / total as f64) * 100.0;

        println!("\n--- Corpus: {} ---", corpus_path.display());
        println!("Cases              : {} (keystrokes: {})", cases.len(), samples_us.len());
        println!("Top-1 accuracy     : {top1}/{total} ({top1_pct:.2}%)");
        println!("Top-3 accuracy     : {top3}/{total} ({top3_pct:.2}%)");
        println!("Top-5 accuracy     : {top5}/{total} ({top5_pct:.2}%)");
        println!("Latency P50        : {p50:.1} us ({:.3} ms)", p50 / 1000.0);
        println!("Latency P95        : {p95:.1} us ({:.3} ms)", p95 / 1000.0);
        println!("Latency P99        : {p99:.1} us ({:.3} ms)", p99 / 1000.0);
        println!(
            "English interfer.  : empty={eng_empty_hits}/{total} ({eng_empty_pct:.2}%), 200-words={eng_200_hits}/{total} ({eng_200_pct:.2}%)"
        );

        if !quiet_misses && !misses.is_empty() && max_misses > 0 {
            println!("Misses (non-Top-1, {} total):", misses.len());
            for m in misses.iter().take(max_misses) {
                println!(
                    "  - {} => expected '{}', got '{}' (rank={:?})",
                    m.pinyin, m.expected, m.got, m.rank
                );
            }
        }

        reports.push(EvalCorpusReport {
            corpus: corpus_path.display().to_string(),
            cases: cases.len(),
            keystrokes: samples_us.len(),
            top1_hits: top1,
            top3_hits: top3,
            top5_hits: top5,
            top1_pct,
            top3_pct,
            top5_pct,
            p50_us: p50,
            p95_us: p95,
            p99_us: p99,
            english_interference_empty_pct: eng_empty_pct,
            english_interference_200_pct: eng_200_pct,
            misses: if quiet_misses { None } else { Some(misses) },
        });
    }

    if let Some(out_path) = json_out {
        if let Some(parent) = out_path.parent() {
            fs::create_dir_all(parent).expect("create json output parent dir");
        }
        let payload = EvalJsonOutput {
            system_entries: dict.entry_count(),
            system_bigrams: dict.bigram_count(),
            latency_methodology: "keystroke-progressive",
            corpora: reports,
        };
        let text = serde_json::to_string_pretty(&payload).expect("serialize eval json");
        fs::write(&out_path, text).expect("write eval json");
        println!("\n[eval] wrote JSON report to {}", out_path.display());
    }
}

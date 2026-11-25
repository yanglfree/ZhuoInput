use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Instant;
use zhuo_core::{EngineConfig, LatticeDecoder};
use zhuo_dict::{
    parse_bigrams, parse_rime_yaml, parse_s2t_chars, parse_s2t_phrases, parse_scel_bytes,
    parse_tsv_entries, DictBuilder, SystemDict, UserLexicon,
};

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    if args.is_empty() {
        print_usage();
        std::process::exit(1);
    }

    match args[0].as_str() {
        "build-dict" => cmd_build_dict(&args[1..]),
        "import-scel" => cmd_import_scel(&args[1..]),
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
    eprintln!("  zhuo-cli query --dict <system.zdict> <pinyin>");
    eprintln!("  zhuo-cli eval --dict <system.zdict> [--corpus <golden.tsv>]");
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
    if args.is_empty() {
        eprintln!("import-scel requires <input.scel>");
        std::process::exit(1);
    }
    let bytes = fs::read(&args[0]).expect("failed to read .scel");
    let imported = parse_scel_bytes(&bytes).expect("failed to parse .scel");
    println!(
        "Title: {} | Category: {} | Entries: {}",
        imported.title,
        imported.category,
        imported.entries.len()
    );
    if args.len() >= 3 && args[1] == "--out-tsv" {
        let mut out = String::new();
        for e in &imported.entries {
            let py: Vec<&str> = e.syllables.iter().map(|s| s.text()).collect();
            out.push_str(&format!("{}\t{}\t{}\n", e.word, py.join(" "), e.weight as u64));
        }
        fs::write(&args[2], out).expect("failed to write tsv");
    }
}

fn cmd_query(args: &[String]) {
    let mut dict_path: Option<PathBuf> = None;
    let mut query = None;
    let mut i = 0;
    while i < args.len() {
        if args[i] == "--dict" && i + 1 < args.len() {
            dict_path = Some(PathBuf::from(&args[i + 1]));
            i += 2;
        } else {
            query = Some(args[i].clone());
            i += 1;
        }
    }
    let dict = SystemDict::open_mmap(dict_path.expect("--dict required")).expect("open dict");
    let user = UserLexicon::in_memory();
    let cfg = EngineConfig::default();
    let q = query.expect("pinyin required");
    let out = LatticeDecoder::decode(&q, None, &dict, &user, &cfg, 1_764_050_000_000, 480, false);
    for (idx, c) in out.candidates.iter().take(10).enumerate() {
        println!("{}. {} [{}]", idx + 1, c.text, c.comment);
    }
}

fn cmd_eval(args: &[String]) {
    let mut dict_path: Option<PathBuf> = None;
    let mut corpus_path = PathBuf::from("data/seed/golden_sentences.tsv");
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--dict" if i + 1 < args.len() => {
                dict_path = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--corpus" if i + 1 < args.len() => {
                corpus_path = PathBuf::from(&args[i + 1]);
                i += 2;
            }
            _ => i += 1,
        }
    }

    let dpath = dict_path.expect("--dict required");
    let dict = SystemDict::open_mmap(&dpath).expect("open dict");
    let user = UserLexicon::in_memory();
    let cfg = EngineConfig::default();

    let corpus_text = fs::read_to_string(&corpus_path).unwrap_or_else(|_| {
        fs::read_to_string(Path::new(env!("CARGO_MANIFEST_DIR")).join("../../data/seed/golden_sentences.tsv"))
            .expect("missing golden corpus")
    });

    let mut cases = Vec::new();
    for line in corpus_text.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if let Some((py, exp)) = trimmed.split_once('\t') {
            cases.push((py.trim().to_string(), exp.trim().to_string()));
        }
    }

    let mut top1 = 0usize;
    let mut top3 = 0usize;
    let mut misses = Vec::new();

    for (py, exp) in &cases {
        let out = LatticeDecoder::decode(py, None, &dict, &user, &cfg, 1_764_050_000_000, 480, false);
        let pos = out.candidates.iter().position(|c| c.text == *exp);
        if pos == Some(0) {
            top1 += 1;
            top3 += 1;
        } else if pos.is_some_and(|p| p < 3) {
            top3 += 1;
        } else {
            let got = out.candidates.first().map(|c| c.text.as_str()).unwrap_or("<none>");
            misses.push(format!("{py} => expected '{exp}', got '{got}' (pos={pos:?})"));
        }
    }

    // Latency microbenchmark across 2,000 decodes of realistic inputs
    let bench_inputs = [
        "nihao",
        "jintiantianqizhenbucuo",
        "womenyiqixiedaima",
        "rengongzhinengdamoxing",
        "xian",
        "zhonghuarenmingongheguo",
        "sgsrf",
        "caozuoxitongjiagousheji",
    ];
    let mut samples_us = Vec::with_capacity(2000);
    for round in 0..250 {
        for inp in &bench_inputs {
            // simulate progressive keystrokes too
            let slice_len = (round % inp.len()) + 1;
            let s = &inp[..slice_len];
            let t0 = Instant::now();
            let _ = LatticeDecoder::decode(s, None, &dict, &user, &cfg, 1_764_050_000_000, 480, false);
            samples_us.push(t0.elapsed().as_nanos() as f64 / 1000.0);
        }
    }
    samples_us.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let p50 = samples_us[samples_us.len() / 2];
    let p99 = samples_us[(samples_us.len() * 99) / 100];

    let total = cases.len().max(1);
    let top1_pct = (top1 as f64 / total as f64) * 100.0;
    let top3_pct = (top3 as f64 / total as f64) * 100.0;

    println!("=== ZhuoInput Dictionary & Decoder Evaluation ===");
    println!("SystemDict entries : {}", dict.entry_count());
    println!("SystemDict bigrams : {}", dict.bigram_count());
    println!("Golden cases       : {}", cases.len());
    println!("Top-1 accuracy     : {top1}/{total} ({top1_pct:.2}%)");
    println!("Top-3 accuracy     : {top3}/{total} ({top3_pct:.2}%)");
    println!("Latency P50        : {p50:.1} us ({:.3} ms)", p50 / 1000.0);
    println!("Latency P99        : {p99:.1} us ({:.3} ms)", p99 / 1000.0);
    if !misses.is_empty() {
        println!("Misses ({}):", misses.len());
        for m in misses.iter().take(15) {
            println!("  - {m}");
        }
    }
}

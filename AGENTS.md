# AGENTS.md — ZhuoInput (卓输入法)

This file is the engineering source of truth for **ZhuoInput (`com.youdroid.inputmethod.zhuo`)**.

## 1. Product Positioning
ZhuoInput is a fast, local-first, cross-platform Chinese Pinyin Input Method Engine designed to replace bloated commercial IMEs (such as Sogou Input) while preserving and refining every core input workflow:
- Full Pinyin (with ambiguous DAG syllable splitting, `'` separator, `v/ü` normalization, super-abbreviation, trailing prefix completion).
- 5 Double Pinyin schemas (Xiaohe, Ziranma, Sogou, Microsoft, ZhinengABC) and 12 Fuzzy Pinyin pairs.
- Large mmap binary dictionary (`.zdict` v1, built from `rime-ice` + curated bigrams + OpenCC `STCharacters`/`STPhrases`).
- Beam-search Viterbi sentence decoder + progressive segment locking + WAL-journaled local user learning + Sogou `.scel` importer.
- `v`-mode (calculator, RMB uppercase, date formatting, ASCII passthrough), custom phrases, dynamic macros (`rq`/`sj`/`xq`), smart numeric punctuation (`3.14`, `14:30`).
- **Zero bloat**: no ads, no popups, no cloud telemetry, no login, no background daemon, no Accessibility permission. The opt-in WeChat-style screenshot (global `⌃⌥A`, configurable) asks for macOS Screen Recording only when the user first presses the hotkey; captures are processed locally and never uploaded.

## 2. Repository Map
- `crates/zhuo-pinyin`: Canonical Mandarin syllable table, normalization, Double Pinyin tables, Fuzzy Pinyin rules, character-offset DAG builder, and T9 9-key helper.
- `crates/zhuo-dict`: `.zdict` v1 binary format & mmap loader, Rime/TSV/Sogou `.scel` importers, OpenCC `s2t` converter, and crash-safe WAL `UserLexicon`.
- `crates/zhuo-core`: Beam Viterbi `LatticeDecoder`, `InputSession` state machine, `v`-mode, macros, smart punctuation, per-app rules, and keycode translators (macOS/Windows/HarmonyOS).
- `crates/zhuo-ffi`: Panic-safe C-ABI (`include/zhuo_ffi.h`, `include/module.modulemap`) with per-session scratch arena for zero-alloc keystroke hot paths.
- `crates/zhuo-cli`: Dictionary compiler (`build-dict`), `.scel` importer (`import-scel`), interactive query (`query`), and corpus + latency evaluator (`eval`).
- `platforms/macos`: Native Swift 6 `InputMethodKit` client (`ZhuoInput.app`), vibrancy `NSPanel` candidate bar, status HUD, SwiftUI Preferences window, WeChat-style screenshot overlay (selection / annotation / clipboard / PNG export / Carbon global hotkey), and `ZhuoInputTests`.
- `platforms/windows`: Synchronized Windows TSF (Text Services Framework) out-of-process broker + COM TIP C++20 scaffold & CMake build.
- `platforms/harmonyos`: Synchronized HarmonyOS NEXT Stage-model `@kit.IMEKit` (`InputMethodExtensionAbility`) + N-API C++ bridge + ArkTS 2-in-1 / touch keyboard scaffold.
- `data/seed`: Tracked seed lexicon, bigrams, OpenCC phrase disambiguations, default custom phrases, and golden evaluation corpus.
- `scripts`: Asset generation, upstream dictionary fetch/build, macOS build/test, and safe user-local installation.
- `docs`: PRD, core architecture, and per-platform design specs.

## 3. Build, Toolchain & Verification Rules
1. **Rust Toolchain**: Always use the workspace-pinned `rust-toolchain.toml` (`1.94.0`). Do NOT invoke unpinned `stable` if `stable` lacks `rustc` on this host.
2. **Rust Verification**:
   - `cargo test --workspace`
   - `cargo clippy --workspace --all-targets -- -D warnings`
   - `cargo run --release -p zhuo-cli -- eval --dict data/compiled/system.zdict`
3. **macOS Build & Safe Installation**:
   - `./scripts/build_macos.sh --test` (runs `cargo build --release -p zhuo-ffi`, generates `.xcodeproj` via `xcodegen`, runs `ZhuoInputTests`, builds Release `ZhuoInput.app`, verifies `plutil -lint` and `codesign --verify --deep --strict`).
   - `./scripts/install_macos.sh` installs ONLY to `~/Library/Input Methods/ZhuoInput.app` and registers via `TISRegisterInputSource`.
   - **CRITICAL SAFETY RULE**: NEVER modify, move, or delete `/Library/Input Methods/SogouInput.app`.
4. **HarmonyOS Build Rule**:
   - Always use `hvigorw assembleHap`. NEVER use `./hvigorw --mode module -p product=default assembleHap`.
   - HarmonyOS ArkTS code must conform strictly to `harmony-develop` and pass `harmony-review` with 0 P0 and 0 P1 issues.
5. **Cyclar Tracking**:
   - All product/requirement changes are tracked in Cyclar project `ZIME` (`卓输入法 (ZhuoInput)`).

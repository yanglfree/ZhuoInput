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
- `crates/zhuo-handwriting`: Offline mmap `.zhand` v1 Chinese/ASCII handwriting recognizer (directional histogram coarse filter + DTW / stroke-order-independent / cursive merging match) + associative next-word predictor.
- `crates/zhuo-core`: Beam Viterbi `LatticeDecoder`, `InputSession` state machine, `v`-mode, macros, smart punctuation, per-app rules, handwriting session routing, and keycode translators (macOS/Windows/HarmonyOS/Mobile).
- `crates/zhuo-ffi`: Panic-safe C-ABI (`include/zhuo_ffi.h`, `include/module.modulemap`) with per-session scratch arena for zero-alloc keystroke hot paths.
- `crates/zhuo-cli`: Dictionary compiler (`build-dict`), `.scel` importer (`import-scel`), interactive query (`query`), corpus + latency evaluator (`eval`), and handwriting model builder/evaluator (`build-handwriting`, `eval-handwriting`).
- `platforms/macos`: Native Swift 6 `InputMethodKit` client (`ZhuoInput.app`), vibrancy `NSPanel` candidate bar, status HUD, SwiftUI Preferences window, WeChat-style screenshot overlay (selection / annotation / clipboard / PNG export / Carbon global hotkey), and `ZhuoInputTests`.
- `platforms/windows`: Windows 10/11 two-process TSF client (`zhuo_tip64.dll`/`zhuo_tip32.dll`/`zhuo_tip_arm64.dll` stateless COM TIP + `ZhuoBroker.exe` AppContainer-safe Named Pipe host, Direct2D/DirectWrite candidate/HUD UI, 7-tab Preferences, WeChat-style screenshot, `ZhuoWinTests.exe`, `zhuo_win_host_tests`, and NSIS installer `ZhuoInput.nsi`).
- `platforms/harmonyos`: Synchronized HarmonyOS NEXT Stage-model `@kit.IMEKit` (`InputMethodExtensionAbility`) + N-API C++ bridge + ArkTS 26-key / T9 / handwriting keyboard.
- `platforms/flutter`: Cross-platform Flutter mobile host app (`dart:ffi` zero-copy bindings, 26-key Full/Shuangpin, 9-key T9 & Sogou-style handwriting pad, 4-tab settings/sandbox UI) + native iOS `ZhuoKeyboardExtension` (`UIInputViewController`, `RequestsOpenAccess = false`) + native Android `ZhuoInputMethodService` (JNI C++ bridge + Canvas keyboard/handwriting views).
- `data/seed`: Tracked seed lexicon, bigrams, OpenCC phrase disambiguations, default custom phrases, and golden evaluation corpus.
- `scripts`: Asset generation, upstream dictionary fetch/build, macOS build/test, and safe user-local installation.
- `run_release.sh` (+ `run_release` symlink): Root release runner modelled on ZhuoBrowser's — picks a device, builds the target shell, installs it, and enables/switches the IME (`macos` / `ohos` / `ios`); run `./run_release.sh --help`.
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
   - `./run_release.sh macos` is the one-command local run (build + install + register + switch input source); `--no-launch` stops at install.
   - **CRITICAL SAFETY RULE**: NEVER modify, move, or delete `/Library/Input Methods/SogouInput.app`.
4. **Windows Build & Verification**:
   - `./scripts/build_windows.sh --test` (runs `zhuo_win_host_tests` against `libzhuo_ffi.a` + `system.zdict`, cross-compiles `x64`/`x86`/`arm64` via `clang-cl` + `lld-link` + `xwin`, verifies PE machine/static-CRT/undecorated COM exports, and builds `ZhuoInputSetup-x64.exe` via `makensis`).
   - Native Windows: `.\scripts\build_windows.ps1 -RunTests -BuildInstaller` and `.\scripts\install_windows.ps1`.
5. **HarmonyOS Build Rule**:
   - Always use `hvigorw assembleHap`. NEVER use `./hvigorw --mode module -p product=default assembleHap`.
   - HarmonyOS ArkTS code must conform strictly to `harmony-develop` and pass `harmony-review` with 0 P0 and 0 P1 issues.
6. **Flutter Mobile Build & Verification**:
   - `./scripts/build_flutter.sh --test` (builds/stages FFI binaries & `.zdict` assets, configures iOS extension via `configure_ios_extension.rb`, runs `flutter analyze`, `dart format` check, `flutter test`, `flutter build ios --simulator --no-codesign`, and `flutter build apk --debug --target-platform=android-arm64,android-x64`).
   - Always use `Color.withOpacity(...)` instead of `Color.withValues(alpha: ...)`, and use `sim-use` CLI as the sole Simulator UI automation/screenshot tool.
7. **Cyclar Tracking**:
   - All product/requirement changes are tracked in Cyclar project `ZIME` (`卓输入法 (ZhuoInput)`).

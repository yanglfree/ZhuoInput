#include "ZhuoBrokerProtocol.h"
#include "ZhuoBrokerSessionManager.h"
#include "ZhuoCandidateLayout.h"
#include "ZhuoScreenshotCore.h"
#include "ZhuoTwoPhaseKeyCache.h"
#include "ZhuoUpdateCore.h"
#include "ZhuoWinConfig.h"

#include <cstdlib>
#include <filesystem>
#include <iostream>
#include <string>
#include <vector>

#ifdef ZHUO_WIN32_PLATFORM_TESTS
int RunWin32PlatformTests(const std::string& dict_path);
#endif

namespace {

int g_failures = 0;

#define CHECK(cond)                                                                         \
    do {                                                                                    \
        if (!(cond)) {                                                                      \
            std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " -> " << #cond << "\n"; \
            ++g_failures;                                                                   \
        }                                                                                   \
    } while (0)

#define CHECK_EQ(a, b)                                                                      \
    do {                                                                                    \
        const auto _va = (a);                                                               \
        const auto _vb = (b);                                                               \
        if (!(_va == _vb)) {                                                                \
            std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " -> " << #a << " == " << #b << "\n"; \
            ++g_failures;                                                                   \
        }                                                                                   \
    } while (0)

using namespace zhuo::win;

void TestUtf16AndIpcCodecRoundtripsAndBounds() {
    std::cout << "  [test] IPC codec roundtrips, UTF-16 surrogates & malformed bounds...\n";

    // UTF-8 <-> UTF-16 BMP + supplementary plane emoji
    const std::string mixed = "\xE4\xBB\x8A\xE5\xA4\xA9" "Abc" "\xF0\x9F\x98\x80";
    const std::u16string u16 = Utf8ToUtf16(mixed);
    CHECK_EQ(u16.size(), size_t(7)); // 2 CJK + 3 ASCII + 2 surrogate code units
    CHECK_EQ(Utf16ToUtf8(u16), mixed);

    // ProcessKey roundtrip
    ProcessKeyRequest pk;
    pk.session_id = 42;
    pk.kind = ZHUO_KEY_DOWN;
    pk.vk_code = 0x4E;
    pk.unicode = 'n';
    pk.modifiers = ZHUO_MOD_SHIFT;
    pk.timestamp_ms = 1764050000123ULL;
    pk.tz_offset_minutes = 480;
    pk.caret_rect = CaretRectDto{120, 240, 122, 260, true};
    auto pk_bytes = EncodeProcessKeyRequest(pk, 7);
    ProcessKeyRequest pk_out{};
    CHECK(DecodeProcessKeyRequest(pk_bytes.data(), pk_bytes.size(), pk_out));
    CHECK_EQ(pk_out.session_id, uint64_t(42));
    CHECK_EQ(pk_out.vk_code, uint32_t(0x4E));
    CHECK_EQ(pk_out.unicode, uint32_t('n'));
    CHECK_EQ(pk_out.modifiers, uint32_t(ZHUO_MOD_SHIFT));
    CHECK_EQ(pk_out.caret_rect.left, 120);
    CHECK(pk_out.caret_rect.valid);

    // KeyResult roundtrip
    KeyResultPayload res;
    res.consumed = true;
    res.has_commit = false;
    res.preedit_text = "ni'hao";
    res.preedit_caret_utf16 = 3;
    res.candidates = {{"\xE4\xBD\xA0\xE5\xA5\xBD", ""}, {"\xE4\xBD\xA0", "\xE7\xB3\xBB\xE7\xBB\x9F"}};
    res.highlighted_index = 0;
    res.page_index = 0;
    res.total_pages = 3;
    res.has_next_page = true;
    res.has_hud_badge = true;
    res.hud_badge = "\xE4\xB8\xAD";
    auto rep_bytes = EncodeKeyResultReply(BrokerMessageType::ProcessKey, res, 7);
    KeyResultPayload res_out{};
    CHECK(DecodeKeyResultReply(rep_bytes.data(), rep_bytes.size(), res_out));
    CHECK(res_out.consumed);
    CHECK_EQ(res_out.preedit_text, std::string("ni'hao"));
    CHECK_EQ(res_out.preedit_caret_utf16, uint32_t(3));
    CHECK_EQ(res_out.candidates.size(), size_t(2));
    CHECK_EQ(res_out.candidates[0].text, std::string("\xE4\xBD\xA0\xE5\xA5\xBD"));
    CHECK_EQ(res_out.hud_badge, std::string("\xE4\xB8\xAD"));

    // Malformed / truncated / bad-magic packets must return false without crashing
    CHECK(!DecodeKeyResultReply(rep_bytes.data(), 4, res_out));
    CHECK(!DecodeKeyResultReply(rep_bytes.data(), rep_bytes.size() - 3, res_out));
    auto bad_magic = rep_bytes;
    bad_magic[0] ^= 0xFF;
    CHECK(!DecodeKeyResultReply(bad_magic.data(), bad_magic.size(), res_out));
}

void TestTranslatorAndAntiStuckShiftTwoPhaseCache() {
    std::cout << "  [test] KeyTranslator & TwoPhaseKeyCache (anti-stuck-Shift)...\n";

    auto ev_shift = TranslateWin32KeyEvent(ZHUO_KEY_DOWN, ZHUO_VK_LSHIFT, 0, true, false, false, false, false, 1000, 480);
    CHECK_EQ(ev_shift.platform, uint8_t(ZHUO_PLATFORM_WINDOWS));
    CHECK_EQ(ev_shift.kind, uint8_t(ZHUO_FLAGS_CHANGED));
    CHECK_EQ(ev_shift.raw_keycode, ZHUO_VK_LSHIFT);

    TwoPhaseKeyCache cache;
    KeyResultPayload shift_res{};
    shift_res.consumed = true;
    shift_res.has_commit = true;
    shift_res.commit_text = "hello";
    shift_res.has_hud_badge = true;
    shift_res.hud_badge = "\xE8\x8B\xB1";

    // Shift MUST NEVER be eaten by OnTestKeyDown/OnTestKeyUp, even when toggling commits text!
    const auto d_shift = cache.EvaluateTestResult(ZHUO_KEY_UP, ZHUO_VK_LSHIFT, 0x2A, shift_res);
    CHECK(!d_shift.should_eat_test_key);
    CHECK(d_shift.has_side_effects);
    CHECK(!cache.ConsumeOnKey(ZHUO_KEY_UP, ZHUO_VK_LSHIFT, 0x2A).has_value());

    // Normal consumed letter IS eaten on TestKeyDown and consumed once on OnKeyDown
    KeyResultPayload letter_res{};
    letter_res.consumed = true;
    letter_res.preedit_text = "n";
    const auto d_letter = cache.EvaluateTestResult(ZHUO_KEY_DOWN, 'N', 0x31, letter_res);
    CHECK(d_letter.should_eat_test_key);
    auto popped = cache.ConsumeOnKey(ZHUO_KEY_DOWN, 'N', 0x31);
    CHECK(popped.has_value());
    CHECK_EQ(popped->preedit_text, std::string("n"));
    CHECK(!cache.ConsumeOnKey(ZHUO_KEY_DOWN, 'N', 0x31).has_value());
}

void TestConfigJsonAndCustomPhrases() {
    std::cout << "  [test] WinAppConfig JSON & custom_phrases.tsv roundtrip...\n";

    WinAppConfig cfg;
    cfg.pinyin_schema = "xiaohe";
    cfg.fuzzy_flags = 5;
    cfg.charset = "traditional";
    cfg.page_size = 9;
    cfg.arrow_keys_mode = "preedit_caret";
    cfg.candidate_orientation = CandidateOrientationPref::Vertical;
    cfg.candidate_theme = CandidateThemePref::InkDark;
    cfg.candidate_font_size = 18.0;
    cfg.show_status_bar = false;
    cfg.status_bar_x = 1280;
    cfg.status_bar_y = 920;
    cfg.auto_check_updates = false;
    cfg.update_manifest_url = "https://example.com/releases.json";
    cfg.screenshot_vk = 0x53;
    cfg.screenshot_modifiers = ZHUO_HOTKEY_MOD_CONTROL | ZHUO_HOTKEY_MOD_SHIFT;

    const std::string json = SerializeWinAppConfigJson(cfg);
    const WinAppConfig parsed = ParseWinAppConfigJson(json);
    CHECK_EQ(parsed.pinyin_schema, std::string("xiaohe"));
    CHECK_EQ(parsed.fuzzy_flags, uint32_t(5));
    CHECK_EQ(parsed.charset, std::string("traditional"));
    CHECK_EQ(parsed.page_size, 9);
    CHECK_EQ(parsed.arrow_keys_mode, std::string("preedit_caret"));
    CHECK_EQ(static_cast<int>(parsed.candidate_orientation), static_cast<int>(CandidateOrientationPref::Vertical));
    CHECK_EQ(static_cast<int>(parsed.candidate_theme), static_cast<int>(CandidateThemePref::InkDark));
    CHECK(!parsed.show_status_bar);
    CHECK_EQ(parsed.status_bar_x, 1280);
    CHECK_EQ(parsed.status_bar_y, 920);
    CHECK(!parsed.auto_check_updates);
    CHECK_EQ(parsed.update_manifest_url, std::string("https://example.com/releases.json"));
    CHECK_EQ(parsed.screenshot_vk, uint32_t(0x53));

    // Legacy partial JSON safely falls back to defaults
    const WinAppConfig legacy = ParseWinAppConfigJson("{\"pinyin_schema\":\"ziranma\"}");
    CHECK_EQ(legacy.pinyin_schema, std::string("ziranma"));
    CHECK_EQ(legacy.page_size, 7);
    CHECK(legacy.show_status_bar);
    CHECK_EQ(legacy.status_bar_x, -1);
    CHECK(legacy.auto_check_updates);
    CHECK(legacy.screenshot_enabled);

    const std::string tsv = SerializeCustomPhrasesTsv({{"yx", "a@b.com", 1}, {"dz", "Beijing", 2}});
    const auto phrases = ParseCustomPhrasesTsv(tsv);
    CHECK_EQ(phrases.size(), size_t(2));
    CHECK_EQ(phrases[0].code, std::string("yx"));
    CHECK_EQ(phrases[1].text, std::string("Beijing"));
}

void TestCandidateLayoutAndMultiMonitorClamping() {
    std::cout << "  [test] CandidateLayout hit-testing & multi-monitor edge clamping...\n";

    KeyResultPayload res;
    res.preedit_text = "ni'hao";
    res.preedit_caret_utf16 = 3;
    res.candidates = {
        {"\xE4\xBD\xA0\xE5\xA5\xBD", ""},
        {"\xE4\xBD\xA0", ""},
        {"\xE6\x8B\x9F\xE5\xA5\xBD", ""},
    };
    res.highlighted_index = 0;
    res.total_pages = 2;
    res.has_next_page = true;

    const auto layout = ComputeCandidateLayout(res, CandidateOrientationPref::Horizontal, 15.0f);
    CHECK(layout.width > 120.0f);
    CHECK(layout.height > 40.0f);
    CHECK_EQ(layout.items.size(), size_t(3));
    CHECK(layout.show_pager);

    const auto hit_cand1 = HitTestCandidateLayout(
        layout,
        layout.items[1].pill_rect.x + 2.0f,
        layout.items[1].pill_rect.y + 2.0f
    );
    CHECK_EQ(static_cast<int>(hit_cand1.type), static_cast<int>(LayoutHitType::Candidate));
    CHECK_EQ(hit_cand1.candidate_index, uint32_t(1));

    const auto hit_next = HitTestCandidateLayout(
        layout,
        layout.next_page_rect.x + 2.0f,
        layout.next_page_rect.y + 2.0f
    );
    CHECK_EQ(static_cast<int>(hit_next.type), static_cast<int>(LayoutHitType::NextPage));

    const PixelRect work{0, 0, 1920, 1040};
    const CaretRectDto near_br{1860, 1000, 1862, 1020, true};
    const PixelRect clamped = ClampPopupToWorkArea(400, 60, near_br, work, 1.5f);
    CHECK(clamped.right <= work.right);
    CHECK(clamped.bottom <= near_br.top); // Flipped above caret!

    const auto pal_dark = GetCandidatePalette(CandidateThemePref::SystemVibrancy, true);
    const auto pal_light = GetCandidatePalette(CandidateThemePref::SystemVibrancy, false);
    CHECK(pal_dark.background.r < 60 && pal_light.background.r > 200);
}

void TestScreenshotCoreModel() {
    std::cout << "  [test] ScreenshotCore selection, handles, annotations, undo & hotkey fallback...\n";

    const ScreenRectF bounds{0.0f, 0.0f, 1920.0f, 1080.0f};
    const ScreenRectF norm = ScreenshotSelection::Normalize({500.0f, 400.0f}, {200.0f, 100.0f});
    CHECK_EQ(norm.x, 200.0f);
    CHECK_EQ(norm.y, 100.0f);
    CHECK_EQ(norm.width, 300.0f);
    CHECK_EQ(norm.height, 300.0f);

    CHECK_EQ(static_cast<int>(ScreenshotSelection::HitTestHandle(norm, 200.0f, 100.0f)), static_cast<int>(SelectionHandle::TopLeft));
    CHECK_EQ(static_cast<int>(ScreenshotSelection::HitTestHandle(norm, 500.0f, 400.0f)), static_cast<int>(SelectionHandle::BottomRight));
    CHECK_EQ(static_cast<int>(ScreenshotSelection::HitTestHandle(norm, 350.0f, 250.0f)), static_cast<int>(SelectionHandle::Inside));

    const ScreenRectF resized = ScreenshotSelection::ResizeByHandle(norm, SelectionHandle::BottomRight, 40.0f, -50.0f, bounds);
    CHECK_EQ(resized.width, 340.0f);
    CHECK_EQ(resized.height, 250.0f);
    CHECK_EQ(ScreenshotSelection::FormatSizeLabel(resized), std::string("340 x 250"));

    ScreenshotDocument doc;
    doc.SetSelection(resized);
    doc.AddAnnotation(AnnotationItem{AnnotationTool::Rect});
    doc.AddAnnotation(AnnotationItem{AnnotationTool::Arrow});
    CHECK_EQ(doc.Annotations().size(), size_t(2));
    CHECK(doc.Undo());
    CHECK_EQ(doc.Annotations().size(), size_t(1));
    CHECK(doc.Undo());
    CHECK(!doc.CanUndo());

    std::string err;
    CHECK(!ValidateScreenshotHotkey({0x43, ZHUO_HOTKEY_MOD_CONTROL}, &err)); // single modifier rejected
    CHECK(!ValidateScreenshotHotkey({0x2E, ZHUO_HOTKEY_MOD_CONTROL | ZHUO_HOTKEY_MOD_ALT}, &err)); // Ctrl+Alt+Del rejected
    CHECK(ValidateScreenshotHotkey({0x41, ZHUO_HOTKEY_MOD_CONTROL | ZHUO_HOTKEY_MOD_ALT}, &err));
    CHECK_EQ(FormatScreenshotHotkey({0x41, ZHUO_HOTKEY_MOD_CONTROL | ZHUO_HOTKEY_MOD_ALT}), std::string("Ctrl+Alt+A"));
    CHECK(GetDefaultScreenshotHotkeyFallbacks().size() >= 4);
}

void TestFloatingStatusBarLayoutAndClamping() {
    std::cout << "  [test] FloatingStatusBar layout, hit-testing & screen edge clamping...\n";

    StatusBarVisualState st;
    st.is_chinese = true;
    st.is_traditional = false;
    st.is_chinese_punct = true;
    st.screenshot_enabled = true;
    const auto base = ComputeStatusBarLayout(st);
    CHECK_EQ(base.buttons.size(), size_t(6));
    CHECK(base.width > 160.0f);

    const auto& mode_btn = base.buttons[1];
    CHECK_EQ(static_cast<int>(mode_btn.id), static_cast<int>(StatusBarButtonId::InputMode));
    CHECK_EQ(
        static_cast<int>(HitTestStatusBarLayout(base, mode_btn.rect.x + 2.0f, mode_btn.rect.y + 2.0f)),
        static_cast<int>(StatusBarButtonId::InputMode)
    );

    st.show_update_pill = true;
    st.update_label = "\xE2\x86\x91 \xE5\x8D\x87\xE7\xBA\xA7 v0.3.0";
    const auto with_upd = ComputeStatusBarLayout(st);
    CHECK_EQ(with_upd.buttons.size(), size_t(7));
    CHECK(with_upd.width > base.width);
    const auto& upd_btn = with_upd.buttons.back();
    CHECK_EQ(
        static_cast<int>(HitTestStatusBarLayout(with_upd, upd_btn.rect.x + 4.0f, upd_btn.rect.y + 4.0f)),
        static_cast<int>(StatusBarButtonId::UpdateAction)
    );

    const PixelRect work{0, 0, 1920, 1040};
    const PixelRect def_pos = ClampStatusBarToWorkArea(240, 36, -1, -1, work, 1.0f);
    CHECK(def_pos.right < work.right && def_pos.right > 1800);
    CHECK(def_pos.bottom < work.bottom && def_pos.bottom > 980);

    const PixelRect clamped = ClampStatusBarToWorkArea(240, 36, 1850, 1020, work, 1.0f);
    CHECK(clamped.right <= work.right);
    CHECK(clamped.bottom <= work.bottom);
}

void TestUpdateCoreSemVerAndManifest() {
    std::cout << "  [test] ZhuoUpdateCore SemVer comparison, releases.json parsing & URL/SHA validation...\n";

    CHECK(IsRemoteVersionNewer("0.2.0", "0.2.1"));
    CHECK(IsRemoteVersionNewer("0.2.0", "v0.3.0"));
    CHECK(IsRemoteVersionNewer("0.3.0-beta.1", "0.3.0"));
    CHECK(!IsRemoteVersionNewer("0.2.0", "0.2.0"));
    CHECK(!IsRemoteVersionNewer("0.3.0", "0.2.9"));

    const std::string releases_json = R"JSON({
      "version": "0.3.0",
      "platforms": {
        "windows": {
          "primary": {
            "filename": "ZhuoInputSetup-0.3.0-x64.exe",
            "url": "./downloads/ZhuoInputSetup-0.3.0-x64.exe",
            "sizeBytes": 22000000,
            "sha256": "11D995E7449AD36B22073A3D56D3CBF7F7F323A618C3DE349C800C573457C611"
          },
          "secondary": {
            "filename": "ZhuoInputSetup-0.3.0-arm64.exe",
            "url": "./downloads/ZhuoInputSetup-0.3.0-arm64.exe",
            "sizeBytes": 21500000,
            "sha256": "7ceea63c65e2e2a73d63cd696c3d9209ed710ba69a51b81d64c9dd16029c13e6"
          }
        }
      }
    })JSON";

    UpdateManifestAsset x64_asset{};
    CHECK(ParseReleaseManifestJson(releases_json, "x64", "https://zhuoinput.youdroid.top/releases.json", x64_asset));
    CHECK_EQ(x64_asset.version, std::string("0.3.0"));
    CHECK_EQ(x64_asset.download_url, std::string("https://zhuoinput.youdroid.top/downloads/ZhuoInputSetup-0.3.0-x64.exe"));
    CHECK_EQ(x64_asset.sha256, std::string("11d995e7449ad36b22073a3d56d3cbf7f7f323a618c3de349c800c573457c611"));

    UpdateManifestAsset arm64_asset{};
    CHECK(ParseReleaseManifestJson(releases_json, "arm64", "https://ime.youdroid.top/releases.json", arm64_asset));
    CHECK_EQ(arm64_asset.download_url, std::string("https://ime.youdroid.top/downloads/ZhuoInputSetup-0.3.0-arm64.exe"));

    // Reject insecure remote http:// while allowing loopback testing URL
    const std::string bad_http = R"({"version":"0.3.0","url":"http://evil.example.com/setup.exe"})";
    UpdateManifestAsset dummy{};
    CHECK(!ParseReleaseManifestJson(bad_http, "x64", "", dummy));
    const std::string local_http = R"({"version":"0.3.0","url":"http://127.0.0.1:8080/setup.exe"})";
    CHECK(ParseReleaseManifestJson(local_http, "x64", "", dummy));

    UpdateStateSnapshot snap;
    snap.current_version = "0.2.0";
    snap.target_version = "0.3.0";
    snap.stage = UpdateStage::Available;
    CHECK(!FormatUpdateStatusBarPill(snap).empty());
    snap.stage = UpdateStage::ReadyToUpgrade;
    CHECK(!FormatUpdatePreferencesText(snap).empty());
    CHECK(!FormatUpdateButtonLabel(snap).empty());
}

void TestBrokerSessionManagerEndToEnd(const std::string& dict_path) {
    std::cout << "  [test] BrokerSessionManager E2E against real system.zdict...\n";

    const std::filesystem::path tmp_dir = std::filesystem::temp_directory_path() / "zhuo_win_broker_e2e_test";
    std::error_code ec;
    std::filesystem::remove_all(tmp_dir, ec);
    std::filesystem::create_directories(tmp_dir, ec);

    BrokerSessionManager mgr;
    CHECK(mgr.Initialize(dict_path, tmp_dir.string()));
    CHECK(mgr.IsInitialized());
    CHECK(mgr.GetStats().system_entries > 100000);

    std::vector<uint8_t> rep;
    UiEffects eff{};

    // 1) Open session for Notepad
    CHECK(mgr.HandleFrame(1001, "notepad.exe", EncodeOpenSessionRequest({1001, 0x1234, "notepad.exe"}, 1), rep, eff));
    OpenSessionReply orep{};
    CHECK(DecodeOpenSessionReply(rep.data(), rep.size(), orep));
    CHECK(orep.session_id != 0);
    CHECK_EQ(orep.input_mode, uint8_t(0)); // Chinese mode
    const uint64_t sid = orep.session_id;

    auto send_char = [&](char ch, uint32_t vk, uint32_t mods = 0) -> KeyResultPayload {
        ProcessKeyRequest pk{};
        pk.session_id = sid;
        pk.kind = ZHUO_KEY_DOWN;
        pk.vk_code = vk;
        pk.unicode = static_cast<uint32_t>(static_cast<unsigned char>(ch));
        pk.modifiers = mods;
        pk.timestamp_ms = 1764050000000ULL;
        pk.tz_offset_minutes = 480;
        pk.caret_rect = CaretRectDto{300, 400, 302, 420, true};
        CHECK(mgr.HandleFrame(1001, "notepad.exe", EncodeProcessKeyRequest(pk), rep, eff));
        KeyResultPayload out{};
        CHECK(DecodeKeyResultReply(rep.data(), rep.size(), out));
        return out;
    };

    // 2) Full Pinyin sentence: "jintiantianqizhenbucuo" -> "今天天气真不错"
    for (char ch : std::string("jintiantianqizhenbucuo")) {
        const auto r = send_char(ch, static_cast<uint32_t>(ch - 'a' + 'A'));
        CHECK(r.consumed);
    }
    CHECK(eff.update_candidate);
    CHECK(!eff.candidate_result.candidates.empty());
    CHECK_EQ(eff.candidate_result.candidates[0].text, std::string("\xE4\xBB\x8A\xE5\xA4\xA9\xE5\xA4\xA9\xE6\xB0\x94\xE7\x9C\x9F\xE4\xB8\x8D\xE9\x94\x99"));
    const auto committed = send_char(' ', 0x20);
    CHECK(committed.has_commit);
    CHECK_EQ(committed.commit_text, std::string("\xE4\xBB\x8A\xE5\xA4\xA9\xE5\xA4\xA9\xE6\xB0\x94\xE7\x9C\x9F\xE4\xB8\x8D\xE9\x94\x99"));
    CHECK(eff.hide_candidate);

    // 3) Ambiguous xi'an -> 西安
    for (char ch : std::string("xi'an")) {
        const uint32_t vk = (ch == '\'') ? 0xDE : static_cast<uint32_t>(ch - 'a' + 'A');
        send_char(ch, vk);
    }
    const auto xian_commit = send_char(' ', 0x20);
    CHECK_EQ(xian_commit.commit_text, std::string("\xE8\xA5\xBF\xE5\xAE\x89"));

    // 4) v-mode calculation: v(12+34)*5 -> 230
    for (char ch : std::string("v(12+34)*5")) {
        send_char(ch, 0);
    }
    const auto v_commit = send_char(' ', 0x20);
    CHECK_EQ(v_commit.commit_text, std::string("230"));

    // 5) Mouse candidate click triggers async pull queue + callback HWND notification
    send_char('n', 'N');
    send_char('i', 'I');
    CHECK(mgr.OnCandidateClicked(0, eff));
    CHECK_EQ(eff.notify_hwnd, uint64_t(0x1234));
    CHECK(mgr.HandleFrame(1001, "notepad.exe", EncodePullPendingRequest({sid}), rep, eff));
    PullPendingReply pull_rep{};
    CHECK(DecodePullPendingReply(rep.data(), rep.size(), pull_rep));
    CHECK(pull_rep.has_result);
    CHECK(pull_rep.result.has_commit);
    CHECK_EQ(pull_rep.result.commit_text, std::string("\xE4\xBD\xA0"));

    // 6) Ctrl+Shift+F (unicode 0x06) toggles Traditional Chinese ("toufa" -> "頭髮")
    const auto trad = send_char('\x06', 'F', ZHUO_MOD_CONTROL | ZHUO_MOD_SHIFT);
    CHECK_EQ(trad.charset_mode, uint8_t(1));
    for (char ch : std::string("toufa")) {
        send_char(ch, static_cast<uint32_t>(ch - 'a' + 'A'));
    }
    const auto toufa_commit = send_char(' ', 0x20);
    CHECK_EQ(toufa_commit.commit_text, std::string("\xE9\xA0\xAD\xE9\xAB\xAE"));
    send_char('\x06', 'F', ZHUO_MOD_CONTROL | ZHUO_MOD_SHIFT); // restore Simplified

    // 7) Xiaohe Shuangpin ("vsgo" -> "中国")
    auto cfg = mgr.GetConfig();
    cfg.pinyin_schema = "xiaohe";
    CHECK(mgr.UpdateConfigAndSync(cfg));
    for (char ch : std::string("vsgo")) {
        send_char(ch, static_cast<uint32_t>(ch - 'a' + 'A'));
    }
    const auto xiaohe_commit = send_char(' ', 0x20);
    CHECK_EQ(xiaohe_commit.commit_text, std::string("\xE4\xB8\xAD\xE5\x9B\xBD"));
    cfg.pinyin_schema = "full_pinyin";
    CHECK(mgr.UpdateConfigAndSync(cfg));

    // 8) Per-app English rule: WindowsTerminal.exe activates in Ascii mode
    CHECK(mgr.HandleFrame(2002, "C:\\Windows\\System32\\WindowsTerminal.exe", EncodeOpenSessionRequest({2002, 0x5678, ""}, 2), rep, eff));
    OpenSessionReply term_orep{};
    CHECK(DecodeOpenSessionReply(rep.data(), rep.size(), term_orep));
    CHECK_EQ(term_orep.input_mode, uint8_t(1));
    CHECK(mgr.IsImeSelected());
    CHECK(eff.refresh_status_bar);

    // 9) Alt+Tab DeactivateSession keeps IsImeSelected() == true; CloseSession clears when last session closes
    CHECK(mgr.HandleFrame(2002, "WindowsTerminal.exe", EncodeDeactivateSessionRequest({term_orep.session_id}), rep, eff));
    CHECK(mgr.IsImeSelected());
    CHECK(mgr.HandleFrame(2002, "WindowsTerminal.exe", EncodeCloseSessionRequest({term_orep.session_id}), rep, eff));
    CHECK(mgr.IsImeSelected()); // sid (1001) still open
    CHECK(mgr.HandleFrame(1001, "notepad.exe", EncodeCloseSessionRequest({sid}), rep, eff));
    CHECK(!mgr.IsImeSelected());
    CHECK(eff.refresh_status_bar);

    // 10) PID disconnect cleanup
    mgr.RemoveSessionsForPid(2002, eff);
    mgr.Shutdown();
    std::filesystem::remove_all(tmp_dir, ec);
}

} // namespace

int main(int argc, char** argv) {
    std::string dict_path;
    for (int i = 1; i < argc; ++i) {
        if (std::string(argv[i]) == "--dict" && i + 1 < argc) {
            dict_path = argv[++i];
        }
    }
    if (dict_path.empty()) {
        if (const char* env_dict = std::getenv("ZHUO_SYSTEM_DICT")) {
            dict_path = env_dict;
        }
    }
    if (dict_path.empty()) {
        std::vector<std::string> candidates = {
            "data/compiled/system.zdict",
            "../../data/compiled/system.zdict",
            "../../../data/compiled/system.zdict",
        };
        for (const auto& c : candidates) {
            if (std::filesystem::exists(c)) {
                dict_path = c;
                break;
            }
        }
    }

    std::cout << "[zhuo-win-tests] Running Windows core & broker suite...\n";
    TestUtf16AndIpcCodecRoundtripsAndBounds();
    TestTranslatorAndAntiStuckShiftTwoPhaseCache();
    TestConfigJsonAndCustomPhrases();
    TestCandidateLayoutAndMultiMonitorClamping();
    TestScreenshotCoreModel();
    TestFloatingStatusBarLayoutAndClamping();
    TestUpdateCoreSemVerAndManifest();

    if (dict_path.empty() || !std::filesystem::exists(dict_path)) {
        std::cerr << "[FAIL] system.zdict not found (pass --dict <path> or ZHUO_SYSTEM_DICT)\n";
        return 1;
    }
    TestBrokerSessionManagerEndToEnd(dict_path);

#ifdef ZHUO_WIN32_PLATFORM_TESTS
    g_failures += RunWin32PlatformTests(dict_path);
#endif

    if (g_failures == 0) {
        std::cout << "[zhuo-win-tests] ALL TESTS PASSED\n";
        return 0;
    }
    std::cerr << "[zhuo-win-tests] FAILED (" << g_failures << " assertions failed)\n";
    return 1;
}

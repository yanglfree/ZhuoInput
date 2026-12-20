#pragma once

#include "ZhuoBrokerSessionManager.h"
#include "ZhuoScreenshotCore.h"
#include "ZhuoUpdateCore.h"
#include "ZhuoWinConfig.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <d2d1.h>
#include <dwrite.h>

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace zhuo::win {

enum class PrefTab : int {
    General = 0,
    Pinyin = 1,
    Smart = 2,
    Lexicon = 3,
    Phrases = 4,
    Appearance = 5,
    Screenshot = 6,
};

struct ScreenshotStatusInfo {
    std::string effective_hotkey;
    std::string warning;
};

struct PrefCardBox {
    int x = 0;
    int y = 0;
    int w = 0;
    int h = 0;
    std::wstring title;
};

class PreferencesWindow {
public:
    struct Callbacks {
        std::function<void(const WinAppConfig&)> on_config_changed;
        std::function<void()> on_begin_screenshot;
        std::function<ScreenshotStatusInfo()> query_screenshot_status;
        std::function<void()> on_check_updates;
        std::function<void()> on_start_upgrade;
        std::function<UpdateStateSnapshot()> query_update_state;
    };

    PreferencesWindow() = default;
    ~PreferencesWindow();

    PreferencesWindow(const PreferencesWindow&) = delete;
    PreferencesWindow& operator=(const PreferencesWindow&) = delete;

    bool Create(HINSTANCE hInstance, BrokerSessionManager* manager, Callbacks callbacks);
    void Destroy();
    void Show(PrefTab initial_tab = PrefTab::General);
    void ShowImportDialog();
    void RefreshStatsAndStatus();
    void RefreshUpdateUi(const UpdateStateSnapshot& snap);
    HWND Hwnd() const { return hwnd_; }

private:
    void BuildControls();
    void SwitchTab(PrefTab tab);
    void LoadFromManager();
    void SaveToManager();
    void SyncAutoStartRegistry(bool enabled);
    bool QueryAutoStartRegistry() const;
    void ImportLexiconFromPathDialog();
    void ExportUserTsvDialog();
    void RepaintPreview();
    void AddAsciiDefaultApp();
    void AddCustomPhrase();
    void UpdateThemeResources();

    void PaintSidebarItem(const DRAWITEMSTRUCT* dis);
    void PaintCardPage(HWND page_hwnd, int tab_idx);
    void PaintOwnerListItem(const DRAWITEMSTRUCT* dis, bool is_phrases);
    void PaintOwnerButton(const DRAWITEMSTRUCT* dis);
    void PaintHotkeyRecorder(HWND hwnd);

    static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);
    static LRESULT CALLBACK PageWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);
    static LRESULT CALLBACK PreviewWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);
    static LRESULT CALLBACK HotkeyRecorderProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);
    LRESULT HandleMessage(UINT msg, WPARAM wParam, LPARAM lParam);

    HINSTANCE hinstance_ = nullptr;
    BrokerSessionManager* manager_ = nullptr;
    Callbacks callbacks_{};
    HWND hwnd_ = nullptr;
    HFONT ui_font_ = nullptr;
    HFONT small_font_ = nullptr;
    HFONT title_font_ = nullptr;
    HFONT mono_font_ = nullptr;
    bool dark_mode_ = false;
    bool shutting_down_ = false;
    bool loading_ui_ = false;
    float dpi_scale_ = 1.0f;

    HBRUSH canvas_brush_ = nullptr;
    HBRUSH sidebar_brush_ = nullptr;
    HBRUSH card_brush_ = nullptr;
    HBRUSH input_brush_ = nullptr;

    PrefTab active_tab_ = PrefTab::General;
    WinAppConfig config_{};
    std::vector<CustomPhraseItem> phrases_{};
    std::string lexicon_status_;
    bool shot_has_warning_ = false;

    // Navigation & Page Containers
    HWND nav_list_ = nullptr;
    int nav_hover_idx_ = -1;
    HWND page_panels_[7]{};
    std::vector<PrefCardBox> page_cards_[7]{};

    // General controls
    HWND combo_shift_ = nullptr;
    HWND combo_page_size_ = nullptr;
    HWND chk_hud_ = nullptr;
    HWND chk_statusbar_ = nullptr;
    HWND chk_autostart_ = nullptr;
    HWND chk_autoupdate_ = nullptr;
    HWND lbl_update_status_ = nullptr;
    HWND btn_update_action_ = nullptr;
    HWND list_apps_ = nullptr;
    HWND edit_app_ = nullptr;

    // Pinyin & Fuzzy controls
    HWND combo_schema_ = nullptr;
    HWND chk_fuzzy_[12]{};

    // Smart controls
    HWND chk_smart_punct_ = nullptr;
    HWND chk_abbrev_ = nullptr;
    HWND chk_typo_ = nullptr;
    HWND chk_vmode_ = nullptr;
    HWND chk_macros_ = nullptr;
    HWND chk_camel_ = nullptr;
    HWND chk_english_ = nullptr;

    // Lexicon controls
    HWND lbl_stats_[5]{};
    HWND lbl_lex_status_ = nullptr;

    // Custom phrases controls
    HWND edit_phrase_code_ = nullptr;
    HWND edit_phrase_text_ = nullptr;
    HWND list_phrases_ = nullptr;

    // Appearance controls
    HWND combo_orient_ = nullptr;
    HWND combo_theme_ = nullptr;
    HWND slider_font_ = nullptr;
    HWND lbl_font_val_ = nullptr;
    HWND combo_arrow_ = nullptr;
    HWND preview_hwnd_ = nullptr;

    // Screenshot controls
    HWND chk_shot_enabled_ = nullptr;
    HWND edit_shot_hotkey_ = nullptr;
    bool recording_hotkey_ = false;
    std::wstring hotkey_live_hint_;
    HWND lbl_shot_status_ = nullptr;
    HWND combo_shot_action_ = nullptr;
    HWND chk_shot_highlight_ = nullptr;
    HWND chk_shot_sound_ = nullptr;

    // Direct2D preview resources
    ID2D1Factory* d2d_factory_ = nullptr;
    IDWriteFactory* dwrite_factory_ = nullptr;
    ID2D1HwndRenderTarget* preview_rt_ = nullptr;
};

} // namespace zhuo::win

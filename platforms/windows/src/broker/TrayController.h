#pragma once

#include "ZhuoWinConfig.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <shellapi.h>

#include <cstdint>
#include <functional>
#include <string>

namespace zhuo::win {

inline constexpr UINT WM_ZHUO_TRAY_CALLBACK = WM_APP + 10;

enum TrayMenuCommand : UINT {
    ID_TRAY_TOGGLE_MODE = 40001,
    ID_TRAY_TOGGLE_CHARSET = 40002,
    ID_TRAY_TOGGLE_PUNCT = 40003,
    ID_TRAY_TOGGLE_ORIENT = 40004,
    ID_TRAY_SCREENSHOT = 40005,
    ID_TRAY_IMPORT_LEXICON = 40006,
    ID_TRAY_PREFERENCES = 40007,
    ID_TRAY_QUIT = 40008,
};

struct TrayState {
    bool is_chinese = true;
    bool is_traditional = false;
    bool is_chinese_punct = true;
    bool is_vertical = false;
    bool screenshot_enabled = true;
    std::string screenshot_hotkey_text = "Ctrl+Alt+A";
};

class TrayController {
public:
    using CommandCallback = std::function<void(UINT cmd_id)>;

    TrayController() = default;
    ~TrayController();

    TrayController(const TrayController&) = delete;
    TrayController& operator=(const TrayController&) = delete;

    bool Create(HINSTANCE hInstance, HWND host_hwnd, CommandCallback on_command);
    void Destroy();
    void UpdateState(const TrayState& state);
    void HandleTrayMessage(LPARAM lParam);

private:
    HICON CreateModeBadgeIcon(bool is_chinese);
    void ShowContextMenu();

    HINSTANCE hinstance_ = nullptr;
    HWND host_hwnd_ = nullptr;
    CommandCallback on_command_;
    NOTIFYICONDATAW nid_{};
    HICON icon_chinese_ = nullptr;
    HICON icon_english_ = nullptr;
    TrayState state_{};
    bool added_ = false;
};

} // namespace zhuo::win

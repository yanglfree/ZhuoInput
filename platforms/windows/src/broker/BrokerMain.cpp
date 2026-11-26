#include "BrokerPipeServer.h"
#include "CandidateWindow.h"
#include "PreferencesWindow.h"
#include "ScreenshotOverlay.h"
#include "StatusHudWindow.h"
#include "TrayController.h"
#include "ZhuoBrokerProtocol.h"
#include "ZhuoBrokerSessionManager.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <commctrl.h>
#include <shlobj.h>

#include <filesystem>
#include <string>
#include <vector>

#ifndef DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2
#define DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 ((DPI_AWARENESS_CONTEXT)-4)
#endif

namespace zhuo::win {

namespace {

constexpr UINT WM_ZHUO_UI_EFFECTS = WM_APP + 20;

std::string ResolveUserDataDir() {
    wchar_t* appdata = nullptr;
    std::filesystem::path dir;
    if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_RoamingAppData, 0, nullptr, &appdata)) && appdata) {
        dir = std::filesystem::path(appdata) / L"ZhuoInput";
        CoTaskMemFree(appdata);
    } else {
        dir = std::filesystem::current_path() / "ZhuoInputData";
    }
    std::error_code ec;
    std::filesystem::create_directories(dir, ec);
    return WideToUtf8(dir.wstring());
}

std::string ResolveSystemDictPath() {
    wchar_t exe_buf[MAX_PATH * 2]{};
    const DWORD len = GetModuleFileNameW(nullptr, exe_buf, static_cast<DWORD>(sizeof(exe_buf) / sizeof(exe_buf[0])));
    const std::filesystem::path exe_dir = std::filesystem::path(std::wstring(exe_buf, len)).parent_path();

    std::vector<std::filesystem::path> candidates = {
        exe_dir / L"system.zdict",
        exe_dir / L"data" / L"compiled" / L"system.zdict",
        exe_dir.parent_path().parent_path().parent_path() / L"data" / L"compiled" / L"system.zdict",
    };

    wchar_t* local_app = nullptr;
    if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &local_app)) && local_app) {
        candidates.push_back(std::filesystem::path(local_app) / L"ZhuoInput" / L"system.zdict");
        CoTaskMemFree(local_app);
    }

    for (const auto& p : candidates) {
        std::error_code ec;
        if (std::filesystem::exists(p, ec)) {
            return WideToUtf8(p.wstring());
        }
    }
    return WideToUtf8((exe_dir / L"system.zdict").wstring());
}

struct BrokerAppState {
    HWND host_hwnd = nullptr;
    UINT wm_pull_pending = 0;
    BrokerSessionManager manager;
    std::unique_ptr<BrokerPipeServer> pipe_server;
    CandidateWindow candidate_wnd;
    StatusHudWindow hud_wnd;
    TrayController tray;
    PreferencesWindow prefs_wnd;
    ScreenshotOverlay screenshot;

    void RefreshTrayFromState() {
        const WinAppConfig cfg = manager.GetConfig();
        const ActiveSessionSnapshot snap = manager.GetActiveSnapshot();
        TrayState ts;
        ts.is_chinese = snap.valid ? (snap.input_mode == 0) : true;
        ts.is_traditional = snap.valid ? (snap.charset_mode == 1) : (cfg.charset == "traditional");
        ts.is_chinese_punct = snap.valid ? (snap.punctuation_mode == 0) : (cfg.punctuation_mode != "english");
        ts.is_vertical = (cfg.candidate_orientation == CandidateOrientationPref::Vertical);
        ts.screenshot_enabled = cfg.screenshot_enabled;
        ts.screenshot_hotkey_text = screenshot.EffectiveHotkeyString();
        tray.UpdateState(ts);
    }

    void ApplyUiEffects(const UiEffects& eff) {
        const WinAppConfig cfg = manager.GetConfig();
        if (eff.update_candidate) {
            candidate_wnd.ShowOrUpdate(eff.candidate_result, eff.caret_rect, cfg);
        } else if (eff.hide_candidate) {
            candidate_wnd.Hide();
        }
        if (eff.show_hud && !eff.hud_badge.empty() && cfg.show_hud_badge) {
            hud_wnd.ShowBadge(eff.hud_badge, eff.caret_rect);
        }
        if (eff.notify_hwnd != 0 && wm_pull_pending != 0) {
            PostMessageW(reinterpret_cast<HWND>(static_cast<uintptr_t>(eff.notify_hwnd)), wm_pull_pending, 0, 0);
        }
        if (eff.open_preferences) {
            prefs_wnd.Show(PrefTab::General);
        }
        if (eff.start_screenshot) {
            screenshot.BeginCapture(cfg);
        }
        RefreshTrayFromState();
        if (eff.quit_broker) {
            PostQuitMessage(0);
        }
    }
};

LRESULT CALLBACK BrokerHostWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_NCCREATE) {
        const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lParam);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
        return TRUE;
    }
    auto* app = reinterpret_cast<BrokerAppState*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (!app) return DefWindowProcW(hwnd, msg, wParam, lParam);

    if (msg == WM_ZHUO_UI_EFFECTS) {
        auto* eff = reinterpret_cast<UiEffects*>(lParam);
        if (eff) {
            app->ApplyUiEffects(*eff);
            delete eff;
        }
        return 0;
    }
    if (msg == WM_ZHUO_TRAY_CALLBACK) {
        app->tray.HandleTrayMessage(lParam);
        return 0;
    }
    if (msg == WM_HOTKEY && static_cast<uint32_t>(wParam) == app->screenshot.HotkeyId()) {
        app->screenshot.BeginCapture(app->manager.GetConfig());
        return 0;
    }
    if (msg == WM_SETTINGCHANGE) {
        app->RefreshTrayFromState();
        return 0;
    }
    if (msg == WM_QUERYENDSESSION || msg == WM_ENDSESSION) {
        app->manager.FlushUserDict();
        if (msg == WM_ENDSESSION && wParam) PostQuitMessage(0);
        return TRUE;
    }
    if (msg == WM_DESTROY) {
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

} // namespace

} // namespace zhuo::win

int WINAPI wWinMain(HINSTANCE hInstance, HINSTANCE, PWSTR, int) {
    using namespace zhuo::win;

    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    INITCOMMONCONTROLSEX icc{sizeof(icc), ICC_STANDARD_CLASSES | ICC_BAR_CLASSES | ICC_WIN95_CLASSES};
    InitCommonControlsEx(&icc);

    int argc = 0;
    LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    bool open_prefs = false;
    bool open_screenshot = false;
    bool shutdown_only = false;
    std::string import_path;

    for (int i = 1; i < argc; ++i) {
        const std::wstring arg = argv[i];
        if (arg == L"--preferences" || arg == L"--settings") open_prefs = true;
        else if (arg == L"--screenshot") open_screenshot = true;
        else if (arg == L"--shutdown") shutdown_only = true;
        else if (arg == L"--import" && i + 1 < argc) import_path = WideToUtf8(argv[++i]);
    }
    if (argv) LocalFree(argv);

    const std::wstring mutex_name = BuildPerUserBrokerMutexNameWin32();
    HANDLE singleton_mutex = CreateMutexW(nullptr, FALSE, mutex_name.c_str());
    const bool already_running = (GetLastError() == ERROR_ALREADY_EXISTS);

    if (already_running) {
        if (shutdown_only) {
            SendControlToExistingBroker(BrokerControlKind::ShutdownBroker);
        } else if (open_screenshot) {
            SendControlToExistingBroker(BrokerControlKind::BeginScreenshot);
        } else if (!import_path.empty()) {
            SendControlToExistingBroker(BrokerControlKind::ImportFile, import_path);
        } else if (open_prefs) {
            SendControlToExistingBroker(BrokerControlKind::OpenPreferences);
        } else {
            // Launched manually from Start Menu while daemon is running: show Preferences!
            SendControlToExistingBroker(BrokerControlKind::OpenPreferences);
        }
        if (singleton_mutex) CloseHandle(singleton_mutex);
        CoUninitialize();
        return 0;
    }

    if (shutdown_only) {
        if (singleton_mutex) CloseHandle(singleton_mutex);
        CoUninitialize();
        return 0;
    }

    BrokerAppState app;
    app.wm_pull_pending = RegisterWindowMessageW(ZHUO_TIP_PULL_MESSAGE_NAME);
    if (app.wm_pull_pending == 0) app.wm_pull_pending = WM_APP + 0x42;

    const std::string dict_path = ResolveSystemDictPath();
    const std::string user_dir = ResolveUserDataDir();
    if (!app.manager.Initialize(dict_path, user_dir)) {
        MessageBoxW(
            nullptr,
            L"\u672A\u627E\u5230\u7CFB\u7EDF\u8BCD\u5E93 system.zdict\uFF0C\u8BF7\u786E\u8BA4\u5B89\u88C5\u5B8C\u6574\u3002",
            L"\u5353\u8F93\u5165\u6CD5 (ZhuoBroker)",
            MB_OK | MB_ICONERROR
        );
        if (singleton_mutex) CloseHandle(singleton_mutex);
        CoUninitialize();
        return 1;
    }

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = &BrokerHostWndProc;
    wc.hInstance = hInstance;
    wc.lpszClassName = L"ZhuoBrokerHostWnd";
    RegisterClassExW(&wc);

    app.host_hwnd = CreateWindowExW(
        0,
        wc.lpszClassName,
        L"ZhuoBrokerHost",
        0,
        0,
        0,
        0,
        0,
        nullptr,
        nullptr,
        hInstance,
        &app
    );

    app.candidate_wnd.Create(
        hInstance,
        [&app](uint32_t idx) {
            UiEffects eff{};
            if (app.manager.OnCandidateClicked(idx, eff)) {
                app.ApplyUiEffects(eff);
            }
        },
        [&app](bool forward) {
            UiEffects eff{};
            if (app.manager.OnPageStep(forward, eff)) {
                app.ApplyUiEffects(eff);
            }
        }
    );
    app.hud_wnd.Create(hInstance);

    app.screenshot.Initialize(
        hInstance,
        app.host_hwnd,
        ScreenshotOverlay::Callbacks{
            [&app]() {
                app.candidate_wnd.Hide();
                app.hud_wnd.Hide();
            },
            [&app](const std::string& toast) {
                app.hud_wnd.ShowBottomToast(toast);
            }
        }
    );
    app.screenshot.ApplyHotkeyConfig(app.manager.GetConfig());

    app.prefs_wnd.Create(
        hInstance,
        &app.manager,
        PreferencesWindow::Callbacks{
            [&app](const WinAppConfig& cfg) {
                app.screenshot.ApplyHotkeyConfig(cfg);
                app.RefreshTrayFromState();
            },
            [&app]() {
                app.screenshot.BeginCapture(app.manager.GetConfig());
            },
            [&app]() {
                ScreenshotStatusInfo info;
                info.effective_hotkey = app.screenshot.EffectiveHotkeyString();
                info.warning = app.screenshot.RegistrationWarning();
                return info;
            }
        }
    );

    app.tray.Create(hInstance, app.host_hwnd, [&app](UINT cmd) {
        UiEffects eff{};
        switch (cmd) {
            case ID_TRAY_TOGGLE_MODE:
                if (app.manager.ToggleActiveMode(ToggleCommandKind::InputMode, eff)) app.ApplyUiEffects(eff);
                break;
            case ID_TRAY_TOGGLE_CHARSET:
                if (app.manager.ToggleActiveMode(ToggleCommandKind::Charset, eff)) app.ApplyUiEffects(eff);
                break;
            case ID_TRAY_TOGGLE_PUNCT:
                if (app.manager.ToggleActiveMode(ToggleCommandKind::Punctuation, eff)) app.ApplyUiEffects(eff);
                break;
            case ID_TRAY_TOGGLE_ORIENT:
                if (app.manager.ToggleActiveMode(ToggleCommandKind::Orientation, eff)) app.ApplyUiEffects(eff);
                break;
            case ID_TRAY_SCREENSHOT:
                app.screenshot.BeginCapture(app.manager.GetConfig());
                break;
            case ID_TRAY_IMPORT_LEXICON:
                app.prefs_wnd.ShowImportDialog();
                break;
            case ID_TRAY_PREFERENCES:
                app.prefs_wnd.Show(PrefTab::General);
                break;
            case ID_TRAY_QUIT:
                PostQuitMessage(0);
                break;
        }
    });
    app.RefreshTrayFromState();

    app.pipe_server = std::make_unique<BrokerPipeServer>(&app.manager, [&app](UiEffects effects) {
        auto* heap_eff = new UiEffects(std::move(effects));
        if (!PostMessageW(app.host_hwnd, WM_ZHUO_UI_EFFECTS, 0, reinterpret_cast<LPARAM>(heap_eff))) {
            delete heap_eff;
        }
    });
    app.pipe_server->Start();

    if (!import_path.empty()) {
        app.manager.ImportLexiconFile(import_path, 0);
    }
    if (open_prefs) {
        app.prefs_wnd.Show(PrefTab::General);
    }
    if (open_screenshot) {
        app.screenshot.BeginCapture(app.manager.GetConfig());
    }

    MSG msg{};
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }

    app.pipe_server->Stop();
    app.tray.Destroy();
    app.screenshot.Shutdown();
    app.prefs_wnd.Destroy();
    app.hud_wnd.Destroy();
    app.candidate_wnd.Destroy();
    if (app.host_hwnd) {
        DestroyWindow(app.host_hwnd);
        app.host_hwnd = nullptr;
    }
    app.manager.Shutdown();

    if (singleton_mutex) CloseHandle(singleton_mutex);
    CoUninitialize();
    return 0;
}

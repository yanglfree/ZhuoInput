#include "AutoUpdater.h"
#include "BrokerPipeServer.h"
#include "CandidateWindow.h"
#include "FloatingStatusBarWindow.h"
#include "PreferencesWindow.h"
#include "ScreenshotOverlay.h"
#include "StatusHudWindow.h"
#include "TrayController.h"
#include "UpdateDialogWindow.h"
#include "ZhuoBrokerProtocol.h"
#include "ZhuoBrokerSessionManager.h"
#include "ZhuoGuids.h"
#include "ZhuoUpdateCore.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <commctrl.h>
#include <msctf.h>
#include <sddl.h>
#include <shellapi.h>
#include <shlobj.h>

#include <filesystem>
#include <memory>
#include <string>
#include <vector>

#ifndef DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2
#define DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 ((DPI_AWARENESS_CONTEXT)-4)
#endif

namespace zhuo::win {

namespace {

constexpr UINT WM_ZHUO_UI_EFFECTS = WM_APP + 20;
constexpr UINT_PTR kUpdateStartupTimerId = 301;
constexpr UINT_PTR kUpdatePeriodicTimerId = 302;
constexpr UINT kUpdateStartupDelayMs = 4000;
constexpr UINT kUpdatePeriodicMs = 6u * 3600u * 1000u;

std::wstring ResolveShellUserSidString() {
    auto query_token_sid = [](HANDLE proc) -> std::wstring {
        if (!proc) return {};
        HANDLE token = nullptr;
        if (!OpenProcessToken(proc, TOKEN_QUERY, &token)) {
            return {};
        }
        DWORD needed = 0;
        GetTokenInformation(token, TokenUser, nullptr, 0, &needed);
        std::wstring sid_str;
        if (needed > 0) {
            std::vector<uint8_t> buf(needed);
            if (GetTokenInformation(token, TokenUser, buf.data(), needed, &needed)) {
                const auto* user = reinterpret_cast<const TOKEN_USER*>(buf.data());
                LPWSTR raw_sid = nullptr;
                if (ConvertSidToStringSidW(user->User.Sid, &raw_sid) && raw_sid) {
                    sid_str = raw_sid;
                    LocalFree(raw_sid);
                }
            }
        }
        CloseHandle(token);
        return sid_str;
    };

    if (HWND shell_hwnd = GetShellWindow()) {
        DWORD shell_pid = 0;
        GetWindowThreadProcessId(shell_hwnd, &shell_pid);
        if (shell_pid != 0) {
            if (HANDLE proc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, shell_pid)) {
                std::wstring sid = query_token_sid(proc);
                CloseHandle(proc);
                if (!sid.empty()) return sid;
            }
        }
    }
    return query_token_sid(GetCurrentProcess());
}

int GrantUpdateAclForDirectory(const std::wstring& dir_path) {
    if (dir_path.empty()) return 1;
    const std::wstring sid = ResolveShellUserSidString();
    if (sid.empty()) return 1;

    wchar_t sys_dir[MAX_PATH]{};
    const UINT sys_len = GetSystemDirectoryW(sys_dir, MAX_PATH);
    if (sys_len == 0) return 1;

    const std::wstring icacls = std::wstring(sys_dir, sys_len) + L"\\icacls.exe";
    std::wstring target = dir_path;
    while (target.size() > 3 && (target.back() == L'\\' || target.back() == L'/')) {
        target.pop_back();
    }

    // Grant interactive desktop user Modify access so future updates swap binaries without UAC prompts.
    std::wstring cmd = L"\"" + icacls + L"\" \"" + target + L"\" /grant \"*" + sid + L":(OI)(CI)(M)\"";
    STARTUPINFOW si{};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi{};
    if (!CreateProcessW(icacls.c_str(), cmd.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
        return 1;
    }
    WaitForSingleObject(pi.hProcess, 5000);
    DWORD exit_code = 1;
    GetExitCodeProcess(pi.hProcess, &exit_code);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return static_cast<int>(exit_code);
}

bool IsCurrentProcessElevated() {
    HANDLE token = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) {
        return false;
    }
    TOKEN_ELEVATION elev{};
    DWORD sz = sizeof(elev);
    const BOOL ok = GetTokenInformation(token, TokenElevation, &elev, sizeof(elev), &sz);
    CloseHandle(token);
    return ok && elev.TokenIsElevated != 0;
}

int LaunchUnelevatedBroker(const std::vector<std::wstring>& forward_args) {
    wchar_t exe_buf[MAX_PATH * 2]{};
    const DWORD len = GetModuleFileNameW(nullptr, exe_buf, static_cast<DWORD>(sizeof(exe_buf) / sizeof(exe_buf[0])));
    if (len == 0) return 1;
    const std::wstring exe_path(exe_buf, len);
    const std::wstring exe_dir = std::filesystem::path(exe_path).parent_path().wstring();

    std::wstring cmd = L"\"" + exe_path + L"\" --daemon";
    for (const auto& a : forward_args) {
        cmd += L" ";
        if (a.find(L' ') != std::wstring::npos) {
            cmd += L"\"" + a + L"\"";
        } else {
            cmd += a;
        }
    }

    if (IsCurrentProcessElevated()) {
        HWND shell_hwnd = GetShellWindow();
        DWORD shell_pid = 0;
        if (shell_hwnd) {
            GetWindowThreadProcessId(shell_hwnd, &shell_pid);
        }
        if (shell_pid != 0) {
            HANDLE shell_proc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, shell_pid);
            if (shell_proc) {
                HANDLE shell_token = nullptr;
                HANDLE primary_token = nullptr;
                if (OpenProcessToken(shell_proc, TOKEN_DUPLICATE | TOKEN_QUERY | TOKEN_ASSIGN_PRIMARY, &shell_token)) {
                    if (DuplicateTokenEx(shell_token, MAXIMUM_ALLOWED, nullptr, SecurityImpersonation, TokenPrimary, &primary_token)) {
                        STARTUPINFOW si{};
                        si.cb = sizeof(si);
                        PROCESS_INFORMATION pi{};
                        std::wstring cmd_copy = cmd;
                        if (CreateProcessWithTokenW(
                                primary_token,
                                0,
                                exe_path.c_str(),
                                cmd_copy.data(),
                                DETACHED_PROCESS,
                                nullptr,
                                exe_dir.c_str(),
                                &si,
                                &pi)) {
                            CloseHandle(pi.hThread);
                            CloseHandle(pi.hProcess);
                            CloseHandle(primary_token);
                            CloseHandle(shell_token);
                            CloseHandle(shell_proc);
                            return 0;
                        }
                        CloseHandle(primary_token);
                    }
                    CloseHandle(shell_token);
                }
                CloseHandle(shell_proc);
            }
        }
    }

    STARTUPINFOW si{};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi{};
    if (CreateProcessW(
            exe_path.c_str(),
            cmd.data(),
            nullptr,
            nullptr,
            FALSE,
            DETACHED_PROCESS,
            nullptr,
            exe_dir.c_str(),
            &si,
            &pi)) {
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
        return 0;
    }
    return 1;
}

bool TryActivateZhuoProfile() {
    ITfInputProcessorProfileMgr* profile_mgr = nullptr;
    if (FAILED(CoCreateInstance(
            CLSID_TF_InputProcessorProfiles,
            nullptr,
            CLSCTX_INPROC_SERVER,
            IID_ITfInputProcessorProfileMgr,
            reinterpret_cast<void**>(&profile_mgr))) || !profile_mgr) {
        return false;
    }
    const HRESULT hr = profile_mgr->ActivateProfile(
        TF_PROFILETYPE_INPUTPROCESSOR,
        ZHUO_LANGID_ZH_CN,
        CLSID_ZhuoTextService,
        GUID_ZhuoChineseProfile,
        nullptr,
        TF_IPPMF_FORSESSION | TF_IPPMF_ENABLEPROFILE | TF_IPPMF_DONTCARECURRENTINPUTLANGUAGE
    );
    profile_mgr->Release();
    return SUCCEEDED(hr);
}

bool IsZhuoProfileActiveInSystem() {
    ITfInputProcessorProfileMgr* profile_mgr = nullptr;
    if (FAILED(CoCreateInstance(
            CLSID_TF_InputProcessorProfiles,
            nullptr,
            CLSCTX_INPROC_SERVER,
            IID_ITfInputProcessorProfileMgr,
            reinterpret_cast<void**>(&profile_mgr))) || !profile_mgr) {
        return false;
    }
    TF_INPUTPROCESSORPROFILE prof{};
    const HRESULT hr = profile_mgr->GetActiveProfile(ZHUO_TFCAT_TIP_KEYBOARD, &prof);
    profile_mgr->Release();
    return SUCCEEDED(hr) && IsEqualCLSID(prof.clsid, CLSID_ZhuoTextService);
}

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
    FloatingStatusBarWindow status_bar_wnd;
    TrayController tray;
    PreferencesWindow prefs_wnd;
    ScreenshotOverlay screenshot;
    UpdateDialogWindow update_dialog_wnd;
    AutoUpdater updater;
    std::string auto_prompted_version_;
    bool last_update_check_manual_ = false;

    void RefreshTrayAndStatusBar() {
        const WinAppConfig cfg = manager.GetConfig();
        const ActiveSessionSnapshot snap = manager.GetActiveSnapshot();
        const UpdateStateSnapshot upd = updater.Snapshot();

        const bool is_chinese = snap.valid ? (snap.input_mode == 0) : true;
        const bool is_traditional = snap.valid ? (snap.charset_mode == 1) : (cfg.charset == "traditional");
        const bool is_chinese_punct = snap.valid ? (snap.punctuation_mode == 0) : (cfg.punctuation_mode != "english");

        TrayState ts;
        ts.is_chinese = is_chinese;
        ts.is_traditional = is_traditional;
        ts.is_chinese_punct = is_chinese_punct;
        ts.is_vertical = (cfg.candidate_orientation == CandidateOrientationPref::Vertical);
        ts.show_status_bar = cfg.show_status_bar;
        ts.screenshot_enabled = cfg.screenshot_enabled;
        ts.screenshot_hotkey_text = screenshot.EffectiveHotkeyString();
        ts.update_available = (upd.stage == UpdateStage::Available || upd.stage == UpdateStage::Error) && !upd.target_version.empty();
        ts.update_ready = (upd.stage == UpdateStage::ReadyToUpgrade);
        ts.update_version = upd.target_version;
        tray.UpdateState(ts);

        if (cfg.show_status_bar && manager.IsImeSelected()) {
            StatusBarVisualState bar_state;
            bar_state.is_chinese = is_chinese;
            bar_state.is_traditional = is_traditional;
            bar_state.is_chinese_punct = is_chinese_punct;
            bar_state.screenshot_enabled = cfg.screenshot_enabled;
            bar_state.update_label = FormatUpdateStatusBarPill(upd);
            bar_state.show_update_pill = !bar_state.update_label.empty();
            bar_state.update_ready = (upd.stage == UpdateStage::ReadyToUpgrade);
            bar_state.update_progress_pct = (upd.stage == UpdateStage::Downloading) ? upd.progress_pct : -1;
            status_bar_wnd.ShowOrUpdate(bar_state, cfg);
        } else {
            status_bar_wnd.Hide();
        }
    }

    void ApplyUiEffects(const UiEffects& eff) {
        const WinAppConfig cfg = manager.GetConfig();
        if (eff.update_candidate) {
            candidate_wnd.ShowOrUpdate(eff.candidate_result, eff.expanded_grid, eff.caret_rect, cfg);
        } else if (eff.hide_candidate) {
            candidate_wnd.Hide();
        }
        if (eff.show_hud && !eff.hud_badge.empty() && cfg.show_hud_badge) {
            hud_wnd.ShowBadge(eff.hud_badge, eff.caret_rect);
        }
        if (eff.notify_hwnd != 0 && wm_pull_pending != 0) {
            PostMessageW(reinterpret_cast<HWND>(static_cast<uintptr_t>(eff.notify_hwnd)), wm_pull_pending, 0, 0);
        }
        if (eff.activate_ime) {
            TryActivateZhuoProfile();
            manager.SetImeSelected(true);
        }
        if (eff.trigger_update_check) {
            last_update_check_manual_ = true;
            updater.CheckForUpdatesAsync(true);
            update_dialog_wnd.Show(updater.Snapshot(), true);
        }
        if (eff.open_lexicon_import) {
            prefs_wnd.ShowImportDialog();
        } else if (eff.open_preferences) {
            prefs_wnd.Show(PrefTab::General);
        }
        if (eff.start_screenshot) {
            screenshot.BeginCapture(cfg);
        }
        RefreshTrayAndStatusBar();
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
    if (msg == WM_ZHUO_UPDATE_STATE) {
        const UpdateStateSnapshot upd = app->updater.Snapshot();
        app->prefs_wnd.RefreshUpdateUi(upd);
        app->update_dialog_wnd.UpdateSnapshot(upd);
        app->RefreshTrayAndStatusBar();
        if ((upd.stage == UpdateStage::Available || upd.stage == UpdateStage::ReadyToUpgrade) &&
            !upd.target_version.empty() &&
            app->auto_prompted_version_ != upd.target_version) {
            app->auto_prompted_version_ = upd.target_version;
            app->update_dialog_wnd.Show(upd, app->last_update_check_manual_);
            app->last_update_check_manual_ = false;
        } else if (upd.stage == UpdateStage::UpToDate || upd.stage == UpdateStage::Error) {
            app->last_update_check_manual_ = false;
        }
        return 0;
    }
    if (msg == WM_TIMER) {
        if (wParam == kUpdateStartupTimerId) {
            KillTimer(hwnd, kUpdateStartupTimerId);
            if (app->manager.GetConfig().auto_check_updates) {
                app->last_update_check_manual_ = false;
                app->updater.CheckForUpdatesAsync(false);
            }
            return 0;
        }
        if (wParam == kUpdatePeriodicTimerId) {
            if (app->manager.GetConfig().auto_check_updates) {
                app->last_update_check_manual_ = false;
                app->updater.CheckForUpdatesAsync(false);
            }
            return 0;
        }
    }
    if (msg == WM_ZHUO_TRAY_CALLBACK) {
        app->tray.HandleTrayMessage(lParam);
        return 0;
    }
    if (msg == WM_HOTKEY && static_cast<uint32_t>(wParam) == app->screenshot.HotkeyId()) {
        app->screenshot.BeginCapture(app->manager.GetConfig());
        return 0;
    }
    if (msg == WM_SETTINGCHANGE || msg == WM_DISPLAYCHANGE) {
        app->RefreshTrayAndStatusBar();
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
    bool daemon_mode = false;
    bool activate_ime = false;
    bool launch_unelevated = false;
    std::wstring grant_acl_dir;
    std::string upgraded_version;
    std::string import_path;
    std::vector<std::wstring> forward_args;

    for (int i = 1; i < argc; ++i) {
        const std::wstring arg = argv[i];
        if (arg == L"--grant-update-acl" && i + 1 < argc) {
            grant_acl_dir = argv[++i];
        } else if (arg == L"--launch-unelevated") {
            launch_unelevated = true;
            for (int j = i + 1; j < argc; ++j) {
                forward_args.push_back(argv[j]);
            }
            break;
        } else if (arg == L"--preferences" || arg == L"--settings") {
            open_prefs = true;
        } else if (arg == L"--screenshot") {
            open_screenshot = true;
        } else if (arg == L"--shutdown") {
            shutdown_only = true;
        } else if (arg == L"--daemon") {
            daemon_mode = true;
        } else if (arg == L"--activate-ime") {
            activate_ime = true;
        } else if (arg == L"--upgraded" && i + 1 < argc) {
            upgraded_version = WideToUtf8(argv[++i]);
        } else if (arg == L"--import" && i + 1 < argc) {
            import_path = WideToUtf8(argv[++i]);
        }
    }
    if (argv) LocalFree(argv);

    if (!grant_acl_dir.empty()) {
        const int rc = GrantUpdateAclForDirectory(grant_acl_dir);
        CoUninitialize();
        return rc;
    }

    if (launch_unelevated) {
        const int rc = LaunchUnelevatedBroker(forward_args);
        CoUninitialize();
        return rc;
    }

    const std::wstring mutex_name = BuildPerUserBrokerMutexNameWin32();
    HANDLE singleton_mutex = CreateMutexW(nullptr, TRUE, mutex_name.c_str());
    bool owns_mutex = (singleton_mutex != nullptr) && (GetLastError() != ERROR_ALREADY_EXISTS);

    if (!owns_mutex) {
        if (shutdown_only) {
            if (SendControlToExistingBroker(BrokerControlKind::ShutdownBroker) && singleton_mutex) {
                const DWORD wait_rc = WaitForSingleObject(singleton_mutex, 4000);
                if (wait_rc == WAIT_OBJECT_0 || wait_rc == WAIT_ABANDONED) {
                    ReleaseMutex(singleton_mutex);
                }
            }
            if (singleton_mutex) CloseHandle(singleton_mutex);
            CoUninitialize();
            return 0;
        }
        if (!upgraded_version.empty() && singleton_mutex) {
            const DWORD wait_rc = WaitForSingleObject(singleton_mutex, 5000);
            if (wait_rc == WAIT_OBJECT_0 || wait_rc == WAIT_ABANDONED) {
                owns_mutex = true;
            }
        } else if (activate_ime) {
            if (!SendControlToExistingBroker(BrokerControlKind::ActivateIme) && singleton_mutex) {
                const DWORD wait_rc = WaitForSingleObject(singleton_mutex, 5000);
                if (wait_rc == WAIT_OBJECT_0 || wait_rc == WAIT_ABANDONED) {
                    owns_mutex = true;
                }
            } else {
                if (singleton_mutex) CloseHandle(singleton_mutex);
                CoUninitialize();
                return 0;
            }
        }
    }

    if (!owns_mutex) {
        if (open_screenshot) {
            SendControlToExistingBroker(BrokerControlKind::BeginScreenshot);
        } else if (!import_path.empty()) {
            SendControlToExistingBroker(BrokerControlKind::ImportFile, import_path);
        } else if (open_prefs) {
            SendControlToExistingBroker(BrokerControlKind::OpenPreferences);
        } else if (!daemon_mode) {
            // Launched manually from Start Menu without flags while daemon is running: show Preferences.
            SendControlToExistingBroker(BrokerControlKind::OpenPreferences);
        }
        if (singleton_mutex) CloseHandle(singleton_mutex);
        CoUninitialize();
        return 0;
    }

    if (shutdown_only) {
        if (singleton_mutex) {
            ReleaseMutex(singleton_mutex);
            CloseHandle(singleton_mutex);
        }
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
        if (singleton_mutex) {
            ReleaseMutex(singleton_mutex);
            CloseHandle(singleton_mutex);
        }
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

    // Start Named Pipe server as early as possible so cold-launched TIP sessions connect immediately.
    app.pipe_server = std::make_unique<BrokerPipeServer>(&app.manager, [&app](UiEffects effects) {
        auto* heap_eff = new UiEffects(std::move(effects));
        if (!PostMessageW(app.host_hwnd, WM_ZHUO_UI_EFFECTS, 0, reinterpret_cast<LPARAM>(heap_eff))) {
            delete heap_eff;
        }
    });
    app.pipe_server->Start();

    app.candidate_wnd.Create(
        hInstance,
        CandidateWindow::Callbacks{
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
            },
            [&app]() {
                UiEffects eff{};
                if (app.manager.OnToggleExpandGrid(eff)) {
                    app.ApplyUiEffects(eff);
                }
            },
            [&app](CandidateGridFilter filter) {
                UiEffects eff{};
                if (app.manager.OnChangeExpandGridFilter(filter, eff)) {
                    app.ApplyUiEffects(eff);
                }
            },
            [&app](uint32_t global_idx) {
                UiEffects eff{};
                if (app.manager.OnExpandedCandidateClicked(global_idx, eff)) {
                    app.ApplyUiEffects(eff);
                }
            },
            [&app](int32_t delta_rows) {
                UiEffects eff{};
                if (app.manager.OnExpandedGridScroll(delta_rows, eff)) {
                    app.ApplyUiEffects(eff);
                }
            },
            [&app](int32_t target_row) {
                UiEffects eff{};
                if (app.manager.OnExpandedGridScrollToRow(target_row, eff)) {
                    app.ApplyUiEffects(eff);
                }
            }
        }
    );
    app.hud_wnd.Create(hInstance);
    app.update_dialog_wnd.Create(
        hInstance,
        UpdateDialogWindow::Callbacks{
            [&app]() {
                app.updater.StartSeamlessUpgrade();
            },
            [&app]() {
                app.last_update_check_manual_ = true;
                app.updater.CheckForUpdatesAsync(true);
            },
            []() {}
        }
    );

    app.status_bar_wnd.Create(
        hInstance,
        FloatingStatusBarWindow::Callbacks{
            [&app](StatusBarButtonId btn) {
                UiEffects eff{};
                switch (btn) {
                    case StatusBarButtonId::InputMode:
                        if (!app.manager.ToggleActiveMode(ToggleCommandKind::InputMode, eff)) {
                            app.hud_wnd.ShowBottomToast("\u8BF7\u5728\u8F93\u5165\u6846\u5185\u5207\u6362\u4E2D/\u82F1\u6587\u6A21\u5F0F");
                        } else {
                            app.ApplyUiEffects(eff);
                        }
                        break;
                    case StatusBarButtonId::Charset:
                        if (app.manager.ToggleActiveMode(ToggleCommandKind::Charset, eff)) {
                            app.ApplyUiEffects(eff);
                        }
                        break;
                    case StatusBarButtonId::Punctuation:
                        if (app.manager.ToggleActiveMode(ToggleCommandKind::Punctuation, eff)) {
                            app.ApplyUiEffects(eff);
                        }
                        break;
                    case StatusBarButtonId::Screenshot:
                        app.screenshot.BeginCapture(app.manager.GetConfig());
                        break;
                    case StatusBarButtonId::Preferences:
                        app.prefs_wnd.Show(PrefTab::General);
                        break;
                    case StatusBarButtonId::UpdateAction:
                        app.update_dialog_wnd.Show(app.updater.Snapshot(), true);
                        break;
                    case StatusBarButtonId::BrandGrip:
                    case StatusBarButtonId::None:
                        break;
                }
            },
            [&app](int32_t x, int32_t y) {
                WinAppConfig cfg = app.manager.GetConfig();
                cfg.status_bar_x = x;
                cfg.status_bar_y = y;
                app.manager.UpdateConfigAndSync(cfg);
            },
            [&app](POINT) {
                app.tray.ShowContextMenu();
            }
        }
    );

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
            },
            [&app](const std::string& hex_color, double ink_width) {
                WinAppConfig cfg = app.manager.GetConfig();
                cfg.screenshot_ink_color = hex_color;
                cfg.screenshot_ink_width = ink_width;
                app.manager.UpdateConfigAndSync(cfg);
            }
        }
    );
    app.screenshot.ApplyHotkeyConfig(app.manager.GetConfig());

    app.updater.Initialize(
        app.host_hwnd,
        AutoUpdater::Callbacks{
            [&app]() {
                return app.manager.GetConfig().update_manifest_url;
            },
            [&app]() {
                app.manager.FlushUserDict();
            },
            [&app]() {
                auto* eff = new UiEffects();
                eff->quit_broker = true;
                if (!PostMessageW(app.host_hwnd, WM_ZHUO_UI_EFFECTS, 0, reinterpret_cast<LPARAM>(eff))) {
                    delete eff;
                }
            }
        }
    );

    app.prefs_wnd.Create(
        hInstance,
        &app.manager,
        PreferencesWindow::Callbacks{
            [&app](const WinAppConfig& cfg) {
                app.screenshot.ApplyHotkeyConfig(cfg);
                app.candidate_wnd.RefreshAppearanceIfVisible(cfg);
                app.RefreshTrayAndStatusBar();
            },
            [&app]() {
                app.screenshot.BeginCapture(app.manager.GetConfig());
            },
            [&app]() {
                ScreenshotStatusInfo info;
                info.effective_hotkey = app.screenshot.EffectiveHotkeyString();
                info.warning = app.screenshot.RegistrationWarning();
                return info;
            },
            [&app]() {
                app.last_update_check_manual_ = true;
                app.updater.CheckForUpdatesAsync(true);
            },
            [&app]() {
                app.update_dialog_wnd.Show(app.updater.Snapshot(), true);
                app.updater.StartSeamlessUpgrade();
            },
            [&app]() {
                return app.updater.Snapshot();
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
            case ID_TRAY_TOGGLE_STATUSBAR: {
                WinAppConfig cfg = app.manager.GetConfig();
                cfg.show_status_bar = !cfg.show_status_bar;
                app.manager.UpdateConfigAndSync(cfg);
                app.RefreshTrayAndStatusBar();
                break;
            }
            case ID_TRAY_SCREENSHOT:
                app.screenshot.BeginCapture(app.manager.GetConfig());
                break;
            case ID_TRAY_IMPORT_LEXICON:
                app.prefs_wnd.ShowImportDialog();
                break;
            case ID_TRAY_PREFERENCES:
                app.prefs_wnd.Show(PrefTab::General);
                break;
            case ID_TRAY_CHECK_UPDATE: {
                const UpdateStateSnapshot upd = app.updater.Snapshot();
                app.update_dialog_wnd.Show(upd, true);
                if (upd.stage == UpdateStage::Idle ||
                    upd.stage == UpdateStage::UpToDate ||
                    (upd.stage == UpdateStage::Error && upd.download_url.empty())) {
                    app.last_update_check_manual_ = true;
                    app.updater.CheckForUpdatesAsync(true);
                }
                break;
            }
            case ID_TRAY_QUIT:
                PostQuitMessage(0);
                break;
        }
    });

    if (activate_ime) {
        TryActivateZhuoProfile();
        app.manager.SetImeSelected(true);
    } else if (IsZhuoProfileActiveInSystem()) {
        app.manager.SetImeSelected(true);
    }
    app.RefreshTrayAndStatusBar();

    if (app.host_hwnd) {
        SetTimer(app.host_hwnd, kUpdateStartupTimerId, kUpdateStartupDelayMs, nullptr);
        SetTimer(app.host_hwnd, kUpdatePeriodicTimerId, kUpdatePeriodicMs, nullptr);
    }

    if (!import_path.empty()) {
        app.manager.ImportLexiconFile(import_path, 0);
    }
    if (open_prefs) {
        app.prefs_wnd.Show(PrefTab::General);
    }
    if (open_screenshot) {
        app.screenshot.BeginCapture(app.manager.GetConfig());
    }
    if (!upgraded_version.empty()) {
        app.hud_wnd.ShowBottomToast("\xE5\x8D\x93\xE8\xBE\x93\xE5\x85\xA5\xE6\xB3\x95\xE5\xB7\xB2\xE6\x97\xA0\xE6\x84\x9F\xE5\x8D\x87\xE7\xBA\xA7\xE8\x87\xB3 v" + upgraded_version, 2800);
    }

    MSG msg{};
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }

    if (app.host_hwnd) {
        KillTimer(app.host_hwnd, kUpdateStartupTimerId);
        KillTimer(app.host_hwnd, kUpdatePeriodicTimerId);
    }
    app.updater.Shutdown();
    app.pipe_server->Stop();
    app.tray.Destroy();
    app.screenshot.Shutdown();
    app.prefs_wnd.Destroy();
    app.update_dialog_wnd.Destroy();
    app.status_bar_wnd.Destroy();
    app.hud_wnd.Destroy();
    app.candidate_wnd.Destroy();
    if (app.host_hwnd) {
        DestroyWindow(app.host_hwnd);
        app.host_hwnd = nullptr;
    }
    app.manager.Shutdown();

    if (singleton_mutex) {
        ReleaseMutex(singleton_mutex);
        CloseHandle(singleton_mutex);
    }
    CoUninitialize();
    return 0;
}

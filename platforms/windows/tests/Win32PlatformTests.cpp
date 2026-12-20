#include "../src/broker/AutoUpdater.h"
#include "../src/broker/BrokerPipeServer.h"
#include "../src/broker/FloatingStatusBarWindow.h"
#include "../src/broker/ScreenshotOverlay.h"
#include "../src/tip/TipBrokerClient.h"
#include "ZhuoBrokerProtocol.h"
#include "ZhuoBrokerSessionManager.h"
#include "ZhuoGuids.h"
#include "ZhuoTextService.h"

#include <ctffunc.h>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

namespace {

int g_win32_failures = 0;

#define WIN_CHECK(cond)                                                                           \
    do {                                                                                          \
        if (!(cond)) {                                                                            \
            std::cerr << "[WIN32 FAIL] " << __FILE__ << ":" << __LINE__ << " -> " << #cond << "\n"; \
            ++g_win32_failures;                                                                   \
        }                                                                                         \
    } while (0)

} // namespace

int RunWin32PlatformTests(const std::string& dict_path) {
    using namespace zhuo::win;
    std::cout << "  [win32] Running Named Pipe, AppContainer SDDL, COM TIP & WIC PNG tests...\n";

    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

    // 1) AppContainer / LPAC SDDL creation
    SECURITY_ATTRIBUTES sa{};
    PSECURITY_DESCRIPTOR sd = nullptr;
    WIN_CHECK(CreateBrokerPipeSecurityAttributes(sa, sd));
    WIN_CHECK(sd != nullptr);
    if (sd) LocalFree(sd);

    // 2) Live Named Pipe server + TipBrokerClient transaction test
    const std::wstring test_pipe = L"\\\\.\\pipe\\ZhuoInputBrokerWin32Test_" + std::to_wstring(GetCurrentProcessId());
    const std::filesystem::path tmp_dir = std::filesystem::temp_directory_path() / "zhuo_win32_pipe_test";
    std::error_code ec;
    std::filesystem::remove_all(tmp_dir, ec);
    std::filesystem::create_directories(tmp_dir, ec);

    BrokerSessionManager mgr;
    WIN_CHECK(mgr.Initialize(dict_path, tmp_dir.string()));

    BrokerPipeServer server(&mgr, [](UiEffects) {});
    WIN_CHECK(server.Start(test_pipe));

    HANDLE pipe = INVALID_HANDLE_VALUE;
    for (int i = 0; i < 20; ++i) {
        if (WaitNamedPipeW(test_pipe.c_str(), 100)) {
            pipe = CreateFileW(test_pipe.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, 0, nullptr);
            if (pipe != INVALID_HANDLE_VALUE) break;
        }
        Sleep(25);
    }
    WIN_CHECK(pipe != INVALID_HANDLE_VALUE);
    if (pipe != INVALID_HANDLE_VALUE) {
        DWORD mode = PIPE_READMODE_MESSAGE;
        SetNamedPipeHandleState(pipe, &mode, nullptr, nullptr);
        const auto req = EncodeOpenSessionRequest({GetCurrentProcessId(), 0, "notepad.exe"}, 1);
        std::vector<uint8_t> rep(4096);
        DWORD read_bytes = 0;
        WIN_CHECK(TransactNamedPipe(pipe, const_cast<uint8_t*>(req.data()), static_cast<DWORD>(req.size()), rep.data(), static_cast<DWORD>(rep.size()), &read_bytes, nullptr));
        rep.resize(read_bytes);
        OpenSessionReply orep{};
        WIN_CHECK(DecodeOpenSessionReply(rep.data(), rep.size(), orep));
        WIN_CHECK(orep.session_id != 0);
        CloseHandle(pipe);
    }

    server.Stop();
    mgr.Shutdown();
    std::filesystem::remove_all(tmp_dir, ec);

    // 3) Dynamic COM verification against zhuo_tip*.dll beside ZhuoWinTests.exe
    wchar_t exe_path[MAX_PATH * 2]{};
    const DWORD exe_len = GetModuleFileNameW(nullptr, exe_path, static_cast<DWORD>(sizeof(exe_path) / sizeof(exe_path[0])));
    if (exe_len > 0) {
        const std::filesystem::path exe_dir = std::filesystem::path(std::wstring(exe_path, exe_len)).parent_path();
#if defined(_M_ARM64) || defined(__aarch64__)
        const std::filesystem::path tip_path = exe_dir / L"zhuo_tip_arm64.dll";
#else
        const std::filesystem::path tip_path = exe_dir / L"zhuo_tip64.dll";
#endif
        HMODULE tip_mod = LoadLibraryW(tip_path.c_str());
        WIN_CHECK(tip_mod != nullptr);
        if (tip_mod) {
            using DllGetClassObjectFn = HRESULT(STDAPICALLTYPE*)(REFCLSID, REFIID, void**);
            using DllCanUnloadNowFn = HRESULT(STDAPICALLTYPE*)(void);
            auto get_cls = reinterpret_cast<DllGetClassObjectFn>(GetProcAddress(tip_mod, "DllGetClassObject"));
            auto can_unload = reinterpret_cast<DllCanUnloadNowFn>(GetProcAddress(tip_mod, "DllCanUnloadNow"));
            WIN_CHECK(get_cls != nullptr);
            WIN_CHECK(can_unload != nullptr);
            if (get_cls && can_unload) {
                WIN_CHECK(can_unload() == S_OK);
                IClassFactory* factory = nullptr;
                WIN_CHECK(SUCCEEDED(get_cls(CLSID_ZhuoTextService, IID_IClassFactory, reinterpret_cast<void**>(&factory))));
                WIN_CHECK(factory != nullptr);
                if (factory) {
                    WIN_CHECK(can_unload() == S_FALSE);
                    ITfTextInputProcessorEx* tip = nullptr;
                    WIN_CHECK(SUCCEEDED(factory->CreateInstance(nullptr, IID_ITfTextInputProcessorEx, reinterpret_cast<void**>(&tip))));
                    WIN_CHECK(tip != nullptr);
                    if (tip) {
                        auto check_qi = [tip](REFIID iid) {
                            IUnknown* unk = nullptr;
                            const HRESULT hr = tip->QueryInterface(iid, reinterpret_cast<void**>(&unk));
                            WIN_CHECK(SUCCEEDED(hr) && unk != nullptr);
                            if (unk) unk->Release();
                        };
                        check_qi(IID_ITfThreadMgrEventSink);
                        check_qi(IID_ITfKeyEventSink);
                        check_qi(IID_ITfCompositionSink);
                        check_qi(IID_ITfDisplayAttributeProvider);
                        check_qi(IID_ITfLangBarItemButton);
                        check_qi(IID_ITfSource);
                        check_qi(IID_ITfCompartmentEventSink);
                        tip->Release();
                    }
                    factory->Release();
                }
                WIN_CHECK(can_unload() == S_OK);
            }
            FreeLibrary(tip_mod);
        }
    }

    // 4) WIC offscreen PNG encoding
    std::vector<uint8_t> bgra(16 * 16 * 4, 0xFF);
    std::vector<uint8_t> png;
    WIN_CHECK(EncodeBgraBufferToPng(bgra.data(), 16, 16, png));
    WIN_CHECK(png.size() > 16);
    WIN_CHECK(png[0] == 0x89 && png[1] == 'P' && png[2] == 'N' && png[3] == 'G');

    // 5) BCrypt SHA-256 verification + stale .old sweep
    const std::filesystem::path upd_tmp = std::filesystem::temp_directory_path() / "zhuo_win32_upd_test";
    std::filesystem::remove_all(upd_tmp, ec);
    std::filesystem::create_directories(upd_tmp, ec);
    {
        std::ofstream f1(upd_tmp / "abc.bin", std::ios::binary);
        f1 << "abc";
        std::ofstream f2(upd_tmp / "zhuo_tip64.dll.123.old", std::ios::binary);
        f2 << "stale";
    }
    WIN_CHECK(ComputeFileSha256Hex(upd_tmp / "abc.bin") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    SweepStaleOldFiles(upd_tmp);
    WIN_CHECK(!std::filesystem::exists(upd_tmp / "zhuo_tip64.dll.123.old"));
    WIN_CHECK(std::filesystem::exists(upd_tmp / "abc.bin"));
    std::filesystem::remove_all(upd_tmp, ec);

    // 6) Floating status bar button clicks deliver callbacks
    {
        std::vector<StatusBarButtonId> clicks;
        FloatingStatusBarWindow bar;
        WIN_CHECK(bar.Create(
            GetModuleHandleW(nullptr),
            FloatingStatusBarWindow::Callbacks{
                [&clicks](StatusBarButtonId id) { clicks.push_back(id); },
                {},
                {}
            }
        ));
        WinAppConfig cfg;
        cfg.show_status_bar = true;
        StatusBarVisualState st;
        st.screenshot_enabled = true;
        bar.ShowOrUpdate(st, cfg);
        WIN_CHECK(bar.IsVisible());

        RECT rc{};
        GetClientRect(bar.Hwnd(), &rc);
        const float w = static_cast<float>(rc.right);
        const float scale = (GetDpiForWindow(bar.Hwnd()) > 0) ? (static_cast<float>(GetDpiForWindow(bar.Hwnd())) / 96.0f) : 1.0f;
        const int y = static_cast<int>(17.0f * scale);
        auto click = [&](int x) {
            const LPARAM pt = MAKELPARAM(x, y);
            SendMessageW(bar.Hwnd(), WM_LBUTTONDOWN, MK_LBUTTON, pt);
            SendMessageW(bar.Hwnd(), WM_LBUTTONUP, 0, pt);
        };
        click(static_cast<int>(w - 48.0f * scale)); // Screenshot
        click(static_cast<int>(w - 19.0f * scale)); // Preferences
        WIN_CHECK(clicks.size() == 2);
        if (clicks.size() == 2) {
            WIN_CHECK(clicks[0] == StatusBarButtonId::Screenshot);
            WIN_CHECK(clicks[1] == StatusBarButtonId::Preferences);
        }
        bar.Destroy();
    }

    CoUninitialize();
    return g_win32_failures;
}

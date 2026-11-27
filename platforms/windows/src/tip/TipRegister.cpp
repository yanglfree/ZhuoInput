#include "ZhuoGuids.h"
#include "ZhuoTextService.h"

#include <shlwapi.h>
#include <string>

namespace zhuo::win {

namespace {

std::wstring GetModulePath(HINSTANCE hInst) {
    wchar_t buf[MAX_PATH * 2]{};
    const DWORD len = GetModuleFileNameW(hInst, buf, static_cast<DWORD>(sizeof(buf) / sizeof(buf[0])));
    return len > 0 ? std::wstring(buf, len) : std::wstring();
}

std::wstring GetBrokerIconPath(const std::wstring& tip_dll_path) {
    const size_t slash = tip_dll_path.find_last_of(L"\\/");
    if (slash == std::wstring::npos) return tip_dll_path;
    const std::wstring candidate = tip_dll_path.substr(0, slash + 1) + L"ZhuoBroker.exe";
    if (GetFileAttributesW(candidate.c_str()) != INVALID_FILE_ATTRIBUTES) {
        return candidate;
    }
    return tip_dll_path;
}

LONG RegisterClsidUnderRoot(HKEY root, const std::wstring& dll_path) {
    const std::wstring base = std::wstring(L"Software\\Classes\\CLSID\\") + ZHUO_TIP_CLSID_STR;
    HKEY hKey = nullptr;
    LONG rc = RegCreateKeyExW(root, base.c_str(), 0, nullptr, REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr, &hKey, nullptr);
    if (rc != ERROR_SUCCESS) return rc;
    RegSetValueExW(
        hKey,
        nullptr,
        0,
        REG_SZ,
        reinterpret_cast<const BYTE*>(ZHUO_IME_DISPLAY_NAME),
        static_cast<DWORD>((wcslen(ZHUO_IME_DISPLAY_NAME) + 1) * sizeof(wchar_t))
    );
    RegCloseKey(hKey);

    const std::wstring inproc = base + L"\\InprocServer32";
    rc = RegCreateKeyExW(root, inproc.c_str(), 0, nullptr, REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr, &hKey, nullptr);
    if (rc != ERROR_SUCCESS) return rc;
    RegSetValueExW(
        hKey,
        nullptr,
        0,
        REG_SZ,
        reinterpret_cast<const BYTE*>(dll_path.c_str()),
        static_cast<DWORD>((dll_path.size() + 1) * sizeof(wchar_t))
    );
    const wchar_t* model = L"Apartment";
    RegSetValueExW(
        hKey,
        L"ThreadingModel",
        0,
        REG_SZ,
        reinterpret_cast<const BYTE*>(model),
        static_cast<DWORD>((wcslen(model) + 1) * sizeof(wchar_t))
    );
    RegCloseKey(hKey);
    return ERROR_SUCCESS;
}

void UnregisterClsidUnderRoot(HKEY root) {
    const std::wstring base = std::wstring(L"Software\\Classes\\CLSID\\") + ZHUO_TIP_CLSID_STR;
    SHDeleteKeyW(root, base.c_str());
}

const GUID* kTipCategories[] = {
    &ZHUO_TFCAT_TIP_KEYBOARD,
    &ZHUO_TFCAT_TIPCAP_SECUREMODE,
    &ZHUO_TFCAT_TIPCAP_UIELEMENTENABLED,
    &ZHUO_TFCAT_TIPCAP_INPUTMODECOMPARTMENT,
    &ZHUO_TFCAT_TIPCAP_COMLESS,
    &ZHUO_TFCAT_TIPCAP_IMMERSIVESUPPORT,
    &ZHUO_TFCAT_TIPCAP_SYSTRAYSUPPORT,
    &ZHUO_TFCAT_DISPLAYATTRIBUTEPROVIDER,
};

} // namespace

HRESULT RegisterTipServer() {
    const std::wstring dll_path = GetModulePath(g_tip_hinstance);
    if (dll_path.empty()) return E_FAIL;

    LONG rc = RegisterClsidUnderRoot(HKEY_LOCAL_MACHINE, dll_path);
    if (rc == ERROR_ACCESS_DENIED) {
        rc = RegisterClsidUnderRoot(HKEY_CURRENT_USER, dll_path);
    }
    if (rc != ERROR_SUCCESS) {
        return HRESULT_FROM_WIN32(rc);
    }

    const std::wstring icon_path = GetBrokerIconPath(dll_path);

    bool com_init = false;
    HRESULT hr_init = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (SUCCEEDED(hr_init)) {
        com_init = true;
    }

    HRESULT hr = S_OK;
    ITfInputProcessorProfiles* profiles = nullptr;
    hr = CoCreateInstance(
        CLSID_TF_InputProcessorProfiles,
        nullptr,
        CLSCTX_INPROC_SERVER,
        IID_ITfInputProcessorProfiles,
        reinterpret_cast<void**>(&profiles)
    );
    if (SUCCEEDED(hr) && profiles) {
        hr = profiles->Register(CLSID_ZhuoTextService);

        if (SUCCEEDED(hr)) {
            ITfInputProcessorProfileMgr* profile_mgr = nullptr;
            if (SUCCEEDED(profiles->QueryInterface(IID_ITfInputProcessorProfileMgr, reinterpret_cast<void**>(&profile_mgr))) && profile_mgr) {
                hr = profile_mgr->RegisterProfile(
                    CLSID_ZhuoTextService,
                    ZHUO_LANGID_ZH_CN,
                    GUID_ZhuoChineseProfile,
                    ZHUO_IME_DISPLAY_NAME,
                    static_cast<ULONG>(wcslen(ZHUO_IME_DISPLAY_NAME)),
                    icon_path.c_str(),
                    static_cast<ULONG>(icon_path.size()),
                    0,
                    nullptr,
                    0,
                    TRUE,
                    0
                );
                profile_mgr->Release();
            } else {
                hr = profiles->AddLanguageProfile(
                    CLSID_ZhuoTextService,
                    ZHUO_LANGID_ZH_CN,
                    GUID_ZhuoChineseProfile,
                    ZHUO_IME_DISPLAY_NAME,
                    static_cast<ULONG>(wcslen(ZHUO_IME_DISPLAY_NAME)),
                    icon_path.c_str(),
                    static_cast<ULONG>(icon_path.size()),
                    0
                );
            }
        }

        if (SUCCEEDED(hr)) {
            profiles->EnableLanguageProfile(CLSID_ZhuoTextService, ZHUO_LANGID_ZH_CN, GUID_ZhuoChineseProfile, TRUE);
            profiles->EnableLanguageProfileByDefault(CLSID_ZhuoTextService, ZHUO_LANGID_ZH_CN, GUID_ZhuoChineseProfile, TRUE);
        }
        profiles->Release();
    }

    if (SUCCEEDED(hr)) {
        ITfCategoryMgr* cat_mgr = nullptr;
        hr = CoCreateInstance(CLSID_TF_CategoryMgr, nullptr, CLSCTX_INPROC_SERVER, IID_ITfCategoryMgr, reinterpret_cast<void**>(&cat_mgr));
        if (SUCCEEDED(hr) && cat_mgr) {
            for (const GUID* cat : kTipCategories) {
                const HRESULT cat_hr = cat_mgr->RegisterCategory(CLSID_ZhuoTextService, *cat, CLSID_ZhuoTextService);
                if (FAILED(cat_hr)) {
                    hr = cat_hr;
                }
            }
            cat_mgr->Release();
        }
    }

    if (com_init) {
        CoUninitialize();
    }
    return hr;
}

HRESULT UnregisterTipServer() {
    bool com_init = false;
    HRESULT hr_init = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (SUCCEEDED(hr_init)) {
        com_init = true;
    }

    ITfCategoryMgr* cat_mgr = nullptr;
    if (SUCCEEDED(CoCreateInstance(CLSID_TF_CategoryMgr, nullptr, CLSCTX_INPROC_SERVER, IID_ITfCategoryMgr, reinterpret_cast<void**>(&cat_mgr))) && cat_mgr) {
        for (const GUID* cat : kTipCategories) {
            cat_mgr->UnregisterCategory(CLSID_ZhuoTextService, *cat, CLSID_ZhuoTextService);
        }
        cat_mgr->Release();
    }

    ITfInputProcessorProfiles* profiles = nullptr;
    if (SUCCEEDED(CoCreateInstance(CLSID_TF_InputProcessorProfiles, nullptr, CLSCTX_INPROC_SERVER, IID_ITfInputProcessorProfiles, reinterpret_cast<void**>(&profiles))) && profiles) {
        ITfInputProcessorProfileMgr* profile_mgr = nullptr;
        if (SUCCEEDED(profiles->QueryInterface(IID_ITfInputProcessorProfileMgr, reinterpret_cast<void**>(&profile_mgr))) && profile_mgr) {
            profile_mgr->UnregisterProfile(CLSID_ZhuoTextService, ZHUO_LANGID_ZH_CN, GUID_ZhuoChineseProfile, 0);
            profile_mgr->Release();
        }
        profiles->Unregister(CLSID_ZhuoTextService);
        profiles->Release();
    }

    if (com_init) {
        CoUninitialize();
    }

    UnregisterClsidUnderRoot(HKEY_LOCAL_MACHINE);
    UnregisterClsidUnderRoot(HKEY_CURRENT_USER);
    return S_OK;
}

} // namespace zhuo::win

#include "TipBrokerClient.h"
#include "ZhuoGuids.h"
#include "ZhuoTextService.h"

#include <olectl.h>

namespace zhuo::win {

namespace {

enum LangBarMenuId : UINT {
    ID_LANGBAR_TOGGLE_MODE = 1001,
    ID_LANGBAR_TOGGLE_CHARSET = 1002,
    ID_LANGBAR_TOGGLE_PUNCT = 1003,
    ID_LANGBAR_TOGGLE_ORIENT = 1004,
    ID_LANGBAR_SCREENSHOT = 1005,
    ID_LANGBAR_IMPORT_LEXICON = 1006,
    ID_LANGBAR_PREFERENCES = 1007,
};

} // namespace

void ZhuoTextService::InitLangBarItem() {
    if (!thread_mgr_) return;
    ITfLangBarItemMgr* mgr = nullptr;
    if (SUCCEEDED(thread_mgr_->QueryInterface(IID_ITfLangBarItemMgr, reinterpret_cast<void**>(&mgr))) && mgr) {
        mgr->AddItem(static_cast<ITfLangBarItemButton*>(this));
        mgr->Release();
    }
}

void ZhuoTextService::UninitLangBarItem() {
    if (!thread_mgr_) return;
    ITfLangBarItemMgr* mgr = nullptr;
    if (SUCCEEDED(thread_mgr_->QueryInterface(IID_ITfLangBarItemMgr, reinterpret_cast<void**>(&mgr))) && mgr) {
        mgr->RemoveItem(static_cast<ITfLangBarItemButton*>(this));
        mgr->Release();
    }
    if (langbar_sink_) {
        langbar_sink_->Release();
        langbar_sink_ = nullptr;
    }
}

void ZhuoTextService::NotifyLangBarUpdate() {
    if (langbar_sink_) {
        langbar_sink_->OnUpdate(TF_LBI_ICON | TF_LBI_TEXT | TF_LBI_TOOLTIP);
    }
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::GetInfo(TF_LANGBARITEMINFO* pInfo) {
    if (!pInfo) return E_INVALIDARG;
    pInfo->clsidService = CLSID_ZhuoTextService;
    pInfo->guidItem = ZHUO_GUID_LBI_INPUTMODE;
    pInfo->dwStyle = TF_LBI_STYLE_BTN_BUTTON | TF_LBI_STYLE_SHOWNINTRAY;
    pInfo->ulSort = 0;
    wcscpy_s(pInfo->szDescription, ZHUO_IME_DISPLAY_NAME);
    return S_OK;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::GetStatus(DWORD* pdwStatus) {
    if (!pdwStatus) return E_INVALIDARG;
    *pdwStatus = 0;
    return S_OK;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::Show(BOOL /*fShow*/) {
    return E_NOTIMPL;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::GetTooltipString(BSTR* pbstrToolTip) {
    if (!pbstrToolTip) return E_INVALIDARG;
    const wchar_t* tip = (input_mode_ == 0)
        ? L"\u5353\u8F93\u5165\u6CD5 (\u4E2D\u6587\u6A21\u5F0F)"
        : L"\u5353\u8F93\u5165\u6CD5 (\u82F1\u6587\u6A21\u5F0F)";
    *pbstrToolTip = SysAllocString(tip);
    return *pbstrToolTip ? S_OK : E_OUTOFMEMORY;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnClick(TfLBIClick click, POINT /*pt*/, const RECT* /*prcArea*/) {
    if (click == TF_LBI_CLK_LEFT && broker_ && EnsureSessionOpened()) {
        KeyResultPayload res{};
        if (broker_->ToggleMode(session_id_, ToggleCommandKind::InputMode, res)) {
            UpdateModeStateFromResult(res);
            if (thread_mgr_) {
                ITfDocumentMgr* doc = nullptr;
                if (SUCCEEDED(thread_mgr_->GetFocus(&doc)) && doc) {
                    ITfContext* ctx = nullptr;
                    if (SUCCEEDED(doc->GetTop(&ctx)) && ctx) {
                        ApplyResultAsync(ctx, res);
                        ctx->Release();
                    }
                    doc->Release();
                }
            }
        }
    }
    return S_OK;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::InitMenu(ITfMenu* pMenu) {
    if (!pMenu) return E_INVALIDARG;
    const wchar_t* mode_lbl = (input_mode_ == 0) ? L"\u5207\u6362\u4E3A\u82F1\u6587 (Shift)" : L"\u5207\u6362\u4E3A\u4E2D\u6587 (Shift)";
    const wchar_t* charset_lbl = (charset_mode_ == 1) ? L"\u5207\u6362\u4E3A\u7B80\u4F53 (Ctrl+Shift+F)" : L"\u5207\u6362\u4E3A\u7E41\u4F53 (Ctrl+Shift+F)";
    const wchar_t* punct_lbl = (punctuation_mode_ == 0) ? L"\u5207\u6362\u4E3A\u82F1\u6587\u6807\u70B9 (Ctrl+.)" : L"\u5207\u6362\u4E3A\u4E2D\u6587\u6807\u70B9 (Ctrl+.)";
    const wchar_t* orient_lbl = L"\u5019\u9009\u7A97\uFF1A\u5207\u6362\u6A2A\u6392 / \u7AD6\u6392";
    const wchar_t* shot_lbl = L"\u622A\u56FE (\u4EFF\u5FAE\u4FE1)";
    const wchar_t* import_lbl = L"\u5BFC\u5165\u641C\u72D7\u7EC6\u80DE\u8BCD\u5E93 (.scel) / Rime \u8BCD\u5E93...";
    const wchar_t* prefs_lbl = L"\u5353\u8F93\u5165\u6CD5\u504F\u597D\u8BBE\u7F6E...";

    pMenu->AddMenuItem(ID_LANGBAR_TOGGLE_MODE, 0, nullptr, nullptr, mode_lbl, static_cast<ULONG>(wcslen(mode_lbl)), nullptr);
    pMenu->AddMenuItem(ID_LANGBAR_TOGGLE_CHARSET, 0, nullptr, nullptr, charset_lbl, static_cast<ULONG>(wcslen(charset_lbl)), nullptr);
    pMenu->AddMenuItem(ID_LANGBAR_TOGGLE_PUNCT, 0, nullptr, nullptr, punct_lbl, static_cast<ULONG>(wcslen(punct_lbl)), nullptr);
    pMenu->AddMenuItem(ID_LANGBAR_TOGGLE_ORIENT, 0, nullptr, nullptr, orient_lbl, static_cast<ULONG>(wcslen(orient_lbl)), nullptr);
    pMenu->AddMenuItem(0, TF_LBMENUF_SEPARATOR, nullptr, nullptr, L"", 0, nullptr);
    pMenu->AddMenuItem(ID_LANGBAR_SCREENSHOT, 0, nullptr, nullptr, shot_lbl, static_cast<ULONG>(wcslen(shot_lbl)), nullptr);
    pMenu->AddMenuItem(0, TF_LBMENUF_SEPARATOR, nullptr, nullptr, L"", 0, nullptr);
    pMenu->AddMenuItem(ID_LANGBAR_IMPORT_LEXICON, 0, nullptr, nullptr, import_lbl, static_cast<ULONG>(wcslen(import_lbl)), nullptr);
    pMenu->AddMenuItem(ID_LANGBAR_PREFERENCES, 0, nullptr, nullptr, prefs_lbl, static_cast<ULONG>(wcslen(prefs_lbl)), nullptr);
    return S_OK;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnMenuSelect(UINT wID) {
    if (!broker_) return S_OK;
    if (wID == ID_LANGBAR_PREFERENCES) {
        broker_->SendControlCommand(BrokerControlKind::OpenPreferences);
        return S_OK;
    }
    if (wID == ID_LANGBAR_IMPORT_LEXICON) {
        broker_->SendControlCommand(BrokerControlKind::OpenPreferences, "lexicon");
        return S_OK;
    }
    if (wID == ID_LANGBAR_SCREENSHOT) {
        broker_->SendControlCommand(BrokerControlKind::BeginScreenshot);
        return S_OK;
    }
    if (!EnsureSessionOpened()) return S_OK;

    ToggleCommandKind kind = ToggleCommandKind::InputMode;
    if (wID == ID_LANGBAR_TOGGLE_CHARSET) kind = ToggleCommandKind::Charset;
    else if (wID == ID_LANGBAR_TOGGLE_PUNCT) kind = ToggleCommandKind::Punctuation;
    else if (wID == ID_LANGBAR_TOGGLE_ORIENT) kind = ToggleCommandKind::Orientation;
    else if (wID != ID_LANGBAR_TOGGLE_MODE) return S_OK;

    KeyResultPayload res{};
    if (broker_->ToggleMode(session_id_, kind, res)) {
        UpdateModeStateFromResult(res);
        if (thread_mgr_) {
            ITfDocumentMgr* doc = nullptr;
            if (SUCCEEDED(thread_mgr_->GetFocus(&doc)) && doc) {
                ITfContext* ctx = nullptr;
                if (SUCCEEDED(doc->GetTop(&ctx)) && ctx) {
                    ApplyResultAsync(ctx, res);
                    ctx->Release();
                }
                doc->Release();
            }
        }
    }
    return S_OK;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::GetIcon(HICON* phIcon) {
    if (!phIcon) return E_INVALIDARG;
    *phIcon = nullptr;
    return S_FALSE;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::GetText(BSTR* pbstrText) {
    if (!pbstrText) return E_INVALIDARG;
    *pbstrText = SysAllocString(input_mode_ == 0 ? L"\u4E2D" : L"\u82F1");
    return *pbstrText ? S_OK : E_OUTOFMEMORY;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::AdviseSink(REFIID riid, IUnknown* punk, DWORD* pdwCookie) {
    if (!punk || !pdwCookie) return E_INVALIDARG;
    *pdwCookie = TF_INVALID_COOKIE;
    if (!IsEqualIID(riid, IID_ITfLangBarItemSink)) {
        return CONNECT_E_CANNOTCONNECT;
    }
    if (langbar_sink_) {
        return CONNECT_E_ADVISELIMIT;
    }
    ITfLangBarItemSink* sink = nullptr;
    if (FAILED(punk->QueryInterface(IID_ITfLangBarItemSink, reinterpret_cast<void**>(&sink))) || !sink) {
        return E_NOINTERFACE;
    }
    langbar_sink_ = sink;
    *pdwCookie = 1;
    return S_OK;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::UnadviseSink(DWORD dwCookie) {
    if (dwCookie != 1 || !langbar_sink_) {
        return CONNECT_E_NOCONNECTION;
    }
    langbar_sink_->Release();
    langbar_sink_ = nullptr;
    return S_OK;
}

} // namespace zhuo::win

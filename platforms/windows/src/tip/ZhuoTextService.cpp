#include "TipBrokerClient.h"
#include "TipEditSession.h"
#include "ZhuoGuids.h"
#include "ZhuoTextService.h"

#include <new>

namespace zhuo::win {

namespace {

std::string CurrentProcessImageUtf8() {
    wchar_t buf[MAX_PATH * 2]{};
    const DWORD len = GetModuleFileNameW(nullptr, buf, static_cast<DWORD>(sizeof(buf) / sizeof(buf[0])));
    if (len == 0) return {};
    return WideToUtf8(std::wstring(buf, len));
}

uint64_t CurrentUnixTimestampMs() {
    FILETIME ft{};
    GetSystemTimeAsFileTime(&ft);
    ULARGE_INTEGER uli{};
    uli.LowPart = ft.dwLowDateTime;
    uli.HighPart = ft.dwHighDateTime;
    // Windows FILETIME epoch (1601-01-01) -> Unix epoch (1970-01-01) in 100ns ticks
    constexpr uint64_t kEpochDiff = 116444736000000000ULL;
    if (uli.QuadPart < kEpochDiff) return 0;
    return (uli.QuadPart - kEpochDiff) / 10000ULL;
}

int16_t CurrentTimezoneOffsetMinutes() {
    TIME_ZONE_INFORMATION tzi{};
    const DWORD res = GetTimeZoneInformation(&tzi);
    LONG bias = tzi.Bias;
    if (res == TIME_ZONE_ID_DAYLIGHT) bias += tzi.DaylightBias;
    else if (res == TIME_ZONE_ID_STANDARD) bias += tzi.StandardBias;
    // Win32 Bias is UTC - local; Rust tz_offset_minutes is local - UTC
    return static_cast<int16_t>(-bias);
}

uint32_t ExtractUnicodeFromKey(WPARAM wParam, LPARAM lParam, const BYTE key_state[256]) {
    const UINT vk = static_cast<UINT>(wParam);
    const UINT scan = static_cast<UINT>((lParam >> 16) & 0xFFu);
    const HKL hkl = GetKeyboardLayout(0);
    wchar_t chars[8]{};
    // Flag bit 2 (0x4): do not modify dead-key keyboard state (Win10 1607+)
    int n = ToUnicodeEx(vk, scan, key_state, chars, 8, 0x4, hkl);
    const bool ctrl_or_alt = (key_state[VK_CONTROL] & 0x80) != 0 || (key_state[VK_MENU] & 0x80) != 0;
    if (n == 0 && !ctrl_or_alt) {
        // Older Windows 10 builds (<1607) may reject flag 0x4; fall back for non-dead keys.
        const UINT mapped = MapVirtualKeyExW(vk, MAPVK_VK_TO_CHAR, hkl);
        if ((mapped & 0x80000000u) == 0) {
            n = ToUnicodeEx(vk, scan, key_state, chars, 8, 0, hkl);
        }
    }
    if ((n <= 0 || chars[0] < 0x20) && ctrl_or_alt) {
        BYTE clean_state[256]{};
        for (int i = 0; i < 256; ++i) clean_state[i] = key_state[i];
        clean_state[VK_CONTROL] = 0;
        clean_state[VK_LCONTROL] = 0;
        clean_state[VK_RCONTROL] = 0;
        clean_state[VK_MENU] = 0;
        clean_state[VK_LMENU] = 0;
        clean_state[VK_RMENU] = 0;
        wchar_t clean_chars[8]{};
        int clean_n = ToUnicodeEx(vk, scan, clean_state, clean_chars, 8, 0x4, hkl);
        if (clean_n == 0 && (MapVirtualKeyExW(vk, MAPVK_VK_TO_CHAR, hkl) & 0x80000000u) == 0) {
            clean_n = ToUnicodeEx(vk, scan, clean_state, clean_chars, 8, 0, hkl);
        }
        if (clean_n > 0 && clean_chars[0] >= 0x20) {
            return static_cast<uint32_t>(clean_chars[0]);
        }
    }
    if (n > 0) {
        return static_cast<uint32_t>(chars[0]);
    }
    return 0;
}

} // namespace

ZhuoTextService::ZhuoTextService() {
    TipDllAddRef();
    app_id_ = CurrentProcessImageUtf8();
    broker_ = std::make_unique<TipBrokerClient>(g_tip_hinstance);
}

ZhuoTextService::~ZhuoTextService() {
    ClearCompositionRef();
    DestroyCallbackWindow();
    if (thread_mgr_) {
        thread_mgr_->Release();
        thread_mgr_ = nullptr;
    }
    TipDllRelease();
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::QueryInterface(REFIID riid, void** ppvObj) {
    if (!ppvObj) return E_INVALIDARG;
    *ppvObj = nullptr;

    if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_ITfTextInputProcessor) || IsEqualIID(riid, IID_ITfTextInputProcessorEx)) {
        *ppvObj = static_cast<ITfTextInputProcessorEx*>(this);
    } else if (IsEqualIID(riid, IID_ITfThreadMgrEventSink)) {
        *ppvObj = static_cast<ITfThreadMgrEventSink*>(this);
    } else if (IsEqualIID(riid, IID_ITfKeyEventSink)) {
        *ppvObj = static_cast<ITfKeyEventSink*>(this);
    } else if (IsEqualIID(riid, IID_ITfCompositionSink)) {
        *ppvObj = static_cast<ITfCompositionSink*>(this);
    } else if (IsEqualIID(riid, IID_ITfDisplayAttributeProvider)) {
        *ppvObj = static_cast<ITfDisplayAttributeProvider*>(this);
    } else if (IsEqualIID(riid, IID_ITfLangBarItem) || IsEqualIID(riid, IID_ITfLangBarItemButton)) {
        *ppvObj = static_cast<ITfLangBarItemButton*>(this);
    } else if (IsEqualIID(riid, IID_ITfSource)) {
        *ppvObj = static_cast<ITfSource*>(this);
    } else if (IsEqualIID(riid, IID_ITfCompartmentEventSink)) {
        *ppvObj = static_cast<ITfCompartmentEventSink*>(this);
    }

    if (*ppvObj) {
        AddRef();
        return S_OK;
    }
    return E_NOINTERFACE;
}

ULONG STDMETHODCALLTYPE ZhuoTextService::AddRef() {
    return ref_count_.fetch_add(1, std::memory_order_relaxed) + 1;
}

ULONG STDMETHODCALLTYPE ZhuoTextService::Release() {
    const ULONG next = ref_count_.fetch_sub(1, std::memory_order_acq_rel) - 1;
    if (next == 0) {
        delete this;
    }
    return next;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::Activate(ITfThreadMgr* ptim, TfClientId tid) {
    return ActivateEx(ptim, tid, 0);
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::ActivateEx(ITfThreadMgr* ptim, TfClientId tid, DWORD /*dwFlags*/) {
    if (!ptim) return E_INVALIDARG;
    thread_mgr_ = ptim;
    thread_mgr_->AddRef();
    client_id_ = tid;

    ITfSource* source = nullptr;
    if (SUCCEEDED(thread_mgr_->QueryInterface(IID_ITfSource, reinterpret_cast<void**>(&source))) && source) {
        source->AdviseSink(IID_ITfThreadMgrEventSink, static_cast<ITfThreadMgrEventSink*>(this), &thread_mgr_cookie_);
        source->Release();
    }

    ITfKeystrokeMgr* key_mgr = nullptr;
    if (SUCCEEDED(thread_mgr_->QueryInterface(IID_ITfKeystrokeMgr, reinterpret_cast<void**>(&key_mgr))) && key_mgr) {
        key_mgr->AdviseKeyEventSink(client_id_, static_cast<ITfKeyEventSink*>(this), TRUE);
        key_mgr->Release();
    }

    InitDisplayAttributeAtom();
    InitCallbackWindow();
    InitLangBarItem();
    EnsureSessionOpened();
    InitOpenCloseCompartment();

    ITfDocumentMgr* focus_doc = nullptr;
    if (SUCCEEDED(thread_mgr_->GetFocus(&focus_doc)) && focus_doc) {
        OnSetFocus(focus_doc, nullptr);
        focus_doc->Release();
    }
    return S_OK;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::Deactivate() {
    if (broker_ && session_id_ != 0) {
        DeactivateSessionReply drep{};
        broker_->DeactivateSession(session_id_, drep);
        broker_->CloseSession(session_id_);
        session_id_ = 0;
    }
    if (broker_) broker_->Disconnect();

    key_cache_.Clear();
    ClearCompositionRef();
    UninitOpenCloseCompartment();
    UninitLangBarItem();
    DestroyCallbackWindow();

    if (thread_mgr_) {
        ITfKeystrokeMgr* key_mgr = nullptr;
        if (SUCCEEDED(thread_mgr_->QueryInterface(IID_ITfKeystrokeMgr, reinterpret_cast<void**>(&key_mgr))) && key_mgr) {
            key_mgr->UnadviseKeyEventSink(client_id_);
            key_mgr->Release();
        }
        if (thread_mgr_cookie_ != TF_INVALID_COOKIE) {
            ITfSource* source = nullptr;
            if (SUCCEEDED(thread_mgr_->QueryInterface(IID_ITfSource, reinterpret_cast<void**>(&source))) && source) {
                source->UnadviseSink(thread_mgr_cookie_);
                source->Release();
            }
            thread_mgr_cookie_ = TF_INVALID_COOKIE;
        }
        thread_mgr_->Release();
        thread_mgr_ = nullptr;
    }

    client_id_ = TF_CLIENTID_NULL;
    return S_OK;
}

void ZhuoTextService::SetComposition(ITfComposition* comp) {
    if (composition_ == comp) return;
    if (composition_) composition_->Release();
    composition_ = comp;
    if (composition_) composition_->AddRef();
}

void ZhuoTextService::ClearCompositionRef() {
    CancelDeferredCaretQuery();
    if (composition_) {
        composition_->Release();
        composition_ = nullptr;
    }
    ClearLastExactCaret();
}

void ZhuoTextService::ClearLastExactCaret() {
    has_exact_caret_ = false;
    last_exact_caret_ = CaretRectDto{};
}

void ZhuoTextService::UpdateModeStateFromResult(const KeyResultPayload& res) {
    const bool input_changed = (input_mode_ != res.input_mode);
    const bool changed = input_changed ||
                         (punctuation_mode_ != res.punctuation_mode) ||
                         (charset_mode_ != res.charset_mode);
    input_mode_ = res.input_mode;
    punctuation_mode_ = res.punctuation_mode;
    charset_mode_ = res.charset_mode;
    if (input_changed) {
        SyncOpenCloseCompartment();
    }
    if (changed) {
        NotifyLangBarUpdate();
    }
}

void ZhuoTextService::InitOpenCloseCompartment() {
    if (!thread_mgr_ || openclose_compartment_) return;
    ITfCompartmentMgr* comp_mgr = nullptr;
    if (FAILED(thread_mgr_->QueryInterface(IID_ITfCompartmentMgr, reinterpret_cast<void**>(&comp_mgr))) || !comp_mgr) {
        return;
    }
    ITfCompartment* comp = nullptr;
    if (SUCCEEDED(comp_mgr->GetCompartment(ZHUO_GUID_COMPARTMENT_KEYBOARD_OPENCLOSE, &comp)) && comp) {
        openclose_compartment_ = comp;
        ITfSource* source = nullptr;
        if (SUCCEEDED(openclose_compartment_->QueryInterface(IID_ITfSource, reinterpret_cast<void**>(&source))) && source) {
            source->AdviseSink(IID_ITfCompartmentEventSink, static_cast<ITfCompartmentEventSink*>(this), &openclose_cookie_);
            source->Release();
        }
        SyncOpenCloseCompartment();
    }
    comp_mgr->Release();
}

void ZhuoTextService::UninitOpenCloseCompartment() {
    if (openclose_compartment_) {
        if (openclose_cookie_ != TF_INVALID_COOKIE) {
            ITfSource* source = nullptr;
            if (SUCCEEDED(openclose_compartment_->QueryInterface(IID_ITfSource, reinterpret_cast<void**>(&source))) && source) {
                source->UnadviseSink(openclose_cookie_);
                source->Release();
            }
            openclose_cookie_ = TF_INVALID_COOKIE;
        }
        openclose_compartment_->Release();
        openclose_compartment_ = nullptr;
    }
}

void ZhuoTextService::SyncOpenCloseCompartment() {
    if (!openclose_compartment_) return;
    VARIANT var;
    VariantInit(&var);
    var.vt = VT_I4;
    var.lVal = (input_mode_ == 0) ? 1 : 0;
    updating_compartment_ = true;
    openclose_compartment_->SetValue(client_id_, &var);
    updating_compartment_ = false;
    VariantClear(&var);
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnChange(REFGUID rguid) {
    if (!IsEqualGUID(rguid, ZHUO_GUID_COMPARTMENT_KEYBOARD_OPENCLOSE) || updating_compartment_ || !openclose_compartment_) {
        return S_OK;
    }
    VARIANT var;
    VariantInit(&var);
    const HRESULT hr = openclose_compartment_->GetValue(&var);
    const bool want_chinese = SUCCEEDED(hr) && var.vt == VT_I4 && (var.lVal != 0);
    VariantClear(&var);
    if (FAILED(hr)) return S_OK;

    const bool currently_chinese = (input_mode_ == 0);
    if (want_chinese != currently_chinese && broker_ && EnsureSessionOpened()) {
        KeyResultPayload res{};
        if (broker_->ToggleMode(session_id_, ToggleCommandKind::InputMode, res)) {
            UpdateModeStateFromResult(res);
            if (thread_mgr_ && (res.has_commit || !res.preedit_text.empty() || composition_ != nullptr)) {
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

void ZhuoTextService::ReportCaretRectToBroker(const CaretRectDto& rect, bool is_exact) {
    if (rect.valid && is_exact) {
        last_exact_caret_ = rect;
        has_exact_caret_ = true;
    }
    if (broker_ && session_id_ != 0 && rect.valid) {
        broker_->UpdateCaretRect(session_id_, rect);
    }
}

namespace {

class TipReadCaretSession final : public ITfEditSession {
public:
    TipReadCaretSession(ZhuoTextService* service, ITfContext* context)
        : service_(service), context_(context) {
        if (service_) service_->AddRef();
        if (context_) context_->AddRef();
    }
    ~TipReadCaretSession() {
        if (context_) context_->Release();
        if (service_) service_->Release();
    }

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppvObj) override {
        if (!ppvObj) return E_INVALIDARG;
        *ppvObj = nullptr;
        if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_ITfEditSession)) {
            *ppvObj = static_cast<ITfEditSession*>(this);
            AddRef();
            return S_OK;
        }
        return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override {
        return ref_count_.fetch_add(1, std::memory_order_relaxed) + 1;
    }
    ULONG STDMETHODCALLTYPE Release() override {
        const ULONG next = ref_count_.fetch_sub(1, std::memory_order_acq_rel) - 1;
        if (next == 0) delete this;
        return next;
    }

    HRESULT STDMETHODCALLTYPE DoEditSession(TfEditCookie ec) override {
        if (!context_) return E_FAIL;
        ITfContextView* view = nullptr;
        if (FAILED(context_->GetActiveView(&view)) || !view) return E_FAIL;

        ITfRange* target_range = nullptr;
        if (service_ && service_->Composition()) {
            service_->Composition()->GetRange(&target_range);
        }
        if (!target_range) {
            TF_SELECTION sel{};
            ULONG fetched = 0;
            if (SUCCEEDED(context_->GetSelection(ec, TF_DEFAULT_SELECTION, 1, &sel, &fetched)) && fetched >= 1 && sel.range) {
                target_range = sel.range;
            }
        }

        if (target_range) {
            RECT rc{};
            BOOL clipped = FALSE;
            if (SUCCEEDED(view->GetTextExt(ec, target_range, &rc, &clipped)) &&
                ZhuoTextService::IsPlausibleTextExtRect(view, rc)) {
                if (rc.bottom <= rc.top) rc.bottom = rc.top + 18;
                rect_ = CaretRectDto{rc.left, rc.top, rc.right, rc.bottom, true};
            }
            target_range->Release();
        }
        view->Release();
        return S_OK;
    }

    const CaretRectDto& Rect() const { return rect_; }

private:
    std::atomic<ULONG> ref_count_{1};
    ZhuoTextService* service_ = nullptr;
    ITfContext* context_ = nullptr;
    CaretRectDto rect_{};
};

} // namespace

bool ZhuoTextService::InitCallbackWindow() {
    if (callback_hwnd_) return true;
    wm_pull_pending_ = RegisterWindowMessageW(ZHUO_TIP_PULL_MESSAGE_NAME);
    if (wm_pull_pending_ == 0) {
        wm_pull_pending_ = WM_APP + 0x42;
    }

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = &ZhuoTextService::CallbackWndProc;
    wc.hInstance = g_tip_hinstance;
    wc.lpszClassName = L"ZhuoTipCallbackMsgWnd";
    RegisterClassExW(&wc);

    callback_hwnd_ = CreateWindowExW(
        0,
        wc.lpszClassName,
        L"",
        0,
        0,
        0,
        0,
        0,
        HWND_MESSAGE,
        nullptr,
        g_tip_hinstance,
        this
    );
    if (callback_hwnd_) {
        ChangeWindowMessageFilterEx(callback_hwnd_, wm_pull_pending_, MSGFLT_ALLOW, nullptr);
    }
    return callback_hwnd_ != nullptr;
}

void ZhuoTextService::ScheduleDeferredCaretQuery() {
    if (!callback_hwnd_ || deferred_caret_timer_pending_) return;
    if (SetTimer(callback_hwnd_, 1 /*kDeferredCaretTimerId*/, 25, nullptr) != 0) {
        deferred_caret_timer_pending_ = true;
    }
}

void ZhuoTextService::CancelDeferredCaretQuery() {
    deferred_caret_timer_pending_ = false;
    if (!callback_hwnd_) return;
    KillTimer(callback_hwnd_, 1 /*kDeferredCaretTimerId*/);
}

void ZhuoTextService::HandleDeferredCaretTimer() {
    CancelDeferredCaretQuery();
    if (!composition_ || has_exact_caret_ || !thread_mgr_) return;

    ITfDocumentMgr* doc = nullptr;
    if (SUCCEEDED(thread_mgr_->GetFocus(&doc)) && doc) {
        ITfContext* ctx = nullptr;
        if (SUCCEEDED(doc->GetTop(&ctx)) && ctx) {
            auto* read_sess = new (std::nothrow) TipReadCaretSession(this, ctx);
            if (read_sess) {
                HRESULT hr_sess = S_OK;
                if (SUCCEEDED(ctx->RequestEditSession(client_id_, read_sess, TF_ES_SYNC | TF_ES_READ, &hr_sess)) &&
                    SUCCEEDED(hr_sess) && read_sess->Rect().valid) {
                    ReportCaretRectToBroker(read_sess->Rect(), true);
                    read_sess->Release();
                    ctx->Release();
                    doc->Release();
                    return;
                }
                read_sess->Release();
            }
            ctx->Release();
        }
        doc->Release();
    }

    if (!has_exact_caret_) {
        const CaretRectDto fb = QueryFallbackCaretRect();
        if (fb.valid) {
            ReportCaretRectToBroker(fb, false);
        }
    }
}

void ZhuoTextService::DestroyCallbackWindow() {
    if (callback_hwnd_) {
        CancelDeferredCaretQuery();
        DestroyWindow(callback_hwnd_);
        callback_hwnd_ = nullptr;
    }
}

LRESULT CALLBACK ZhuoTextService::CallbackWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_NCCREATE) {
        const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lParam);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
        return TRUE;
    }
    auto* self = reinterpret_cast<ZhuoTextService*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (self && msg == self->wm_pull_pending_) {
        self->PullAndApplyPendingResult();
        return 0;
    }
    if (self && msg == WM_TIMER && wParam == 1) {
        self->HandleDeferredCaretTimer();
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

bool ZhuoTextService::EnsureSessionOpened() {
    if (session_id_ != 0) return true;
    if (!broker_) return false;
    OpenSessionReply rep{};
    if (!broker_->OpenSession(
            static_cast<uint32_t>(GetCurrentProcessId()),
            reinterpret_cast<uint64_t>(callback_hwnd_),
            app_id_,
            rep)) {
        return false;
    }
    session_id_ = rep.session_id;
    input_mode_ = rep.input_mode;
    punctuation_mode_ = rep.punctuation_mode;
    charset_mode_ = rep.charset_mode;
    SyncOpenCloseCompartment();
    NotifyLangBarUpdate();
    return session_id_ != 0;
}

bool ZhuoTextService::IsContextDisabled(ITfContext* pic) const {
    if (!pic) return true;
    ITfCompartmentMgr* comp_mgr = nullptr;
    if (FAILED(pic->QueryInterface(IID_ITfCompartmentMgr, reinterpret_cast<void**>(&comp_mgr))) || !comp_mgr) {
        return false;
    }
    auto check_bool_comp = [&](REFGUID guid) -> bool {
        bool result = false;
        ITfCompartment* comp = nullptr;
        if (SUCCEEDED(comp_mgr->GetCompartment(guid, &comp)) && comp) {
            VARIANT var;
            VariantInit(&var);
            if (SUCCEEDED(comp->GetValue(&var)) && var.vt == VT_I4 && var.lVal != 0) {
                result = true;
            }
            VariantClear(&var);
            comp->Release();
        }
        return result;
    };
    const bool disabled = check_bool_comp(GUID_COMPARTMENT_KEYBOARD_DISABLED) ||
                          check_bool_comp(GUID_COMPARTMENT_EMPTYCONTEXT);
    comp_mgr->Release();
    return disabled;
}

bool ZhuoTextService::IsPlausibleTextExtRect(ITfContextView* view, const RECT& rc) {
    if (rc.right < rc.left || rc.bottom < rc.top) return false;
    if (rc.right == rc.left && rc.bottom == rc.top) return false;
    if (rc.left <= -16000 || rc.top <= -16000 || rc.right >= 32000 || rc.bottom >= 32000) return false;

    HWND wnd = nullptr;
    if (view) {
        view->GetWnd(&wnd);
    }
    if (!wnd) {
        GUITHREADINFO gti{};
        gti.cbSize = sizeof(gti);
        if (GetGUIThreadInfo(GetCurrentThreadId(), &gti)) {
            wnd = gti.hwndFocus;
        }
    }
    if (wnd && IsWindowVisible(wnd)) {
        RECT wr{};
        if (GetWindowRect(wnd, &wr) && (wr.right - wr.left) >= 32 && (wr.bottom - wr.top) >= 32) {
            if (rc.left == 0 && rc.top == 0 && (wr.left > 16 || wr.top > 16)) {
                return false;
            }
            if (rc.right < wr.left - 64 || rc.left > wr.right + 64 ||
                rc.bottom < wr.top - 64 || rc.top > wr.bottom + 64) {
                return false;
            }
        }
    }
    return true;
}

CaretRectDto ZhuoTextService::QueryGuiCaretRect() const {
    GUITHREADINFO gti{};
    gti.cbSize = sizeof(gti);
    if (!GetGUIThreadInfo(GetCurrentThreadId(), &gti) || !gti.hwndCaret) {
        return CaretRectDto{};
    }
    if (!IsWindowVisible(gti.hwndCaret)) {
        return CaretRectDto{};
    }
    if (gti.rcCaret.right < gti.rcCaret.left || gti.rcCaret.bottom < gti.rcCaret.top) {
        return CaretRectDto{};
    }
    if (gti.rcCaret.right == gti.rcCaret.left && gti.rcCaret.bottom == gti.rcCaret.top) {
        return CaretRectDto{};
    }
    if ((gti.flags & GUI_CARETBLINKING) == 0 && gti.rcCaret.left <= 2 && gti.rcCaret.top <= 2) {
        return CaretRectDto{};
    }
    POINT tl{gti.rcCaret.left, gti.rcCaret.top};
    POINT br{gti.rcCaret.right, gti.rcCaret.bottom};
    ClientToScreen(gti.hwndCaret, &tl);
    ClientToScreen(gti.hwndCaret, &br);
    if (br.y <= tl.y) br.y = tl.y + 18;
    return CaretRectDto{tl.x, tl.y, br.x, br.y, true};
}

CaretRectDto ZhuoTextService::QueryFallbackCaretRect() const {
    const CaretRectDto gui_caret = QueryGuiCaretRect();
    if (gui_caret.valid) {
        return gui_caret;
    }
    GUITHREADINFO gti{};
    gti.cbSize = sizeof(gti);
    if (GetGUIThreadInfo(GetCurrentThreadId(), &gti) && gti.hwndFocus) {
        RECT wr{};
        if (GetWindowRect(gti.hwndFocus, &wr)) {
            return CaretRectDto{wr.left + 24, wr.top + 48, wr.left + 26, wr.top + 66, true};
        }
    }
    POINT pt{};
    if (GetCursorPos(&pt)) {
        return CaretRectDto{pt.x, pt.y, pt.x + 2, pt.y + 18, true};
    }
    return CaretRectDto{};
}

CaretRectDto ZhuoTextService::QueryHudAnchorRect(ITfContext* pic) {
    if (pic) {
        auto* read_sess = new (std::nothrow) TipReadCaretSession(this, pic);
        if (read_sess) {
            HRESULT hr_sess = S_OK;
            if (SUCCEEDED(pic->RequestEditSession(client_id_, read_sess, TF_ES_SYNC | TF_ES_READ, &hr_sess)) &&
                SUCCEEDED(hr_sess) && read_sess->Rect().valid) {
                const CaretRectDto rc = read_sess->Rect();
                read_sess->Release();
                return rc;
            }
            read_sess->Release();
        }
    }
    return QueryFallbackCaretRect();
}

CaretRectDto ZhuoTextService::QueryCaretRect(ITfContext* pic) {
    if (composition_ && pic) {
        auto* read_sess = new (std::nothrow) TipReadCaretSession(this, pic);
        if (read_sess) {
            HRESULT hr_sess = S_OK;
            if (SUCCEEDED(pic->RequestEditSession(client_id_, read_sess, TF_ES_SYNC | TF_ES_READ, &hr_sess)) &&
                SUCCEEDED(hr_sess) && read_sess->Rect().valid) {
                last_exact_caret_ = read_sess->Rect();
                has_exact_caret_ = true;
                read_sess->Release();
                return last_exact_caret_;
            }
            read_sess->Release();
        }
    }
    if (has_exact_caret_ && last_exact_caret_.valid) {
        return last_exact_caret_;
    }
    const CaretRectDto gui_caret = QueryGuiCaretRect();
    if (gui_caret.valid) {
        GUITHREADINFO gti{};
        gti.cbSize = sizeof(gti);
        if (GetGUIThreadInfo(GetCurrentThreadId(), &gti) &&
            (gti.rcCaret.left > 4 || gti.rcCaret.top > 4)) {
            last_exact_caret_ = gui_caret;
            has_exact_caret_ = true;
            return last_exact_caret_;
        }
    }
    // Before composition starts in custom-drawn apps (Qt/WeChat/Chromium), do not query
    // collapsed TF_DEFAULT_SELECTION GetTextExt or fall back to GetWindowRect(hwndFocus):
    // TipEditSession will compute the exact caret from the non-empty composition range.
    return CaretRectDto{};
}

void ZhuoTextService::ApplyResultAsync(ITfContext* pic, const KeyResultPayload& res) {
    if (!pic) return;
    auto* session = new (std::nothrow) TipEditSession(this, pic, res, false);
    if (!session) return;
    HRESULT hr_sess = S_OK;
    pic->RequestEditSession(client_id_, session, TF_ES_ASYNCDONTCARE | TF_ES_READWRITE, &hr_sess);
    session->Release();
}

void ZhuoTextService::PullAndApplyPendingResult() {
    if (!broker_ || session_id_ == 0 || !thread_mgr_) return;
    PullPendingReply rep{};
    if (!broker_->PullPendingResult(session_id_, rep) || !rep.has_result) {
        return;
    }
    UpdateModeStateFromResult(rep.result);
    ITfDocumentMgr* doc = nullptr;
    if (SUCCEEDED(thread_mgr_->GetFocus(&doc)) && doc) {
        ITfContext* ctx = nullptr;
        if (SUCCEEDED(doc->GetTop(&ctx)) && ctx) {
            ApplyResultAsync(ctx, rep.result);
            ctx->Release();
        }
        doc->Release();
    }
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnInitDocumentMgr(ITfDocumentMgr* /*pdim*/) {
    return S_OK;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnUninitDocumentMgr(ITfDocumentMgr* /*pdim*/) {
    return S_OK;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnSetFocus(ITfDocumentMgr* pdimFocus, ITfDocumentMgr* pdimPrevFocus) {
    key_cache_.Clear();
    ClearLastExactCaret();
    if (!broker_) return S_OK;

    if (!pdimFocus) {
        if (session_id_ != 0) {
            DeactivateSessionReply drep{};
            if (broker_->DeactivateSession(session_id_, drep) &&
                drep.has_flushed && !drep.flushed_text.empty() && pdimPrevFocus) {
                ITfContext* prev_ctx = nullptr;
                if (SUCCEEDED(pdimPrevFocus->GetTop(&prev_ctx)) && prev_ctx) {
                    KeyResultPayload flush_res{};
                    flush_res.has_commit = true;
                    flush_res.commit_text = drep.flushed_text;
                    auto* es = new (std::nothrow) TipEditSession(this, prev_ctx, flush_res, true);
                    if (es) {
                        HRESULT hr_sess = S_OK;
                        prev_ctx->RequestEditSession(client_id_, es, TF_ES_ASYNCDONTCARE | TF_ES_READWRITE, &hr_sess);
                        es->Release();
                    }
                    prev_ctx->Release();
                }
            }
        }
        ClearCompositionRef();
        return S_OK;
    }

    if (!EnsureSessionOpened()) return S_OK;

    ITfContext* top_ctx = nullptr;
    CaretRectDto rect{};
    if (SUCCEEDED(pdimFocus->GetTop(&top_ctx)) && top_ctx) {
        rect = QueryHudAnchorRect(top_ctx);
        top_ctx->Release();
    }

    KeyResultPayload res{};
    if (broker_->ActivateSession(session_id_, rect, app_id_, res)) {
        UpdateModeStateFromResult(res);
        SyncOpenCloseCompartment();
    }
    return S_OK;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnPushContext(ITfContext* /*pic*/) {
    return S_OK;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnPopContext(ITfContext* /*pic*/) {
    return S_OK;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnSetFocus(BOOL fForeground) {
    if (!fForeground) {
        key_cache_.Clear();
        ClearLastExactCaret();
        if (broker_ && session_id_ != 0) {
            DeactivateSessionReply drep{};
            broker_->DeactivateSession(session_id_, drep);
        }
    }
    return S_OK;
}

HRESULT ZhuoTextService::HandleKeyPhase(
    ITfContext* pic,
    uint8_t kind,
    bool is_test,
    WPARAM wParam,
    LPARAM lParam,
    BOOL* pfEaten
) {
    if (!pfEaten) return E_INVALIDARG;
    *pfEaten = FALSE;

    if (!pic || IsContextDisabled(pic)) {
        key_cache_.Clear();
        return S_OK;
    }

    const uint32_t vk = static_cast<uint32_t>(wParam);
    const uint32_t scan = static_cast<uint32_t>((lParam >> 16) & 0xFFu);

    if (!is_test) {
        auto cached = key_cache_.ConsumeOnKey(kind, vk, scan);
        if (!cached.has_value()) {
            return S_OK;
        }
        *pfEaten = cached->consumed ? TRUE : FALSE;
        UpdateModeStateFromResult(*cached);
        if (cached->has_commit || !cached->preedit_text.empty() || composition_ != nullptr) {
            auto* es = new (std::nothrow) TipEditSession(this, pic, *cached, false);
            if (es) {
                HRESULT hr_sess = S_OK;
                pic->RequestEditSession(client_id_, es, TF_ES_ASYNCDONTCARE | TF_ES_READWRITE, &hr_sess);
                es->Release();
            }
        }
        return S_OK;
    }

    if (!EnsureSessionOpened()) {
        // Broker unreachable: degrade gracefully to passthrough so host app is never blocked.
        return S_OK;
    }

    BYTE key_state[256]{};
    GetKeyboardState(key_state);
    auto sync_key_bit = [&](int vkey, bool toggle_only) {
        const SHORT st = GetKeyState(vkey);
        if ((st & 0x8000) != 0) key_state[vkey] |= 0x80;
        if (toggle_only && (st & 0x0001) != 0) key_state[vkey] |= 0x01;
    };
    sync_key_bit(VK_SHIFT, false);
    sync_key_bit(VK_LSHIFT, false);
    sync_key_bit(VK_RSHIFT, false);
    sync_key_bit(VK_CONTROL, false);
    sync_key_bit(VK_LCONTROL, false);
    sync_key_bit(VK_RCONTROL, false);
    sync_key_bit(VK_MENU, false);
    sync_key_bit(VK_LMENU, false);
    sync_key_bit(VK_RMENU, false);
    sync_key_bit(VK_LWIN, false);
    sync_key_bit(VK_RWIN, false);
    sync_key_bit(VK_CAPITAL, true);

    const bool shift_down = ((key_state[VK_SHIFT] & 0x80) != 0) || ((GetKeyState(VK_SHIFT) & 0x8000) != 0);
    const bool ctrl_down = ((key_state[VK_CONTROL] & 0x80) != 0) || ((GetKeyState(VK_CONTROL) & 0x8000) != 0);
    const bool alt_down = ((key_state[VK_MENU] & 0x80) != 0) || ((GetKeyState(VK_MENU) & 0x8000) != 0);
    const bool win_down = ((key_state[VK_LWIN] & 0x80) != 0) || ((key_state[VK_RWIN] & 0x80) != 0);
    const bool caps_lock = ((key_state[VK_CAPITAL] & 0x01) != 0) || ((GetKeyState(VK_CAPITAL) & 0x0001) != 0);

    const uint32_t unicode = (kind == ZHUO_KEY_DOWN && !IsShiftVirtualKey(vk) && !IsCapsLockVirtualKey(vk))
        ? ExtractUnicodeFromKey(wParam, lParam, key_state)
        : 0;

    const ZhuoKeyEvent zev = TranslateWin32KeyEvent(
        kind,
        vk,
        unicode,
        shift_down,
        ctrl_down,
        alt_down,
        win_down,
        caps_lock,
        CurrentUnixTimestampMs(),
        CurrentTimezoneOffsetMinutes()
    );

    ProcessKeyRequest req{};
    req.session_id = session_id_;
    req.kind = zev.kind;
    req.vk_code = zev.raw_keycode;
    req.unicode = zev.unicode;
    req.modifiers = zev.modifiers;
    req.timestamp_ms = zev.timestamp_ms;
    req.tz_offset_minutes = zev.tz_offset_minutes;
    req.caret_rect = QueryCaretRect(pic);

    KeyResultPayload res{};
    if (!broker_->ProcessKey(req, res)) {
        session_id_ = 0;
        key_cache_.Clear();
        ClearLastExactCaret();
        return S_OK;
    }

    UpdateModeStateFromResult(res);
    if (res.preedit_text.empty() && !composition_) {
        ClearLastExactCaret();
    }
    const auto decision = key_cache_.EvaluateTestResult(kind, vk, scan, res);
    *pfEaten = decision.should_eat_test_key ? TRUE : FALSE;

    // For Shift / CapsLock we never eat the keystroke, so apply any commit/clear asynchronously.
    if (!decision.should_eat_test_key && decision.has_side_effects &&
        (res.has_commit || !res.preedit_text.empty() || composition_ != nullptr)) {
        ApplyResultAsync(pic, res);
    }
    return S_OK;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnTestKeyDown(ITfContext* pic, WPARAM wParam, LPARAM lParam, BOOL* pfEaten) {
    return HandleKeyPhase(pic, ZHUO_KEY_DOWN, true, wParam, lParam, pfEaten);
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnKeyDown(ITfContext* pic, WPARAM wParam, LPARAM lParam, BOOL* pfEaten) {
    return HandleKeyPhase(pic, ZHUO_KEY_DOWN, false, wParam, lParam, pfEaten);
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnTestKeyUp(ITfContext* pic, WPARAM wParam, LPARAM lParam, BOOL* pfEaten) {
    return HandleKeyPhase(pic, ZHUO_KEY_UP, true, wParam, lParam, pfEaten);
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnKeyUp(ITfContext* pic, WPARAM wParam, LPARAM lParam, BOOL* pfEaten) {
    return HandleKeyPhase(pic, ZHUO_KEY_UP, false, wParam, lParam, pfEaten);
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnPreservedKey(ITfContext* /*pic*/, REFGUID /*rguid*/, BOOL* pfEaten) {
    if (pfEaten) *pfEaten = FALSE;
    return S_OK;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::OnCompositionTerminated(TfEditCookie /*ecWrite*/, ITfComposition* pComposition) {
    if (composition_ == pComposition) {
        ClearCompositionRef();
    }
    if (broker_ && session_id_ != 0) {
        DeactivateSessionReply drep{};
        broker_->DeactivateSession(session_id_, drep);
    }
    return S_OK;
}

} // namespace zhuo::win

#pragma once

#include "ZhuoBrokerProtocol.h"
#include "ZhuoTwoPhaseKeyCache.h"

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <ctffunc.h>
#include <msctf.h>

#include <atomic>
#include <cstdint>
#include <memory>
#include <string>

namespace zhuo::win {

class TipBrokerClient;

extern HINSTANCE g_tip_hinstance;
void TipDllAddRef();
void TipDllRelease();
LONG TipDllRefCount();

HRESULT RegisterTipServer();
HRESULT UnregisterTipServer();

/// Stateless, AppContainer/LPAC-safe COM Text Input Processor.
/// Holds zero dictionary files and writes nothing to disk; delegates all IME
/// decoding and UI rendering over per-user Named Pipe to ZhuoBroker.exe.
class ZhuoTextService final : public ITfTextInputProcessorEx,
                              public ITfThreadMgrEventSink,
                              public ITfKeyEventSink,
                              public ITfCompositionSink,
                              public ITfDisplayAttributeProvider,
                              public ITfLangBarItemButton,
                              public ITfSource,
                              public ITfCompartmentEventSink {
public:
    ZhuoTextService();
    ~ZhuoTextService();

    // IUnknown
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppvObj) override;
    ULONG STDMETHODCALLTYPE AddRef() override;
    ULONG STDMETHODCALLTYPE Release() override;

    // ITfTextInputProcessor / ITfTextInputProcessorEx
    HRESULT STDMETHODCALLTYPE Activate(ITfThreadMgr* ptim, TfClientId tid) override;
    HRESULT STDMETHODCALLTYPE ActivateEx(ITfThreadMgr* ptim, TfClientId tid, DWORD dwFlags) override;
    HRESULT STDMETHODCALLTYPE Deactivate() override;

    // ITfThreadMgrEventSink
    HRESULT STDMETHODCALLTYPE OnInitDocumentMgr(ITfDocumentMgr* pdim) override;
    HRESULT STDMETHODCALLTYPE OnUninitDocumentMgr(ITfDocumentMgr* pdim) override;
    HRESULT STDMETHODCALLTYPE OnSetFocus(ITfDocumentMgr* pdimFocus, ITfDocumentMgr* pdimPrevFocus) override;
    HRESULT STDMETHODCALLTYPE OnPushContext(ITfContext* pic) override;
    HRESULT STDMETHODCALLTYPE OnPopContext(ITfContext* pic) override;

    // ITfKeyEventSink
    HRESULT STDMETHODCALLTYPE OnSetFocus(BOOL fForeground) override;
    HRESULT STDMETHODCALLTYPE OnTestKeyDown(ITfContext* pic, WPARAM wParam, LPARAM lParam, BOOL* pfEaten) override;
    HRESULT STDMETHODCALLTYPE OnKeyDown(ITfContext* pic, WPARAM wParam, LPARAM lParam, BOOL* pfEaten) override;
    HRESULT STDMETHODCALLTYPE OnTestKeyUp(ITfContext* pic, WPARAM wParam, LPARAM lParam, BOOL* pfEaten) override;
    HRESULT STDMETHODCALLTYPE OnKeyUp(ITfContext* pic, WPARAM wParam, LPARAM lParam, BOOL* pfEaten) override;
    HRESULT STDMETHODCALLTYPE OnPreservedKey(ITfContext* pic, REFGUID rguid, BOOL* pfEaten) override;

    // ITfCompositionSink
    HRESULT STDMETHODCALLTYPE OnCompositionTerminated(TfEditCookie ecWrite, ITfComposition* pComposition) override;

    // ITfDisplayAttributeProvider
    HRESULT STDMETHODCALLTYPE EnumDisplayAttributeInfo(IEnumTfDisplayAttributeInfo** ppEnum) override;
    HRESULT STDMETHODCALLTYPE GetDisplayAttributeInfo(REFGUID guid, ITfDisplayAttributeInfo** ppInfo) override;

    // ITfLangBarItem / ITfLangBarItemButton
    HRESULT STDMETHODCALLTYPE GetInfo(TF_LANGBARITEMINFO* pInfo) override;
    HRESULT STDMETHODCALLTYPE GetStatus(DWORD* pdwStatus) override;
    HRESULT STDMETHODCALLTYPE Show(BOOL fShow) override;
    HRESULT STDMETHODCALLTYPE GetTooltipString(BSTR* pbstrToolTip) override;
    HRESULT STDMETHODCALLTYPE OnClick(TfLBIClick click, POINT pt, const RECT* prcArea) override;
    HRESULT STDMETHODCALLTYPE InitMenu(ITfMenu* pMenu) override;
    HRESULT STDMETHODCALLTYPE OnMenuSelect(UINT wID) override;
    HRESULT STDMETHODCALLTYPE GetIcon(HICON* phIcon) override;
    HRESULT STDMETHODCALLTYPE GetText(BSTR* pbstrText) override;

    // ITfSource (for ITfLangBarItemSink)
    HRESULT STDMETHODCALLTYPE AdviseSink(REFIID riid, IUnknown* punk, DWORD* pdwCookie) override;
    HRESULT STDMETHODCALLTYPE UnadviseSink(DWORD dwCookie) override;

    // ITfCompartmentEventSink (for GUID_COMPARTMENT_KEYBOARD_OPENCLOSE)
    HRESULT STDMETHODCALLTYPE OnChange(REFGUID rguid) override;

    // Internal callbacks used by TipEditSession and STA message window
    TfClientId ClientId() const { return client_id_; }
    TfGuidAtom DisplayAttrAtom() const { return display_attr_atom_; }
    ITfComposition* Composition() const { return composition_; }
    void SetComposition(ITfComposition* comp);
    void ClearCompositionRef();
    void UpdateModeStateFromResult(const KeyResultPayload& res);
    void ReportCaretRectToBroker(const CaretRectDto& rect, bool is_exact = true);
    CaretRectDto QueryFallbackCaretRect() const;
    bool HasExactCaret() const { return has_exact_caret_; }
    void ClearLastExactCaret();
    void ScheduleDeferredCaretQuery();
    void CancelDeferredCaretQuery();
    static bool IsPlausibleTextExtRect(ITfContextView* view, const RECT& rc);

private:
    bool InitCallbackWindow();
    void DestroyCallbackWindow();
    void InitDisplayAttributeAtom();
    void InitLangBarItem();
    void UninitLangBarItem();
    void NotifyLangBarUpdate();
    void InitOpenCloseCompartment();
    void UninitOpenCloseCompartment();
    void SyncOpenCloseCompartment();
    bool EnsureSessionOpened();
    bool IsContextDisabled(ITfContext* pic) const;
    CaretRectDto QueryGuiCaretRect() const;
    CaretRectDto QueryHudAnchorRect(ITfContext* pic);
    CaretRectDto QueryCaretRect(ITfContext* pic);
    void ApplyResultAsync(ITfContext* pic, const KeyResultPayload& res);
    void PullAndApplyPendingResult();
    void HandleDeferredCaretTimer();
    HRESULT HandleKeyPhase(ITfContext* pic, uint8_t kind, bool is_test, WPARAM wParam, LPARAM lParam, BOOL* pfEaten);

    static LRESULT CALLBACK CallbackWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);

    std::atomic<ULONG> ref_count_{1};
    ITfThreadMgr* thread_mgr_ = nullptr;
    TfClientId client_id_ = TF_CLIENTID_NULL;
    DWORD thread_mgr_cookie_ = TF_INVALID_COOKIE;
    ITfComposition* composition_ = nullptr;
    ITfLangBarItemSink* langbar_sink_ = nullptr;
    ITfCompartment* openclose_compartment_ = nullptr;
    DWORD openclose_cookie_ = TF_INVALID_COOKIE;
    bool updating_compartment_ = false;
    TfGuidAtom display_attr_atom_ = TF_INVALID_GUIDATOM;

    HWND callback_hwnd_ = nullptr;
    UINT wm_pull_pending_ = 0;

    std::unique_ptr<TipBrokerClient> broker_;
    uint64_t session_id_ = 0;
    std::string app_id_;
    TwoPhaseKeyCache key_cache_{};
    bool deferred_caret_timer_pending_ = false;
    bool has_exact_caret_ = false;
    CaretRectDto last_exact_caret_{};
    uint8_t input_mode_ = 0;
    uint8_t punctuation_mode_ = 0;
    uint8_t charset_mode_ = 0;
};

} // namespace zhuo::win
#endif

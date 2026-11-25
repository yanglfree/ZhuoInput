#pragma once

#include "zhuo_ffi.h"

#ifdef _WIN32
#include <msctf.h>

namespace zhuo::win {

/// In-process TSF COM Text Input Processor (stateless, AppContainer-safe).
/// Delegates decoding and candidate rendering over Named Pipe to ZhuoBroker.exe.
class ZhuoTextService : public ITfTextInputProcessorEx,
                        public ITfThreadMgrEventSink,
                        public ITfKeyEventSink,
                        public ITfCompositionSink {
public:
    ZhuoTextService() = default;
    virtual ~ZhuoTextService() = default;

    // IUnknown
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppvObj) override;
    ULONG STDMETHODCALLTYPE AddRef() override;
    ULONG STDMETHODCALLTYPE Release() override;

    // ITfTextInputProcessor / Ex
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
};

} // namespace zhuo::win
#endif

namespace zhuo::win {

ZhuoKeyEvent TranslateWin32KeyEvent(
    uint8_t kind,
    uint32_t vk_code,
    uint32_t unicode,
    bool shift_down,
    bool ctrl_down,
    bool alt_down,
    bool win_down,
    bool caps_lock,
    uint64_t timestamp_ms,
    int16_t tz_offset_minutes
);

} // namespace zhuo::win

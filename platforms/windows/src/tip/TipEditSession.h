#pragma once

#include "ZhuoBrokerProtocol.h"
#include "ZhuoTextService.h"

#include <atomic>

namespace zhuo::win {

class TipEditSession final : public ITfEditSession {
public:
    TipEditSession(ZhuoTextService* service, ITfContext* context, KeyResultPayload result, bool flush_only = false);
    ~TipEditSession();

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppvObj) override;
    ULONG STDMETHODCALLTYPE AddRef() override;
    ULONG STDMETHODCALLTYPE Release() override;
    HRESULT STDMETHODCALLTYPE DoEditSession(TfEditCookie ec) override;

private:
    void ApplyDisplayAttribute(TfEditCookie ec, ITfRange* range);
    void ReportCaretExtents(TfEditCookie ec, ITfRange* range);

    std::atomic<ULONG> ref_count_{1};
    ZhuoTextService* service_ = nullptr;
    ITfContext* context_ = nullptr;
    KeyResultPayload result_{};
    bool flush_only_ = false;
};

} // namespace zhuo::win

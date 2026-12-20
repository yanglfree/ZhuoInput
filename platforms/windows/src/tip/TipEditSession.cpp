#include "TipEditSession.h"

namespace zhuo::win {

TipEditSession::TipEditSession(ZhuoTextService* service, ITfContext* context, KeyResultPayload result, bool flush_only)
    : service_(service), context_(context), result_(std::move(result)), flush_only_(flush_only) {
    if (service_) service_->AddRef();
    if (context_) context_->AddRef();
}

TipEditSession::~TipEditSession() {
    if (context_) context_->Release();
    if (service_) service_->Release();
}

HRESULT STDMETHODCALLTYPE TipEditSession::QueryInterface(REFIID riid, void** ppvObj) {
    if (!ppvObj) return E_INVALIDARG;
    *ppvObj = nullptr;
    if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_ITfEditSession)) {
        *ppvObj = static_cast<ITfEditSession*>(this);
        AddRef();
        return S_OK;
    }
    return E_NOINTERFACE;
}

ULONG STDMETHODCALLTYPE TipEditSession::AddRef() {
    return ref_count_.fetch_add(1, std::memory_order_relaxed) + 1;
}

ULONG STDMETHODCALLTYPE TipEditSession::Release() {
    const ULONG next = ref_count_.fetch_sub(1, std::memory_order_acq_rel) - 1;
    if (next == 0) delete this;
    return next;
}

void TipEditSession::ApplyDisplayAttribute(TfEditCookie ec, ITfRange* range) {
    if (!service_ || !context_ || !range) return;
    const TfGuidAtom atom = service_->DisplayAttrAtom();
    if (atom == TF_INVALID_GUIDATOM) return;

    ITfProperty* prop = nullptr;
    if (SUCCEEDED(context_->GetProperty(GUID_PROP_ATTRIBUTE, &prop)) && prop) {
        VARIANT var;
        VariantInit(&var);
        var.vt = VT_I4;
        var.lVal = static_cast<LONG>(atom);
        prop->SetValue(ec, range, &var);
        VariantClear(&var);
        prop->Release();
    }
}

void TipEditSession::ReportCaretExtents(TfEditCookie ec, ITfRange* range) {
    if (!service_ || !context_ || !range) return;
    bool reported = false;
    ITfContextView* view = nullptr;
    if (SUCCEEDED(context_->GetActiveView(&view)) && view) {
        RECT rc{};
        BOOL clipped = FALSE;
        if (SUCCEEDED(view->GetTextExt(ec, range, &rc, &clipped)) &&
            ZhuoTextService::IsPlausibleTextExtRect(view, rc)) {
            if (rc.bottom <= rc.top) rc.bottom = rc.top + 18;
            CaretRectDto dto{rc.left, rc.top, rc.right, rc.bottom, true};
            service_->CancelDeferredCaretQuery();
            service_->ReportCaretRectToBroker(dto, true);
            reported = true;
        }
        view->Release();
    }
    if (!reported && !service_->HasExactCaret()) {
        // Give async-layout hosts (Qt/Chromium/Electron) one paint frame (~25 ms) to compute
        // GetTextExt on the newly inserted composition before falling back to window heuristics.
        service_->ScheduleDeferredCaretQuery();
    }
}

HRESULT STDMETHODCALLTYPE TipEditSession::DoEditSession(TfEditCookie ec) {
    if (!service_ || !context_) return E_FAIL;

    ITfComposition* comp = service_->Composition();

    if (flush_only_) {
        if (comp) {
            ITfRange* comp_range = nullptr;
            if (SUCCEEDED(comp->GetRange(&comp_range)) && comp_range) {
                if (result_.has_commit && !result_.commit_text.empty()) {
                    const std::wstring wcommit = Utf8ToWide(result_.commit_text);
                    comp_range->SetText(ec, 0, wcommit.c_str(), static_cast<LONG>(wcommit.size()));
                    comp_range->Collapse(ec, TF_ANCHOR_END);
                    TF_SELECTION sel{};
                    sel.range = comp_range;
                    sel.style.ase = TF_AE_NONE;
                    sel.style.fInterimChar = FALSE;
                    context_->SetSelection(ec, 1, &sel);
                } else {
                    comp_range->SetText(ec, 0, L"", 0);
                }
                comp_range->Release();
            }
            comp->EndComposition(ec);
            service_->ClearCompositionRef();
        }
        return S_OK;
    }

    if (result_.has_commit) {
        const std::wstring wcommit = Utf8ToWide(result_.commit_text);
        if (comp) {
            ITfRange* comp_range = nullptr;
            if (SUCCEEDED(comp->GetRange(&comp_range)) && comp_range) {
                comp_range->SetText(ec, 0, wcommit.c_str(), static_cast<LONG>(wcommit.size()));
                comp_range->Collapse(ec, TF_ANCHOR_END);
                TF_SELECTION sel{};
                sel.range = comp_range;
                sel.style.ase = TF_AE_NONE;
                sel.style.fInterimChar = FALSE;
                context_->SetSelection(ec, 1, &sel);
                comp_range->Release();
            }
            comp->EndComposition(ec);
            service_->ClearCompositionRef();
            comp = nullptr;
        } else if (!wcommit.empty()) {
            ITfInsertAtSelection* insert_at = nullptr;
            if (SUCCEEDED(context_->QueryInterface(IID_ITfInsertAtSelection, reinterpret_cast<void**>(&insert_at))) && insert_at) {
                ITfRange* inserted_range = nullptr;
                if (SUCCEEDED(insert_at->InsertTextAtSelection(ec, 0, wcommit.c_str(), static_cast<LONG>(wcommit.size()), &inserted_range)) && inserted_range) {
                    inserted_range->Collapse(ec, TF_ANCHOR_END);
                    TF_SELECTION sel{};
                    sel.range = inserted_range;
                    sel.style.ase = TF_AE_NONE;
                    sel.style.fInterimChar = FALSE;
                    context_->SetSelection(ec, 1, &sel);
                    inserted_range->Release();
                }
                insert_at->Release();
            }
        }
    }

    if (!result_.preedit_text.empty()) {
        const std::wstring wpreedit = Utf8ToWide(result_.preedit_text);
        if (!comp) {
            ITfContextComposition* ctx_comp = nullptr;
            ITfInsertAtSelection* insert_at = nullptr;
            if (SUCCEEDED(context_->QueryInterface(IID_ITfContextComposition, reinterpret_cast<void**>(&ctx_comp))) && ctx_comp) {
                if (SUCCEEDED(context_->QueryInterface(IID_ITfInsertAtSelection, reinterpret_cast<void**>(&insert_at))) && insert_at) {
                    ITfRange* insert_range = nullptr;
                    if (SUCCEEDED(insert_at->InsertTextAtSelection(ec, TF_IAS_QUERYONLY, nullptr, 0, &insert_range)) && insert_range) {
                        ITfComposition* new_comp = nullptr;
                        if (SUCCEEDED(ctx_comp->StartComposition(ec, insert_range, service_, &new_comp)) && new_comp) {
                            service_->SetComposition(new_comp);
                            comp = new_comp;
                            new_comp->Release();
                        }
                        insert_range->Release();
                    }
                    insert_at->Release();
                }
                ctx_comp->Release();
            }
        }

        if (comp) {
            ITfRange* comp_range = nullptr;
            if (SUCCEEDED(comp->GetRange(&comp_range)) && comp_range) {
                comp_range->SetText(ec, 0, wpreedit.c_str(), static_cast<LONG>(wpreedit.size()));
                ApplyDisplayAttribute(ec, comp_range);

                ITfRange* caret_range = nullptr;
                if (SUCCEEDED(comp_range->Clone(&caret_range)) && caret_range) {
                    const LONG caret_off = static_cast<LONG>(
                        result_.preedit_caret_utf16 <= wpreedit.size() ? result_.preedit_caret_utf16 : wpreedit.size()
                    );
                    caret_range->Collapse(ec, TF_ANCHOR_START);
                    LONG shifted = 0;
                    caret_range->ShiftEnd(ec, caret_off, &shifted, nullptr);
                    caret_range->Collapse(ec, TF_ANCHOR_END);
                    TF_SELECTION sel{};
                    sel.range = caret_range;
                    sel.style.ase = TF_AE_NONE;
                    sel.style.fInterimChar = FALSE;
                    context_->SetSelection(ec, 1, &sel);
                    caret_range->Release();
                }
                ReportCaretExtents(ec, comp_range);
                comp_range->Release();
            }
        }
    } else if (comp && !result_.has_commit) {
        ITfRange* comp_range = nullptr;
        if (SUCCEEDED(comp->GetRange(&comp_range)) && comp_range) {
            comp_range->SetText(ec, 0, L"", 0);
            comp_range->Collapse(ec, TF_ANCHOR_START);
            TF_SELECTION sel{};
            sel.range = comp_range;
            sel.style.ase = TF_AE_NONE;
            sel.style.fInterimChar = FALSE;
            context_->SetSelection(ec, 1, &sel);
            comp_range->Release();
        }
        comp->EndComposition(ec);
        service_->ClearCompositionRef();
    }

    return S_OK;
}

} // namespace zhuo::win

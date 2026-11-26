#include "ZhuoGuids.h"
#include "ZhuoTextService.h"

#include <new>

namespace zhuo::win {

namespace {

class ZhuoDisplayAttributeInfo final : public ITfDisplayAttributeInfo {
public:
    ZhuoDisplayAttributeInfo() { TipDllAddRef(); }
    ~ZhuoDisplayAttributeInfo() { TipDllRelease(); }

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppvObj) override {
        if (!ppvObj) return E_INVALIDARG;
        *ppvObj = nullptr;
        if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_ITfDisplayAttributeInfo)) {
            *ppvObj = static_cast<ITfDisplayAttributeInfo*>(this);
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

    HRESULT STDMETHODCALLTYPE GetGUID(GUID* pguid) override {
        if (!pguid) return E_INVALIDARG;
        *pguid = GUID_ZhuoDisplayAttributeInput;
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE GetDescription(BSTR* pbstrDesc) override {
        if (!pbstrDesc) return E_INVALIDARG;
        *pbstrDesc = SysAllocString(L"ZhuoInput Composition");
        return *pbstrDesc ? S_OK : E_OUTOFMEMORY;
    }

    HRESULT STDMETHODCALLTYPE GetAttributeInfo(TF_DISPLAYATTRIBUTE* pda) override {
        if (!pda) return E_INVALIDARG;
        pda->crText.type = TF_CT_NONE;
        pda->crBk.type = TF_CT_NONE;
        pda->lsStyle = TF_LS_DOT;
        pda->fBoldLine = FALSE;
        pda->crLine.type = TF_CT_NONE;
        pda->bAttr = TF_ATTR_INPUT;
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE SetAttributeInfo(const TF_DISPLAYATTRIBUTE* /*pda*/) override {
        return E_NOTIMPL;
    }

    HRESULT STDMETHODCALLTYPE Reset() override {
        return S_OK;
    }

private:
    std::atomic<ULONG> ref_count_{1};
};

class ZhuoEnumDisplayAttributeInfo final : public IEnumTfDisplayAttributeInfo {
public:
    ZhuoEnumDisplayAttributeInfo() { TipDllAddRef(); }
    ~ZhuoEnumDisplayAttributeInfo() { TipDllRelease(); }

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppvObj) override {
        if (!ppvObj) return E_INVALIDARG;
        *ppvObj = nullptr;
        if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IEnumTfDisplayAttributeInfo)) {
            *ppvObj = static_cast<IEnumTfDisplayAttributeInfo*>(this);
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

    HRESULT STDMETHODCALLTYPE Clone(IEnumTfDisplayAttributeInfo** ppEnum) override {
        if (!ppEnum) return E_INVALIDARG;
        auto* cloned = new (std::nothrow) ZhuoEnumDisplayAttributeInfo();
        if (!cloned) return E_OUTOFMEMORY;
        cloned->index_ = index_;
        *ppEnum = cloned;
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE Next(ULONG ulCount, ITfDisplayAttributeInfo** rgInfo, ULONG* pcFetched) override {
        if (!rgInfo) return E_INVALIDARG;
        ULONG fetched = 0;
        while (fetched < ulCount && index_ == 0) {
            rgInfo[fetched] = new (std::nothrow) ZhuoDisplayAttributeInfo();
            if (!rgInfo[fetched]) return E_OUTOFMEMORY;
            ++fetched;
            ++index_;
        }
        if (pcFetched) *pcFetched = fetched;
        return fetched == ulCount ? S_OK : S_FALSE;
    }

    HRESULT STDMETHODCALLTYPE Reset() override {
        index_ = 0;
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE Skip(ULONG ulCount) override {
        if (ulCount > 0 && index_ == 0) {
            index_ = 1;
            return ulCount == 1 ? S_OK : S_FALSE;
        }
        return ulCount == 0 ? S_OK : S_FALSE;
    }

private:
    std::atomic<ULONG> ref_count_{1};
    ULONG index_ = 0;
};

} // namespace

HRESULT STDMETHODCALLTYPE ZhuoTextService::EnumDisplayAttributeInfo(IEnumTfDisplayAttributeInfo** ppEnum) {
    if (!ppEnum) return E_INVALIDARG;
    *ppEnum = new (std::nothrow) ZhuoEnumDisplayAttributeInfo();
    return *ppEnum ? S_OK : E_OUTOFMEMORY;
}

HRESULT STDMETHODCALLTYPE ZhuoTextService::GetDisplayAttributeInfo(REFGUID guid, ITfDisplayAttributeInfo** ppInfo) {
    if (!ppInfo) return E_INVALIDARG;
    *ppInfo = nullptr;
    if (IsEqualGUID(guid, GUID_ZhuoDisplayAttributeInput)) {
        *ppInfo = new (std::nothrow) ZhuoDisplayAttributeInfo();
        return *ppInfo ? S_OK : E_OUTOFMEMORY;
    }
    return E_INVALIDARG;
}

void ZhuoTextService::InitDisplayAttributeAtom() {
    display_attr_atom_ = TF_INVALID_GUIDATOM;
    ITfCategoryMgr* cat_mgr = nullptr;
    if (SUCCEEDED(CoCreateInstance(CLSID_TF_CategoryMgr, nullptr, CLSCTX_INPROC_SERVER, IID_ITfCategoryMgr, reinterpret_cast<void**>(&cat_mgr))) && cat_mgr) {
        cat_mgr->RegisterGUID(GUID_ZhuoDisplayAttributeInput, &display_attr_atom_);
        cat_mgr->Release();
    }
}

} // namespace zhuo::win

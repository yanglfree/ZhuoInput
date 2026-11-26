#include "ZhuoGuids.h"
#include "ZhuoTextService.h"

#include <new>

namespace zhuo::win {

HINSTANCE g_tip_hinstance = nullptr;
static std::atomic<LONG> g_dll_ref_count{0};

void TipDllAddRef() {
    g_dll_ref_count.fetch_add(1, std::memory_order_relaxed);
}

void TipDllRelease() {
    g_dll_ref_count.fetch_sub(1, std::memory_order_acq_rel);
}

LONG TipDllRefCount() {
    return g_dll_ref_count.load(std::memory_order_acquire);
}

class ZhuoClassFactory final : public IClassFactory {
public:
    ZhuoClassFactory() { TipDllAddRef(); }
    ~ZhuoClassFactory() { TipDllRelease(); }

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppvObj) override {
        if (!ppvObj) return E_INVALIDARG;
        *ppvObj = nullptr;
        if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IClassFactory)) {
            *ppvObj = static_cast<IClassFactory*>(this);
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
        if (next == 0) {
            delete this;
        }
        return next;
    }

    HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown* pUnkOuter, REFIID riid, void** ppvObj) override {
        if (!ppvObj) return E_INVALIDARG;
        *ppvObj = nullptr;
        if (pUnkOuter != nullptr) return CLASS_E_NOAGGREGATION;

        ZhuoTextService* svc = new (std::nothrow) ZhuoTextService();
        if (!svc) return E_OUTOFMEMORY;

        const HRESULT hr = svc->QueryInterface(riid, ppvObj);
        svc->Release();
        return hr;
    }

    HRESULT STDMETHODCALLTYPE LockServer(BOOL fLock) override {
        if (fLock) TipDllAddRef();
        else TipDllRelease();
        return S_OK;
    }

private:
    std::atomic<ULONG> ref_count_{1};
};

} // namespace zhuo::win

extern "C" BOOL WINAPI DllMain(HINSTANCE hInstance, DWORD dwReason, LPVOID /*lpReserved*/) {
    if (dwReason == DLL_PROCESS_ATTACH) {
        zhuo::win::g_tip_hinstance = hInstance;
        DisableThreadLibraryCalls(hInstance);
    }
    return TRUE;
}

extern "C" HRESULT STDAPICALLTYPE DllGetClassObject(REFCLSID rclsid, REFIID riid, void** ppv) {
    if (!ppv) return E_INVALIDARG;
    *ppv = nullptr;
    if (!IsEqualCLSID(rclsid, CLSID_ZhuoTextService)) {
        return CLASS_E_CLASSNOTAVAILABLE;
    }
    zhuo::win::ZhuoClassFactory* factory = new (std::nothrow) zhuo::win::ZhuoClassFactory();
    if (!factory) return E_OUTOFMEMORY;
    const HRESULT hr = factory->QueryInterface(riid, ppv);
    factory->Release();
    return hr;
}

extern "C" HRESULT STDAPICALLTYPE DllCanUnloadNow(void) {
    return zhuo::win::TipDllRefCount() == 0 ? S_OK : S_FALSE;
}

extern "C" HRESULT STDAPICALLTYPE DllRegisterServer(void) {
    return zhuo::win::RegisterTipServer();
}

extern "C" HRESULT STDAPICALLTYPE DllUnregisterServer(void) {
    return zhuo::win::UnregisterTipServer();
}

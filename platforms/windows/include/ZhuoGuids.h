#pragma once

#ifdef _WIN32
#include <guiddef.h>

extern "C" {
extern const CLSID CLSID_ZhuoTextService;
extern const GUID GUID_ZhuoChineseProfile;
extern const GUID GUID_ZhuoDisplayAttributeInput;
extern const GUID GUID_ZhuoLangBarButton;

extern const GUID ZHUO_TFCAT_TIP_KEYBOARD;
extern const GUID ZHUO_TFCAT_TIPCAP_SECUREMODE;
extern const GUID ZHUO_TFCAT_TIPCAP_UIELEMENTENABLED;
extern const GUID ZHUO_TFCAT_TIPCAP_INPUTMODECOMPARTMENT;
extern const GUID ZHUO_TFCAT_TIPCAP_COMLESS;
extern const GUID ZHUO_TFCAT_TIPCAP_IMMERSIVESUPPORT;
extern const GUID ZHUO_TFCAT_TIPCAP_SYSTRAYSUPPORT;
extern const GUID ZHUO_TFCAT_DISPLAYATTRIBUTEPROVIDER;
extern const GUID ZHUO_GUID_LBI_INPUTMODE;
extern const GUID ZHUO_GUID_COMPARTMENT_KEYBOARD_OPENCLOSE;
}
#endif

namespace zhuo::win {

inline constexpr unsigned short ZHUO_LANGID_ZH_CN = 0x0804;
inline constexpr const wchar_t* ZHUO_IME_DISPLAY_NAME = L"\u5353\u8F93\u5165\u6CD5";
inline constexpr const wchar_t* ZHUO_TIP_CLSID_STR = L"{8E4C7A21-5A9F-4C2B-9E31-1A7B6D9E2001}";
inline constexpr const wchar_t* ZHUO_PROFILE_GUID_STR = L"{8E4C7A21-5A9F-4C2B-9E31-1A7B6D9E2002}";

} // namespace zhuo::win

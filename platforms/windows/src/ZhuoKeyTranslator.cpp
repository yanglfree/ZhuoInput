#include "ZhuoTextService.h"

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
) {
    uint32_t mods = 0;
    if (shift_down) mods |= ZHUO_MOD_SHIFT;
    if (ctrl_down) mods |= ZHUO_MOD_CONTROL;
    if (alt_down) mods |= ZHUO_MOD_ALT;
    if (win_down) mods |= ZHUO_MOD_META;
    if (caps_lock) mods |= ZHUO_MOD_CAPS_LOCK;

    // Map bare Shift press/release (VK_SHIFT=0x10, VK_LSHIFT=0xA0, VK_RSHIFT=0xA1)
    // into ZHUO_FLAGS_CHANGED so Rust InputSession's bare-Shift toggle triggers cleanly.
    uint8_t normalized_kind = kind;
    if (vk_code == 0x10 || vk_code == 0xA0 || vk_code == 0xA1) {
        normalized_kind = ZHUO_FLAGS_CHANGED;
    }

    ZhuoKeyEvent ev{};
    ev.platform = ZHUO_PLATFORM_WINDOWS;
    ev.kind = normalized_kind;
    ev.raw_keycode = vk_code;
    ev.unicode = unicode;
    ev.modifiers = mods;
    ev.timestamp_ms = timestamp_ms;
    ev.tz_offset_minutes = tz_offset_minutes;
    return ev;
}

} // namespace zhuo::win

#ifdef ZHUO_BROKER_ONLY
int main() {
    return 0;
}
#endif

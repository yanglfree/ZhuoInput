#include "ZhuoTwoPhaseKeyCache.h"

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
    // and Caps Lock KeyDown (VK_CAPITAL=0x14) into ZHUO_FLAGS_CHANGED.
    // Keep Caps Lock KeyUp as ZHUO_KEY_UP so session state ignores the key release.
    uint8_t normalized_kind = kind;
    if (IsShiftVirtualKey(vk_code) || (IsCapsLockVirtualKey(vk_code) && kind != ZHUO_KEY_UP)) {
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

TwoPhaseKeyCache::TestDecision TwoPhaseKeyCache::EvaluateTestResult(
    uint8_t kind,
    uint32_t vk_code,
    uint32_t scan_code,
    const KeyResultPayload& result
) {
    TestDecision decision{};
    decision.result = result;

    // Anti-Stuck-Shift & CapsLock passthrough invariant:
    // Never eat Shift or CapsLock in OnTestKeyDown/OnTestKeyUp so host apps never get a stuck modifier,
    // while still flagging side effects (e.g., bare-Shift commit + mode HUD) for immediate async application.
    if (IsShiftVirtualKey(vk_code) || IsCapsLockVirtualKey(vk_code)) {
        decision.should_eat_test_key = false;
        decision.has_side_effects = result.has_commit || !result.preedit_text.empty() || result.has_hud_badge || result.consumed;
        Clear();
        return decision;
    }

    decision.should_eat_test_key = result.consumed;
    decision.has_side_effects = result.consumed || result.has_commit || result.has_hud_badge;
    if (decision.should_eat_test_key) {
        valid_ = true;
        cached_kind_ = kind;
        cached_vk_ = vk_code;
        cached_scan_ = scan_code;
        cached_result_ = result;
    } else {
        Clear();
    }
    return decision;
}

std::optional<KeyResultPayload> TwoPhaseKeyCache::ConsumeOnKey(uint8_t kind, uint32_t vk_code, uint32_t scan_code) {
    if (!valid_ || cached_kind_ != kind || cached_vk_ != vk_code || cached_scan_ != scan_code) {
        return std::nullopt;
    }
    KeyResultPayload out = std::move(cached_result_);
    Clear();
    return out;
}

void TwoPhaseKeyCache::Clear() {
    valid_ = false;
    cached_kind_ = 0;
    cached_vk_ = 0;
    cached_scan_ = 0;
    cached_result_ = KeyResultPayload{};
}

} // namespace zhuo::win

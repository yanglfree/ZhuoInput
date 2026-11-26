#pragma once

#include "ZhuoBrokerProtocol.h"
#include "zhuo_ffi.h"

#include <cstdint>
#include <optional>

namespace zhuo::win {

inline constexpr uint32_t ZHUO_VK_SHIFT = 0x10;
inline constexpr uint32_t ZHUO_VK_CONTROL = 0x11;
inline constexpr uint32_t ZHUO_VK_MENU = 0x12;
inline constexpr uint32_t ZHUO_VK_CAPITAL = 0x14;
inline constexpr uint32_t ZHUO_VK_LSHIFT = 0xA0;
inline constexpr uint32_t ZHUO_VK_RSHIFT = 0xA1;
inline constexpr uint32_t ZHUO_VK_LCONTROL = 0xA2;
inline constexpr uint32_t ZHUO_VK_RCONTROL = 0xA3;
inline constexpr uint32_t ZHUO_VK_LMENU = 0xA4;
inline constexpr uint32_t ZHUO_VK_RMENU = 0xA5;

inline bool IsShiftVirtualKey(uint32_t vk) {
    return vk == ZHUO_VK_SHIFT || vk == ZHUO_VK_LSHIFT || vk == ZHUO_VK_RSHIFT;
}

inline bool IsCapsLockVirtualKey(uint32_t vk) {
    return vk == ZHUO_VK_CAPITAL;
}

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

/// Bridges TSF's two-phase OnTestKeyDown/OnKeyDown (and OnTestKeyUp/OnKeyUp) contract.
///
/// Crucially enforces the anti-stuck-Shift rule: Shift key down/up NEVER returns
/// `should_eat_test_key = true`, so host apps (Chromium/Electron/games) never lose WM_KEYUP,
/// while any composition commit/clear triggered by bare-Shift mode toggle is still returned
/// in `result` and applied in an async edit session.
class TwoPhaseKeyCache {
public:
    struct TestDecision {
        bool should_eat_test_key = false;
        bool has_side_effects = false;
        KeyResultPayload result{};
    };

    TestDecision EvaluateTestResult(uint8_t kind, uint32_t vk_code, uint32_t scan_code, const KeyResultPayload& result);
    std::optional<KeyResultPayload> ConsumeOnKey(uint8_t kind, uint32_t vk_code, uint32_t scan_code);
    void Clear();

private:
    bool valid_ = false;
    uint8_t cached_kind_ = 0;
    uint32_t cached_vk_ = 0;
    uint32_t cached_scan_ = 0;
    KeyResultPayload cached_result_{};
};

} // namespace zhuo::win

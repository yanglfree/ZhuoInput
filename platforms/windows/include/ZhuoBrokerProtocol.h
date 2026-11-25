#pragma once

#include <cstdint>

namespace zhuo::win {

constexpr const wchar_t* ZHUO_BROKER_PIPE_NAME = L"\\\\.\\pipe\\ZhuoInputBrokerV1";

enum class BrokerMessageType : uint32_t {
    ActivateSession = 1,
    DeactivateSession = 2,
    ProcessKey = 3,
    SelectCandidate = 4,
    StepPage = 5,
    UpdateCaretRect = 6,
};

#pragma pack(push, 1)
struct BrokerKeyRequest {
    uint32_t magic;      // 'ZHBK'
    uint32_t msg_type;
    uint64_t session_id;
    uint8_t kind;        // 0=KeyDown, 1=KeyUp, 2=FlagsChanged
    uint32_t vk_code;
    uint32_t unicode;
    uint32_t modifiers;
    uint64_t timestamp_ms;
    int16_t tz_offset_minutes;
    int32_t caret_x;
    int32_t caret_y;
    int32_t caret_height;
};
#pragma pack(pop)

} // namespace zhuo::win

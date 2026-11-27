#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace zhuo::win {

inline constexpr uint32_t ZHUO_BROKER_MAGIC = 0x4B42485Au; // 'ZHBK' in little-endian
inline constexpr uint16_t ZHUO_BROKER_PROTOCOL_VERSION = 1;
inline constexpr uint32_t ZHUO_MAX_IPC_PAYLOAD = 65536;
inline constexpr const wchar_t* ZHUO_BROKER_PIPE_NAME = L"\\\\.\\pipe\\ZhuoInputBrokerV1";
inline constexpr const wchar_t* ZHUO_TIP_PULL_MESSAGE_NAME = L"ZhuoInputTipPullPendingV1";

enum class BrokerMessageType : uint16_t {
    OpenSession = 1,
    ActivateSession = 2,
    DeactivateSession = 3,
    CloseSession = 4,
    ProcessKey = 5,
    SelectCandidate = 6,
    StepPage = 7,
    UpdateCaretRect = 8,
    PullPendingResult = 9,
    ToggleModeCommand = 10,
    ControlCommand = 11,
};

enum class ToggleCommandKind : uint8_t {
    InputMode = 1,
    Charset = 2,
    Punctuation = 3,
    Orientation = 4,
};

enum class BrokerControlKind : uint8_t {
    OpenPreferences = 1,
    BeginScreenshot = 2,
    ImportFile = 3,
    ShutdownBroker = 4,
    ActivateIme = 5,
    TriggerUpdateCheck = 6,
};

struct FrameHeader {
    uint32_t magic = ZHUO_BROKER_MAGIC;
    uint16_t version = ZHUO_BROKER_PROTOCOL_VERSION;
    uint16_t msg_type = 0;
    uint32_t payload_len = 0;
    uint32_t request_seq = 0;
};
static_assert(sizeof(FrameHeader) == 16, "FrameHeader must be 16 bytes");

struct CaretRectDto {
    int32_t left = 0;
    int32_t top = 0;
    int32_t right = 0;
    int32_t bottom = 0;
    bool valid = false;
};

struct CandidateDto {
    std::string text;
    std::string comment;
};

struct KeyResultPayload {
    bool consumed = false;
    bool has_commit = false;
    std::string commit_text;
    std::string preedit_text;
    uint32_t preedit_caret_utf16 = 0;
    std::vector<CandidateDto> candidates;
    uint32_t highlighted_index = 0;
    uint32_t page_index = 0;
    uint32_t total_pages = 0;
    bool has_prev_page = false;
    bool has_next_page = false;
    uint8_t input_mode = 0;       // 0 = Chinese, 1 = Ascii
    uint8_t punctuation_mode = 0; // 0 = Chinese, 1 = English
    uint8_t charset_mode = 0;     // 0 = Simplified, 1 = Traditional
    bool has_hud_badge = false;
    std::string hud_badge;
};

struct OpenSessionRequest {
    uint32_t client_pid = 0;
    uint64_t callback_hwnd = 0;
    std::string app_id;
};

struct OpenSessionReply {
    uint64_t session_id = 0;
    uint8_t input_mode = 0;
    uint8_t punctuation_mode = 0;
    uint8_t charset_mode = 0;
};

struct ActivateSessionRequest {
    uint64_t session_id = 0;
    CaretRectDto caret_rect{};
    std::string app_id;
};

struct DeactivateSessionRequest {
    uint64_t session_id = 0;
};

struct DeactivateSessionReply {
    bool has_flushed = false;
    std::string flushed_text;
};

struct CloseSessionRequest {
    uint64_t session_id = 0;
};

struct ProcessKeyRequest {
    uint64_t session_id = 0;
    uint8_t kind = 0; // 0=KeyDown, 1=KeyUp, 2=FlagsChanged
    uint32_t vk_code = 0;
    uint32_t unicode = 0;
    uint32_t modifiers = 0;
    uint64_t timestamp_ms = 0;
    int16_t tz_offset_minutes = 0;
    CaretRectDto caret_rect{};
};

struct SelectCandidateRequest {
    uint64_t session_id = 0;
    uint32_t index_in_page = 0;
};

struct StepPageRequest {
    uint64_t session_id = 0;
    bool forward = true;
};

struct UpdateCaretRectRequest {
    uint64_t session_id = 0;
    CaretRectDto caret_rect{};
};

struct PullPendingRequest {
    uint64_t session_id = 0;
};

struct PullPendingReply {
    bool has_result = false;
    KeyResultPayload result{};
};

struct ToggleModeRequest {
    uint64_t session_id = 0;
    ToggleCommandKind toggle_kind = ToggleCommandKind::InputMode;
};

struct ControlCommandRequest {
    BrokerControlKind cmd = BrokerControlKind::OpenPreferences;
    std::string arg_path;
};

struct ControlCommandReply {
    bool ok = false;
    std::string message;
};

struct AckReply {
    bool ok = true;
};

bool PeekFrameHeader(const uint8_t* data, size_t len, FrameHeader& out_header);

std::vector<uint8_t> EncodeOpenSessionRequest(const OpenSessionRequest& req, uint32_t seq = 0);
bool DecodeOpenSessionRequest(const uint8_t* data, size_t len, OpenSessionRequest& out, uint32_t* out_seq = nullptr);
std::vector<uint8_t> EncodeOpenSessionReply(const OpenSessionReply& rep, uint32_t seq = 0);
bool DecodeOpenSessionReply(const uint8_t* data, size_t len, OpenSessionReply& out);

std::vector<uint8_t> EncodeActivateSessionRequest(const ActivateSessionRequest& req, uint32_t seq = 0);
bool DecodeActivateSessionRequest(const uint8_t* data, size_t len, ActivateSessionRequest& out);

std::vector<uint8_t> EncodeDeactivateSessionRequest(const DeactivateSessionRequest& req, uint32_t seq = 0);
bool DecodeDeactivateSessionRequest(const uint8_t* data, size_t len, DeactivateSessionRequest& out);
std::vector<uint8_t> EncodeDeactivateSessionReply(const DeactivateSessionReply& rep, uint32_t seq = 0);
bool DecodeDeactivateSessionReply(const uint8_t* data, size_t len, DeactivateSessionReply& out);

std::vector<uint8_t> EncodeCloseSessionRequest(const CloseSessionRequest& req, uint32_t seq = 0);
bool DecodeCloseSessionRequest(const uint8_t* data, size_t len, CloseSessionRequest& out);

std::vector<uint8_t> EncodeProcessKeyRequest(const ProcessKeyRequest& req, uint32_t seq = 0);
bool DecodeProcessKeyRequest(const uint8_t* data, size_t len, ProcessKeyRequest& out);

std::vector<uint8_t> EncodeSelectCandidateRequest(const SelectCandidateRequest& req, uint32_t seq = 0);
bool DecodeSelectCandidateRequest(const uint8_t* data, size_t len, SelectCandidateRequest& out);

std::vector<uint8_t> EncodeStepPageRequest(const StepPageRequest& req, uint32_t seq = 0);
bool DecodeStepPageRequest(const uint8_t* data, size_t len, StepPageRequest& out);

std::vector<uint8_t> EncodeUpdateCaretRectRequest(const UpdateCaretRectRequest& req, uint32_t seq = 0);
bool DecodeUpdateCaretRectRequest(const uint8_t* data, size_t len, UpdateCaretRectRequest& out);

std::vector<uint8_t> EncodePullPendingRequest(const PullPendingRequest& req, uint32_t seq = 0);
bool DecodePullPendingRequest(const uint8_t* data, size_t len, PullPendingRequest& out);
std::vector<uint8_t> EncodePullPendingReply(const PullPendingReply& rep, uint32_t seq = 0);
bool DecodePullPendingReply(const uint8_t* data, size_t len, PullPendingReply& out);

std::vector<uint8_t> EncodeToggleModeRequest(const ToggleModeRequest& req, uint32_t seq = 0);
bool DecodeToggleModeRequest(const uint8_t* data, size_t len, ToggleModeRequest& out);

std::vector<uint8_t> EncodeControlCommandRequest(const ControlCommandRequest& req, uint32_t seq = 0);
bool DecodeControlCommandRequest(const uint8_t* data, size_t len, ControlCommandRequest& out);
std::vector<uint8_t> EncodeControlCommandReply(const ControlCommandReply& rep, uint32_t seq = 0);
bool DecodeControlCommandReply(const uint8_t* data, size_t len, ControlCommandReply& out);

std::vector<uint8_t> EncodeKeyResultReply(BrokerMessageType msg_type, const KeyResultPayload& res, uint32_t seq = 0);
bool DecodeKeyResultReply(const uint8_t* data, size_t len, KeyResultPayload& out);

std::vector<uint8_t> EncodeAckReply(BrokerMessageType msg_type, bool ok, uint32_t seq = 0);
bool DecodeAckReply(const uint8_t* data, size_t len, AckReply& out);

// Portable UTF-8 <-> UTF-16 helpers (safe on invalid surrogates/sequences)
std::u16string Utf8ToUtf16(const std::string& utf8);
std::string Utf16ToUtf8(const std::u16string& utf16);

#ifdef _WIN32
inline std::wstring Utf8ToWide(const std::string& utf8) {
    std::u16string u16 = Utf8ToUtf16(utf8);
    return std::wstring(reinterpret_cast<const wchar_t*>(u16.data()), u16.size());
}

inline std::string WideToUtf8(const std::wstring& wide) {
    std::u16string u16(reinterpret_cast<const char16_t*>(wide.data()), wide.size());
    return Utf16ToUtf8(u16);
}
#endif

} // namespace zhuo::win

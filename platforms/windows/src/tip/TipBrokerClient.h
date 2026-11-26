#pragma once

#include "ZhuoBrokerProtocol.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>

#include <cstdint>
#include <string>
#include <vector>

namespace zhuo::win {

std::wstring BuildPerUserBrokerPipeName();

/// Stateless Named Pipe IPC client inside zhuo_tip.dll.
/// Handles AppContainer/LPAC safe connection, throttled Broker auto-launch
/// outside sandboxes, and clean passthrough fallback when Broker is unavailable.
class TipBrokerClient {
public:
    explicit TipBrokerClient(HINSTANCE tip_module = nullptr);
    ~TipBrokerClient();

    TipBrokerClient(const TipBrokerClient&) = delete;
    TipBrokerClient& operator=(const TipBrokerClient&) = delete;

    void Disconnect();

    bool OpenSession(uint32_t client_pid, uint64_t callback_hwnd, const std::string& app_id, OpenSessionReply& out);
    bool ActivateSession(uint64_t session_id, const CaretRectDto& caret_rect, const std::string& app_id, KeyResultPayload& out);
    bool DeactivateSession(uint64_t session_id, DeactivateSessionReply& out);
    bool CloseSession(uint64_t session_id);
    bool ProcessKey(const ProcessKeyRequest& req, KeyResultPayload& out);
    bool UpdateCaretRect(uint64_t session_id, const CaretRectDto& caret_rect);
    bool PullPendingResult(uint64_t session_id, PullPendingReply& out);
    bool ToggleMode(uint64_t session_id, ToggleCommandKind kind, KeyResultPayload& out);
    bool SendControlCommand(BrokerControlKind cmd, const std::string& arg_path = {});

private:
    bool EnsureConnected();
    bool TryAutoLaunchBroker();
    bool Transact(const std::vector<uint8_t>& req, std::vector<uint8_t>& rep);

    HINSTANCE tip_module_ = nullptr;
    HANDLE pipe_ = INVALID_HANDLE_VALUE;
    std::wstring pipe_name_;
    uint32_t next_seq_ = 1;
    uint64_t last_launch_attempt_ms_ = 0;
};

} // namespace zhuo::win

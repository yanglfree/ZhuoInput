#pragma once

#include "ZhuoBrokerProtocol.h"
#include "ZhuoBrokerSessionManager.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>

#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace zhuo::win {

std::wstring BuildPerUserBrokerPipeNameWin32();
std::wstring BuildPerUserBrokerMutexNameWin32();
bool CreateBrokerPipeSecurityAttributes(SECURITY_ATTRIBUTES& out_sa, PSECURITY_DESCRIPTOR& out_sd);

/// Multi-client Named Pipe server in ZhuoBroker.exe with AppContainer/LPAC ACL.
class BrokerPipeServer {
public:
    using UiEffectCallback = std::function<void(UiEffects)>;

    BrokerPipeServer(BrokerSessionManager* manager, UiEffectCallback ui_callback);
    ~BrokerPipeServer();

    BrokerPipeServer(const BrokerPipeServer&) = delete;
    BrokerPipeServer& operator=(const BrokerPipeServer&) = delete;

    bool Start(const std::wstring& custom_pipe_name = {});
    void Stop();
    const std::wstring& PipeName() const { return pipe_name_; }

private:
    void ListenLoop();
    void ClientWorker(HANDLE pipe_handle);
    HANDLE CreatePipeInstance();

    BrokerSessionManager* manager_ = nullptr;
    UiEffectCallback ui_callback_;
    std::wstring pipe_name_;
    HANDLE stop_event_ = nullptr;
    std::atomic<bool> running_{false};
    std::thread listener_thread_;

    std::mutex workers_mutex_;
    std::vector<std::thread> worker_threads_;

    PSECURITY_DESCRIPTOR sd_ = nullptr;
    SECURITY_ATTRIBUTES sa_{};
    bool has_sa_ = false;
};

bool SendControlToExistingBroker(
    BrokerControlKind cmd,
    const std::string& arg_path = {},
    std::string* out_message = nullptr
);

} // namespace zhuo::win

#include "BrokerPipeServer.h"

#include <sddl.h>

namespace zhuo::win {

namespace {

std::wstring QueryCurrentUserSidWin32() {
    HANDLE token = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) {
        return {};
    }
    DWORD needed = 0;
    GetTokenInformation(token, TokenUser, nullptr, 0, &needed);
    std::wstring out;
    if (needed > 0) {
        std::vector<uint8_t> buf(needed);
        if (GetTokenInformation(token, TokenUser, buf.data(), needed, &needed)) {
            const auto* user = reinterpret_cast<const TOKEN_USER*>(buf.data());
            LPWSTR raw = nullptr;
            if (ConvertSidToStringSidW(user->User.Sid, &raw) && raw) {
                out = raw;
                LocalFree(raw);
            }
        }
    }
    CloseHandle(token);
    return out;
}

std::string ResolveClientProcessImage(HANDLE pipe_handle) {
    ULONG pid = 0;
    if (!GetNamedPipeClientProcessId(pipe_handle, &pid) || pid == 0) {
        return {};
    }
    HANDLE proc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!proc) return {};
    wchar_t path[MAX_PATH * 2]{};
    DWORD size = static_cast<DWORD>(sizeof(path) / sizeof(path[0]));
    std::string result;
    if (QueryFullProcessImageNameW(proc, 0, path, &size) && size > 0) {
        result = WideToUtf8(std::wstring(path, size));
    }
    CloseHandle(proc);
    return result;
}

} // namespace

std::wstring BuildPerUserBrokerPipeNameWin32() {
    const std::wstring sid = QueryCurrentUserSidWin32();
    if (sid.empty()) return ZHUO_BROKER_PIPE_NAME;
    return std::wstring(ZHUO_BROKER_PIPE_NAME) + L"_" + sid;
}

std::wstring BuildPerUserBrokerMutexNameWin32() {
    const std::wstring sid = QueryCurrentUserSidWin32();
    if (sid.empty()) return L"Local\\ZhuoInputBrokerSingleton";
    return L"Local\\ZhuoInputBrokerSingleton_" + sid;
}

bool CreateBrokerPipeSecurityAttributes(SECURITY_ATTRIBUTES& out_sa, PSECURITY_DESCRIPTOR& out_sd) {
    out_sd = nullptr;
    const std::wstring sid = QueryCurrentUserSidWin32();
    // Grant GA to SYSTEM, Builtin Admins, Current User; GRGW to AppContainer (AC) and LPAC (S-1-15-2-2);
    // Low integrity label allows AppContainer / Edge / UWP processes to connect.
    std::wstring sddl = L"D:(A;;GA;;;SY)(A;;GA;;;BA)";
    if (!sid.empty()) {
        sddl += L"(A;;GA;;;" + sid + L")";
    }
    sddl += L"(A;;GRGW;;;AC)(A;;GRGW;;;S-1-15-2-2)S:(ML;;NW;;;LW)";

    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl.c_str(), SDDL_REVISION_1, &out_sd, nullptr)) {
        return false;
    }
    out_sa.nLength = sizeof(SECURITY_ATTRIBUTES);
    out_sa.lpSecurityDescriptor = out_sd;
    out_sa.bInheritHandle = FALSE;
    return true;
}

BrokerPipeServer::BrokerPipeServer(BrokerSessionManager* manager, UiEffectCallback ui_callback)
    : manager_(manager), ui_callback_(std::move(ui_callback)) {}

BrokerPipeServer::~BrokerPipeServer() {
    Stop();
}

HANDLE BrokerPipeServer::CreatePipeInstance() {
    return CreateNamedPipeW(
        pipe_name_.c_str(),
        PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED,
        PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
        PIPE_UNLIMITED_INSTANCES,
        ZHUO_MAX_IPC_PAYLOAD + sizeof(FrameHeader),
        ZHUO_MAX_IPC_PAYLOAD + sizeof(FrameHeader),
        0,
        has_sa_ ? &sa_ : nullptr
    );
}

bool BrokerPipeServer::Start(const std::wstring& custom_pipe_name) {
    if (running_.load()) return true;
    pipe_name_ = custom_pipe_name.empty() ? BuildPerUserBrokerPipeNameWin32() : custom_pipe_name;
    has_sa_ = CreateBrokerPipeSecurityAttributes(sa_, sd_);
    stop_event_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!stop_event_) return false;

    running_.store(true);
    listener_thread_ = std::thread(&BrokerPipeServer::ListenLoop, this);
    return true;
}

void BrokerPipeServer::Stop() {
    if (!running_.exchange(false)) {
        if (stop_event_) {
            CloseHandle(stop_event_);
            stop_event_ = nullptr;
        }
        if (sd_) {
            LocalFree(sd_);
            sd_ = nullptr;
        }
        return;
    }
    if (stop_event_) {
        SetEvent(stop_event_);
    }
    if (listener_thread_.joinable()) {
        listener_thread_.join();
    }
    {
        std::lock_guard<std::mutex> lock(workers_mutex_);
        for (auto& t : worker_threads_) {
            if (t.joinable()) t.join();
        }
        worker_threads_.clear();
    }
    if (stop_event_) {
        CloseHandle(stop_event_);
        stop_event_ = nullptr;
    }
    if (sd_) {
        LocalFree(sd_);
        sd_ = nullptr;
    }
    has_sa_ = false;
}

void BrokerPipeServer::ListenLoop() {
    while (running_.load()) {
        HANDLE pipe = CreatePipeInstance();
        if (pipe == INVALID_HANDLE_VALUE) {
            Sleep(50);
            continue;
        }

        HANDLE connect_evt = CreateEventW(nullptr, TRUE, FALSE, nullptr);
        OVERLAPPED ov{};
        ov.hEvent = connect_evt;

        BOOL connected = ConnectNamedPipe(pipe, &ov);
        if (!connected) {
            const DWORD err = GetLastError();
            if (err == ERROR_PIPE_CONNECTED) {
                connected = TRUE;
            } else if (err == ERROR_IO_PENDING) {
                HANDLE waits[2] = {stop_event_, connect_evt};
                const DWORD wait_res = WaitForMultipleObjects(2, waits, FALSE, INFINITE);
                if (wait_res == WAIT_OBJECT_0 || !running_.load()) {
                    CancelIoEx(pipe, &ov);
                    CloseHandle(connect_evt);
                    CloseHandle(pipe);
                    break;
                }
                DWORD dummy = 0;
                connected = GetOverlappedResult(pipe, &ov, &dummy, FALSE);
            }
        }
        CloseHandle(connect_evt);

        if (!connected || !running_.load()) {
            CloseHandle(pipe);
            continue;
        }

        std::lock_guard<std::mutex> lock(workers_mutex_);
        worker_threads_.emplace_back(&BrokerPipeServer::ClientWorker, this, pipe);
    }
}

void BrokerPipeServer::ClientWorker(HANDLE pipe_handle) {
    ULONG client_pid = 0;
    GetNamedPipeClientProcessId(pipe_handle, &client_pid);
    const std::string resolved_image = ResolveClientProcessImage(pipe_handle);

    HANDLE io_evt = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    std::vector<uint8_t> req_buf(ZHUO_MAX_IPC_PAYLOAD + sizeof(FrameHeader));

    while (running_.load()) {
        ResetEvent(io_evt);
        OVERLAPPED ov{};
        ov.hEvent = io_evt;
        DWORD bytes_read = 0;
        BOOL ok = ReadFile(pipe_handle, req_buf.data(), static_cast<DWORD>(req_buf.size()), &bytes_read, &ov);
        if (!ok) {
            const DWORD err = GetLastError();
            if (err == ERROR_IO_PENDING) {
                HANDLE waits[2] = {stop_event_, io_evt};
                const DWORD w = WaitForMultipleObjects(2, waits, FALSE, INFINITE);
                if (w == WAIT_OBJECT_0 || !running_.load()) {
                    CancelIoEx(pipe_handle, &ov);
                    break;
                }
                ok = GetOverlappedResult(pipe_handle, &ov, &bytes_read, FALSE);
            }
        }
        if (!ok || bytes_read == 0) {
            break;
        }

        std::vector<uint8_t> packet(req_buf.begin(), req_buf.begin() + bytes_read);
        std::vector<uint8_t> reply;
        UiEffects effects{};
        if (!manager_ || !manager_->HandleFrame(client_pid, resolved_image, packet, reply, effects)) {
            FrameHeader hdr{};
            uint32_t seq = PeekFrameHeader(packet.data(), packet.size(), hdr) ? hdr.request_seq : 0;
            reply = EncodeAckReply(static_cast<BrokerMessageType>(hdr.msg_type), false, seq);
        }

        if (ui_callback_ && (effects.update_candidate || effects.hide_candidate || effects.show_hud ||
                             effects.refresh_status_bar || effects.activate_ime || effects.trigger_update_check ||
                             effects.open_preferences || effects.open_lexicon_import ||
                             effects.start_screenshot || effects.quit_broker)) {
            ui_callback_(std::move(effects));
        }

        if (!reply.empty()) {
            ResetEvent(io_evt);
            OVERLAPPED wov{};
            wov.hEvent = io_evt;
            DWORD written = 0;
            BOOL wok = WriteFile(pipe_handle, reply.data(), static_cast<DWORD>(reply.size()), &written, &wov);
            if (!wok && GetLastError() == ERROR_IO_PENDING) {
                HANDLE waits[2] = {stop_event_, io_evt};
                const DWORD w = WaitForMultipleObjects(2, waits, FALSE, INFINITE);
                if (w == WAIT_OBJECT_0) {
                    CancelIoEx(pipe_handle, &wov);
                    break;
                }
                wok = GetOverlappedResult(pipe_handle, &wov, &written, FALSE);
            }
            if (!wok) break;
        }
    }

    CloseHandle(io_evt);
    FlushFileBuffers(pipe_handle);
    DisconnectNamedPipe(pipe_handle);
    CloseHandle(pipe_handle);

    if (manager_ && client_pid != 0) {
        UiEffects cleanup_effects{};
        manager_->RemoveSessionsForPid(client_pid, cleanup_effects);
        if (ui_callback_ && (cleanup_effects.hide_candidate || cleanup_effects.refresh_status_bar)) {
            ui_callback_(std::move(cleanup_effects));
        }
    }
}

bool SendControlToExistingBroker(
    BrokerControlKind cmd,
    const std::string& arg_path,
    std::string* out_message
) {
    const std::wstring pipe_name = BuildPerUserBrokerPipeNameWin32();
    if (!WaitNamedPipeW(pipe_name.c_str(), 1000)) {
        return false;
    }
    HANDLE pipe = CreateFileW(pipe_name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, 0, nullptr);
    if (pipe == INVALID_HANDLE_VALUE) {
        return false;
    }
    DWORD mode = PIPE_READMODE_MESSAGE;
    SetNamedPipeHandleState(pipe, &mode, nullptr, nullptr);

    ControlCommandRequest req{cmd, arg_path};
    const auto bytes = EncodeControlCommandRequest(req, 1);
    std::vector<uint8_t> rep(ZHUO_MAX_IPC_PAYLOAD + sizeof(FrameHeader));
    DWORD read_bytes = 0;
    const BOOL ok = TransactNamedPipe(
        pipe,
        const_cast<uint8_t*>(bytes.data()),
        static_cast<DWORD>(bytes.size()),
        rep.data(),
        static_cast<DWORD>(rep.size()),
        &read_bytes,
        nullptr
    );
    CloseHandle(pipe);
    if (!ok) return false;
    rep.resize(read_bytes);

    ControlCommandReply reply{};
    if (!DecodeControlCommandReply(rep.data(), rep.size(), reply)) return false;
    if (out_message) *out_message = reply.message;
    return reply.ok;
}

} // namespace zhuo::win

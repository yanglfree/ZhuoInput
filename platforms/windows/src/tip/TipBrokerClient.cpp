#include "TipBrokerClient.h"

#include <sddl.h>

namespace zhuo::win {

namespace {

std::wstring QueryCurrentUserSidString() {
    HANDLE token = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) {
        return {};
    }
    DWORD needed = 0;
    GetTokenInformation(token, TokenUser, nullptr, 0, &needed);
    if (needed == 0) {
        CloseHandle(token);
        return {};
    }
    std::vector<uint8_t> buf(needed);
    std::wstring sid_str;
    if (GetTokenInformation(token, TokenUser, buf.data(), needed, &needed)) {
        const auto* user = reinterpret_cast<const TOKEN_USER*>(buf.data());
        LPWSTR raw_sid = nullptr;
        if (ConvertSidToStringSidW(user->User.Sid, &raw_sid) && raw_sid) {
            sid_str = raw_sid;
            LocalFree(raw_sid);
        }
    }
    CloseHandle(token);
    return sid_str;
}

bool IsCurrentProcessAppContainer() {
    HANDLE token = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) {
        return false;
    }
    DWORD is_ac = 0;
    DWORD len = sizeof(is_ac);
    const BOOL ok = GetTokenInformation(token, TokenIsAppContainer, &is_ac, sizeof(is_ac), &len);
    CloseHandle(token);
    return ok && is_ac != 0;
}

} // namespace

std::wstring BuildPerUserBrokerPipeName() {
    const std::wstring sid = QueryCurrentUserSidString();
    if (sid.empty()) {
        return ZHUO_BROKER_PIPE_NAME;
    }
    return std::wstring(ZHUO_BROKER_PIPE_NAME) + L"_" + sid;
}

TipBrokerClient::TipBrokerClient(HINSTANCE tip_module)
    : tip_module_(tip_module), pipe_name_(BuildPerUserBrokerPipeName()) {}

TipBrokerClient::~TipBrokerClient() {
    Disconnect();
}

void TipBrokerClient::Disconnect() {
    if (pipe_ != INVALID_HANDLE_VALUE) {
        CloseHandle(pipe_);
        pipe_ = INVALID_HANDLE_VALUE;
    }
}

bool TipBrokerClient::TryAutoLaunchBroker() {
    if (IsCurrentProcessAppContainer()) {
        return false;
    }
    const uint64_t now = GetTickCount64();
    if (last_launch_attempt_ms_ != 0 && (now - last_launch_attempt_ms_) < 3000) {
        return false;
    }
    last_launch_attempt_ms_ = now;

    wchar_t dll_path[MAX_PATH * 2]{};
    const DWORD len = GetModuleFileNameW(tip_module_, dll_path, static_cast<DWORD>(sizeof(dll_path) / sizeof(dll_path[0])));
    if (len == 0) return false;

    std::wstring dir(dll_path, len);
    const size_t slash = dir.find_last_of(L"\\/");
    if (slash == std::wstring::npos) return false;
    const std::wstring broker_exe = dir.substr(0, slash + 1) + L"ZhuoBroker.exe";
    if (GetFileAttributesW(broker_exe.c_str()) == INVALID_FILE_ATTRIBUTES) {
        return false;
    }

    std::wstring cmd = L"\"" + broker_exe + L"\" --daemon";
    STARTUPINFOW si{};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi{};
    if (!CreateProcessW(
            broker_exe.c_str(),
            cmd.data(),
            nullptr,
            nullptr,
            FALSE,
            CREATE_NO_WINDOW | DETACHED_PROCESS,
            nullptr,
            dir.substr(0, slash).c_str(),
            &si,
            &pi)) {
        return false;
    }
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return true;
}

bool TipBrokerClient::EnsureConnected() {
    if (pipe_ != INVALID_HANDLE_VALUE) {
        return true;
    }

    auto try_open = [&]() -> HANDLE {
        HANDLE h = CreateFileW(
            pipe_name_.c_str(),
            GENERIC_READ | GENERIC_WRITE,
            0,
            nullptr,
            OPEN_EXISTING,
            0,
            nullptr
        );
        if (h == INVALID_HANDLE_VALUE && GetLastError() == ERROR_PIPE_BUSY) {
            if (WaitNamedPipeW(pipe_name_.c_str(), 40)) {
                h = CreateFileW(
                    pipe_name_.c_str(),
                    GENERIC_READ | GENERIC_WRITE,
                    0,
                    nullptr,
                    OPEN_EXISTING,
                    0,
                    nullptr
                );
            }
        }
        return h;
    };

    HANDLE h = try_open();
    if (h == INVALID_HANDLE_VALUE) {
        const DWORD err = GetLastError();
        if (err == ERROR_FILE_NOT_FOUND) {
            const uint64_t now = GetTickCount64();
            const bool launch_in_progress = (last_launch_attempt_ms_ != 0 && (now - last_launch_attempt_ms_) < 3000);
            if (TryAutoLaunchBroker() || launch_in_progress) {
                for (int i = 0; i < 60; ++i) {
                    Sleep(40);
                    h = try_open();
                    if (h != INVALID_HANDLE_VALUE) break;
                }
            }
        }
    }

    if (h == INVALID_HANDLE_VALUE) {
        return false;
    }

    DWORD mode = PIPE_READMODE_MESSAGE;
    SetNamedPipeHandleState(h, &mode, nullptr, nullptr);
    pipe_ = h;
    return true;
}

bool TipBrokerClient::Transact(const std::vector<uint8_t>& req, std::vector<uint8_t>& rep) {
    if (req.empty()) return false;
    for (int attempt = 0; attempt < 2; ++attempt) {
        if (!EnsureConnected()) {
            return false;
        }
        rep.resize(ZHUO_MAX_IPC_PAYLOAD + sizeof(FrameHeader));
        DWORD bytes_read = 0;
        const BOOL ok = TransactNamedPipe(
            pipe_,
            const_cast<uint8_t*>(req.data()),
            static_cast<DWORD>(req.size()),
            rep.data(),
            static_cast<DWORD>(rep.size()),
            &bytes_read,
            nullptr
        );
        if (ok) {
            rep.resize(bytes_read);
            return true;
        }
        const DWORD err = GetLastError();
        Disconnect();
        if (err != ERROR_BROKEN_PIPE && err != ERROR_PIPE_NOT_CONNECTED && err != ERROR_NO_DATA) {
            return false;
        }
    }
    return false;
}

bool TipBrokerClient::OpenSession(uint32_t client_pid, uint64_t callback_hwnd, const std::string& app_id, OpenSessionReply& out) {
    OpenSessionRequest req;
    req.client_pid = client_pid;
    req.callback_hwnd = callback_hwnd;
    req.app_id = app_id;
    std::vector<uint8_t> rep;
    if (!Transact(EncodeOpenSessionRequest(req, next_seq_++), rep)) return false;
    return DecodeOpenSessionReply(rep.data(), rep.size(), out);
}

bool TipBrokerClient::ActivateSession(uint64_t session_id, const CaretRectDto& caret_rect, const std::string& app_id, KeyResultPayload& out) {
    ActivateSessionRequest req;
    req.session_id = session_id;
    req.caret_rect = caret_rect;
    req.app_id = app_id;
    std::vector<uint8_t> rep;
    if (!Transact(EncodeActivateSessionRequest(req, next_seq_++), rep)) return false;
    return DecodeKeyResultReply(rep.data(), rep.size(), out);
}

bool TipBrokerClient::DeactivateSession(uint64_t session_id, DeactivateSessionReply& out) {
    DeactivateSessionRequest req{session_id};
    std::vector<uint8_t> rep;
    if (!Transact(EncodeDeactivateSessionRequest(req, next_seq_++), rep)) return false;
    return DecodeDeactivateSessionReply(rep.data(), rep.size(), out);
}

bool TipBrokerClient::CloseSession(uint64_t session_id) {
    CloseSessionRequest req{session_id};
    std::vector<uint8_t> rep;
    if (!Transact(EncodeCloseSessionRequest(req, next_seq_++), rep)) return false;
    AckReply ack{};
    return DecodeAckReply(rep.data(), rep.size(), ack);
}

bool TipBrokerClient::ProcessKey(const ProcessKeyRequest& req, KeyResultPayload& out) {
    std::vector<uint8_t> rep;
    if (!Transact(EncodeProcessKeyRequest(req, next_seq_++), rep)) return false;
    return DecodeKeyResultReply(rep.data(), rep.size(), out);
}

bool TipBrokerClient::UpdateCaretRect(uint64_t session_id, const CaretRectDto& caret_rect) {
    UpdateCaretRectRequest req{session_id, caret_rect};
    std::vector<uint8_t> rep;
    if (!Transact(EncodeUpdateCaretRectRequest(req, next_seq_++), rep)) return false;
    AckReply ack{};
    return DecodeAckReply(rep.data(), rep.size(), ack);
}

bool TipBrokerClient::PullPendingResult(uint64_t session_id, PullPendingReply& out) {
    PullPendingRequest req{session_id};
    std::vector<uint8_t> rep;
    if (!Transact(EncodePullPendingRequest(req, next_seq_++), rep)) return false;
    return DecodePullPendingReply(rep.data(), rep.size(), out);
}

bool TipBrokerClient::ToggleMode(uint64_t session_id, ToggleCommandKind kind, KeyResultPayload& out) {
    ToggleModeRequest req{session_id, kind};
    std::vector<uint8_t> rep;
    if (!Transact(EncodeToggleModeRequest(req, next_seq_++), rep)) return false;
    return DecodeKeyResultReply(rep.data(), rep.size(), out);
}

bool TipBrokerClient::SendControlCommand(BrokerControlKind cmd, const std::string& arg_path) {
    ControlCommandRequest req{cmd, arg_path};
    std::vector<uint8_t> rep;
    if (!Transact(EncodeControlCommandRequest(req, next_seq_++), rep)) return false;
    ControlCommandReply out{};
    return DecodeControlCommandReply(rep.data(), rep.size(), out) && out.ok;
}

} // namespace zhuo::win

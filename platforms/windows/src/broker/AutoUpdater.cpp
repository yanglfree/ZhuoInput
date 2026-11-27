#include "AutoUpdater.h"

#include "ZhuoBrokerProtocol.h"

#include <bcrypt.h>
#include <shellapi.h>
#include <shlobj.h>
#include <winhttp.h>

#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <fstream>
#include <vector>

#ifndef WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY
#define WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY 4
#endif

namespace zhuo::win {

namespace {

std::string CurrentWindowsArchTag() {
#if defined(_M_ARM64) || defined(__aarch64__)
    return "arm64";
#else
    return "x64";
#endif
}

std::filesystem::path ResolveUpdatesDir() {
    wchar_t* local_app = nullptr;
    std::filesystem::path dir;
    if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &local_app)) && local_app) {
        dir = std::filesystem::path(local_app) / L"ZhuoInput" / L"updates";
        CoTaskMemFree(local_app);
    } else {
        dir = std::filesystem::temp_directory_path() / L"ZhuoInputUpdates";
    }
    std::error_code ec;
    std::filesystem::create_directories(dir, ec);
    return dir;
}

std::filesystem::path CurrentExecutableDir() {
    wchar_t buf[MAX_PATH * 2]{};
    const DWORD len = GetModuleFileNameW(nullptr, buf, static_cast<DWORD>(sizeof(buf) / sizeof(buf[0])));
    if (len == 0) return {};
    return std::filesystem::path(std::wstring(buf, len)).parent_path();
}

struct ParsedHttpUrl {
    bool https = true;
    std::wstring host;
    INTERNET_PORT port = 443;
    std::wstring path_and_query;
    bool valid = false;
};

ParsedHttpUrl SplitHttpUrl(const std::string& url) {
    ParsedHttpUrl out;
    const size_t scheme_pos = url.find("://");
    if (scheme_pos == std::string::npos) return out;
    const std::string scheme = url.substr(0, scheme_pos);
    if (_stricmp(scheme.c_str(), "https") == 0) {
        out.https = true;
        out.port = INTERNET_DEFAULT_HTTPS_PORT;
    } else if (_stricmp(scheme.c_str(), "http") == 0) {
        out.https = false;
        out.port = INTERNET_DEFAULT_HTTP_PORT;
    } else {
        return out;
    }

    const size_t auth_start = scheme_pos + 3;
    const size_t path_start = url.find('/', auth_start);
    const std::string authority = (path_start == std::string::npos) ? url.substr(auth_start) : url.substr(auth_start, path_start - auth_start);
    const std::string path_q = (path_start == std::string::npos) ? "/" : url.substr(path_start);
    if (authority.empty()) return out;

    const size_t colon = authority.rfind(':');
    std::string host = authority;
    if (colon != std::string::npos) {
        host = authority.substr(0, colon);
        const int p = std::atoi(authority.substr(colon + 1).c_str());
        if (p > 0 && p <= 65535) {
            out.port = static_cast<INTERNET_PORT>(p);
        }
    }
    out.host = Utf8ToWide(host);
    out.path_and_query = Utf8ToWide(path_q);
    out.valid = !out.host.empty();
    return out;
}

HINTERNET OpenHttpSessionHandle() {
    HINTERNET h = WinHttpOpen(
        L"ZhuoInputUpdater/0.2",
        WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
        WINHTTP_NO_PROXY_NAME,
        WINHTTP_NO_PROXY_BYPASS,
        0
    );
    if (!h) {
        h = WinHttpOpen(
            L"ZhuoInputUpdater/0.2",
            WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
            WINHTTP_NO_PROXY_NAME,
            WINHTTP_NO_PROXY_BYPASS,
            0
        );
    }
    if (h) {
        WinHttpSetTimeouts(h, 8000, 8000, 15000, 15000);
    }
    return h;
}

bool HttpGetToString(const std::string& url, std::string& out_body, std::string& out_error) {
    const ParsedHttpUrl parts = SplitHttpUrl(url);
    if (!parts.valid) {
        out_error = "invalid_url";
        return false;
    }

    HINTERNET session = OpenHttpSessionHandle();
    if (!session) {
        out_error = "winhttp_open_failed";
        return false;
    }

    HINTERNET conn = WinHttpConnect(session, parts.host.c_str(), parts.port, 0);
    if (!conn) {
        WinHttpCloseHandle(session);
        out_error = "connect_failed";
        return false;
    }

    const DWORD flags = parts.https ? WINHTTP_FLAG_SECURE : 0;
    HINTERNET req = WinHttpOpenRequest(conn, L"GET", parts.path_and_query.c_str(), nullptr, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, flags);
    if (!req) {
        WinHttpCloseHandle(conn);
        WinHttpCloseHandle(session);
        out_error = "open_request_failed";
        return false;
    }

    bool ok = false;
    if (WinHttpSendRequest(req, L"Accept: application/json\r\n", static_cast<DWORD>(-1), WINHTTP_NO_REQUEST_DATA, 0, 0, 0) &&
        WinHttpReceiveResponse(req, nullptr)) {
        DWORD status = 0;
        DWORD status_sz = sizeof(status);
        WinHttpQueryHeaders(req, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX, &status, &status_sz, WINHTTP_NO_HEADER_INDEX);
        if (status >= 200 && status < 300) {
            out_body.clear();
            std::vector<char> chunk(32768);
            DWORD avail = 0;
            while (WinHttpQueryDataAvailable(req, &avail) && avail > 0) {
                if (avail > chunk.size()) chunk.resize(avail);
                DWORD read_bytes = 0;
                if (!WinHttpReadData(req, chunk.data(), avail, &read_bytes) || read_bytes == 0) {
                    break;
                }
                out_body.append(chunk.data(), read_bytes);
                if (out_body.size() > 2 * 1024 * 1024) {
                    out_error = "manifest_too_large";
                    out_body.clear();
                    break;
                }
            }
            ok = !out_body.empty();
            if (!ok && out_error.empty()) out_error = "empty_response";
        } else {
            out_error = "http_" + std::to_string(status);
        }
    } else {
        out_error = "request_failed";
    }

    WinHttpCloseHandle(req);
    WinHttpCloseHandle(conn);
    WinHttpCloseHandle(session);
    return ok;
}

bool HttpDownloadToFile(
    const std::string& url,
    const std::filesystem::path& dst_part_path,
    uint64_t expected_size,
    const std::atomic<bool>& shutting_down,
    const std::function<void(uint64_t downloaded, uint64_t total)>& on_progress,
    std::string& out_error
) {
    const ParsedHttpUrl parts = SplitHttpUrl(url);
    if (!parts.valid) {
        out_error = "invalid_url";
        return false;
    }

    HINTERNET session = OpenHttpSessionHandle();
    if (!session) {
        out_error = "winhttp_open_failed";
        return false;
    }

    HINTERNET conn = WinHttpConnect(session, parts.host.c_str(), parts.port, 0);
    if (!conn) {
        WinHttpCloseHandle(session);
        out_error = "connect_failed";
        return false;
    }

    const DWORD flags = parts.https ? WINHTTP_FLAG_SECURE : 0;
    HINTERNET req = WinHttpOpenRequest(conn, L"GET", parts.path_and_query.c_str(), nullptr, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, flags);
    if (!req) {
        WinHttpCloseHandle(conn);
        WinHttpCloseHandle(session);
        out_error = "open_request_failed";
        return false;
    }

    bool ok = false;
    if (WinHttpSendRequest(req, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0, 0) &&
        WinHttpReceiveResponse(req, nullptr)) {
        DWORD status = 0;
        DWORD status_sz = sizeof(status);
        WinHttpQueryHeaders(req, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX, &status, &status_sz, WINHTTP_NO_HEADER_INDEX);
        if (status >= 200 && status < 300) {
            wchar_t cl_buf[64]{};
            DWORD cl_sz = sizeof(cl_buf);
            uint64_t total = expected_size;
            if (WinHttpQueryHeaders(req, WINHTTP_QUERY_CONTENT_LENGTH, WINHTTP_HEADER_NAME_BY_INDEX, cl_buf, &cl_sz, WINHTTP_NO_HEADER_INDEX)) {
                const uint64_t hdr_len = _wcstoui64(cl_buf, nullptr, 10);
                if (hdr_len > 0) total = hdr_len;
            }

            std::ofstream out(dst_part_path, std::ios::binary | std::ios::trunc);
            if (!out) {
                out_error = "open_part_file_failed";
            } else {
                std::vector<char> buf(65536);
                uint64_t downloaded = 0;
                auto last_tick = std::chrono::steady_clock::now();
                DWORD avail = 0;
                ok = true;
                while (!shutting_down.load() && WinHttpQueryDataAvailable(req, &avail)) {
                    if (avail == 0) break;
                    DWORD to_read = static_cast<DWORD>(std::min<size_t>(avail, buf.size()));
                    DWORD read_bytes = 0;
                    if (!WinHttpReadData(req, buf.data(), to_read, &read_bytes)) {
                        ok = false;
                        out_error = "read_failed";
                        break;
                    }
                    if (read_bytes == 0) break;
                    out.write(buf.data(), static_cast<std::streamsize>(read_bytes));
                    if (!out) {
                        ok = false;
                        out_error = "write_failed";
                        break;
                    }
                    downloaded += read_bytes;
                    const auto now = std::chrono::steady_clock::now();
                    if (on_progress && std::chrono::duration_cast<std::chrono::milliseconds>(now - last_tick).count() >= 150) {
                        on_progress(downloaded, total);
                        last_tick = now;
                    }
                }
                out.flush();
                if (shutting_down.load()) {
                    ok = false;
                    out_error = "cancelled";
                } else if (ok && on_progress) {
                    on_progress(downloaded, total);
                }
            }
        } else {
            out_error = "http_" + std::to_string(status);
        }
    } else {
        out_error = "download_request_failed";
    }

    WinHttpCloseHandle(req);
    WinHttpCloseHandle(conn);
    WinHttpCloseHandle(session);
    return ok;
}

} // namespace

std::string ComputeFileSha256Hex(const std::filesystem::path& path) {
    std::ifstream in(path, std::ios::binary);
    if (!in) return {};

    BCRYPT_ALG_HANDLE alg = nullptr;
    if (BCryptOpenAlgorithmProvider(&alg, BCRYPT_SHA256_ALGORITHM, nullptr, 0) != 0 || !alg) {
        return {};
    }

    DWORD obj_len = 0;
    DWORD data_len = 0;
    DWORD hash_len = 0;
    if (BCryptGetProperty(alg, BCRYPT_OBJECT_LENGTH, reinterpret_cast<PUCHAR>(&obj_len), sizeof(obj_len), &data_len, 0) != 0 ||
        BCryptGetProperty(alg, BCRYPT_HASH_LENGTH, reinterpret_cast<PUCHAR>(&hash_len), sizeof(hash_len), &data_len, 0) != 0 ||
        hash_len != 32) {
        BCryptCloseAlgorithmProvider(alg, 0);
        return {};
    }

    std::vector<uint8_t> hash_obj(obj_len);
    std::vector<uint8_t> digest(hash_len);
    BCRYPT_HASH_HANDLE hash = nullptr;
    if (BCryptCreateHash(alg, &hash, hash_obj.data(), obj_len, nullptr, 0, 0) != 0 || !hash) {
        BCryptCloseAlgorithmProvider(alg, 0);
        return {};
    }

    std::vector<char> buf(65536);
    bool read_ok = true;
    while (in) {
        in.read(buf.data(), static_cast<std::streamsize>(buf.size()));
        const std::streamsize got = in.gcount();
        if (got > 0) {
            if (BCryptHashData(hash, reinterpret_cast<PUCHAR>(buf.data()), static_cast<ULONG>(got), 0) != 0) {
                read_ok = false;
                break;
            }
        }
    }

    std::string hex;
    if (read_ok && BCryptFinishHash(hash, digest.data(), hash_len, 0) == 0) {
        static constexpr char kHex[] = "0123456789abcdef";
        hex.reserve(64);
        for (uint8_t b : digest) {
            hex.push_back(kHex[(b >> 4) & 0xF]);
            hex.push_back(kHex[b & 0xF]);
        }
    }

    BCryptDestroyHash(hash);
    BCryptCloseAlgorithmProvider(alg, 0);
    return hex;
}

void SweepStaleOldFiles(const std::filesystem::path& dir) {
    if (dir.empty()) return;
    std::error_code ec;
    if (!std::filesystem::exists(dir, ec)) return;
    for (const auto& entry : std::filesystem::directory_iterator(dir, ec)) {
        if (!entry.is_regular_file(ec)) continue;
        if (entry.path().extension() == L".old") {
            std::filesystem::remove(entry.path(), ec);
            ec.clear();
        }
    }
}

bool CanWriteToDirectory(const std::filesystem::path& dir) {
    if (dir.empty()) return false;
    const std::filesystem::path probe = dir / (L".zhuo_write_probe_" + std::to_wstring(GetCurrentProcessId()) + L".tmp");
    HANDLE h = CreateFileW(probe.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_HIDDEN | FILE_FLAG_DELETE_ON_CLOSE, nullptr);
    if (h == INVALID_HANDLE_VALUE) {
        return false;
    }
    CloseHandle(h);
    return true;
}

AutoUpdater::~AutoUpdater() {
    Shutdown();
}

void AutoUpdater::Initialize(HWND host_hwnd, Callbacks callbacks) {
    host_hwnd_ = host_hwnd;
    callbacks_ = std::move(callbacks);
    shutting_down_.store(false);
    SweepStaleOldFiles(CurrentExecutableDir());
}

void AutoUpdater::JoinWorker() {
    if (worker_.joinable()) {
        worker_.join();
    }
}

void AutoUpdater::Shutdown() {
    shutting_down_.store(true);
    JoinWorker();
}

UpdateStateSnapshot AutoUpdater::Snapshot() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return snapshot_;
}

void AutoUpdater::SetSnapshotAndNotify(const UpdateStateSnapshot& snap) {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        snapshot_ = snap;
    }
    if (host_hwnd_ && !shutting_down_.load()) {
        PostMessageW(host_hwnd_, WM_ZHUO_UPDATE_STATE, 0, 0);
    }
}

void AutoUpdater::CheckForUpdatesAsync(bool manual_request) {
    if (shutting_down_.load() || busy_.exchange(true)) {
        return;
    }
    JoinWorker();

    std::string override_url;
    if (callbacks_.query_manifest_url) {
        override_url = callbacks_.query_manifest_url();
    }
    if (override_url.empty()) {
        if (const char* env_url = std::getenv("ZHUO_UPDATE_MANIFEST_URL")) {
            override_url = env_url;
        }
    }

    UpdateStateSnapshot checking = Snapshot();
    checking.current_version = ZHUO_WIN_VERSION_STR;
    checking.stage = UpdateStage::Checking;
    checking.message.clear();
    SetSnapshotAndNotify(checking);

    worker_ = std::thread(&AutoUpdater::RunCheckWorker, this, manual_request, std::move(override_url));
}

void AutoUpdater::RunCheckWorker(bool manual_request, std::string override_manifest_url) {
    std::vector<std::string> candidates;
    if (!override_manifest_url.empty()) {
        candidates.push_back(override_manifest_url);
    } else {
        candidates.push_back(ZHUO_DEFAULT_MANIFEST_URL);
        candidates.push_back(ZHUO_FALLBACK_MANIFEST_URL);
    }

    UpdateManifestAsset asset{};
    std::string last_error;
    bool parsed_ok = false;

    for (const auto& manifest_url : candidates) {
        if (shutting_down_.load()) break;
        std::string body;
        std::string http_err;
        if (!HttpGetToString(manifest_url, body, http_err)) {
            last_error = http_err;
            continue;
        }
        std::string parse_err;
        if (!ParseReleaseManifestJson(body, CurrentWindowsArchTag(), manifest_url, asset, &parse_err)) {
            last_error = parse_err;
            continue;
        }
        parsed_ok = true;
        break;
    }

    UpdateStateSnapshot next;
    next.current_version = ZHUO_WIN_VERSION_STR;
    if (!parsed_ok) {
        next.stage = manual_request ? UpdateStage::Error : UpdateStage::Idle;
        next.message = manual_request ? ("\xE6\xA3\x80\xE6\x9F\xA5\xE6\x9B\xB4\xE6\x96\xB0\xE5\xA4\xB1\xE8\xB4\xA5\xEF\xBC\x9A" + last_error) : "";
        busy_.store(false);
        SetSnapshotAndNotify(next);
        return;
    }

    if (!IsRemoteVersionNewer(ZHUO_WIN_VERSION_STR, asset.version)) {
        next.stage = UpdateStage::UpToDate;
        next.target_version = asset.version;
        busy_.store(false);
        SetSnapshotAndNotify(next);
        return;
    }

    next.target_version = asset.version;
    next.filename = asset.filename;
    next.download_url = asset.download_url;
    next.sha256 = asset.sha256;
    next.notes = asset.notes;
    next.total_bytes = asset.size_bytes;

    const std::filesystem::path staged_path = ResolveUpdatesDir() / Utf8ToWide(asset.filename);
    std::error_code ec;
    if (std::filesystem::exists(staged_path, ec) && !asset.sha256.empty()) {
        if (ComputeFileSha256Hex(staged_path) == asset.sha256) {
            next.stage = UpdateStage::ReadyToUpgrade;
            next.staged_installer_path = WideToUtf8(staged_path.wstring());
            next.progress_pct = 100;
            busy_.store(false);
            SetSnapshotAndNotify(next);
            return;
        }
    }

    next.stage = UpdateStage::Available;
    busy_.store(false);
    SetSnapshotAndNotify(next);
}

void AutoUpdater::StartSeamlessUpgrade() {
    if (shutting_down_.load() || busy_.exchange(true)) {
        return;
    }
    const UpdateStateSnapshot snap = Snapshot();
    if (snap.target_version.empty() ||
        (snap.stage != UpdateStage::Available &&
         snap.stage != UpdateStage::ReadyToUpgrade &&
         snap.stage != UpdateStage::Error)) {
        busy_.store(false);
        return;
    }

    JoinWorker();
    worker_ = std::thread(&AutoUpdater::RunDownloadAndApplyWorker, this, snap);
}

bool AutoUpdater::LaunchInstallerFromPath(const std::filesystem::path& installer_path, std::string& out_error) {
    const std::filesystem::path install_dir = CurrentExecutableDir();
    const std::wstring exe_w = installer_path.wstring();
    const std::wstring params_w = L"/S /UPDATE /D=" + install_dir.wstring();

    if (callbacks_.on_prepare_shutdown) {
        callbacks_.on_prepare_shutdown();
    }

    if (CanWriteToDirectory(install_dir)) {
        std::wstring cmd = L"\"" + exe_w + L"\" " + params_w;
        STARTUPINFOW si{};
        si.cb = sizeof(si);
        PROCESS_INFORMATION pi{};
        if (!CreateProcessW(
                exe_w.c_str(),
                cmd.data(),
                nullptr,
                nullptr,
                FALSE,
                DETACHED_PROCESS | CREATE_NO_WINDOW,
                nullptr,
                install_dir.c_str(),
                &si,
                &pi)) {
            out_error = "spawn_updater_failed";
            return false;
        }
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
        return true;
    }

    SHELLEXECUTEINFOW sei{};
    sei.cbSize = sizeof(sei);
    sei.fMask = SEE_MASK_NOASYNC;
    sei.lpVerb = L"runas";
    sei.lpFile = exe_w.c_str();
    sei.lpParameters = params_w.c_str();
    sei.lpDirectory = install_dir.c_str();
    sei.nShow = SW_HIDE;
    if (!ShellExecuteExW(&sei)) {
        out_error = "uac_cancelled_or_failed";
        return false;
    }
    return true;
}

void AutoUpdater::RunDownloadAndApplyWorker(UpdateStateSnapshot snap) {
    const std::filesystem::path updates_dir = ResolveUpdatesDir();
    const std::filesystem::path final_path = updates_dir / Utf8ToWide(snap.filename);
    const std::filesystem::path part_path = updates_dir / (Utf8ToWide(snap.filename) + L".part");

    bool need_download = true;
    std::error_code ec;
    if (std::filesystem::exists(final_path, ec)) {
        if (snap.sha256.empty() || ComputeFileSha256Hex(final_path) == snap.sha256) {
            need_download = false;
        } else {
            std::filesystem::remove(final_path, ec);
        }
    }

    if (need_download) {
        if (snap.download_url.empty()) {
            snap.stage = UpdateStage::Error;
            snap.message = "\xE6\x9B\xB4\xE6\x96\xB0\xE4\xB8\x8B\xE8\xBD\xBD\xE5\x9C\xB0\xE5\x9D\x80\xE4\xB8\xBA\xE7\xA9\xBA";
            busy_.store(false);
            SetSnapshotAndNotify(snap);
            return;
        }

        snap.stage = UpdateStage::Downloading;
        snap.progress_pct = 0;
        SetSnapshotAndNotify(snap);

        std::string dl_err;
        const bool ok = HttpDownloadToFile(
            snap.download_url,
            part_path,
            snap.total_bytes,
            shutting_down_,
            [&](uint64_t downloaded, uint64_t total) {
                snap.downloaded_bytes = downloaded;
                snap.total_bytes = total;
                snap.progress_pct = total > 0 ? static_cast<int32_t>(std::min<uint64_t>(99, (downloaded * 100) / total)) : -1;
                SetSnapshotAndNotify(snap);
            },
            dl_err
        );
        if (!ok) {
            std::filesystem::remove(part_path, ec);
            snap.stage = UpdateStage::Error;
            snap.progress_pct = -1;
            snap.message = "\xE4\xB8\x8B\xE8\xBD\xBD\xE5\xA4\xB1\xE8\xB4\xA5\xEF\xBC\x9A" + dl_err;
            busy_.store(false);
            SetSnapshotAndNotify(snap);
            return;
        }

        if (!snap.sha256.empty()) {
            const std::string actual = ComputeFileSha256Hex(part_path);
            if (actual != snap.sha256) {
                std::filesystem::remove(part_path, ec);
                snap.stage = UpdateStage::Error;
                snap.progress_pct = -1;
                snap.message = "SHA-256 \xE6\xA0\xA1\xE9\xAA\x8C\xE5\xA4\xB1\xE8\xB4\xA5";
                busy_.store(false);
                SetSnapshotAndNotify(snap);
                return;
            }
        }

        std::filesystem::rename(part_path, final_path, ec);
        if (ec) {
            std::filesystem::remove(final_path, ec);
            ec.clear();
            std::filesystem::rename(part_path, final_path, ec);
            if (ec) {
                snap.stage = UpdateStage::Error;
                snap.progress_pct = -1;
                snap.message = "\xE6\x9B\xB4\xE6\x96\xB0\xE5\x8C\x85\xE5\x86\x99\xE5\x85\xA5\xE5\xA4\xB1\xE8\xB4\xA5";
                busy_.store(false);
                SetSnapshotAndNotify(snap);
                return;
            }
        }
    }

    snap.staged_installer_path = WideToUtf8(final_path.wstring());
    snap.stage = UpdateStage::Applying;
    snap.progress_pct = 100;
    SetSnapshotAndNotify(snap);

    std::string launch_err;
    if (!LaunchInstallerFromPath(final_path, launch_err)) {
        snap.stage = UpdateStage::ReadyToUpgrade;
        snap.message = "\xE5\xBA\x94\xE7\x94\xA8\xE6\x9B\xB4\xE6\x96\xB0\xE5\x8F\x96\xE6\xB6\x88\xEF\xBC\x8C\xE5\x8F\xAF\xE7\x82\xB9\xE5\x87\xBB\xE9\x87\x8D\xE8\xAF\x95 (" + launch_err + ")";
        busy_.store(false);
        SetSnapshotAndNotify(snap);
        return;
    }

    busy_.store(false);
    if (callbacks_.on_request_quit) {
        callbacks_.on_request_quit();
    }
}

} // namespace zhuo::win

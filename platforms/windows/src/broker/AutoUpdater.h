#pragma once

#include "ZhuoUpdateCore.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>

#include <atomic>
#include <filesystem>
#include <functional>
#include <mutex>
#include <string>
#include <thread>

namespace zhuo::win {

inline constexpr UINT WM_ZHUO_UPDATE_STATE = WM_APP + 24;

std::string ComputeFileSha256Hex(const std::filesystem::path& path);
void SweepStaleOldFiles(const std::filesystem::path& dir);
bool CanWriteToDirectory(const std::filesystem::path& dir);

class AutoUpdater {
public:
    struct Callbacks {
        std::function<std::string()> query_manifest_url;
        std::function<void()> on_prepare_shutdown;
        std::function<void()> on_request_quit;
    };

    AutoUpdater() = default;
    ~AutoUpdater();

    AutoUpdater(const AutoUpdater&) = delete;
    AutoUpdater& operator=(const AutoUpdater&) = delete;

    void Initialize(HWND host_hwnd, Callbacks callbacks);
    void Shutdown();

    UpdateStateSnapshot Snapshot() const;
    void CheckForUpdatesAsync(bool manual_request);
    void StartSeamlessUpgrade();

private:
    void SetSnapshotAndNotify(const UpdateStateSnapshot& snap);
    void RunCheckWorker(bool manual_request, std::string override_manifest_url);
    void RunDownloadAndApplyWorker(UpdateStateSnapshot initial_snap);
    bool LaunchInstallerFromPath(const std::filesystem::path& installer_path, std::string& out_error);
    void JoinWorker();

    HWND host_hwnd_ = nullptr;
    Callbacks callbacks_{};
    mutable std::mutex mutex_;
    UpdateStateSnapshot snapshot_{};
    std::atomic<bool> shutting_down_{false};
    std::atomic<bool> busy_{false};
    std::thread worker_;
};

} // namespace zhuo::win

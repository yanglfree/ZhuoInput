#pragma once

#include "ZhuoBrokerProtocol.h"
#include "ZhuoCandidateLayout.h"
#include "ZhuoWinConfig.h"
#include "zhuo_ffi.h"

#include <cstdint>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

namespace zhuo::win {

struct UiEffects {
    bool update_candidate = false;
    bool hide_candidate = false;
    KeyResultPayload candidate_result{};
    ExpandedGridState expanded_grid{};
    CaretRectDto caret_rect{};
    uint64_t target_session_id = 0;

    bool show_hud = false;
    std::string hud_badge;

    uint64_t notify_hwnd = 0;
    bool refresh_status_bar = false;
    bool activate_ime = false;
    bool trigger_update_check = false;
    bool open_preferences = false;
    bool open_lexicon_import = false;
    bool start_screenshot = false;
    bool quit_broker = false;
};

struct ActiveSessionSnapshot {
    bool valid = false;
    uint64_t session_id = 0;
    uint32_t client_pid = 0;
    uint64_t callback_hwnd = 0;
    uint8_t input_mode = 0;
    uint8_t punctuation_mode = 0;
    uint8_t charset_mode = 0;
    CaretRectDto caret_rect{};
    KeyResultPayload last_result{};
};

/// Thread-safe Broker engine & multi-session orchestrator wrapping `ZhuoEngine*` from zhuo_ffi.
class BrokerSessionManager {
public:
    BrokerSessionManager() = default;
    ~BrokerSessionManager();

    BrokerSessionManager(const BrokerSessionManager&) = delete;
    BrokerSessionManager& operator=(const BrokerSessionManager&) = delete;

    bool Initialize(const std::string& system_dict_path, const std::string& user_data_dir);
    void Shutdown();
    bool IsInitialized() const;

    const std::string& UserDataDir() const { return user_data_dir_; }

    bool HandleFrame(
        uint32_t transport_client_pid,
        const std::string& resolved_process_name,
        const std::vector<uint8_t>& request_bytes,
        std::vector<uint8_t>& out_reply_bytes,
        UiEffects& out_effects
    );

    bool OnCandidateClicked(uint32_t index_in_page, UiEffects& out_effects);
    bool OnPageStep(bool forward, UiEffects& out_effects);
    bool OnToggleExpandGrid(UiEffects& out_effects);
    bool OnChangeExpandGridFilter(CandidateGridFilter filter, UiEffects& out_effects);
    bool OnExpandedCandidateClicked(uint32_t global_index, UiEffects& out_effects);
    bool OnExpandedGridScroll(int32_t delta_rows, UiEffects& out_effects);
    bool OnExpandedGridScrollToRow(int32_t target_row, UiEffects& out_effects);
    bool ToggleActiveMode(ToggleCommandKind kind, UiEffects& out_effects);

    WinAppConfig GetConfig() const;
    bool UpdateConfigAndSync(const WinAppConfig& cfg);

    std::vector<CustomPhraseItem> GetCustomPhrases() const;
    bool SaveAndReloadCustomPhrases(const std::vector<CustomPhraseItem>& items);

    std::string ImportLexiconFile(const std::string& path, uint64_t now_ms);
    std::string ExportUserTsv() const;
    bool ResetUserDict();
    bool FlushUserDict();
    DictionaryStatsDto GetStats() const;

    ActiveSessionSnapshot GetActiveSnapshot() const;
    bool IsImeSelected() const;
    void SetImeSelected(bool selected);
    void RemoveSessionsForPid(uint32_t pid, UiEffects& out_effects);

private:
    struct SessionEntry {
        uint64_t id = 0;
        ZhuoSession* session = nullptr;
        uint32_t client_pid = 0;
        uint64_t callback_hwnd = 0;
        std::string app_id;
        CaretRectDto caret_rect{};
        CaretRectDto last_hud_rect{};
        bool candidate_shown_for_compose = false;
        KeyResultPayload last_result{};
        ExpandedGridState expanded_grid{};
        bool has_pending_async = false;
        KeyResultPayload pending_async{};
    };

    static KeyResultPayload ConvertFFIResult(const ZhuoKeyResult& r);
    void SyncConfigLocked();
    static void CollapseGridLocked(SessionEntry& entry);
    static void EnsureGridScrollVisibleLocked(ExpandedGridState& grid);
    bool ExpandSessionGridLocked(SessionEntry& entry, bool jump_to_second_row);
    bool HandleExpandedGridKeyDownLocked(SessionEntry& entry, const ProcessKeyRequest& req, KeyResultPayload& out_res);
    void UpdateUiEffectsFromResultLocked(
        SessionEntry& entry,
        const KeyResultPayload& res,
        bool is_active,
        UiEffects& out_effects
    );

    mutable std::mutex mutex_;
    ZhuoEngine* engine_ = nullptr;
    std::string system_dict_path_;
    std::string user_data_dir_;
    WinAppConfig config_{};
    std::vector<CustomPhraseItem> custom_phrases_{};
    std::unordered_map<uint64_t, SessionEntry> sessions_{};
    uint64_t next_session_id_ = 1;
    uint64_t active_session_id_ = 0;
    bool ime_selected_ = false;
};

} // namespace zhuo::win

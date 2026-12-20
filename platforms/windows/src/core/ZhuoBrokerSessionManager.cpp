#include "ZhuoBrokerSessionManager.h"

#include <algorithm>
#include <filesystem>

namespace zhuo::win {

BrokerSessionManager::~BrokerSessionManager() {
    Shutdown();
}

bool BrokerSessionManager::Initialize(const std::string& system_dict_path, const std::string& user_data_dir) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (engine_) {
        for (auto& [id, entry] : sessions_) {
            if (entry.session) {
                zhuo_session_free(entry.session);
                entry.session = nullptr;
            }
        }
        sessions_.clear();
        active_session_id_ = 0;
        zhuo_engine_free(engine_);
        engine_ = nullptr;
    }

    system_dict_path_ = system_dict_path;
    user_data_dir_ = user_data_dir;

    std::error_code ec;
    std::filesystem::create_directories(user_data_dir_, ec);

    config_ = LoadWinAppConfigFromDir(user_data_dir_);
    custom_phrases_ = LoadCustomPhrasesFromDir(user_data_dir_);

    engine_ = zhuo_engine_new(system_dict_path_.c_str(), user_data_dir_.c_str());
    if (!engine_) {
        return false;
    }
    SyncConfigLocked();
    const std::string tsv = SerializeCustomPhrasesTsv(custom_phrases_);
    zhuo_engine_reload_custom_phrases(engine_, tsv.c_str());
    return true;
}

void BrokerSessionManager::Shutdown() {
    std::lock_guard<std::mutex> lock(mutex_);
    for (auto& [id, entry] : sessions_) {
        if (entry.session) {
            zhuo_session_free(entry.session);
            entry.session = nullptr;
        }
    }
    sessions_.clear();
    active_session_id_ = 0;
    if (engine_) {
        zhuo_engine_flush_user_dict(engine_);
        zhuo_engine_free(engine_);
        engine_ = nullptr;
    }
}

bool BrokerSessionManager::IsInitialized() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return engine_ != nullptr;
}

KeyResultPayload BrokerSessionManager::ConvertFFIResult(const ZhuoKeyResult& r) {
    KeyResultPayload out;
    out.consumed = r.consumed;
    out.has_commit = r.has_commit && r.commit_text != nullptr;
    if (out.has_commit) {
        out.commit_text = r.commit_text;
    }
    if (r.preedit_text) {
        out.preedit_text = r.preedit_text;
    }
    out.preedit_caret_utf16 = r.preedit_caret_utf16;
    if (r.candidates && r.candidate_count > 0) {
        out.candidates.reserve(r.candidate_count);
        for (uint32_t i = 0; i < r.candidate_count; ++i) {
            CandidateDto dto;
            if (r.candidates[i].text) dto.text = r.candidates[i].text;
            if (r.candidates[i].comment) dto.comment = r.candidates[i].comment;
            out.candidates.push_back(std::move(dto));
        }
    }
    out.highlighted_index = r.highlighted_index;
    out.page_index = r.page_index;
    out.total_pages = r.total_pages;
    out.has_prev_page = r.has_prev_page;
    out.has_next_page = r.has_next_page;
    out.input_mode = r.input_mode;
    out.punctuation_mode = r.punctuation_mode;
    out.charset_mode = r.charset_mode;
    out.has_hud_badge = (r.hud_badge != nullptr && r.hud_badge[0] != '\0');
    if (out.has_hud_badge) {
        out.hud_badge = r.hud_badge;
    }
    return out;
}

void BrokerSessionManager::SyncConfigLocked() {
    if (!engine_) return;
    const std::string json = SerializeEngineConfigJson(config_);
    zhuo_engine_set_config_json(engine_, json.c_str());
}

void BrokerSessionManager::CollapseGridLocked(SessionEntry& entry) {
    entry.expanded_grid = ExpandedGridState{};
}

void BrokerSessionManager::EnsureGridScrollVisibleLocked(ExpandedGridState& grid) {
    if (!grid.active) return;
    const auto filtered = FilterExpandedCandidates(grid.all_candidates, grid.filter);
    const int32_t cols = std::clamp(grid.columns, 5, 9);
    const int32_t count = static_cast<int32_t>(filtered.size());
    if (count <= 0) {
        grid.highlighted_display_index = 0;
        grid.scroll_row_offset = 0;
        return;
    }
    grid.highlighted_display_index = std::clamp(grid.highlighted_display_index, 0, count - 1);
    const int32_t row_count = (count + cols - 1) / cols;
    const int32_t active_row = grid.highlighted_display_index / cols;
    const int32_t max_scroll = std::max(0, row_count - 5);
    if (active_row < grid.scroll_row_offset) {
        grid.scroll_row_offset = active_row;
    } else if (active_row >= grid.scroll_row_offset + 5) {
        grid.scroll_row_offset = active_row - 4;
    }
    grid.scroll_row_offset = std::clamp(grid.scroll_row_offset, 0, max_scroll);
}

bool BrokerSessionManager::ExpandSessionGridLocked(SessionEntry& entry, bool jump_to_second_row) {
    if (!entry.session || entry.last_result.total_pages <= 1 || entry.last_result.preedit_text.empty()) {
        return false;
    }
    uint32_t count = 0;
    const ZhuoCandidateC* ptr = zhuo_session_peek_candidates(entry.session, 0, 256, &count);
    if (!ptr || count <= 1) {
        return false;
    }

    ExpandedGridState g;
    g.active = true;
    g.filter = CandidateGridFilter::All;
    g.columns = std::clamp(config_.page_size, 5, 9);
    g.all_candidates.reserve(count);
    for (uint32_t i = 0; i < count; ++i) {
        ExpandedCandidateItem item;
        item.global_index = i;
        if (ptr[i].text) item.text = ptr[i].text;
        if (ptr[i].comment) item.comment = ptr[i].comment;
        g.all_candidates.push_back(std::move(item));
    }
    if (jump_to_second_row) {
        g.highlighted_display_index = std::min<int32_t>(g.columns, static_cast<int32_t>(count) - 1);
    } else {
        const int32_t current_global = static_cast<int32_t>(entry.last_result.page_index) * g.columns
            + static_cast<int32_t>(entry.last_result.highlighted_index);
        g.highlighted_display_index = std::clamp(current_global, 0, static_cast<int32_t>(count) - 1);
    }
    EnsureGridScrollVisibleLocked(g);
    entry.expanded_grid = std::move(g);
    return true;
}

bool BrokerSessionManager::HandleExpandedGridKeyDownLocked(
    SessionEntry& entry,
    const ProcessKeyRequest& req,
    KeyResultPayload& out_res
) {
    if (req.kind != ZHUO_KEY_DOWN || entry.last_result.preedit_text.empty()) {
        return false;
    }

    const bool has_disqualifying_mods = (req.modifiers & (ZHUO_MOD_SHIFT | ZHUO_MOD_CONTROL | ZHUO_MOD_ALT | ZHUO_MOD_META)) != 0;
    const uint32_t vk = req.vk_code;

    auto keep_open_reply = [&]() {
        out_res = entry.last_result;
        out_res.consumed = true;
        out_res.has_commit = false;
        out_res.commit_text.clear();
        out_res.has_hud_badge = false;
        out_res.hud_badge.clear();
        return true;
    };

    if (!entry.expanded_grid.active) {
        if (has_disqualifying_mods ||
            config_.candidate_orientation != CandidateOrientationPref::Horizontal ||
            entry.last_result.total_pages <= 1) {
            return false;
        }
        if (vk == 0x28 /* VK_DOWN */) {
            if (ExpandSessionGridLocked(entry, true)) {
                return keep_open_reply();
            }
        } else if (vk == 0x09 /* VK_TAB */) {
            if (ExpandSessionGridLocked(entry, false)) {
                return keep_open_reply();
            }
        }
        return false;
    }

    if (has_disqualifying_mods || vk == 0x10 || vk == 0xA0 || vk == 0xA1 || vk == 0x14) {
        CollapseGridLocked(entry);
        return false;
    }

    const auto items = FilterExpandedCandidates(entry.expanded_grid.all_candidates, entry.expanded_grid.filter);
    const int32_t cols = std::clamp(entry.expanded_grid.columns, 5, 9);
    const int32_t count = static_cast<int32_t>(items.size());
    if (count <= 0) {
        CollapseGridLocked(entry);
        return false;
    }
    entry.expanded_grid.highlighted_display_index = std::clamp(entry.expanded_grid.highlighted_display_index, 0, count - 1);

    if (vk == 0x1B /* VK_ESCAPE */) {
        CollapseGridLocked(entry);
        return keep_open_reply();
    }
    if (vk == 0x26 /* VK_UP */) {
        if (entry.expanded_grid.highlighted_display_index < cols) {
            CollapseGridLocked(entry);
        } else {
            entry.expanded_grid.highlighted_display_index -= cols;
            EnsureGridScrollVisibleLocked(entry.expanded_grid);
        }
        return keep_open_reply();
    }
    if (vk == 0x28 /* VK_DOWN */) {
        entry.expanded_grid.highlighted_display_index = std::min(count - 1, entry.expanded_grid.highlighted_display_index + cols);
        EnsureGridScrollVisibleLocked(entry.expanded_grid);
        return keep_open_reply();
    }
    if (vk == 0x25 /* VK_LEFT */) {
        entry.expanded_grid.highlighted_display_index = std::max(0, entry.expanded_grid.highlighted_display_index - 1);
        EnsureGridScrollVisibleLocked(entry.expanded_grid);
        return keep_open_reply();
    }
    if (vk == 0x27 /* VK_RIGHT */) {
        entry.expanded_grid.highlighted_display_index = std::min(count - 1, entry.expanded_grid.highlighted_display_index + 1);
        EnsureGridScrollVisibleLocked(entry.expanded_grid);
        return keep_open_reply();
    }
    if (vk == 0x09 /* VK_TAB */) {
        const size_t singles = CountSingleCharCandidates(entry.expanded_grid.all_candidates);
        if (singles > 0 && singles < entry.expanded_grid.all_candidates.size()) {
            entry.expanded_grid.filter = (entry.expanded_grid.filter == CandidateGridFilter::All)
                ? CandidateGridFilter::SingleChar
                : CandidateGridFilter::All;
            entry.expanded_grid.highlighted_display_index = 0;
            entry.expanded_grid.scroll_row_offset = 0;
        } else {
            CollapseGridLocked(entry);
        }
        return keep_open_reply();
    }
    if (vk == 0x20 /* VK_SPACE */) {
        const uint32_t target_global = items[entry.expanded_grid.highlighted_display_index].global_index;
        CollapseGridLocked(entry);
        ZhuoKeyResult ffi_res{};
        if (zhuo_session_select_candidate_at(entry.session, target_global, &ffi_res)) {
            out_res = ConvertFFIResult(ffi_res);
            entry.last_result = out_res;
            return true;
        }
        return false;
    }
    if (vk == 0x21 /* VK_PRIOR */ || req.unicode == '-' || req.unicode == '[' || vk == 0xBD || vk == 0xDB) {
        entry.expanded_grid.highlighted_display_index = std::max(0, entry.expanded_grid.highlighted_display_index - cols * 5);
        EnsureGridScrollVisibleLocked(entry.expanded_grid);
        return keep_open_reply();
    }
    if (vk == 0x22 /* VK_NEXT */ || req.unicode == '=' || req.unicode == ']' || vk == 0xBB || vk == 0xDD) {
        entry.expanded_grid.highlighted_display_index = std::min(count - 1, entry.expanded_grid.highlighted_display_index + cols * 5);
        EnsureGridScrollVisibleLocked(entry.expanded_grid);
        return keep_open_reply();
    }

    uint32_t digit_ch = req.unicode;
    if (digit_ch == 0 && vk >= '1' && vk <= '9') {
        digit_ch = vk;
    }
    if (digit_ch >= '1' && digit_ch <= '9') {
        const int32_t digit = static_cast<int32_t>(digit_ch - '0');
        if (digit >= 1 && digit <= cols) {
            const int32_t row_start = (entry.expanded_grid.highlighted_display_index / cols) * cols;
            const int32_t pick_idx = row_start + (digit - 1);
            if (pick_idx < count) {
                const uint32_t target_global = items[pick_idx].global_index;
                CollapseGridLocked(entry);
                ZhuoKeyResult ffi_res{};
                if (zhuo_session_select_candidate_at(entry.session, target_global, &ffi_res)) {
                    out_res = ConvertFFIResult(ffi_res);
                    entry.last_result = out_res;
                    return true;
                }
            }
        }
    }

    CollapseGridLocked(entry);
    return false;
}

void BrokerSessionManager::UpdateUiEffectsFromResultLocked(
    SessionEntry& entry,
    const KeyResultPayload& res,
    bool is_active,
    UiEffects& out_effects
) {
    if (res.has_hud_badge && !res.hud_badge.empty() && config_.show_hud_badge) {
        out_effects.show_hud = true;
        out_effects.hud_badge = res.hud_badge;
        out_effects.caret_rect = entry.caret_rect.valid ? entry.caret_rect : entry.last_hud_rect;
        out_effects.target_session_id = entry.id;
    }

    if (!res.preedit_text.empty() || !res.candidates.empty()) {
        if (entry.caret_rect.valid) {
            out_effects.update_candidate = true;
            out_effects.candidate_result = res;
            out_effects.expanded_grid = entry.expanded_grid;
            out_effects.caret_rect = entry.caret_rect;
            out_effects.target_session_id = entry.id;
            entry.candidate_shown_for_compose = true;
        }
    } else if (res.consumed || res.has_commit || is_active) {
        out_effects.hide_candidate = true;
        out_effects.target_session_id = entry.id;
        entry.candidate_shown_for_compose = false;
        entry.caret_rect = CaretRectDto{};
    }
}

bool BrokerSessionManager::HandleFrame(
    uint32_t transport_client_pid,
    const std::string& resolved_process_name,
    const std::vector<uint8_t>& request_bytes,
    std::vector<uint8_t>& out_reply_bytes,
    UiEffects& out_effects
) {
    out_effects = UiEffects{};
    FrameHeader hdr{};
    if (!PeekFrameHeader(request_bytes.data(), request_bytes.size(), hdr)) {
        return false;
    }

    std::lock_guard<std::mutex> lock(mutex_);
    if (!engine_) {
        return false;
    }

    switch (static_cast<BrokerMessageType>(hdr.msg_type)) {
        case BrokerMessageType::OpenSession: {
            OpenSessionRequest req{};
            if (!DecodeOpenSessionRequest(request_bytes.data(), request_bytes.size(), req)) return false;
            ZhuoSession* sess = zhuo_session_new(engine_);
            if (!sess) return false;

            const uint64_t sid = next_session_id_++;
            SessionEntry entry;
            entry.id = sid;
            entry.session = sess;
            entry.client_pid = transport_client_pid != 0 ? transport_client_pid : req.client_pid;
            entry.callback_hwnd = req.callback_hwnd;
            entry.app_id = !req.app_id.empty() ? req.app_id : resolved_process_name;

            ZhuoKeyResult ffi_res{};
            zhuo_session_activate(sess, entry.app_id.c_str(), &ffi_res);
            entry.last_result = ConvertFFIResult(ffi_res);
            active_session_id_ = sid;
            ime_selected_ = true;
            out_effects.refresh_status_bar = true;

            OpenSessionReply rep;
            rep.session_id = sid;
            rep.input_mode = entry.last_result.input_mode;
            rep.punctuation_mode = entry.last_result.punctuation_mode;
            rep.charset_mode = entry.last_result.charset_mode;

            sessions_.emplace(sid, std::move(entry));
            out_reply_bytes = EncodeOpenSessionReply(rep, hdr.request_seq);
            return !out_reply_bytes.empty();
        }

        case BrokerMessageType::ActivateSession: {
            ActivateSessionRequest req{};
            if (!DecodeActivateSessionRequest(request_bytes.data(), request_bytes.size(), req)) return false;
            auto it = sessions_.find(req.session_id);
            if (it == sessions_.end()) return false;
            SessionEntry& entry = it->second;
            entry.caret_rect = CaretRectDto{};
            if (req.caret_rect.valid) entry.last_hud_rect = req.caret_rect;
            entry.candidate_shown_for_compose = false;
            if (!req.app_id.empty()) entry.app_id = req.app_id;
            else if (entry.app_id.empty() && !resolved_process_name.empty()) entry.app_id = resolved_process_name;

            active_session_id_ = entry.id;
            ime_selected_ = true;
            CollapseGridLocked(entry);
            ZhuoKeyResult ffi_res{};
            zhuo_session_activate(entry.session, entry.app_id.c_str(), &ffi_res);
            entry.last_result = ConvertFFIResult(ffi_res);
            entry.has_pending_async = false;
            out_effects.hide_candidate = true;
            out_effects.refresh_status_bar = true;
            out_effects.target_session_id = entry.id;
            out_reply_bytes = EncodeKeyResultReply(BrokerMessageType::ActivateSession, entry.last_result, hdr.request_seq);
            return !out_reply_bytes.empty();
        }

        case BrokerMessageType::DeactivateSession: {
            DeactivateSessionRequest req{};
            if (!DecodeDeactivateSessionRequest(request_bytes.data(), request_bytes.size(), req)) return false;
            auto it = sessions_.find(req.session_id);
            if (it == sessions_.end()) {
                DeactivateSessionReply rep{};
                out_reply_bytes = EncodeDeactivateSessionReply(rep, hdr.request_seq);
                return !out_reply_bytes.empty();
            }
            SessionEntry& entry = it->second;
            CollapseGridLocked(entry);
            entry.caret_rect = CaretRectDto{};
            entry.candidate_shown_for_compose = false;
            DeactivateSessionReply rep{};
            if (char* flushed = zhuo_session_deactivate(entry.session)) {
                rep.has_flushed = (flushed[0] != '\0');
                if (rep.has_flushed) rep.flushed_text = flushed;
                zhuo_string_free(flushed);
            }
            entry.last_result.preedit_text.clear();
            entry.last_result.candidates.clear();
            entry.has_pending_async = false;
            if (active_session_id_ == entry.id) {
                out_effects.hide_candidate = true;
                out_effects.target_session_id = entry.id;
            }
            out_effects.refresh_status_bar = true;
            out_reply_bytes = EncodeDeactivateSessionReply(rep, hdr.request_seq);
            return !out_reply_bytes.empty();
        }

        case BrokerMessageType::CloseSession: {
            CloseSessionRequest req{};
            if (!DecodeCloseSessionRequest(request_bytes.data(), request_bytes.size(), req)) return false;
            auto it = sessions_.find(req.session_id);
            if (it != sessions_.end()) {
                const bool was_active = (active_session_id_ == it->first);
                if (it->second.session) zhuo_session_free(it->second.session);
                if (was_active) {
                    active_session_id_ = 0;
                    out_effects.hide_candidate = true;
                }
                sessions_.erase(it);
                if (sessions_.empty()) {
                    ime_selected_ = false;
                }
            }
            out_effects.refresh_status_bar = true;
            out_reply_bytes = EncodeAckReply(BrokerMessageType::CloseSession, true, hdr.request_seq);
            return !out_reply_bytes.empty();
        }

        case BrokerMessageType::ProcessKey: {
            ProcessKeyRequest req{};
            if (!DecodeProcessKeyRequest(request_bytes.data(), request_bytes.size(), req)) return false;
            auto it = sessions_.find(req.session_id);
            if (it == sessions_.end()) return false;
            SessionEntry& entry = it->second;
            active_session_id_ = entry.id;
            ime_selected_ = true;
            if (req.caret_rect.valid && (req.kind != ZHUO_KEY_UP || !entry.caret_rect.valid)) {
                entry.caret_rect = req.caret_rect;
                entry.last_hud_rect = req.caret_rect;
            }

            KeyResultPayload grid_res{};
            if (HandleExpandedGridKeyDownLocked(entry, req, grid_res)) {
                UpdateUiEffectsFromResultLocked(entry, grid_res, true, out_effects);
                out_effects.refresh_status_bar = true;
                out_reply_bytes = EncodeKeyResultReply(BrokerMessageType::ProcessKey, grid_res, hdr.request_seq);
                return !out_reply_bytes.empty();
            }

            if (req.kind == ZHUO_KEY_DOWN) {
                CollapseGridLocked(entry);
            }

            ZhuoKeyEvent ev{};
            ev.platform = ZHUO_PLATFORM_WINDOWS;
            ev.kind = req.kind;
            ev.raw_keycode = req.vk_code;
            ev.unicode = req.unicode;
            ev.modifiers = req.modifiers;
            ev.timestamp_ms = req.timestamp_ms;
            ev.tz_offset_minutes = req.tz_offset_minutes;

            ZhuoKeyResult ffi_res{};
            if (!zhuo_session_process_key(entry.session, &ev, &ffi_res)) {
                return false;
            }
            KeyResultPayload res = ConvertFFIResult(ffi_res);
            entry.last_result = res;
            if (res.preedit_text.empty()) {
                CollapseGridLocked(entry);
            }
            UpdateUiEffectsFromResultLocked(entry, res, true, out_effects);
            out_effects.refresh_status_bar = true;
            out_reply_bytes = EncodeKeyResultReply(BrokerMessageType::ProcessKey, res, hdr.request_seq);
            return !out_reply_bytes.empty();
        }

        case BrokerMessageType::SelectCandidate: {
            SelectCandidateRequest req{};
            if (!DecodeSelectCandidateRequest(request_bytes.data(), request_bytes.size(), req)) return false;
            auto it = sessions_.find(req.session_id);
            if (it == sessions_.end()) return false;
            SessionEntry& entry = it->second;
            active_session_id_ = entry.id;
            ime_selected_ = true;
            CollapseGridLocked(entry);

            ZhuoKeyResult ffi_res{};
            if (!zhuo_session_select_candidate(entry.session, req.index_in_page, &ffi_res)) {
                return false;
            }
            KeyResultPayload res = ConvertFFIResult(ffi_res);
            entry.last_result = res;
            UpdateUiEffectsFromResultLocked(entry, res, true, out_effects);
            out_effects.refresh_status_bar = true;
            out_reply_bytes = EncodeKeyResultReply(BrokerMessageType::SelectCandidate, res, hdr.request_seq);
            return !out_reply_bytes.empty();
        }

        case BrokerMessageType::StepPage: {
            StepPageRequest req{};
            if (!DecodeStepPageRequest(request_bytes.data(), request_bytes.size(), req)) return false;
            auto it = sessions_.find(req.session_id);
            if (it == sessions_.end()) return false;
            SessionEntry& entry = it->second;
            active_session_id_ = entry.id;
            ime_selected_ = true;
            CollapseGridLocked(entry);

            ZhuoKeyResult ffi_res{};
            if (!zhuo_session_step_page(entry.session, req.forward, &ffi_res)) {
                return false;
            }
            KeyResultPayload res = ConvertFFIResult(ffi_res);
            entry.last_result = res;
            UpdateUiEffectsFromResultLocked(entry, res, true, out_effects);
            out_effects.refresh_status_bar = true;
            out_reply_bytes = EncodeKeyResultReply(BrokerMessageType::StepPage, res, hdr.request_seq);
            return !out_reply_bytes.empty();
        }

        case BrokerMessageType::UpdateCaretRect: {
            UpdateCaretRectRequest req{};
            if (!DecodeUpdateCaretRectRequest(request_bytes.data(), request_bytes.size(), req)) return false;
            auto it = sessions_.find(req.session_id);
            if (it != sessions_.end() && req.caret_rect.valid) {
                const CaretRectDto& prev = it->second.caret_rect;
                const bool anchor_changed = !prev.valid ||
                    prev.left != req.caret_rect.left ||
                    prev.top != req.caret_rect.top ||
                    prev.bottom != req.caret_rect.bottom;
                it->second.caret_rect = req.caret_rect;
                it->second.last_hud_rect = req.caret_rect;
                if (active_session_id_ == it->first &&
                    (anchor_changed || !it->second.candidate_shown_for_compose) &&
                    (!it->second.last_result.preedit_text.empty() || !it->second.last_result.candidates.empty())) {
                    out_effects.update_candidate = true;
                    out_effects.candidate_result = it->second.last_result;
                    out_effects.expanded_grid = it->second.expanded_grid;
                    out_effects.caret_rect = it->second.caret_rect;
                    out_effects.target_session_id = it->first;
                    it->second.candidate_shown_for_compose = true;
                }
            }
            out_reply_bytes = EncodeAckReply(BrokerMessageType::UpdateCaretRect, true, hdr.request_seq);
            return !out_reply_bytes.empty();
        }

        case BrokerMessageType::PullPendingResult: {
            PullPendingRequest req{};
            if (!DecodePullPendingRequest(request_bytes.data(), request_bytes.size(), req)) return false;
            PullPendingReply rep{};
            auto it = sessions_.find(req.session_id);
            if (it != sessions_.end() && it->second.has_pending_async) {
                rep.has_result = true;
                rep.result = std::move(it->second.pending_async);
                it->second.has_pending_async = false;
            }
            out_reply_bytes = EncodePullPendingReply(rep, hdr.request_seq);
            return !out_reply_bytes.empty();
        }

        case BrokerMessageType::ToggleModeCommand: {
            ToggleModeRequest req{};
            if (!DecodeToggleModeRequest(request_bytes.data(), request_bytes.size(), req)) return false;
            auto it = sessions_.find(req.session_id);
            if (it == sessions_.end()) return false;
            SessionEntry& entry = it->second;
            active_session_id_ = entry.id;
            ime_selected_ = true;
            CollapseGridLocked(entry);

            ZhuoKeyResult ffi_res{};
            bool ok = false;
            if (req.toggle_kind == ToggleCommandKind::InputMode) {
                ok = zhuo_session_toggle_input_mode(entry.session, &ffi_res);
            } else if (req.toggle_kind == ToggleCommandKind::Charset) {
                ok = zhuo_session_toggle_charset(entry.session, &ffi_res);
                if (ok) {
                    config_.charset = ffi_res.charset_mode == 1 ? "traditional" : "simplified";
                    SaveWinAppConfigToDir(user_data_dir_, config_);
                }
            } else if (req.toggle_kind == ToggleCommandKind::Punctuation) {
                ok = zhuo_session_toggle_punctuation(entry.session, &ffi_res);
                if (ok) {
                    config_.punctuation_mode = ffi_res.punctuation_mode == 1 ? "english" : "chinese";
                    SaveWinAppConfigToDir(user_data_dir_, config_);
                }
            } else if (req.toggle_kind == ToggleCommandKind::Orientation) {
                config_.candidate_orientation = config_.candidate_orientation == CandidateOrientationPref::Horizontal
                    ? CandidateOrientationPref::Vertical
                    : CandidateOrientationPref::Horizontal;
                SaveWinAppConfigToDir(user_data_dir_, config_);
                KeyResultPayload res = entry.last_result;
                UpdateUiEffectsFromResultLocked(entry, res, true, out_effects);
                out_effects.refresh_status_bar = true;
                out_reply_bytes = EncodeKeyResultReply(BrokerMessageType::ToggleModeCommand, res, hdr.request_seq);
                return !out_reply_bytes.empty();
            }
            if (!ok) return false;
            KeyResultPayload res = ConvertFFIResult(ffi_res);
            entry.last_result = res;
            UpdateUiEffectsFromResultLocked(entry, res, true, out_effects);
            out_effects.refresh_status_bar = true;
            out_reply_bytes = EncodeKeyResultReply(BrokerMessageType::ToggleModeCommand, res, hdr.request_seq);
            return !out_reply_bytes.empty();
        }

        case BrokerMessageType::ControlCommand: {
            ControlCommandRequest req{};
            if (!DecodeControlCommandRequest(request_bytes.data(), request_bytes.size(), req)) return false;
            ControlCommandReply rep{};
            rep.ok = true;
            if (req.cmd == BrokerControlKind::OpenPreferences) {
                if (req.arg_path == "lexicon") {
                    out_effects.open_lexicon_import = true;
                } else {
                    out_effects.open_preferences = true;
                }
                rep.message = "ok";
            } else if (req.cmd == BrokerControlKind::BeginScreenshot) {
                out_effects.start_screenshot = true;
                rep.message = "ok";
            } else if (req.cmd == BrokerControlKind::ShutdownBroker) {
                out_effects.quit_broker = true;
                rep.message = "ok";
            } else if (req.cmd == BrokerControlKind::ActivateIme) {
                ime_selected_ = true;
                out_effects.activate_ime = true;
                out_effects.refresh_status_bar = true;
                rep.message = "ok";
            } else if (req.cmd == BrokerControlKind::TriggerUpdateCheck) {
                out_effects.trigger_update_check = true;
                rep.message = "ok";
            } else if (req.cmd == BrokerControlKind::ImportFile) {
                char* res_ptr = zhuo_engine_import_file(engine_, req.arg_path.c_str(), 0);
                if (res_ptr) {
                    rep.message = res_ptr;
                    zhuo_string_free(res_ptr);
                } else {
                    rep.ok = false;
                    rep.message = "import_failed";
                }
            } else {
                rep.ok = false;
                rep.message = "unknown_command";
            }
            out_reply_bytes = EncodeControlCommandReply(rep, hdr.request_seq);
            return !out_reply_bytes.empty();
        }
    }

    return false;
}

bool BrokerSessionManager::OnCandidateClicked(uint32_t index_in_page, UiEffects& out_effects) {
    out_effects = UiEffects{};
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = sessions_.find(active_session_id_);
    if (it == sessions_.end() || !it->second.session) return false;
    SessionEntry& entry = it->second;
    CollapseGridLocked(entry);

    ZhuoKeyResult ffi_res{};
    if (!zhuo_session_select_candidate(entry.session, index_in_page, &ffi_res)) {
        return false;
    }
    KeyResultPayload res = ConvertFFIResult(ffi_res);
    entry.last_result = res;
    entry.pending_async = res;
    entry.has_pending_async = true;
    out_effects.notify_hwnd = entry.callback_hwnd;
    UpdateUiEffectsFromResultLocked(entry, res, true, out_effects);
    out_effects.refresh_status_bar = true;
    return true;
}

bool BrokerSessionManager::OnPageStep(bool forward, UiEffects& out_effects) {
    out_effects = UiEffects{};
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = sessions_.find(active_session_id_);
    if (it == sessions_.end() || !it->second.session) return false;
    SessionEntry& entry = it->second;
    CollapseGridLocked(entry);

    ZhuoKeyResult ffi_res{};
    if (!zhuo_session_step_page(entry.session, forward, &ffi_res)) {
        return false;
    }
    KeyResultPayload res = ConvertFFIResult(ffi_res);
    entry.last_result = res;
    UpdateUiEffectsFromResultLocked(entry, res, true, out_effects);
    out_effects.refresh_status_bar = true;
    return true;
}

bool BrokerSessionManager::OnToggleExpandGrid(UiEffects& out_effects) {
    out_effects = UiEffects{};
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = sessions_.find(active_session_id_);
    if (it == sessions_.end() || !it->second.session) return false;
    SessionEntry& entry = it->second;
    if (entry.expanded_grid.active) {
        CollapseGridLocked(entry);
    } else if (!ExpandSessionGridLocked(entry, false)) {
        return false;
    }
    UpdateUiEffectsFromResultLocked(entry, entry.last_result, true, out_effects);
    return true;
}

bool BrokerSessionManager::OnChangeExpandGridFilter(CandidateGridFilter filter, UiEffects& out_effects) {
    out_effects = UiEffects{};
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = sessions_.find(active_session_id_);
    if (it == sessions_.end() || !it->second.expanded_grid.active) return false;
    SessionEntry& entry = it->second;
    entry.expanded_grid.filter = filter;
    entry.expanded_grid.highlighted_display_index = 0;
    entry.expanded_grid.scroll_row_offset = 0;
    UpdateUiEffectsFromResultLocked(entry, entry.last_result, true, out_effects);
    return true;
}

bool BrokerSessionManager::OnExpandedCandidateClicked(uint32_t global_index, UiEffects& out_effects) {
    out_effects = UiEffects{};
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = sessions_.find(active_session_id_);
    if (it == sessions_.end() || !it->second.session) return false;
    SessionEntry& entry = it->second;
    CollapseGridLocked(entry);

    ZhuoKeyResult ffi_res{};
    if (!zhuo_session_select_candidate_at(entry.session, global_index, &ffi_res)) {
        return false;
    }
    KeyResultPayload res = ConvertFFIResult(ffi_res);
    entry.last_result = res;
    entry.pending_async = res;
    entry.has_pending_async = true;
    out_effects.notify_hwnd = entry.callback_hwnd;
    UpdateUiEffectsFromResultLocked(entry, res, true, out_effects);
    out_effects.refresh_status_bar = true;
    return true;
}

bool BrokerSessionManager::OnExpandedGridScroll(int32_t delta_rows, UiEffects& out_effects) {
    out_effects = UiEffects{};
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = sessions_.find(active_session_id_);
    if (it == sessions_.end() || !it->second.expanded_grid.active) return false;
    SessionEntry& entry = it->second;
    const auto items = FilterExpandedCandidates(entry.expanded_grid.all_candidates, entry.expanded_grid.filter);
    const int32_t cols = std::clamp(entry.expanded_grid.columns, 5, 9);
    const int32_t row_count = items.empty() ? 0 : (static_cast<int32_t>(items.size()) + cols - 1) / cols;
    const int32_t max_scroll = std::max(0, row_count - 5);
    entry.expanded_grid.scroll_row_offset = std::clamp(entry.expanded_grid.scroll_row_offset + delta_rows, 0, max_scroll);
    UpdateUiEffectsFromResultLocked(entry, entry.last_result, true, out_effects);
    return true;
}

bool BrokerSessionManager::OnExpandedGridScrollToRow(int32_t target_row, UiEffects& out_effects) {
    out_effects = UiEffects{};
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = sessions_.find(active_session_id_);
    if (it == sessions_.end() || !it->second.expanded_grid.active) return false;
    SessionEntry& entry = it->second;
    const auto items = FilterExpandedCandidates(entry.expanded_grid.all_candidates, entry.expanded_grid.filter);
    const int32_t cols = std::clamp(entry.expanded_grid.columns, 5, 9);
    const int32_t row_count = items.empty() ? 0 : (static_cast<int32_t>(items.size()) + cols - 1) / cols;
    const int32_t max_scroll = std::max(0, row_count - 5);
    entry.expanded_grid.scroll_row_offset = std::clamp(target_row, 0, max_scroll);
    UpdateUiEffectsFromResultLocked(entry, entry.last_result, true, out_effects);
    return true;
}

bool BrokerSessionManager::ToggleActiveMode(ToggleCommandKind kind, UiEffects& out_effects) {
    out_effects = UiEffects{};
    std::lock_guard<std::mutex> lock(mutex_);

    if (kind == ToggleCommandKind::Orientation) {
        config_.candidate_orientation = config_.candidate_orientation == CandidateOrientationPref::Horizontal
            ? CandidateOrientationPref::Vertical
            : CandidateOrientationPref::Horizontal;
        SaveWinAppConfigToDir(user_data_dir_, config_);
        auto it = sessions_.find(active_session_id_);
        if (it != sessions_.end()) {
            CollapseGridLocked(it->second);
            UpdateUiEffectsFromResultLocked(it->second, it->second.last_result, true, out_effects);
        }
        out_effects.refresh_status_bar = true;
        return true;
    }

    auto it = sessions_.find(active_session_id_);
    if (it == sessions_.end() || !it->second.session) {
        if (kind == ToggleCommandKind::Charset) {
            config_.charset = (config_.charset == "traditional") ? "simplified" : "traditional";
            SyncConfigLocked();
            SaveWinAppConfigToDir(user_data_dir_, config_);
            if (config_.show_hud_badge) {
                out_effects.show_hud = true;
                out_effects.hud_badge = (config_.charset == "traditional") ? "\xE7\xB9\x81" : "\xE7\xAE\x80";
            }
            out_effects.refresh_status_bar = true;
            return true;
        }
        if (kind == ToggleCommandKind::Punctuation) {
            config_.punctuation_mode = (config_.punctuation_mode == "english") ? "chinese" : "english";
            SyncConfigLocked();
            SaveWinAppConfigToDir(user_data_dir_, config_);
            if (config_.show_hud_badge) {
                out_effects.show_hud = true;
                out_effects.hud_badge = (config_.punctuation_mode == "english")
                    ? "\xE8\x8B\xB1\xE6\xA0\x87\xE7\x82\xB9"
                    : "\xE4\xB8\xAD\xE6\xA0\x87\xE7\x82\xB9";
            }
            out_effects.refresh_status_bar = true;
            return true;
        }
        return false;
    }

    SessionEntry& entry = it->second;
    CollapseGridLocked(entry);
    const bool had_preedit = !entry.last_result.preedit_text.empty();
    ZhuoKeyResult ffi_res{};
    bool ok = false;
    if (kind == ToggleCommandKind::InputMode) {
        ok = zhuo_session_toggle_input_mode(entry.session, &ffi_res);
    } else if (kind == ToggleCommandKind::Charset) {
        ok = zhuo_session_toggle_charset(entry.session, &ffi_res);
        if (ok) {
            config_.charset = ffi_res.charset_mode == 1 ? "traditional" : "simplified";
            SaveWinAppConfigToDir(user_data_dir_, config_);
        }
    } else if (kind == ToggleCommandKind::Punctuation) {
        ok = zhuo_session_toggle_punctuation(entry.session, &ffi_res);
        if (ok) {
            config_.punctuation_mode = ffi_res.punctuation_mode == 1 ? "english" : "chinese";
            SaveWinAppConfigToDir(user_data_dir_, config_);
        }
    }
    if (!ok) return false;

    KeyResultPayload res = ConvertFFIResult(ffi_res);
    entry.last_result = res;
    if (res.has_commit || had_preedit) {
        entry.pending_async = res;
        entry.has_pending_async = true;
        out_effects.notify_hwnd = entry.callback_hwnd;
    }
    UpdateUiEffectsFromResultLocked(entry, res, true, out_effects);
    out_effects.refresh_status_bar = true;
    return true;
}

WinAppConfig BrokerSessionManager::GetConfig() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return config_;
}

bool BrokerSessionManager::UpdateConfigAndSync(const WinAppConfig& cfg) {
    std::lock_guard<std::mutex> lock(mutex_);
    config_ = cfg;
    SyncConfigLocked();
    if (!user_data_dir_.empty()) {
        return SaveWinAppConfigToDir(user_data_dir_, config_);
    }
    return true;
}

std::vector<CustomPhraseItem> BrokerSessionManager::GetCustomPhrases() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return custom_phrases_;
}

bool BrokerSessionManager::SaveAndReloadCustomPhrases(const std::vector<CustomPhraseItem>& items) {
    std::lock_guard<std::mutex> lock(mutex_);
    custom_phrases_ = items;
    std::string tsv;
    bool saved = true;
    if (!user_data_dir_.empty()) {
        saved = SaveCustomPhrasesToDir(user_data_dir_, custom_phrases_, &tsv);
    } else {
        tsv = SerializeCustomPhrasesTsv(custom_phrases_);
    }
    if (engine_) {
        zhuo_engine_reload_custom_phrases(engine_, tsv.c_str());
    }
    return saved;
}

std::string BrokerSessionManager::ImportLexiconFile(const std::string& path, uint64_t now_ms) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!engine_) return "{}";
    char* ptr = zhuo_engine_import_file(engine_, path.c_str(), now_ms);
    if (!ptr) return "{}";
    std::string out(ptr);
    zhuo_string_free(ptr);
    return out;
}

std::string BrokerSessionManager::ExportUserTsv() const {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!engine_) return {};
    char* ptr = zhuo_engine_export_user_tsv(engine_);
    if (!ptr) return {};
    std::string out(ptr);
    zhuo_string_free(ptr);
    return out;
}

bool BrokerSessionManager::ResetUserDict() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!engine_) return false;
    return zhuo_engine_reset_user_dict(engine_);
}

bool BrokerSessionManager::FlushUserDict() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!engine_) return false;
    return zhuo_engine_flush_user_dict(engine_);
}

DictionaryStatsDto BrokerSessionManager::GetStats() const {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!engine_) return {};
    char* ptr = zhuo_engine_get_stats_json(engine_);
    if (!ptr) return {};
    std::string json(ptr);
    zhuo_string_free(ptr);
    return ParseDictionaryStatsJson(json);
}

ActiveSessionSnapshot BrokerSessionManager::GetActiveSnapshot() const {
    std::lock_guard<std::mutex> lock(mutex_);
    ActiveSessionSnapshot snap;
    auto it = sessions_.find(active_session_id_);
    if (it == sessions_.end()) return snap;
    snap.valid = true;
    snap.session_id = it->second.id;
    snap.client_pid = it->second.client_pid;
    snap.callback_hwnd = it->second.callback_hwnd;
    snap.input_mode = it->second.last_result.input_mode;
    snap.punctuation_mode = it->second.last_result.punctuation_mode;
    snap.charset_mode = it->second.last_result.charset_mode;
    snap.caret_rect = it->second.caret_rect;
    snap.last_result = it->second.last_result;
    return snap;
}

bool BrokerSessionManager::IsImeSelected() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return ime_selected_;
}

void BrokerSessionManager::SetImeSelected(bool selected) {
    std::lock_guard<std::mutex> lock(mutex_);
    ime_selected_ = selected;
}

void BrokerSessionManager::RemoveSessionsForPid(uint32_t pid, UiEffects& out_effects) {
    out_effects = UiEffects{};
    if (pid == 0) return;
    std::lock_guard<std::mutex> lock(mutex_);
    for (auto it = sessions_.begin(); it != sessions_.end();) {
        if (it->second.client_pid == pid) {
            if (it->second.session) zhuo_session_free(it->second.session);
            if (active_session_id_ == it->first) {
                active_session_id_ = 0;
                out_effects.hide_candidate = true;
            }
            it = sessions_.erase(it);
        } else {
            ++it;
        }
    }
    if (sessions_.empty()) {
        ime_selected_ = false;
        out_effects.refresh_status_bar = true;
    }
}

} // namespace zhuo::win

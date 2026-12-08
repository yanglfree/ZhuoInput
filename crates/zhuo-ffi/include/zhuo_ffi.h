#ifndef ZHUO_FFI_H
#define ZHUO_FFI_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ZhuoEngine ZhuoEngine;
typedef struct ZhuoSession ZhuoSession;

typedef enum ZhuoPlatform {
    ZHUO_PLATFORM_MACOS = 0,
    ZHUO_PLATFORM_WINDOWS = 1,
    ZHUO_PLATFORM_HARMONY = 2,
    ZHUO_PLATFORM_MOBILE = 3
} ZhuoPlatform;

typedef enum ZhuoKeyEventKind {
    ZHUO_KEY_DOWN = 0,
    ZHUO_KEY_UP = 1,
    ZHUO_FLAGS_CHANGED = 2
} ZhuoKeyEventKind;

enum {
    ZHUO_MOD_SHIFT = 1 << 0,
    ZHUO_MOD_CONTROL = 1 << 1,
    ZHUO_MOD_ALT = 1 << 2,
    ZHUO_MOD_META = 1 << 3,
    ZHUO_MOD_CAPS_LOCK = 1 << 4
};

typedef struct ZhuoKeyEvent {
    uint8_t platform;
    uint8_t kind;
    uint32_t raw_keycode;
    uint32_t unicode;
    uint32_t modifiers;
    uint64_t timestamp_ms;
    int16_t tz_offset_minutes;
} ZhuoKeyEvent;

typedef struct ZhuoCandidateC {
    const char* text;
    const char* comment;
} ZhuoCandidateC;

typedef struct ZhuoKeyResult {
    bool consumed;
    bool has_commit;
    const char* commit_text;
    const char* preedit_text;
    uint32_t preedit_caret_utf16;
    const ZhuoCandidateC* candidates;
    uint32_t candidate_count;
    uint32_t highlighted_index;
    uint32_t page_index;
    uint32_t total_pages;
    bool has_prev_page;
    bool has_next_page;
    uint8_t input_mode;
    uint8_t punctuation_mode;
    uint8_t charset_mode;
    const char* hud_badge;
} ZhuoKeyResult;

ZhuoEngine* zhuo_engine_new(const char* system_dict_path, const char* user_data_dir);
void zhuo_engine_free(ZhuoEngine* engine);

char* zhuo_engine_get_config_json(const ZhuoEngine* engine);
bool zhuo_engine_set_config_json(ZhuoEngine* engine, const char* json);
bool zhuo_engine_reload_custom_phrases(ZhuoEngine* engine, const char* tsv_content);
char* zhuo_engine_import_file(ZhuoEngine* engine, const char* file_path, uint64_t now_ms);
char* zhuo_engine_get_stats_json(const ZhuoEngine* engine);
char* zhuo_engine_export_user_tsv(const ZhuoEngine* engine);
bool zhuo_engine_reset_user_dict(ZhuoEngine* engine);
bool zhuo_engine_flush_user_dict(ZhuoEngine* engine);
bool zhuo_engine_flush_wal(ZhuoEngine* engine);

void zhuo_string_free(char* ptr);

ZhuoSession* zhuo_session_new(ZhuoEngine* engine);
void zhuo_session_free(ZhuoSession* session);

bool zhuo_session_process_key(
    ZhuoSession* session,
    const ZhuoKeyEvent* event,
    ZhuoKeyResult* out_result
);

bool zhuo_session_activate(
    ZhuoSession* session,
    const char* app_id,
    ZhuoKeyResult* out_result
);

char* zhuo_session_deactivate(ZhuoSession* session);
void zhuo_session_reset(ZhuoSession* session);

bool zhuo_session_select_candidate(
    ZhuoSession* session,
    uint32_t index_in_page,
    ZhuoKeyResult* out_result
);

bool zhuo_session_step_page(
    ZhuoSession* session,
    bool forward,
    ZhuoKeyResult* out_result
);

bool zhuo_session_toggle_input_mode(ZhuoSession* session, ZhuoKeyResult* out_result);
bool zhuo_session_toggle_charset(ZhuoSession* session, ZhuoKeyResult* out_result);
bool zhuo_session_toggle_punctuation(ZhuoSession* session, ZhuoKeyResult* out_result);
void zhuo_session_set_t9(ZhuoSession* session, bool enabled);

uint32_t zhuo_session_total_candidates(const ZhuoSession* session);
const ZhuoCandidateC* zhuo_session_peek_candidates(
    ZhuoSession* session,
    uint32_t offset,
    uint32_t limit,
    uint32_t* out_count
);
bool zhuo_session_select_candidate_at(
    ZhuoSession* session,
    uint32_t global_index,
    ZhuoKeyResult* out_result
);
bool zhuo_session_suppress_candidate_at(
    ZhuoSession* session,
    uint32_t global_index,
    ZhuoKeyResult* out_result
);
bool zhuo_session_move_caret(
    ZhuoSession* session,
    int32_t delta,
    bool by_syllable,
    ZhuoKeyResult* out_result
);
char* zhuo_session_get_t9_syllables_json(const ZhuoSession* session);
const char* const* zhuo_session_peek_t9_syllables(
    ZhuoSession* session,
    uint32_t* out_count
);
bool zhuo_session_filter_t9_syllable(
    ZhuoSession* session,
    const char* syllable,
    ZhuoKeyResult* out_result
);

bool zhuo_engine_load_handwriting_model(ZhuoEngine* engine, const char* model_path);
bool zhuo_engine_has_handwriting_model(const ZhuoEngine* engine);
bool zhuo_session_recognize_handwriting(
    ZhuoSession* session,
    const float* xy_points,
    const uint32_t* stroke_lengths,
    uint32_t stroke_count,
    ZhuoKeyResult* out_result
);
bool zhuo_session_commit_handwriting_candidate(
    ZhuoSession* session,
    uint32_t global_index,
    ZhuoKeyResult* out_result
);
bool zhuo_session_predict_next(
    ZhuoSession* session,
    const char* context_text,
    ZhuoKeyResult* out_result
);

#ifdef __cplusplus
}
#endif

#endif // ZHUO_FFI_H

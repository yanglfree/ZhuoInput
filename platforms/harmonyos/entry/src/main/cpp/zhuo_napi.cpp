#include <napi/native_api.h>
#include <cstdint>
#include <string>
#include <vector>
#include "zhuo_ffi.h"

namespace {

ZhuoEngine* g_engine = nullptr;
ZhuoSession* g_session = nullptr;

napi_value CreateResultObject(napi_env env, const ZhuoKeyResult& res) {
    napi_value obj = nullptr;
    napi_create_object(env, &obj);

    auto set_bool = [&](const char* k, bool v) {
        napi_value val = nullptr;
        napi_get_boolean(env, v, &val);
        napi_set_named_property(env, obj, k, val);
    };
    auto set_u32 = [&](const char* k, uint32_t v) {
        napi_value val = nullptr;
        napi_create_uint32(env, v, &val);
        napi_set_named_property(env, obj, k, val);
    };
    auto set_str = [&](const char* k, const char* s) {
        napi_value val = nullptr;
        const char* safe = s ? s : "";
        napi_create_string_utf8(env, safe, NAPI_AUTO_LENGTH, &val);
        napi_set_named_property(env, obj, k, val);
    };

    set_bool("consumed", res.consumed);
    set_bool("hasCommit", res.has_commit);
    set_str("commitText", res.commit_text);
    set_str("preeditText", res.preedit_text);
    set_u32("preeditCaretUtf16", res.preedit_caret_utf16);
    set_u32("highlightedIndex", res.highlighted_index);
    set_u32("pageIndex", res.page_index);
    set_u32("totalPages", res.total_pages);
    set_bool("hasPrevPage", res.has_prev_page);
    set_bool("hasNextPage", res.has_next_page);
    set_u32("inputMode", res.input_mode);
    set_u32("punctuationMode", res.punctuation_mode);
    set_u32("charsetMode", res.charset_mode);
    set_str("hudBadge", res.hud_badge);

    napi_value arr = nullptr;
    napi_create_array_with_length(env, res.candidate_count, &arr);
    for (uint32_t i = 0; i < res.candidate_count; ++i) {
        napi_value item = nullptr;
        napi_create_object(env, &item);
        napi_value t = nullptr;
        napi_value c = nullptr;
        napi_create_string_utf8(env, res.candidates[i].text ? res.candidates[i].text : "", NAPI_AUTO_LENGTH, &t);
        napi_create_string_utf8(env, res.candidates[i].comment ? res.candidates[i].comment : "", NAPI_AUTO_LENGTH, &c);
        napi_set_named_property(env, item, "text", t);
        napi_set_named_property(env, item, "comment", c);
        napi_set_element(env, arr, i, item);
    }
    napi_set_named_property(env, obj, "candidates", arr);
    return obj;
}

std::string GetStringArg(napi_env env, napi_value val) {
    size_t len = 0;
    napi_get_value_string_utf8(env, val, nullptr, 0, &len);
    std::string out(len, '\0');
    napi_get_value_string_utf8(env, val, out.data(), len + 1, &len);
    return out;
}

napi_value InitEngine(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool ok = false;
    if (argc >= 2) {
        std::string dict_path = GetStringArg(env, args[0]);
        std::string user_dir = GetStringArg(env, args[1]);
        if (g_session) {
            zhuo_session_free(g_session);
            g_session = nullptr;
        }
        if (g_engine) {
            zhuo_engine_free(g_engine);
            g_engine = nullptr;
        }
        g_engine = zhuo_engine_new(dict_path.c_str(), user_dir.c_str());
        if (g_engine) {
            g_session = zhuo_session_new(g_engine);
            ok = (g_session != nullptr);
        }
    }
    napi_value ret = nullptr;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value ProcessKey(napi_env env, napi_callback_info info) {
    size_t argc = 6;
    napi_value args[6] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    ZhuoKeyResult res{};
    if (g_session && argc >= 6) {
        uint32_t kind = 0, keycode = 0, unicode = 0, mods = 0;
        int64_t ts_ms = 0;
        int32_t tz_min = 0;
        napi_get_value_uint32(env, args[0], &kind);
        napi_get_value_uint32(env, args[1], &keycode);
        napi_get_value_uint32(env, args[2], &unicode);
        napi_get_value_uint32(env, args[3], &mods);
        napi_get_value_int64(env, args[4], &ts_ms);
        napi_get_value_int32(env, args[5], &tz_min);

        ZhuoKeyEvent ev{};
        ev.platform = ZHUO_PLATFORM_HARMONY;
        ev.kind = static_cast<uint8_t>(kind);
        ev.raw_keycode = keycode;
        ev.unicode = unicode;
        ev.modifiers = mods;
        ev.timestamp_ms = static_cast<uint64_t>(ts_ms);
        ev.tz_offset_minutes = static_cast<int16_t>(tz_min);
        zhuo_session_process_key(g_session, &ev, &res);
    }
    return CreateResultObject(env, res);
}

napi_value SelectCandidate(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    ZhuoKeyResult res{};
    if (g_session && argc >= 1) {
        uint32_t idx = 0;
        napi_get_value_uint32(env, args[0], &idx);
        zhuo_session_select_candidate(g_session, idx, &res);
    }
    return CreateResultObject(env, res);
}

napi_value StepPage(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    ZhuoKeyResult res{};
    if (g_session && argc >= 1) {
        bool forward = true;
        napi_get_value_bool(env, args[0], &forward);
        zhuo_session_step_page(g_session, forward, &res);
    }
    return CreateResultObject(env, res);
}

napi_value ToggleInputMode(napi_env env, napi_callback_info) {
    ZhuoKeyResult res{};
    if (g_session) {
        zhuo_session_toggle_input_mode(g_session, &res);
    }
    return CreateResultObject(env, res);
}

napi_value ToggleCharset(napi_env env, napi_callback_info) {
    ZhuoKeyResult res{};
    if (g_session) {
        zhuo_session_toggle_charset(g_session, &res);
    }
    return CreateResultObject(env, res);
}

napi_value TogglePunctuation(napi_env env, napi_callback_info) {
    ZhuoKeyResult res{};
    if (g_session) {
        zhuo_session_toggle_punctuation(g_session, &res);
    }
    return CreateResultObject(env, res);
}

napi_value PeekCandidates(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    uint32_t offset = 0;
    uint32_t limit = 128;
    if (argc >= 1) {
        napi_get_value_uint32(env, args[0], &offset);
    }
    if (argc >= 2) {
        napi_get_value_uint32(env, args[1], &limit);
    }
    napi_value arr = nullptr;
    if (g_session) {
        uint32_t count = 0;
        const ZhuoCandidateC* cands = zhuo_session_peek_candidates(g_session, offset, limit, &count);
        napi_create_array_with_length(env, count, &arr);
        for (uint32_t i = 0; i < count; ++i) {
            napi_value item = nullptr;
            napi_create_object(env, &item);
            napi_value t = nullptr;
            napi_value c = nullptr;
            napi_create_string_utf8(env, cands[i].text ? cands[i].text : "", NAPI_AUTO_LENGTH, &t);
            napi_create_string_utf8(env, cands[i].comment ? cands[i].comment : "", NAPI_AUTO_LENGTH, &c);
            napi_set_named_property(env, item, "text", t);
            napi_set_named_property(env, item, "comment", c);
            napi_set_element(env, arr, i, item);
        }
    } else {
        napi_create_array_with_length(env, 0, &arr);
    }
    return arr;
}

napi_value SelectCandidateAt(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    ZhuoKeyResult res{};
    if (g_session && argc >= 1) {
        uint32_t idx = 0;
        napi_get_value_uint32(env, args[0], &idx);
        zhuo_session_select_candidate_at(g_session, idx, &res);
    }
    return CreateResultObject(env, res);
}

napi_value SuppressCandidateAt(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    ZhuoKeyResult res{};
    if (g_session && argc >= 1) {
        uint32_t idx = 0;
        napi_get_value_uint32(env, args[0], &idx);
        zhuo_session_suppress_candidate_at(g_session, idx, &res);
    }
    return CreateResultObject(env, res);
}

napi_value GetT9Syllables(napi_env env, napi_callback_info) {
    napi_value arr = nullptr;
    if (g_session) {
        uint32_t count = 0;
        const char* const* syls = zhuo_session_peek_t9_syllables(g_session, &count);
        napi_create_array_with_length(env, count, &arr);
        for (uint32_t i = 0; i < count; ++i) {
            napi_value val = nullptr;
            napi_create_string_utf8(env, syls[i] ? syls[i] : "", NAPI_AUTO_LENGTH, &val);
            napi_set_element(env, arr, i, val);
        }
    } else {
        napi_create_array_with_length(env, 0, &arr);
    }
    return arr;
}

napi_value FilterT9Syllable(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    ZhuoKeyResult res{};
    if (g_session && argc >= 1) {
        std::string syl = GetStringArg(env, args[0]);
        zhuo_session_filter_t9_syllable(g_session, syl.c_str(), &res);
    }
    return CreateResultObject(env, res);
}

napi_value SetT9Mode(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (g_session && argc >= 1) {
        bool enabled = false;
        napi_get_value_bool(env, args[0], &enabled);
        zhuo_session_set_t9(g_session, enabled);
    }
    napi_value undef = nullptr;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value DestroyEngine(napi_env env, napi_callback_info) {
    if (g_session) {
        zhuo_session_free(g_session);
        g_session = nullptr;
    }
    if (g_engine) {
        zhuo_engine_free(g_engine);
        g_engine = nullptr;
    }
    napi_value undef = nullptr;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value LoadHandwritingModel(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool ok = false;
    if (g_engine && argc >= 1) {
        std::string model_path = GetStringArg(env, args[0]);
        ok = zhuo_engine_load_handwriting_model(g_engine, model_path.c_str());
    }
    napi_value ret = nullptr;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value RecognizeHandwriting(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    ZhuoKeyResult res{};
    if (g_session && argc >= 2) {
        uint32_t xy_len = 0;
        uint32_t strokes_len = 0;
        napi_get_array_length(env, args[0], &xy_len);
        napi_get_array_length(env, args[1], &strokes_len);
        if (xy_len > 0 && strokes_len > 0) {
            std::vector<float> xy(xy_len);
            std::vector<uint32_t> lens(strokes_len);
            for (uint32_t i = 0; i < xy_len; ++i) {
                napi_value elem = nullptr;
                double val = 0.0;
                napi_get_element(env, args[0], i, &elem);
                napi_get_value_double(env, elem, &val);
                xy[i] = static_cast<float>(val);
            }
            for (uint32_t i = 0; i < strokes_len; ++i) {
                napi_value elem = nullptr;
                uint32_t val = 0;
                napi_get_element(env, args[1], i, &elem);
                napi_get_value_uint32(env, elem, &val);
                lens[i] = val;
            }
            zhuo_session_recognize_handwriting(g_session, xy.data(), lens.data(), strokes_len, &res);
        } else {
            zhuo_session_recognize_handwriting(g_session, nullptr, nullptr, 0, &res);
        }
    }
    return CreateResultObject(env, res);
}

napi_value CommitHandwritingCandidate(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    ZhuoKeyResult res{};
    if (g_session && argc >= 1) {
        uint32_t idx = 0;
        napi_get_value_uint32(env, args[0], &idx);
        zhuo_session_commit_handwriting_candidate(g_session, idx, &res);
    }
    return CreateResultObject(env, res);
}

napi_value PredictNext(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    ZhuoKeyResult res{};
    if (g_session && argc >= 1) {
        std::string ctx = GetStringArg(env, args[0]);
        zhuo_session_predict_next(g_session, ctx.c_str(), &res);
    }
    return CreateResultObject(env, res);
}

napi_value ResetSession(napi_env env, napi_callback_info) {
    if (g_session) {
        zhuo_session_reset(g_session);
    }
    napi_value undef = nullptr;
    napi_get_undefined(env, &undef);
    return undef;
}

} // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"initEngine", nullptr, InitEngine, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"processKey", nullptr, ProcessKey, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"selectCandidate", nullptr, SelectCandidate, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stepPage", nullptr, StepPage, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"toggleInputMode", nullptr, ToggleInputMode, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"toggleCharset", nullptr, ToggleCharset, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"togglePunctuation", nullptr, TogglePunctuation, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"peekCandidates", nullptr, PeekCandidates, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"selectCandidateAt", nullptr, SelectCandidateAt, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"suppressCandidateAt", nullptr, SuppressCandidateAt, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getT9Syllables", nullptr, GetT9Syllables, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"filterT9Syllable", nullptr, FilterT9Syllable, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setT9Mode", nullptr, SetT9Mode, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"destroyEngine", nullptr, DestroyEngine, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"loadHandwritingModel", nullptr, LoadHandwritingModel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"recognizeHandwriting", nullptr, RecognizeHandwriting, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"commitHandwritingCandidate", nullptr, CommitHandwritingCandidate, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"predictNext", nullptr, PredictNext, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"resetSession", nullptr, ResetSession, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}
EXTERN_C_END

static napi_module zhuoNapiModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "zhuo_napi",
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterZhuoNapiModule(void) {
    napi_module_register(&zhuoNapiModule);
}

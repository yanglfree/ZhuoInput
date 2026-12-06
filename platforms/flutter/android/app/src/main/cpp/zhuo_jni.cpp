#include <jni.h>
#include <cstdint>
#include <mutex>
#include <sstream>
#include <string>
#include <vector>

#include "zhuo_ffi.h"

namespace {

std::mutex g_mutex;
ZhuoEngine* g_engine = nullptr;
ZhuoSession* g_session = nullptr;

std::string SafeStr(const char* ptr) {
    return ptr ? std::string(ptr) : std::string();
}

std::string EscapeJson(const std::string& input) {
    std::string out;
    out.reserve(input.size() + 8);
    for (unsigned char ch : input) {
        switch (ch) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (ch < 0x20) {
                    char buf[8];
                    snprintf(buf, sizeof(buf), "\\u%04x", ch);
                    out += buf;
                } else {
                    out.push_back(static_cast<char>(ch));
                }
        }
    }
    return out;
}

jstring ResultToJson(JNIEnv* env, const ZhuoKeyResult& res) {
    std::ostringstream ss;
    ss << "{";
    ss << "\"consumed\":" << (res.consumed ? "true" : "false") << ",";
    ss << "\"hasCommit\":" << (res.has_commit ? "true" : "false") << ",";
    ss << "\"commitText\":\"" << EscapeJson(SafeStr(res.commit_text)) << "\",";
    ss << "\"preeditText\":\"" << EscapeJson(SafeStr(res.preedit_text)) << "\",";
    ss << "\"preeditCaretUtf16\":" << res.preedit_caret_utf16 << ",";
    ss << "\"highlightedIndex\":" << res.highlighted_index << ",";
    ss << "\"pageIndex\":" << res.page_index << ",";
    ss << "\"totalPages\":" << res.total_pages << ",";
    ss << "\"hasPrevPage\":" << (res.has_prev_page ? "true" : "false") << ",";
    ss << "\"hasNextPage\":" << (res.has_next_page ? "true" : "false") << ",";
    ss << "\"inputMode\":" << static_cast<int>(res.input_mode) << ",";
    ss << "\"punctuationMode\":" << static_cast<int>(res.punctuation_mode) << ",";
    ss << "\"charsetMode\":" << static_cast<int>(res.charset_mode) << ",";
    ss << "\"hudBadge\":\"" << EscapeJson(SafeStr(res.hud_badge)) << "\",";
    ss << "\"candidates\":[";
    for (uint32_t i = 0; i < res.candidate_count; ++i) {
        if (i > 0) ss << ",";
        ss << "{\"text\":\"" << EscapeJson(SafeStr(res.candidates[i].text)) << "\",";
        ss << "\"comment\":\"" << EscapeJson(SafeStr(res.candidates[i].comment)) << "\"}";
    }
    ss << "]}";
    return env->NewStringUTF(ss.str().c_str());
}

std::string FromJString(JNIEnv* env, jstring s) {
    if (!s) return std::string();
    const char* raw = env->GetStringUTFChars(s, nullptr);
    std::string out(raw ? raw : "");
    if (raw) env->ReleaseStringUTFChars(s, raw);
    return out;
}

}  // namespace

extern "C" {

JNIEXPORT jboolean JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeInit(
    JNIEnv* env, jobject, jstring dictPath, jstring userDir) {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (g_session) {
        zhuo_session_free(g_session);
        g_session = nullptr;
    }
    if (g_engine) {
        zhuo_engine_free(g_engine);
        g_engine = nullptr;
    }
    std::string d = FromJString(env, dictPath);
    std::string u = FromJString(env, userDir);
    g_engine = zhuo_engine_new(d.c_str(), u.c_str());
    if (!g_engine) return JNI_FALSE;
    g_session = zhuo_session_new(g_engine);
    return g_session != nullptr ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT void JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeDestroy(JNIEnv*, jobject) {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (g_session) {
        zhuo_session_free(g_session);
        g_session = nullptr;
    }
    if (g_engine) {
        zhuo_engine_free(g_engine);
        g_engine = nullptr;
    }
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeActivate(
    JNIEnv* env, jobject, jstring appId) {
    std::lock_guard<std::mutex> lock(g_mutex);
    ZhuoKeyResult res{};
    if (g_session) {
        std::string app = FromJString(env, appId);
        zhuo_session_activate(g_session, app.c_str(), &res);
    }
    return ResultToJson(env, res);
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeProcessKey(
    JNIEnv* env, jobject, jint kind, jint keycode, jint unicode, jint mods,
    jlong tsMs, jint tzMin) {
    std::lock_guard<std::mutex> lock(g_mutex);
    ZhuoKeyResult res{};
    if (g_session) {
        ZhuoKeyEvent ev{};
        ev.platform = ZHUO_PLATFORM_MOBILE;
        ev.kind = static_cast<uint8_t>(kind);
        ev.raw_keycode = static_cast<uint32_t>(keycode);
        ev.unicode = static_cast<uint32_t>(unicode);
        ev.modifiers = static_cast<uint32_t>(mods);
        ev.timestamp_ms = static_cast<uint64_t>(tsMs);
        ev.tz_offset_minutes = static_cast<int16_t>(tzMin);
        zhuo_session_process_key(g_session, &ev, &res);
    }
    return ResultToJson(env, res);
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeSelectCandidate(
    JNIEnv* env, jobject, jint indexInPage) {
    std::lock_guard<std::mutex> lock(g_mutex);
    ZhuoKeyResult res{};
    if (g_session && indexInPage >= 0) {
        zhuo_session_select_candidate(g_session, static_cast<uint32_t>(indexInPage), &res);
    }
    return ResultToJson(env, res);
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeSelectCandidateAt(
    JNIEnv* env, jobject, jint globalIndex) {
    std::lock_guard<std::mutex> lock(g_mutex);
    ZhuoKeyResult res{};
    if (g_session && globalIndex >= 0) {
        zhuo_session_select_candidate_at(g_session, static_cast<uint32_t>(globalIndex), &res);
    }
    return ResultToJson(env, res);
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeSuppressCandidateAt(
    JNIEnv* env, jobject, jint globalIndex) {
    std::lock_guard<std::mutex> lock(g_mutex);
    ZhuoKeyResult res{};
    if (g_session && globalIndex >= 0) {
        zhuo_session_suppress_candidate_at(g_session, static_cast<uint32_t>(globalIndex), &res);
    }
    return ResultToJson(env, res);
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativePeekCandidates(
    JNIEnv* env, jobject, jint offset, jint limit) {
    std::lock_guard<std::mutex> lock(g_mutex);
    std::ostringstream ss;
    ss << "[";
    if (g_session && offset >= 0 && limit > 0) {
        uint32_t count = 0;
        const ZhuoCandidateC* ptr = zhuo_session_peek_candidates(
            g_session, static_cast<uint32_t>(offset), static_cast<uint32_t>(limit), &count);
        for (uint32_t i = 0; i < count && ptr != nullptr; ++i) {
            if (i > 0) ss << ",";
            ss << "{\"text\":\"" << EscapeJson(SafeStr(ptr[i].text)) << "\",";
            ss << "\"comment\":\"" << EscapeJson(SafeStr(ptr[i].comment)) << "\"}";
        }
    }
    ss << "]";
    return env->NewStringUTF(ss.str().c_str());
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeStepPage(
    JNIEnv* env, jobject, jboolean forward) {
    std::lock_guard<std::mutex> lock(g_mutex);
    ZhuoKeyResult res{};
    if (g_session) {
        zhuo_session_step_page(g_session, forward == JNI_TRUE, &res);
    }
    return ResultToJson(env, res);
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeToggleInputMode(
    JNIEnv* env, jobject) {
    std::lock_guard<std::mutex> lock(g_mutex);
    ZhuoKeyResult res{};
    if (g_session) zhuo_session_toggle_input_mode(g_session, &res);
    return ResultToJson(env, res);
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeToggleCharset(
    JNIEnv* env, jobject) {
    std::lock_guard<std::mutex> lock(g_mutex);
    ZhuoKeyResult res{};
    if (g_session) zhuo_session_toggle_charset(g_session, &res);
    return ResultToJson(env, res);
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeTogglePunctuation(
    JNIEnv* env, jobject) {
    std::lock_guard<std::mutex> lock(g_mutex);
    ZhuoKeyResult res{};
    if (g_session) zhuo_session_toggle_punctuation(g_session, &res);
    return ResultToJson(env, res);
}

JNIEXPORT void JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeSetT9(
    JNIEnv*, jobject, jboolean enabled) {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (g_session) zhuo_session_set_t9(g_session, enabled == JNI_TRUE);
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeGetT9Syllables(
    JNIEnv* env, jobject) {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (!g_session) return env->NewStringUTF("[]");
    char* raw = zhuo_session_get_t9_syllables_json(g_session);
    std::string out = raw ? std::string(raw) : "[]";
    if (raw) zhuo_string_free(raw);
    return env->NewStringUTF(out.c_str());
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeFilterT9Syllable(
    JNIEnv* env, jobject, jstring syllable) {
    std::lock_guard<std::mutex> lock(g_mutex);
    ZhuoKeyResult res{};
    if (g_session) {
        std::string s = FromJString(env, syllable);
        zhuo_session_filter_t9_syllable(g_session, s.empty() ? nullptr : s.c_str(), &res);
    }
    return ResultToJson(env, res);
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeMoveCaret(
    JNIEnv* env, jobject, jint delta, jboolean bySyllable) {
    std::lock_guard<std::mutex> lock(g_mutex);
    ZhuoKeyResult res{};
    if (g_session) {
        zhuo_session_move_caret(g_session, delta, bySyllable == JNI_TRUE, &res);
    }
    return ResultToJson(env, res);
}

JNIEXPORT void JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeReset(JNIEnv*, jobject) {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (g_session) zhuo_session_reset(g_session);
}

JNIEXPORT jboolean JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeSetConfigJson(
    JNIEnv* env, jobject, jstring json) {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (!g_engine) return JNI_FALSE;
    std::string j = FromJString(env, json);
    return zhuo_engine_set_config_json(g_engine, j.c_str()) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jboolean JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeReloadCustomPhrases(
    JNIEnv* env, jobject, jstring tsv) {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (!g_engine) return JNI_FALSE;
    std::string t = FromJString(env, tsv);
    return zhuo_engine_reload_custom_phrases(g_engine, t.c_str()) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jboolean JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeLoadHandwritingModel(
    JNIEnv* env, jobject, jstring modelPath) {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (!g_engine) return JNI_FALSE;
    std::string p = FromJString(env, modelPath);
    return zhuo_engine_load_handwriting_model(g_engine, p.c_str()) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jboolean JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeHasHandwritingModel(
    JNIEnv*, jobject) {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (!g_engine) return JNI_FALSE;
    return zhuo_engine_has_handwriting_model(g_engine) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeRecognizeHandwriting(
    JNIEnv* env, jobject, jfloatArray xyPoints, jintArray strokeLengths) {
    std::lock_guard<std::mutex> lock(g_mutex);
    ZhuoKeyResult res{};
    if (!g_session) {
        return ResultToJson(env, res);
    }
    if (!xyPoints || !strokeLengths) {
        zhuo_session_recognize_handwriting(g_session, nullptr, nullptr, 0, &res);
        return ResultToJson(env, res);
    }
    const jsize sc = env->GetArrayLength(strokeLengths);
    const jsize xyLen = env->GetArrayLength(xyPoints);
    if (sc <= 0 || xyLen <= 0) {
        zhuo_session_recognize_handwriting(g_session, nullptr, nullptr, 0, &res);
        return ResultToJson(env, res);
    }
    jfloat* xyRaw = env->GetFloatArrayElements(xyPoints, nullptr);
    jint* lenRaw = env->GetIntArrayElements(strokeLengths, nullptr);
    if (xyRaw && lenRaw) {
        std::vector<uint32_t> uLens(static_cast<size_t>(sc));
        for (jsize i = 0; i < sc; ++i) {
            uLens[static_cast<size_t>(i)] = lenRaw[i] > 0 ? static_cast<uint32_t>(lenRaw[i]) : 0u;
        }
        zhuo_session_recognize_handwriting(
            g_session, xyRaw, uLens.data(), static_cast<uint32_t>(sc), &res);
    }
    if (xyRaw) env->ReleaseFloatArrayElements(xyPoints, xyRaw, JNI_ABORT);
    if (lenRaw) env->ReleaseIntArrayElements(strokeLengths, lenRaw, JNI_ABORT);
    return ResultToJson(env, res);
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativeCommitHandwritingCandidate(
    JNIEnv* env, jobject, jint globalIndex) {
    std::lock_guard<std::mutex> lock(g_mutex);
    ZhuoKeyResult res{};
    if (g_session && globalIndex >= 0) {
        zhuo_session_commit_handwriting_candidate(
            g_session, static_cast<uint32_t>(globalIndex), &res);
    }
    return ResultToJson(env, res);
}

JNIEXPORT jstring JNICALL
Java_com_youdroid_inputmethod_zhuo_ime_ZhuoNativeBridge_nativePredictNext(
    JNIEnv* env, jobject, jstring contextText) {
    std::lock_guard<std::mutex> lock(g_mutex);
    ZhuoKeyResult res{};
    if (g_session) {
        std::string ctx = FromJString(env, contextText);
        zhuo_session_predict_next(g_session, ctx.c_str(), &res);
    }
    return ResultToJson(env, res);
}

}  // extern "C"

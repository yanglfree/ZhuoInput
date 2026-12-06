package com.youdroid.inputmethod.zhuo.ime

import org.json.JSONArray
import org.json.JSONObject

data class AndroidCandidateItem(
    val text: String,
    val comment: String
)

data class AndroidKeyOutcome(
    val consumed: Boolean,
    val hasCommit: Boolean,
    val commitText: String,
    val preeditText: String,
    val preeditCaretUtf16: Int,
    val highlightedIndex: Int,
    val pageIndex: Int,
    val totalPages: Int,
    val hasPrevPage: Boolean,
    val hasNextPage: Boolean,
    val isChineseMode: Boolean,
    val isChinesePunct: Boolean,
    val isTraditional: Boolean,
    val hudBadge: String,
    val candidates: List<AndroidCandidateItem>
) {
    companion object {
        fun fromJson(raw: String): AndroidKeyOutcome {
            return try {
                val obj = JSONObject(raw)
                val arr = obj.optJSONArray("candidates") ?: JSONArray()
                val items = ArrayList<AndroidCandidateItem>(arr.length())
                for (i in 0 until arr.length()) {
                    val c = arr.getJSONObject(i)
                    items.add(
                        AndroidCandidateItem(
                            text = c.optString("text", ""),
                            comment = c.optString("comment", "")
                        )
                    )
                }
                AndroidKeyOutcome(
                    consumed = obj.optBoolean("consumed", false),
                    hasCommit = obj.optBoolean("hasCommit", false),
                    commitText = obj.optString("commitText", ""),
                    preeditText = obj.optString("preeditText", ""),
                    preeditCaretUtf16 = obj.optInt("preeditCaretUtf16", 0),
                    highlightedIndex = obj.optInt("highlightedIndex", 0),
                    pageIndex = obj.optInt("pageIndex", 0),
                    totalPages = obj.optInt("totalPages", 0),
                    hasPrevPage = obj.optBoolean("hasPrevPage", false),
                    hasNextPage = obj.optBoolean("hasNextPage", false),
                    isChineseMode = obj.optInt("inputMode", 0) == 0,
                    isChinesePunct = obj.optInt("punctuationMode", 0) == 0,
                    isTraditional = obj.optInt("charsetMode", 0) == 1,
                    hudBadge = obj.optString("hudBadge", ""),
                    candidates = items
                )
            } catch (_: Exception) {
                AndroidKeyOutcome(
                    consumed = false,
                    hasCommit = false,
                    commitText = "",
                    preeditText = "",
                    preeditCaretUtf16 = 0,
                    highlightedIndex = 0,
                    pageIndex = 0,
                    totalPages = 0,
                    hasPrevPage = false,
                    hasNextPage = false,
                    isChineseMode = true,
                    isChinesePunct = true,
                    isTraditional = false,
                    hudBadge = "",
                    candidates = emptyList()
                )
            }
        }
    }
}

object ZhuoNativeBridge {
    init {
        System.loadLibrary("zhuo_ffi")
        System.loadLibrary("zhuo_jni")
    }

    const val KEY_BACKSPACE = 1
    const val KEY_DELETE = 2
    const val KEY_ENTER = 3
    const val KEY_ESCAPE = 4
    const val KEY_TAB = 5
    const val KEY_SPACE = 6
    const val KEY_LEFT = 7
    const val KEY_RIGHT = 8
    const val KEY_UP = 9
    const val KEY_DOWN = 10

    external fun nativeInit(dictPath: String, userDir: String): Boolean
    external fun nativeDestroy()
    external fun nativeActivate(appId: String): String
    external fun nativeProcessKey(
        kind: Int,
        keycode: Int,
        unicode: Int,
        mods: Int,
        tsMs: Long,
        tzMin: Int
    ): String
    external fun nativeSelectCandidate(indexInPage: Int): String
    external fun nativeSelectCandidateAt(globalIndex: Int): String
    external fun nativeSuppressCandidateAt(globalIndex: Int): String
    external fun nativePeekCandidates(offset: Int, limit: Int): String
    external fun nativeStepPage(forward: Boolean): String
    external fun nativeToggleInputMode(): String
    external fun nativeToggleCharset(): String
    external fun nativeTogglePunctuation(): String
    external fun nativeSetT9(enabled: Boolean)
    external fun nativeGetT9Syllables(): String
    external fun nativeFilterT9Syllable(syllable: String): String
    external fun nativeMoveCaret(delta: Int, bySyllable: Boolean): String
    external fun nativeReset()
    external fun nativeSetConfigJson(json: String): Boolean
    external fun nativeReloadCustomPhrases(tsv: String): Boolean
    external fun nativeLoadHandwritingModel(modelPath: String): Boolean
    external fun nativeHasHandwritingModel(): Boolean
    external fun nativeRecognizeHandwriting(xyPoints: FloatArray, strokeLengths: IntArray): String
    external fun nativeCommitHandwritingCandidate(globalIndex: Int): String
    external fun nativePredictNext(contextText: String): String

    fun parseCandidatesJson(raw: String): List<AndroidCandidateItem> {
        return try {
            val arr = JSONArray(raw)
            val list = ArrayList<AndroidCandidateItem>(arr.length())
            for (i in 0 until arr.length()) {
                val obj = arr.getJSONObject(i)
                list.add(
                    AndroidCandidateItem(
                        text = obj.optString("text", ""),
                        comment = obj.optString("comment", "")
                    )
                )
            }
            list
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun parseSyllablesJson(raw: String): List<String> {
        return try {
            val arr = JSONArray(raw)
            val list = ArrayList<String>(arr.length())
            for (i in 0 until arr.length()) {
                list.add(arr.optString(i, ""))
            }
            list.filter { it.isNotEmpty() }
        } catch (_: Exception) {
            emptyList()
        }
    }
}

package com.youdroid.inputmethod.zhuo.ime

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.inputmethodservice.InputMethodService
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import com.youdroid.inputmethod.zhuo.MainActivity
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.util.TimeZone

class ZhuoInputMethodService : InputMethodService() {
    private var engineReady = false
    private var hasHandwritingModel = false
    private var currentLayoutMode = "qwerty"
    private var isHandwritingCandidatesActive = false
    private var isAssociativeActive = false
    private var keyboardView: ZhuoKeyboardView? = null
    private var activeFilterSyllable: String? = null
    private var speechRecognizer: SpeechRecognizer? = null
    private var isVoiceListening = false

    private val reloadReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == MainActivity.ACTION_RELOAD_CONFIG) {
                syncConfigAndPhrases()
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        initEngineIfNeeded()
        val filter = IntentFilter(MainActivity.ACTION_RELOAD_CONFIG)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(reloadReceiver, filter, RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(reloadReceiver, filter)
        }
    }

    override fun onDestroy() {
        stopVoiceRecognition()
        try {
            unregisterReceiver(reloadReceiver)
        } catch (_: Exception) {
        }
        if (engineReady) {
            ZhuoNativeBridge.nativeDestroy()
            engineReady = false
        }
        super.onDestroy()
    }

    override fun onCreateInputView(): View {
        initEngineIfNeeded()
        val view = ZhuoKeyboardView(this).apply {
            onCharacterTap = { ch -> handleCharacter(ch) }
            onMobileKeyTap = { code -> handleMobileKey(code) }
            onSelectCandidateInPage = { idx ->
                val out = AndroidKeyOutcome.fromJson(ZhuoNativeBridge.nativeSelectCandidate(idx))
                applyOutcome(out)
            }
            onSelectCandidateGlobal = { globalIdx ->
                val out = AndroidKeyOutcome.fromJson(ZhuoNativeBridge.nativeSelectCandidateAt(globalIdx))
                applyOutcome(out)
            }
            onSuppressCandidateGlobal = { globalIdx ->
                val out = AndroidKeyOutcome.fromJson(ZhuoNativeBridge.nativeSuppressCandidateAt(globalIdx))
                applyOutcome(out)
            }
            onPeekCandidates = {
                ZhuoNativeBridge.parseCandidatesJson(ZhuoNativeBridge.nativePeekCandidates(0, 100))
            }
            onToggleMode = {
                val out = AndroidKeyOutcome.fromJson(ZhuoNativeBridge.nativeToggleInputMode())
                applyOutcome(out)
            }
            onToggleCharset = {
                val out = AndroidKeyOutcome.fromJson(ZhuoNativeBridge.nativeToggleCharset())
                applyOutcome(out)
            }
            onToggleLayout = { nextMode ->
                currentLayoutMode = nextMode
                activeFilterSyllable = null
                isHandwritingCandidatesActive = false
                isAssociativeActive = false
                ZhuoNativeBridge.nativeReset()
                ZhuoNativeBridge.nativeSetT9(currentLayoutMode == "t9")
                setLayoutMode(currentLayoutMode)
                applyOutcome(
                    AndroidKeyOutcome.fromJson(
                        ZhuoNativeBridge.nativeActivate(currentInputEditorInfo?.packageName ?: "")
                    )
                )
            }
            onHandwritingStrokes = { strokes ->
                if (engineReady && hasHandwritingModel) {
                    val lens = IntArray(strokes.size)
                    var totalPts = 0
                    for (i in strokes.indices) {
                        lens[i] = strokes[i].size
                        totalPts += strokes[i].size
                    }
                    val xy = FloatArray(totalPts * 2)
                    var off = 0
                    for (st in strokes) {
                        for (pt in st) {
                            xy[off++] = pt.x
                            xy[off++] = pt.y
                        }
                    }
                    val out = AndroidKeyOutcome.fromJson(
                        ZhuoNativeBridge.nativeRecognizeHandwriting(xy, lens)
                    )
                    isHandwritingCandidatesActive = out.candidates.isNotEmpty()
                    isAssociativeActive = false
                    applyOutcome(out)
                }
            }
            onHandwritingCommitAt = { globalIdx ->
                if (engineReady) {
                    val out = AndroidKeyOutcome.fromJson(
                        ZhuoNativeBridge.nativeCommitHandwritingCandidate(globalIdx)
                    )
                    isHandwritingCandidatesActive = false
                    isAssociativeActive = out.candidates.isNotEmpty()
                    applyOutcome(out)
                }
            }
            onHandwritingReset = {
                isHandwritingCandidatesActive = false
                isAssociativeActive = false
                if (engineReady) {
                    ZhuoNativeBridge.nativeReset()
                }
            }
            onFilterT9Syllable = { syl ->
                activeFilterSyllable = if (activeFilterSyllable == syl) null else syl
                val out = AndroidKeyOutcome.fromJson(ZhuoNativeBridge.nativeFilterT9Syllable(syl))
                applyOutcome(out)
            }
            onDirectCommit = { text ->
                currentInputConnection?.commitText(text, 1)
            }
            onVoiceStart = { startVoiceRecognition() }
            onVoiceStop = { stopVoiceRecognition() }
            onHideRequested = { requestHideSelf(0) }
        }
        keyboardView = view
        view.setLayoutMode(currentLayoutMode)
        view.setHandwritingModelReady(hasHandwritingModel)
        return view
    }

    override fun onStartInput(attribute: EditorInfo?, restarting: Boolean) {
        super.onStartInput(attribute, restarting)
        initEngineIfNeeded()
        syncConfigAndPhrases()
        if (engineReady) {
            val appId = attribute?.packageName ?: ""
            val out = AndroidKeyOutcome.fromJson(ZhuoNativeBridge.nativeActivate(appId))
            applyOutcome(out)
        }
    }

    override fun onFinishInput() {
        super.onFinishInput()
        stopVoiceRecognition()
        if (engineReady) {
            ZhuoNativeBridge.nativeReset()
        }
        keyboardView?.clearCandidates()
    }

    private fun startVoiceRecognition() {
        if (isVoiceListening) {
            stopVoiceRecognition()
            return
        }
        val hasAudioPerm = checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        if (!hasAudioPerm) {
            keyboardView?.updateVoiceState(false, "请在系统应用权限中开启「麦克风」后使用语音输入")
            return
        }
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            keyboardView?.updateVoiceState(false, "当前设备未安装系统语音识别服务")
            return
        }
        try {
            speechRecognizer?.destroy()
            val recognizer = SpeechRecognizer.createSpeechRecognizer(this)
            recognizer.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {
                    isVoiceListening = true
                    keyboardView?.updateVoiceState(true, "正在聆听，请说话…")
                }
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {
                    isVoiceListening = false
                    keyboardView?.updateVoiceState(false, "识别中…")
                }
                override fun onError(error: Int) {
                    isVoiceListening = false
                    keyboardView?.updateVoiceState(false, "未识别到语音，点击下方按钮重试")
                }
                override fun onResults(results: Bundle?) {
                    isVoiceListening = false
                    val best = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                    if (!best.isNullOrEmpty()) {
                        currentInputConnection?.commitText(best, 1)
                        keyboardView?.updateVoiceState(false, "已输入：$best")
                    } else {
                        keyboardView?.updateVoiceState(false, "点击下方按钮开始语音输入")
                    }
                }
                override fun onPartialResults(partialResults: Bundle?) {
                    val partial = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                    if (!partial.isNullOrEmpty()) {
                        keyboardView?.updateVoiceState(true, partial)
                    }
                }
                override fun onEvent(eventType: Int, params: Bundle?) {}
            })
            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, "zh-CN")
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            }
            speechRecognizer = recognizer
            isVoiceListening = true
            keyboardView?.updateVoiceState(true, "正在启动语音识别…")
            recognizer.startListening(intent)
        } catch (_: Exception) {
            isVoiceListening = false
            keyboardView?.updateVoiceState(false, "语音识别初始化失败，请重试")
        }
    }

    private fun stopVoiceRecognition() {
        isVoiceListening = false
        try {
            speechRecognizer?.stopListening()
            speechRecognizer?.destroy()
        } catch (_: Exception) {
        }
        speechRecognizer = null
        keyboardView?.updateVoiceState(false, "点击下方按钮开始语音输入")
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (!engineReady || event == null) return super.onKeyDown(keyCode, event)
        val mapped = when (keyCode) {
            KeyEvent.KEYCODE_DEL -> ZhuoNativeBridge.KEY_BACKSPACE
            KeyEvent.KEYCODE_FORWARD_DEL -> ZhuoNativeBridge.KEY_DELETE
            KeyEvent.KEYCODE_ENTER -> ZhuoNativeBridge.KEY_ENTER
            KeyEvent.KEYCODE_SPACE -> ZhuoNativeBridge.KEY_SPACE
            KeyEvent.KEYCODE_ESCAPE -> ZhuoNativeBridge.KEY_ESCAPE
            KeyEvent.KEYCODE_DPAD_LEFT -> ZhuoNativeBridge.KEY_LEFT
            KeyEvent.KEYCODE_DPAD_RIGHT -> ZhuoNativeBridge.KEY_RIGHT
            else -> 0
        }
        val unicode = event.unicodeChar
        if (mapped == 0 && unicode == 0) {
            return super.onKeyDown(keyCode, event)
        }
        val tzMin = TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 60000
        val out = AndroidKeyOutcome.fromJson(
            ZhuoNativeBridge.nativeProcessKey(0, mapped, unicode, 0, System.currentTimeMillis(), tzMin)
        )
        if (out.consumed) {
            applyOutcome(out)
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    private fun handleCharacter(ch: String) {
        if (!engineReady) {
            currentInputConnection?.commitText(ch, 1)
            return
        }
        val codePoint = ch.codePointAt(0)
        val tzMin = TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 60000
        val out = AndroidKeyOutcome.fromJson(
            ZhuoNativeBridge.nativeProcessKey(0, 0, codePoint, 0, System.currentTimeMillis(), tzMin)
        )
        if (out.consumed) {
            applyOutcome(out)
        } else {
            currentInputConnection?.commitText(ch, 1)
        }
    }

    private fun handleMobileKey(code: Int) {
        if (!engineReady) {
            if (code == ZhuoNativeBridge.KEY_BACKSPACE) {
                currentInputConnection?.deleteSurroundingText(1, 0)
            } else if (code == ZhuoNativeBridge.KEY_SPACE) {
                currentInputConnection?.commitText(" ", 1)
            } else if (code == ZhuoNativeBridge.KEY_ENTER) {
                sendDownUpKeyEvents(KeyEvent.KEYCODE_ENTER)
            }
            return
        }
        val tzMin = TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 60000
        val out = AndroidKeyOutcome.fromJson(
            ZhuoNativeBridge.nativeProcessKey(0, code, 0, 0, System.currentTimeMillis(), tzMin)
        )
        if (out.consumed) {
            applyOutcome(out)
        } else if (code == ZhuoNativeBridge.KEY_BACKSPACE) {
            currentInputConnection?.deleteSurroundingText(1, 0)
        } else if (code == ZhuoNativeBridge.KEY_SPACE) {
            currentInputConnection?.commitText(" ", 1)
        } else if (code == ZhuoNativeBridge.KEY_ENTER) {
            sendDownUpKeyEvents(KeyEvent.KEYCODE_ENTER)
        }
    }

    private fun applyOutcome(outcome: AndroidKeyOutcome) {
        val ic = currentInputConnection
        if (ic != null) {
            if (outcome.hasCommit && outcome.commitText.isNotEmpty()) {
                ic.commitText(outcome.commitText, 1)
            }
            if (outcome.preeditText.isNotEmpty()) {
                ic.setComposingText(outcome.preeditText, 1)
            } else {
                ic.finishComposingText()
            }
        }
        val syls = if (currentLayoutMode == "t9" && outcome.preeditText.isNotEmpty()) {
            ZhuoNativeBridge.parseSyllablesJson(ZhuoNativeBridge.nativeGetT9Syllables())
        } else {
            activeFilterSyllable = null
            emptyList()
        }
        keyboardView?.updateOutcome(
            outcome,
            syls,
            activeFilterSyllable,
            handwritingMode = isHandwritingCandidatesActive,
            associativeMode = isAssociativeActive
        )
    }

    private fun initEngineIfNeeded() {
        if (engineReady) return
        val dir = File(filesDir, "zhuo_ime")
        if (!dir.exists()) dir.mkdirs()
        val sysFile = File(dir, "system.zdict")
        val seedFile = File(dir, "seed.zdict")
        val hwFile = File(dir, "handwriting.zhand")
        if (!seedFile.exists()) {
            try {
                assets.open("flutter_assets/assets/dict/seed.zdict").use { input ->
                    FileOutputStream(seedFile).use { output -> input.copyTo(output) }
                }
            } catch (_: Exception) {
            }
        }
        if (!hwFile.exists() || hwFile.length() < 64) {
            try {
                assets.open("flutter_assets/assets/dict/handwriting.zhand").use { input ->
                    FileOutputStream(hwFile).use { output -> input.copyTo(output) }
                }
            } catch (_: Exception) {
            }
        }
        val dictPath = when {
            sysFile.exists() && sysFile.length() > 64 -> sysFile.absolutePath
            seedFile.exists() -> seedFile.absolutePath
            else -> return
        }
        engineReady = ZhuoNativeBridge.nativeInit(dictPath, dir.absolutePath)
        if (engineReady) {
            if (hwFile.exists() && hwFile.length() > 64) {
                hasHandwritingModel = ZhuoNativeBridge.nativeLoadHandwritingModel(hwFile.absolutePath)
            } else {
                hasHandwritingModel = ZhuoNativeBridge.nativeHasHandwritingModel()
            }
            keyboardView?.setHandwritingModelReady(hasHandwritingModel)
            syncConfigAndPhrases()
        }
    }

    private fun syncConfigAndPhrases() {
        if (!engineReady) return
        val dir = File(filesDir, "zhuo_ime")
        val cfgFile = File(dir, "config.json")
        if (cfgFile.exists()) {
            try {
                val raw = cfgFile.readText()
                ZhuoNativeBridge.nativeSetConfigJson(raw)
                val obj = JSONObject(raw)
                currentLayoutMode = obj.optString("default_layout", "qwerty")
                ZhuoNativeBridge.nativeSetT9(currentLayoutMode == "t9")
                keyboardView?.setLayoutMode(currentLayoutMode)
                keyboardView?.applyThemePreset(obj.optString("candidate_theme", "system_vibrancy"))
                keyboardView?.applyHandwritingConfig(
                    strokeWidthDp = obj.optDouble("handwriting_stroke_width", 5.0).toFloat(),
                    autoCommitMs = obj.optLong("handwriting_auto_commit_ms", 950L),
                    inkColorName = obj.optString("handwriting_ink_color", "theme")
                )
            } catch (_: Exception) {
            }
        }
        val cpFile = File(dir, "custom_phrases.tsv")
        if (cpFile.exists()) {
            try {
                ZhuoNativeBridge.nativeReloadCustomPhrases(cpFile.readText())
            } catch (_: Exception) {
            }
        }
    }
}

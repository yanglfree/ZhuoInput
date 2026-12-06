package com.youdroid.inputmethod.zhuo

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.youdroid.inputmethod.zhuo/ime_host"
        private const val REQ_IMPORT_FILE = 9001
        private const val REQ_EXPORT_FILE = 9002
        const val ACTION_RELOAD_CONFIG = "com.youdroid.inputmethod.zhuo.RELOAD_CONFIG"
        private val DICT_MAGIC = byteArrayOf('Z'.code.toByte(), 'H'.code.toByte(), 'D'.code.toByte(), 'I'.code.toByte(), 'C'.code.toByte(), 'T'.code.toByte(), '0'.code.toByte(), '1'.code.toByte())
        private val HANDWRITING_MAGIC = byteArrayOf('Z'.code.toByte(), 'H'.code.toByte(), 'A'.code.toByte(), 'N'.code.toByte(), 'D'.code.toByte(), '0'.code.toByte(), '1'.code.toByte(), 0)
    }

    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingImportResult: MethodChannel.Result? = null
    private var pendingExportResult: MethodChannel.Result? = null
    private var pendingExportContent: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSharedPaths" -> result.success(buildSharedPaths())
                    "ensureSystemDictExtracted" -> extractSystemDictAsync(result)
                    "getImeStatus" -> result.success(queryImeStatus())
                    "openImeSettings" -> {
                        startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        })
                        result.success(true)
                    }
                    "showImePicker" -> {
                        val imm = getSystemService(INPUT_METHOD_SERVICE) as? InputMethodManager
                        imm?.showInputMethodPicker()
                        result.success(imm != null)
                    }
                    "notifyConfigUpdated" -> {
                        sendBroadcast(Intent(ACTION_RELOAD_CONFIG).setPackage(packageName))
                        result.success(null)
                    }
                    "pickImportFile" -> launchImportPicker(result)
                    "exportTextFile" -> {
                        val fileName = call.argument<String>("fileName") ?: "zhuo_user_lexicon.tsv"
                        val content = call.argument<String>("content") ?: ""
                        launchExportPicker(fileName, content, result)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun sharedUserDir(): File {
        val dir = File(filesDir, "zhuo_ime")
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    private fun isValidDictFile(file: File): Boolean {
        if (!file.exists() || file.length() < 64) return false
        return try {
            val header = ByteArray(8)
            file.inputStream().use { stream ->
                if (stream.read(header) != 8) return false
            }
            header.contentEquals(DICT_MAGIC)
        } catch (_: Exception) {
            false
        }
    }

    private fun isValidHandwritingFile(file: File): Boolean {
        if (!file.exists() || file.length() < 64) return false
        return try {
            val header = ByteArray(8)
            file.inputStream().use { stream ->
                if (stream.read(header) != 8) return false
            }
            header.contentEquals(HANDWRITING_MAGIC)
        } catch (_: Exception) {
            false
        }
    }

    private fun buildSharedPaths(): Map<String, Any> {
        val dir = sharedUserDir()
        val sysFile = File(dir, "system.zdict")
        val seedFile = File(dir, "seed.zdict")
        val hwFile = File(dir, "handwriting.zhand")
        if (!isValidDictFile(seedFile)) {
            copyAssetSync("flutter_assets/assets/dict/seed.zdict", seedFile)
        }
        if (!isValidHandwritingFile(hwFile)) {
            copyAssetSync("flutter_assets/assets/dict/handwriting.zhand", hwFile)
        }
        val sysValid = isValidDictFile(sysFile)
        return mapOf(
            "userDirPath" to dir.absolutePath,
            "systemDictPath" to sysFile.absolutePath,
            "seedDictPath" to seedFile.absolutePath,
            "needsExtract" to !sysValid,
            "handwritingModelPath" to if (isValidHandwritingFile(hwFile)) hwFile.absolutePath else ""
        )
    }

    private fun copyAssetSync(assetPath: String, target: File) {
        try {
            val tmp = File("${target.absolutePath}.tmp")
            assets.open(assetPath).use { input ->
                FileOutputStream(tmp).use { output ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val read = input.read(buf)
                        if (read <= 0) break
                        output.write(buf, 0, read)
                    }
                }
            }
            tmp.renameTo(target)
        } catch (_: Exception) {
        }
    }

    private fun extractSystemDictAsync(result: MethodChannel.Result) {
        val dir = sharedUserDir()
        val sysFile = File(dir, "system.zdict")
        if (isValidDictFile(sysFile)) {
            result.success(sysFile.absolutePath)
            return
        }
        ioExecutor.execute {
            copyAssetSync("flutter_assets/assets/dict/system.zdict", sysFile)
            val ok = isValidDictFile(sysFile)
            mainHandler.post {
                result.success(if (ok) sysFile.absolutePath else null)
            }
        }
    }

    private fun queryImeStatus(): Map<String, Any> {
        val imm = getSystemService(INPUT_METHOD_SERVICE) as? InputMethodManager
        val expectedPkg = packageName
        val enabled = imm?.enabledInputMethodList?.any { it.packageName == expectedPkg } ?: false
        val defaultIme = Settings.Secure.getString(contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD) ?: ""
        val selected = defaultIme.startsWith("$expectedPkg/")
        val summary = when {
            selected -> "卓输入法已启用并设为当前默认系统输入法"
            enabled -> "卓输入法已在系统启用，可点击下方按钮切换为默认输入法"
            else -> "请前往系统设置开启「卓输入法」，然后切换输入法即可全局使用"
        }
        return mapOf(
            "platformName" to "android",
            "isEnabledInSystem" to enabled,
            "isSelectedAsDefault" to selected,
            "supportsDirectImePicker" to true,
            "statusSummary" to summary
        )
    }

    private fun launchImportPicker(result: MethodChannel.Result) {
        pendingImportResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
        }
        startActivityForResult(intent, REQ_IMPORT_FILE)
    }

    private fun launchExportPicker(fileName: String, content: String, result: MethodChannel.Result) {
        pendingExportResult = result
        pendingExportContent = content
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "text/tab-separated-values"
            putExtra(Intent.EXTRA_TITLE, fileName)
        }
        startActivityForResult(intent, REQ_EXPORT_FILE)
    }

    @Deprecated("Handled for ActivityResult compatibility without extra dependencies")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_IMPORT_FILE) {
            val res = pendingImportResult
            pendingImportResult = null
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                res?.success(null)
                return
            }
            val uri = data.data!!
            ioExecutor.execute {
                val staged = stageUriToCache(uri)
                mainHandler.post { res?.success(staged) }
            }
        } else if (requestCode == REQ_EXPORT_FILE) {
            val res = pendingExportResult
            val body = pendingExportContent ?: ""
            pendingExportResult = null
            pendingExportContent = null
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                res?.success(false)
                return
            }
            val uri = data.data!!
            ioExecutor.execute {
                val ok = try {
                    contentResolver.openOutputStream(uri)?.use { stream ->
                        stream.write(body.toByteArray(Charsets.UTF_8))
                    }
                    true
                } catch (_: Exception) {
                    false
                }
                mainHandler.post { res?.success(ok) }
            }
        }
    }

    private fun stageUriToCache(uri: Uri): String? {
        return try {
            val target = File(cacheDir, "import_${System.currentTimeMillis()}.lexicon")
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(target).use { output ->
                    input.copyTo(output)
                }
            }
            target.absolutePath
        } catch (_: Exception) {
            null
        }
    }
}

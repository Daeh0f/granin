package dev.granin.app

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.OsConstants
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private var backupChannel: MethodChannel? = null
    private var backupCache: BackupCache? = null
    private var pendingRequest: DocumentRequest? = null
    private var backupInput: BackupInput? = null
    private var dictationHotkeyHost: DictationHotkeyHost? = null
    private var dictationChannel: DictationChannel? = null
    private var dictationModelInstaller: DictationModelInstaller? = null
    private var parserSettingsChannel: ParserSettingsChannel? = null
    private var autoTrackingDiagnosticsChannel: AutoTrackingDiagnosticsChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState?.getBoolean(MODEL_PICKER_PENDING) == true) {
            dictationModelInstaller?.restorePicker()
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putBoolean(MODEL_PICKER_PENDING, dictationModelInstaller?.picking == true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val modelInstaller = DictationModelInstaller(this)
        dictationModelInstaller = modelInstaller
        dictationChannel = DictationChannel(this, messenger, modelInstaller) { code ->
            dictationHotkeyHost?.let { DictationHotkey.captureFailed(it, code) }
        }
        if (!packageName.endsWith(".dictationprobe")) {
            dictationHotkeyHost = DictationHotkeyHost(this, messenger, modelInstaller)
        }
        parserSettingsChannel = ParserSettingsChannel(this, messenger)
        autoTrackingDiagnosticsChannel = AutoTrackingDiagnosticsChannel(this, messenger)
        val cache = BackupCache(cacheDir)
        backupCache = cache
        backupChannel = MethodChannel(messenger, BACKUP_CHANNEL)
            .also { channel ->
                channel.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "createTemporaryFile" -> {
                            try {
                                result.success(cache.createFile().path)
                            } catch (failure: Exception) {
                                result.reportFailure("temp_failed", failure)
                            }
                        }
                        "save" -> saveDocument(call.arguments as? String, cache, result)
                        "open" -> openDocument(cache, result)
                        "read" -> readDocument(call.arguments as? String, result)
                        "close" -> {
                            backupInput?.takeIf { it.id == call.arguments }?.let(::closeDocument)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        dictationHotkeyHost?.close()
        dictationHotkeyHost = null
        dictationChannel?.close()
        dictationChannel = null
        dictationModelInstaller?.close()
        dictationModelInstaller = null
        parserSettingsChannel?.close()
        parserSettingsChannel = null
        autoTrackingDiagnosticsChannel?.close()
        autoTrackingDiagnosticsChannel = null
        backupChannel?.setMethodCallHandler(null)
        backupChannel = null
        backupInput?.let(::closeDocument)
        val request = pendingRequest
        pendingRequest = null
        if (request?.copyStarted != true) backupCache?.close()
        backupCache = null
        request?.result?.error("activity_closed", "The backup screen was closed", null)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onStart() {
        super.onStart()
        dictationChannel?.onStart()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        dictationModelInstaller?.onResume()
        dictationHotkeyHost?.let { DictationHotkey.resume(it, intent) }
    }

    override fun onPause() {
        dictationModelInstaller?.onPause()
        dictationHotkeyHost?.let(DictationHotkey::pause)
        super.onPause()
    }

    override fun onStop() {
        dictationChannel?.onStop()
        super.onStop()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        dictationChannel?.onPermissionResult(requestCode)
        dictationHotkeyHost?.onPermissionResult(requestCode, grantResults)
    }

    private fun saveDocument(path: String?, cache: BackupCache, result: MethodChannel.Result) {
        val file = try {
            path?.let(cache::findFile)
        } catch (_: IOException) {
            null
        }
        if (file == null) {
            result.error("invalid_argument", "Expected a file from the backup cache", null)
            return
        }
        val date = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).format(Date())
        val intent = documentIntent(Intent.ACTION_CREATE_DOCUMENT, "application/json")
            .putExtra(Intent.EXTRA_TITLE, "granin-backup-$date.json")
        pickDocument(intent, SAVE_DOCUMENT, result, cache, "write_failed") { resolver, uri ->
            writeBackup(resolver, uri, file)
            displayName(resolver, uri) ?: UNKNOWN_DISPLAY_NAME
        }
    }

    private fun openDocument(cache: BackupCache, result: MethodChannel.Result) {
        // Providers can label the same JSON file with different MIME types.
        val intent = documentIntent(Intent.ACTION_OPEN_DOCUMENT, "*/*")
        pickDocument(intent, OPEN_DOCUMENT, result, cache, "read_failed") { resolver, uri ->
            val name = displayName(resolver, uri) ?: UNKNOWN_DISPLAY_NAME
            val input = resolver.openInputStream(uri) ?: throw IOException("No backup input stream")
            BackupInput(name, input)
        }
    }

    private fun readDocument(sourceId: String?, result: MethodChannel.Result) {
        val source = backupInput?.takeIf { it.id == sourceId }
        if (source == null) {
            result.error("read_failed", "The selected backup is closed", null)
            return
        }
        if (source.readResult != null) {
            result.error("busy", "A backup read is already in progress", null)
            return
        }
        source.readResult = result
        thread(name = "granin-backup-read") {
            val outcome = runCatching { source.read() }
            runOnUiThread {
                if (backupInput !== source) {
                    outcome.getOrNull()?.fill(0)
                    return@runOnUiThread
                }
                source.readResult = null
                val chunk = outcome.getOrNull()
                if (chunk == null) closeDocument(source)
                outcome.fold(
                    onSuccess = result::success,
                    onFailure = { result.reportFailure("read_failed", it) },
                )
            }
        }
    }

    private fun closeDocument(source: BackupInput) {
        backupInput = null
        source.readResult?.error("read_failed", "The selected backup is closed", null)
        source.readResult = null
        thread(name = "granin-backup-close") { source.close() }
    }

    @Suppress("DEPRECATION")
    private fun pickDocument(
        intent: Intent,
        requestCode: Int,
        result: MethodChannel.Result,
        cache: BackupCache,
        errorCode: String,
        accessDocument: (ContentResolver, Uri) -> Any,
    ) {
        if (pendingRequest != null || backupInput != null) {
            result.error("busy", "A backup operation is already in progress", null)
            return
        }
        pendingRequest = DocumentRequest(requestCode, result, cache, errorCode, accessDocument)
        try {
            startActivityForResult(intent, requestCode)
        } catch (_: RuntimeException) {
            pendingRequest = null
            result.error("picker_failed", "Couldn't open the Android document picker", null)
        }
    }

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (dictationModelInstaller?.onActivityResult(requestCode, resultCode, data) == true) return
        if (requestCode != OPEN_DOCUMENT && requestCode != SAVE_DOCUMENT) return
        val resolver = applicationContext.contentResolver
        val uri = data?.data?.takeIf { it.scheme == ContentResolver.SCHEME_CONTENT }
        val request = pendingRequest?.takeIf { it.requestCode == requestCode }
        if (request == null) {
            // Android can deliver a result after recreating the app process.
            if (requestCode == SAVE_DOCUMENT && resultCode == Activity.RESULT_OK && uri != null) {
                thread(name = "granin-backup-cleanup") { deleteCreatedDocument(resolver, uri) }
            }
            return
        }

        if (resultCode != Activity.RESULT_OK || uri == null) {
            pendingRequest = null
            if (resultCode == Activity.RESULT_CANCELED) request.result.success(null)
            else request.result.error("picker_failed", "The picker didn't return a document", null)
            return
        }

        request.copyStarted = true
        thread(name = "granin-backup-document") {
            val outcome = runCatching { request.accessDocument(resolver, uri) }
            runOnUiThread {
                if (pendingRequest === request) {
                    pendingRequest = null
                    outcome.fold(
                        onSuccess = { value ->
                            if (value is BackupInput) {
                                backupInput = value
                                request.result.success(mapOf("sourceId" to value.id, "displayName" to value.name))
                            } else {
                                request.result.success(value)
                            }
                        },
                        onFailure = { request.result.reportFailure(request.errorCode, it) },
                    )
                } else {
                    // A detached Flutter engine cannot take ownership of the backup.
                    (outcome.getOrNull() as? BackupInput)?.let { source ->
                        thread(name = "granin-backup-close") { source.close() }
                    }
                    request.cache.close()
                }
            }
        }
    }

    private class BackupInput(val name: String, private val input: InputStream) {
        val id = UUID.randomUUID().toString()
        var readResult: MethodChannel.Result? = null

        fun read(): ByteArray? {
            val buffer = ByteArray(64 * 1024)
            val count = input.read(buffer)
            return when {
                count < 0 -> null
                count == buffer.size -> buffer
                else -> buffer.copyOf(count).also { buffer.fill(0) }
            }
        }

        fun close() {
            runCatching { input.close() }
        }
    }

    private class DocumentRequest(
        val requestCode: Int,
        val result: MethodChannel.Result,
        val cache: BackupCache,
        val errorCode: String,
        val accessDocument: (ContentResolver, Uri) -> Any,
        var copyStarted: Boolean = false,
    )

    private companion object {
        const val BACKUP_CHANNEL = "dev.granin.app/backup_files"
        const val OPEN_DOCUMENT = 17031
        const val SAVE_DOCUMENT = 17032
        const val UNKNOWN_DISPLAY_NAME = "Выбранный файл"
        const val MODEL_PICKER_PENDING = "dictation_model_picker_pending"

        fun documentIntent(action: String, mimeType: String) = Intent(action).apply {
            type = mimeType
            addCategory(Intent.CATEGORY_OPENABLE)
            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
        }

        fun writeBackup(resolver: ContentResolver, uri: Uri, file: File) {
            try {
                val output = resolver.openOutputStream(uri, "wt") ?: throw IOException("No backup output stream")
                output.use { destination -> file.inputStream().use { it.copyTo(destination) } }
            } catch (failure: Exception) {
                deleteCreatedDocument(resolver, uri)
                throw failure
            }
        }

        fun deleteCreatedDocument(resolver: ContentResolver, uri: Uri) {
            // ACTION_CREATE_DOCUMENT creates a new file, so cleanup preserves any prior copy.
            runCatching { DocumentsContract.deleteDocument(resolver, uri) }
        }

        fun MethodChannel.Result.reportFailure(code: String, failure: Throwable) {
            val noSpace = generateSequence(failure) { it.cause }.any {
                (it is ErrnoException && it.errno in listOf(OsConstants.ENOSPC, OsConstants.EDQUOT)) ||
                    it.message?.let { message -> "ENOSPC" in message || "EDQUOT" in message } == true
            }
            if (noSpace) error("no_space", "Not enough space for the backup file", null)
            else error(code, "Couldn't access the backup file", null)
        }

        fun displayName(resolver: ContentResolver, uri: Uri): String? {
            return try {
                val columns = arrayOf(OpenableColumns.DISPLAY_NAME)
                resolver.query(uri, columns, null, null, null)?.use { cursor ->
                    val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (index >= 0 && cursor.moveToFirst()) {
                        cursor.getString(index)?.takeIf { it.isNotBlank() }
                    } else {
                        null
                    }
                }
            } catch (_: RuntimeException) {
                null
            }
        }
    }
}

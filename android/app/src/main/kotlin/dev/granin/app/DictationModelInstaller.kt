package dev.granin.app

import android.app.Activity
import android.app.AlertDialog
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.text.format.Formatter
import android.widget.Toast
import java.io.IOException
import java.util.concurrent.Executors

internal class DictationModelInstaller(private val activity: Activity) {
    private val setup = shared(activity)
    private var dialog: AlertDialog? = null
    private var dialogStage = Stage.IDLE
    private var resumed = false

    val picking get() = setup.stage == Stage.PICKING

    fun restorePicker() {
        if (setup.stage == Stage.IDLE) setup.stage = Stage.PICKING
    }

    fun requireInstallation(): Boolean = setup.request()

    fun onResume() {
        resumed = true
        setup.render = ::render
        if (!setup.wasOffered) setup.request()
        render()
    }

    fun onPause() {
        resumed = false
        if (setup.render == ::render) setup.render = null
        dismissDialog()
    }

    fun close() {
        if (resumed) onPause()
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_MODEL) return false
        // The system can deliver the selection to a recreated activity.
        if (resultCode != Activity.RESULT_OK) {
            setup.finish()
        } else {
            val uri = data?.data?.takeIf { it.scheme == ContentResolver.SCHEME_CONTENT }
            if (uri == null) setup.finish(R.string.dictation_model_import_failed)
            else setup.install(uri)
        }
        return true
    }

    private fun render() {
        if (!resumed || activity.isFinishing) return
        setup.notice?.let {
            Toast.makeText(activity.applicationContext, it, Toast.LENGTH_LONG).show()
            setup.notice = null
        }
        if (dialogStage != setup.stage) dismissDialog()
        if (setup.stage == Stage.OFFER && dialog == null) showOffer()
        if (setup.stage == Stage.TRANSFERRING && setup.showProgress) showProgress()
    }

    private fun showOffer() {
        dialogStage = Stage.OFFER
        dialog = AlertDialog.Builder(activity)
            .setTitle(R.string.dictation_model_title)
            .setMessage(R.string.dictation_model_explanation)
            .setNegativeButton(R.string.dictation_model_later, null)
            .setNeutralButton(R.string.dictation_model_choose) { _, _ -> openPicker() }
            .setPositiveButton(R.string.dictation_model_download) { _, _ -> setup.download() }
            .setOnDismissListener {
                dialog = null
                setup.finish()
            }
            .show()
        setup.markOffered()
    }

    private fun showProgress() {
        val progress = setup.progress
        val message = if (progress == null) {
            activity.getString(R.string.dictation_model_installing)
        } else if (progress.total != null && progress.received >= progress.total) {
            activity.getString(R.string.dictation_model_verifying)
        } else if (progress.total != null) {
            val percentage = (100 * progress.received / progress.total).toInt().coerceIn(0, 100)
            activity.getString(R.string.dictation_model_download_percent, percentage)
        } else {
            activity.getString(
                R.string.dictation_model_download_received,
                Formatter.formatShortFileSize(activity, progress.received),
            )
        }
        if (dialog != null) {
            dialog?.setMessage(message)
            return
        }
        dialogStage = Stage.TRANSFERRING
        dialog = AlertDialog.Builder(activity)
            .setTitle(R.string.dictation_model_title)
            .setMessage(message)
            .setNegativeButton(R.string.dictation_model_hide, null)
            .setOnDismissListener {
                setup.showProgress = false
                dialog = null
            }
            .show()
    }

    private fun dismissDialog() {
        dialog?.setOnDismissListener(null)
        dialog?.dismiss()
        dialog = null
        dialogStage = Stage.IDLE
    }

    @Suppress("DEPRECATION")
    private fun openPicker() {
        setup.stage = Stage.PICKING
        render()
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .putExtra(Intent.EXTRA_LOCAL_ONLY, true)
        try {
            activity.startActivityForResult(intent, REQUEST_MODEL)
        } catch (_: RuntimeException) {
            setup.finish(R.string.dictation_model_picker_failed)
        }
    }

    // Keep an active operation and its result through activity recreation within this process.
    private class Setup(private val context: Context) {
        private val store = DictationModelStore(context)
        private val preferences = context.getSharedPreferences("dictation_model", Context.MODE_PRIVATE)
        private val main = Handler(Looper.getMainLooper())
        private val worker = Executors.newSingleThreadExecutor { Thread(it, "granin-dictation-model") }
        var stage = Stage.IDLE
        var render: (() -> Unit)? = null
        var notice: Int? = null
        var progress: Progress? = null
        var showProgress = false
        val wasOffered get() = preferences.getBoolean("offered", false)

        fun markOffered() = preferences.edit().putBoolean("offered", true).apply()

        fun request(): Boolean {
            if (stage != Stage.IDLE) return true
            if (store.isInstalled()) return false
            stage = Stage.CHECKING_LOCAL
            worker.execute {
                val installed = runCatching { store.migrateBundledModel() }.getOrDefault(false)
                main.post {
                    if (installed) finish(readyMessage())
                    else {
                        stage = Stage.OFFER
                        render?.invoke()
                    }
                }
            }
            return true
        }

        fun install(uri: Uri) {
            transfer(R.string.dictation_model_import_failed) {
                val stream = context.contentResolver.openInputStream(uri) ?: throw IOException("No model input stream")
                stream.use(store::install)
            }
        }

        fun download() {
            transfer(R.string.dictation_model_download_failed, Progress(0, null)) {
                var lastUpdate = 0L
                store.downloadAndInstall { received, total ->
                    val now = SystemClock.elapsedRealtime()
                    if (now - lastUpdate >= 250 || received == total) {
                        lastUpdate = now
                        main.post {
                            progress = Progress(received, total?.takeIf { it > 0 })
                            render?.invoke()
                        }
                    }
                }
            }
        }

        fun finish(message: Int? = null) {
            stage = Stage.IDLE
            progress = null
            showProgress = false
            notice = message
            render?.invoke()
        }

        private fun transfer(failureMessage: Int, initialProgress: Progress? = null, action: () -> Unit) {
            stage = Stage.TRANSFERRING
            showProgress = true
            progress = initialProgress
            render?.invoke()
            worker.execute {
                val message = try {
                    action()
                    readyMessage()
                } catch (_: InvalidDictationModelException) {
                    if (initialProgress == null) R.string.dictation_model_invalid else failureMessage
                } catch (_: Exception) {
                    failureMessage
                }
                main.post { finish(message) }
            }
        }

        private fun readyMessage() = if (context.packageName.endsWith(".dictationprobe")) {
            R.string.dictation_model_probe_ready
        } else {
            R.string.dictation_model_ready
        }
    }

    private class Progress(val received: Long, val total: Long?)

    private enum class Stage { IDLE, CHECKING_LOCAL, OFFER, PICKING, TRANSFERRING }

    companion object {
        private const val REQUEST_MODEL = 17035
        private var setup: Setup? = null

        private fun shared(context: Context): Setup = setup ?: Setup(context.applicationContext).also { setup = it }

        fun blocksHotkey(activityVisible: Boolean): Boolean = when (setup?.stage) {
            Stage.PICKING -> true
            Stage.CHECKING_LOCAL, Stage.OFFER, Stage.TRANSFERRING -> activityVisible
            Stage.IDLE, null -> false
        }
    }
}

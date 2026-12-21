package dev.granin.app

import android.Manifest
import android.app.AlertDialog
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.widget.Toast
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

// Service, activity lifecycle and Flutter channel callbacks all run on the main thread.
internal object DictationHotkey {
    private val main = Handler(Looper.getMainLooper())
    private var foreground: DictationHotkeyHost? = null
    private var session: Session? = null
    private var nextId = 0
    private var deferredReturn: DeferredReturn? = null

    fun canUse(context: Context): Boolean =
        context.getSystemService(PowerManager::class.java).isInteractive &&
            !context.getSystemService(KeyguardManager::class.java).isKeyguardLocked

    fun begin(context: Context): Int? {
        if (session != null || DictationModelInstaller.blocksHotkey(foreground != null)) return null
        val current = Session(
            id = ++nextId,
            returnToPreviousTask = foreground == null,
            needsModel = !DictationModelStore(context).isInstalled(),
            setup = context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED,
        )
        deferredReturn = null
        session = current
        scheduleTimeout(current, START_TIMEOUT_MILLIS)
        val host = foreground
        if (host != null) {
            startIfReady(host, current)
        } else {
            try {
                val token = UUID.randomUUID().toString()
                current.launchToken = token
                context.startActivity(
                    Intent(context, MainActivity::class.java).putExtra(LAUNCH_TOKEN, token).addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP,
                    ),
                )
            } catch (_: RuntimeException) {
                finish(current)
                return null
            }
        }
        return current.id
    }

    fun resume(host: DictationHotkeyHost, intent: Intent) {
        foreground = host
        val token = intent.getStringExtra(LAUNCH_TOKEN)
        intent.removeExtra(LAUNCH_TOKEN)
        val deferred = deferredReturn
        deferredReturn = null
        if (deferred != null && deferred.token == token && SystemClock.uptimeMillis() < deferred.expiresAt) {
            host.returnToPreviousTask()
            return
        }
        session?.let { startIfReady(host, it) }
    }

    fun pause(host: DictationHotkeyHost) {
        if (foreground === host) foreground = null
        val current = session?.takeIf { it.host === host } ?: return
        if (!current.setup && !current.released) cancel(current, returnToPreviousTask = false)
    }

    fun ready(host: DictationHotkeyHost) {
        val current = session ?: return
        if (foreground === host) startIfReady(host, current)
    }

    fun close(host: DictationHotkeyHost) {
        if (foreground === host) foreground = null
        session?.takeIf { it.host === host }?.let(::finish)
    }

    fun release(id: Int, cancelled: Boolean) {
        val current = session?.takeIf { it.id == id } ?: return
        if (current.needsModel) {
            if (cancelled) finish(current, returnToPreviousTask = true)
            return
        }
        if (current.setup) {
            if (cancelled) {
                current.host?.dismissPermissionExplanation()
                finish(current, returnToPreviousTask = true)
            }
            return
        }
        if (cancelled || !current.recording || current.host?.canUse != true) {
            cancel(current)
            return
        }
        current.released = true
        main.removeCallbacksAndMessages(current)
        main.postDelayed({
            if (session === current) {
                send(current, "timeout")
                main.postDelayed({
                    if (session === current) finish(current, returnToPreviousTask = true)
                }, current, TIMEOUT_ACK_MILLIS)
            }
        }, current, PROCESS_TIMEOUT_MILLIS)
        send(current, "up")
    }

    fun cancelHold() {
        val current = session ?: return
        if (!current.released && !current.setup) cancel(current, returnToPreviousTask = false)
    }

    fun feedback(host: DictationHotkeyHost, id: Int?, kind: String?, code: String?) {
        val current = session?.takeIf { it.id == id && it.host === host && !it.setup } ?: return
        when (kind) {
            "ready" -> {
                if (current.recording) return
                if (foreground !== host || !host.canUse) {
                    cancel(current, returnToPreviousTask = false)
                    return
                }
                current.recording = true
                scheduleTimeout(current, CAPTURE_TIMEOUT_MILLIS)
                host.play(DictationCue.READY)
            }
            "success" -> {
                host.play(DictationCue.SAVED)
                finish(current, returnToPreviousTask = true)
            }
            "review" -> {
                host.play(DictationCue.REVIEW)
                finish(current, returnToPreviousTask = true)
            }
            "error" -> {
                host.reportError(code)
                finish(current)
            }
            "cancelled" -> finish(current, returnToPreviousTask = true)
        }
    }

    fun captureFailed(host: DictationHotkeyHost, code: String?) {
        val current = session?.takeIf { it.host === host && !it.setup && !it.released } ?: return
        host.reportError(code)
        cancel(current, returnToPreviousTask = false)
    }

    fun setupFinished(host: DictationHotkeyHost) {
        session?.takeIf { it.setup && it.host === host }?.let(::finish)
    }

    private fun startIfReady(host: DictationHotkeyHost, current: Session) {
        if (current.host != null) return
        if (!host.canUse) {
            finish(current)
            return
        }
        if (host.requireModelInstallation() || current.needsModel) {
            finish(current)
        } else if (current.setup) {
            current.host = host
            main.removeCallbacksAndMessages(current)
            host.explainMicrophonePermission()
        } else if (host.dartReady) {
            current.host = host
            send(current, "down")
        }
    }

    private fun scheduleTimeout(current: Session, delayMillis: Long) {
        main.removeCallbacksAndMessages(current)
        main.postDelayed({
            if (session === current) {
                current.host?.reportError(if (current.recording && !current.released) "recording_too_long" else null)
                cancel(current, returnToPreviousTask = false)
            }
        }, current, delayMillis)
    }

    private fun send(current: Session, phase: String) {
        current.host?.send(current.id, phase) {
            if (session === current && (phase == "down" || phase == "up")) {
                current.host?.reportError(null)
                finish(current)
            }
        }
    }

    private fun cancel(current: Session, returnToPreviousTask: Boolean = true) {
        send(current, "cancel")
        finish(current, returnToPreviousTask)
    }

    private fun finish(current: Session, returnToPreviousTask: Boolean = false) {
        main.removeCallbacksAndMessages(current)
        session = null
        val host = current.host ?: foreground
        if (!returnToPreviousTask || !current.returnToPreviousTask) return
        if (host == null) {
            current.launchToken?.let {
                deferredReturn = DeferredReturn(it, SystemClock.uptimeMillis() + START_TIMEOUT_MILLIS)
            }
        } else if (foreground === host) {
            host.returnToPreviousTask()
        }
    }

    private class Session(
        val id: Int,
        val returnToPreviousTask: Boolean,
        val needsModel: Boolean,
        val setup: Boolean,
    ) {
        var host: DictationHotkeyHost? = null
        var launchToken: String? = null
        var recording = false
        var released = false
    }

    private class DeferredReturn(val token: String, val expiresAt: Long)

    private const val LAUNCH_TOKEN = "dev.granin.app.DICTATION_LAUNCH_TOKEN"
    private const val START_TIMEOUT_MILLIS = 20_000L
    private const val CAPTURE_TIMEOUT_MILLIS = 26_000L
    private const val PROCESS_TIMEOUT_MILLIS = 60_000L
    private const val TIMEOUT_ACK_MILLIS = 15_000L
}

internal class DictationHotkeyHost(
    private val activity: MainActivity,
    messenger: BinaryMessenger,
    private val modelInstaller: DictationModelInstaller,
) {
    private val channel = MethodChannel(messenger, "granin/dictation_hotkey")
    private val cues = DictationCues(activity.applicationContext)
    private var explanation: AlertDialog? = null
    private var permissionInFlight = false
    var dartReady = false
        private set
    val canUse get() = DictationHotkey.canUse(activity)

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "ready" -> {
                    dartReady = true
                    result.success(null)
                    DictationHotkey.ready(this)
                }
                "feedback" -> {
                    DictationHotkey.feedback(this, call.argument("id"), call.argument("kind"), call.argument("code"))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun send(id: Int, phase: String, onFailure: () -> Unit) {
        channel.invokeMethod("gesture", mapOf("id" to id, "phase" to phase), object : MethodChannel.Result {
            override fun success(result: Any?) = Unit
            override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) = onFailure()
            override fun notImplemented() = onFailure()
        })
    }

    fun play(cue: DictationCue) = cues.play(cue)

    fun requireModelInstallation() = modelInstaller.requireInstallation()

    fun returnToPreviousTask() {
        if (canUse) activity.moveTaskToBack(true)
    }

    fun reportError(code: String?) {
        if (code == "model_setup") return
        val message = when (code) {
            "model_missing" -> R.string.dictation_model_missing
            "permission_denied" -> R.string.dictation_microphone_denied
            "empty_transcript" -> R.string.dictation_empty
            "recording_too_long" -> R.string.dictation_too_long
            "processing_timeout" -> R.string.dictation_processing_timeout
            else -> R.string.dictation_failed
        }
        toast(message)
    }

    fun explainMicrophonePermission() {
        val preferences = activity.getSharedPreferences("dictation_permission", Context.MODE_PRIVATE)
        val requiresSettings = preferences.getBoolean("asked", false) &&
            !activity.shouldShowRequestPermissionRationale(Manifest.permission.RECORD_AUDIO)
        explanation = AlertDialog.Builder(activity)
            .setTitle(R.string.dictation_microphone_title)
            .setMessage(if (requiresSettings) R.string.dictation_microphone_denied else R.string.dictation_microphone_explanation)
            .setNegativeButton(android.R.string.cancel, null)
            .setPositiveButton(
                if (requiresSettings) R.string.dictation_microphone_settings else R.string.dictation_microphone_continue,
            ) { _, _ ->
                if (requiresSettings) {
                    runCatching {
                        activity.startActivity(
                            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", activity.packageName, null)),
                        )
                    }.onFailure { reportError("permission_denied") }
                } else {
                    permissionInFlight = true
                    try {
                        activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST_HOTKEY_MICROPHONE)
                    } catch (_: RuntimeException) {
                        permissionInFlight = false
                        reportError("permission_denied")
                    }
                }
            }
            .setOnDismissListener {
                explanation = null
                if (!permissionInFlight) DictationHotkey.setupFinished(this)
            }
            .show()
    }

    fun dismissPermissionExplanation() = explanation?.dismiss()

    fun onPermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != REQUEST_HOTKEY_MICROPHONE || !permissionInFlight) return
        permissionInFlight = false
        if (grantResults.isNotEmpty()) {
            val granted = grantResults[0] == PackageManager.PERMISSION_GRANTED
            activity.getSharedPreferences("dictation_permission", Context.MODE_PRIVATE).edit()
                .putBoolean("asked", !granted)
                .apply()
            if (granted) toast(R.string.dictation_microphone_retry)
            else reportError("permission_denied")
        }
        DictationHotkey.setupFinished(this)
    }

    fun close() {
        channel.setMethodCallHandler(null)
        DictationHotkey.close(this)
        explanation?.dismiss()
        cues.close()
    }

    private fun toast(message: Int) = Toast.makeText(activity.applicationContext, message, Toast.LENGTH_LONG).show()

    private companion object {
        const val REQUEST_HOTKEY_MICROPHONE = 17034
    }
}

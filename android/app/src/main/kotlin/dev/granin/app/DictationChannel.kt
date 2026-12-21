package dev.granin.app

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference

internal class DictationChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
    private val modelInstaller: DictationModelInstaller,
    private val onCaptureFailure: (String?) -> Unit = {},
) {
    private val channel = MethodChannel(messenger, "granin/dictation")
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "granin-dictation") }
    private val recognizer = DictationRecognizer(activity.applicationContext)
    private var session: Session? = null
    private var permissionInFlight = false
    private var visible = false

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> start(result)
                "stop" -> stop(result)
                "cancel" -> {
                    cancel()
                    result.success(null)
                }
                "setSecure" -> {
                    val enabled = call.arguments as? Boolean
                    if (enabled == null) result.error("invalid_argument", "Expected a Boolean", null)
                    else {
                        setSecure(enabled)
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun onStart() {
        visible = true
    }

    fun onStop() {
        visible = false
        cancel()
    }

    fun onPermissionResult(requestCode: Int) {
        if (requestCode != REQUEST_MICROPHONE || !permissionInFlight) return
        permissionInFlight = false
        val pending = session ?: return
        if (!hasPermission()) {
            session = null
            pending.startResult?.error("permission_denied", "Microphone permission is required", null)
        } else {
            startWorker(pending)
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        onStop()
        setSecure(false)
        worker.execute { recognizer.close() }
        worker.shutdown()
    }

    private fun setSecure(enabled: Boolean) {
        val secure = WindowManager.LayoutParams.FLAG_SECURE
        if (enabled) activity.window.addFlags(secure)
        else activity.window.clearFlags(secure)
    }

    private fun start(result: MethodChannel.Result) {
        if (!visible) {
            result.error("recording_failed", "Dictation requires a visible activity", null)
            return
        }
        if (session != null || permissionInFlight) {
            result.error("busy", "A dictation session is already in progress", null)
            return
        }
        if (modelInstaller.requireInstallation()) {
            result.error("model_setup", "The model must be installed before recording", null)
            return
        }
        val pending = Session(result)
        session = pending
        if (hasPermission()) {
            startWorker(pending)
            return
        }
        permissionInFlight = true
        try {
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST_MICROPHONE)
        } catch (_: RuntimeException) {
            permissionInFlight = false
            session = null
            result.error("permission_denied", "Couldn't request microphone permission", null)
        }
    }

    private fun startWorker(pending: Session) {
        pending.workerActive = true
        worker.execute {
            val outcome = runCatching {
                recognizer.prepare()
                if (pending.command.get() == RecordingCommand.CANCEL) return@runCatching ""
                DictationAudio().capture(
                    AndroidMicrophone(),
                    pending.command::get,
                    { main.post { reportStarted(pending) } },
                    { samples, size ->
                        recognizer.transcribe(samples, size) {
                            pending.command.get() == RecordingCommand.CANCEL
                        }.trim().ifEmpty {
                            throw DictationCaptureException("empty_transcript", "No speech was recognized")
                        }
                    },
                )
            }
            main.post { reportFinished(pending, outcome) }
        }
    }

    private fun reportStarted(pending: Session) {
        if (session !== pending || pending.command.get() == RecordingCommand.CANCEL) return
        val result = pending.startResult
        pending.startResult = null
        result?.success(null)
    }

    private fun stop(result: MethodChannel.Result) {
        val pending = session
        if (pending == null || pending.startResult != null || pending.command.get() == RecordingCommand.CANCEL) {
            result.error("not_recording", "No dictation is recording", null)
            return
        }
        if (!pending.command.compareAndSet(RecordingCommand.RECORD, RecordingCommand.STOP)) {
            result.error("busy", "Dictation is already finishing", null)
            return
        }
        val failure = pending.recordingFailure
        if (failure != null) {
            session = null
            result.reportFailure(failure)
        } else {
            pending.stopResult = result
        }
    }

    private fun cancel() {
        val pending = session ?: return
        pending.command.set(RecordingCommand.CANCEL)
        pending.startResult?.error("cancelled", "Dictation was cancelled", null)
        pending.stopResult?.error("cancelled", "Dictation was cancelled", null)
        pending.startResult = null
        pending.stopResult = null
        if (!pending.workerActive) session = null
    }

    private fun reportFinished(pending: Session, outcome: Result<String>) {
        if (session !== pending) return
        pending.workerActive = false
        val failure = outcome.exceptionOrNull()
        val result = pending.stopResult ?: pending.startResult
        if (result == null && pending.command.get() == RecordingCommand.RECORD && failure != null) {
            pending.recordingFailure = failure
            onCaptureFailure((failure as? DictationCaptureException)?.code)
            return
        }
        session = null
        if (failure != null) result?.reportFailure(failure)
        else result?.success(outcome.getOrThrow())
    }

    private fun hasPermission() =
        activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    private fun MethodChannel.Result.reportFailure(failure: Throwable) {
        when (failure) {
            is DictationCaptureException -> error(failure.code, failure.message, null)
            is DictationRecognitionException -> error(failure.code, "Local speech recognition failed", null)
            is SecurityException -> error("permission_denied", "Microphone permission is required", null)
            else -> error("recording_failed", "Couldn't capture microphone audio", null)
        }
    }

    private class Session(var startResult: MethodChannel.Result?) {
        val command = AtomicReference(RecordingCommand.RECORD)
        var workerActive = false
        var stopResult: MethodChannel.Result? = null
        var recordingFailure: Throwable? = null
    }

    private companion object {
        const val REQUEST_MICROPHONE = 17033
    }
}

package dev.granin.app

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import org.json.JSONObject

internal class AutoTrackingDiagnosticsChannel(context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(
        messenger,
        "dev.granin.app/auto_tracking_diagnostics",
        StandardMethodCodec.INSTANCE,
        messenger.makeBackgroundTaskQueue(),
    )

    init {
        val app = context.applicationContext
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getState" -> result.success(AutoTrackingDiagnostics.getState(app))
                    "setEnabled" -> {
                        val enabled = requireNotNull(call.arguments as? Boolean)
                        result.success(AutoTrackingDiagnostics.setEnabled(app, enabled))
                    }
                    "clear" -> result.success(AutoTrackingDiagnostics.clear(app))
                    "record" -> {
                        val decision = JSONObject()
                            .put("reportId", requireNotNull(call.argument<String>("reportId")))
                            .put("transcript", requireNotNull(call.argument<String>("transcript")))
                            .put("projectId", requireNotNull(call.argument<String>("projectId")))
                            .put("projectName", requireNotNull(call.argument<String>("projectName")))
                            .put("minutes", requireNotNull(call.argument<Number>("minutes")).toLong())
                            .put("date", requireNotNull(call.argument<String>("date")))
                        AutoTrackingDiagnostics.record(
                            app,
                            requireNotNull(call.argument<String>("generation")),
                            decision,
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("auto_tracking_diagnostics_unavailable", null, null)
            }
        }
    }

    fun close() = channel.setMethodCallHandler(null)
}

package dev.granin.app

import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.IntentFilter
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent

class DictationHotkeyService : AccessibilityService() {
    private val handler = Handler(Looper.getMainLooper())
    private var press: Press? = null
    private var listeningForScreenOff = false
    private val screenOff = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            press?.let(::clearPress)
            DictationHotkey.cancelHold()
        }
    }

    override fun onServiceConnected() {
        if (listeningForScreenOff) return
        val filter = IntentFilter(Intent.ACTION_SCREEN_OFF)
        if (android.os.Build.VERSION.SDK_INT >= 33) {
            registerReceiver(screenOff, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(screenOff, filter)
        }
        listeningForScreenOff = true
    }

    override fun onKeyEvent(event: KeyEvent): Boolean {
        if (event.keyCode != KeyEvent.KEYCODE_VOLUME_DOWN) return false
        return when (event.action) {
            KeyEvent.ACTION_DOWN -> handleDown(event)
            KeyEvent.ACTION_UP -> handleUp(event)
            else -> false
        }
    }

    private fun handleDown(event: KeyEvent): Boolean {
        val existing = press
        if (existing?.matches(event) == true) return true
        if (event.repeatCount != 0 || !DictationHotkey.canUse(this)) return false
        if (existing != null) {
            if (existing.deviceId != event.deviceId) return false
            clearPress(existing)
            DictationHotkey.cancelHold()
        }
        val next = Press(event.deviceId, event.downTime)
        press = next
        // Schedule using the input event's monotonic clock, even after dispatch latency.
        handler.postAtTime(
            { startHold(next) },
            next,
            maxOf(SystemClock.uptimeMillis(), event.downTime + HOLD_MILLIS),
        )
        handler.postAtTime({
            if (press === next) {
                clearPress(next)
                DictationHotkey.cancelHold()
            }
        }, next, SystemClock.uptimeMillis() + LOST_RELEASE_MILLIS)
        return true
    }

    private fun startHold(current: Press) {
        if (press !== current || !DictationHotkey.canUse(this)) return
        current.sessionId = DictationHotkey.begin(this)
    }

    private fun handleUp(event: KeyEvent): Boolean {
        val current = press?.takeIf { it.matches(event) } ?: return false
        clearPress(current)
        val short = event.eventTime - event.downTime < HOLD_MILLIS
        current.sessionId?.let { DictationHotkey.release(it, event.isCanceled || short) }
        if (!event.isCanceled && short) {
            runCatching {
                getSystemService(AudioManager::class.java).adjustSuggestedStreamVolume(
                    AudioManager.ADJUST_LOWER,
                    AudioManager.USE_DEFAULT_STREAM_TYPE,
                    AudioManager.FLAG_SHOW_UI or AudioManager.FLAG_PLAY_SOUND,
                )
            }
        }
        return true
    }

    private fun clearPress(current: Press) {
        handler.removeCallbacksAndMessages(current)
        press = null
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) = Unit

    override fun onInterrupt() {
        press?.let(::clearPress)
        DictationHotkey.cancelHold()
    }

    override fun onUnbind(intent: Intent?): Boolean {
        disconnect()
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        disconnect()
        super.onDestroy()
    }

    private fun disconnect() {
        onInterrupt()
        if (listeningForScreenOff) {
            unregisterReceiver(screenOff)
            listeningForScreenOff = false
        }
    }

    private class Press(val deviceId: Int, val downTime: Long) {
        var sessionId: Int? = null

        fun matches(event: KeyEvent) = deviceId == event.deviceId && downTime == event.downTime
    }

    private companion object {
        const val HOLD_MILLIS = 350L
        const val LOST_RELEASE_MILLIS = 60_000L
    }
}

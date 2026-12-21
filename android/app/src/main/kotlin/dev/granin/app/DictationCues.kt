package dev.granin.app

import android.app.NotificationManager
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import java.util.concurrent.atomic.AtomicBoolean

internal enum class DictationCue(val resourceId: Int) {
    READY(R.raw.dictation_ready),
    SAVED(R.raw.dictation_saved),
    REVIEW(R.raw.dictation_review),
}

internal class DictationCues(context: Context) : AutoCloseable {
    private val appContext = context.applicationContext
    private val audioManager = appContext.getSystemService(AudioManager::class.java)
    private val notificationManager = appContext.getSystemService(NotificationManager::class.java)
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()
    private val thread = HandlerThread("granin-dictation-cues").apply { start() }
    private val handler = Handler(thread.looper)
    private val closed = AtomicBoolean(false)

    // Both the queue and MediaPlayer callbacks belong to the playback thread.
    private val pending = ArrayDeque<DictationCue>()
    private var active: MediaPlayer? = null

    fun play(cue: DictationCue) {
        handler.post {
            if (closed.get()) return@post
            pending.addLast(cue)
            playNext()
        }
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        handler.post {
            pending.clear()
            active?.release()
            active = null
            thread.quitSafely()
        }
    }

    private fun playNext() {
        if (active != null) return
        while (!closed.get() && pending.isNotEmpty()) {
            val cue = pending.removeFirst()
            try {
                if (!audible()) continue
                val player = MediaPlayer.create(
                    appContext, cue.resourceId, attributes, AudioManager.AUDIO_SESSION_ID_GENERATE,
                )
                if (player == null) {
                    Log.w(TAG, "Could not prepare dictation cue $cue")
                    continue
                }
                active = player
                player.setOnCompletionListener(::finish)
                player.setOnErrorListener { failed, what, extra ->
                    Log.w(TAG, "Could not play dictation cue $cue ($what, $extra)")
                    finish(failed)
                    true
                }
                // System audio settings may have changed while preparing the resource.
                if (!closed.get() && audible()) {
                    player.start()
                    return
                }
            } catch (error: RuntimeException) {
                Log.w(TAG, "Could not play dictation cue $cue", error)
            }
            active?.release()
            active = null
        }
    }

    private fun audible(): Boolean =
        audioManager?.getRingerMode() == AudioManager.RINGER_MODE_NORMAL &&
            notificationManager?.currentInterruptionFilter == NotificationManager.INTERRUPTION_FILTER_ALL

    private fun finish(player: MediaPlayer) {
        if (active !== player) return
        player.release()
        active = null
        playNext()
    }

    private companion object {
        const val TAG = "DictationCues"
    }
}

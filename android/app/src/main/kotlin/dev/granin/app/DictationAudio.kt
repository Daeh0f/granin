package dev.granin.app

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import java.util.concurrent.TimeUnit

internal class DictationCaptureException(val code: String, message: String) : Exception(message)

internal enum class RecordingCommand { RECORD, STOP, CANCEL }

internal interface Microphone : AutoCloseable {
    fun start()
    fun read(samples: ShortArray, offset: Int, length: Int): Int
}

internal const val DICTATION_SAMPLE_RATE = 16_000
private const val READ_SAMPLES = DICTATION_SAMPLE_RATE / 50
private const val MAX_SAMPLES = DICTATION_SAMPLE_RATE * 25
private val NO_AUDIO_TIMEOUT = TimeUnit.SECONDS.toNanos(2)

internal class DictationAudio(private val capacity: Int = MAX_SAMPLES) {
    private val samples = ShortArray(capacity)

    fun <T> capture(
        microphone: Microphone,
        command: () -> RecordingCommand,
        onStarted: () -> Unit,
        recognize: (ShortArray, Int) -> T,
    ): T {
        var size = 0
        try {
            microphone.use { source ->
                if (command() == RecordingCommand.CANCEL) throw cancelled()
                source.start()
                onStarted()
                var lastRead = System.nanoTime()
                while (command() == RecordingCommand.RECORD) {
                    val count = source.read(samples, size, minOf(READ_SAMPLES, capacity - size))
                    when {
                        count < 0 -> throw DictationCaptureException("recording_failed", "Microphone read failed")
                        count > 0 -> {
                            size += count
                            if (size == capacity) {
                                throw DictationCaptureException("recording_too_long", "Dictation reached 25 seconds")
                            }
                            lastRead = System.nanoTime()
                        }
                        System.nanoTime() - lastRead >= NO_AUDIO_TIMEOUT -> {
                            throw DictationCaptureException("recording_failed", "Microphone stopped delivering audio")
                        }
                        else -> Thread.sleep(10)
                    }
                }
            }
            if (command() == RecordingCommand.CANCEL) throw cancelled()
            if ((0 until size).none { samples[it] != 0.toShort() }) {
                throw DictationCaptureException("empty_transcript", "No audio was recorded")
            }
            return recognize(samples, size)
        } finally {
            samples.fill(0)
        }
    }

    private fun cancelled() = DictationCaptureException("cancelled", "Dictation was cancelled")
}

internal class AndroidMicrophone @SuppressLint("MissingPermission") constructor() : Microphone {
    private val recorder: AudioRecord

    init {
        val channels = AudioFormat.CHANNEL_IN_MONO
        val encoding = AudioFormat.ENCODING_PCM_16BIT
        val minimum = AudioRecord.getMinBufferSize(DICTATION_SAMPLE_RATE, channels, encoding)
        check(minimum > 0) { "16 kHz PCM capture is unavailable" }
        recorder = AudioRecord(
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
            DICTATION_SAMPLE_RATE,
            channels,
            encoding,
            maxOf(minimum, READ_SAMPLES * Short.SIZE_BYTES * 4),
        )
    }

    override fun start() {
        check(recorder.state == AudioRecord.STATE_INITIALIZED) { "Microphone initialization failed" }
        recorder.startRecording()
        check(recorder.recordingState == AudioRecord.RECORDSTATE_RECORDING) { "Microphone did not start" }
    }

    override fun read(samples: ShortArray, offset: Int, length: Int): Int =
        recorder.read(samples, offset, length, AudioRecord.READ_NON_BLOCKING)

    override fun close() {
        try {
            if (recorder.recordingState == AudioRecord.RECORDSTATE_RECORDING) recorder.stop()
        } finally {
            recorder.release()
        }
    }
}

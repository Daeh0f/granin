package dev.granin.app

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class DictationAudioTest {
    @Test
    fun closesMicrophoneBeforeRecognitionAndClearsBufferAfterward() {
        var command = RecordingCommand.RECORD
        val source = FakeMicrophone { samples, offset, _ ->
            shortArrayOf(123, -456).copyInto(samples, offset)
            command = RecordingCommand.STOP
            2
        }
        var retained: ShortArray? = null
        val transcript = DictationAudio(8).capture(source, { command }, { assertTrue(source.started) }) { samples, size ->
            assertTrue(source.closed)
            assertEquals(2, size)
            assertArrayEquals(shortArrayOf(123, -456), samples.copyOf(size))
            retained = samples
            "текст"
        }
        assertEquals("текст", transcript)
        assertArrayEquals(ShortArray(8), retained)
    }

    @Test
    fun cancelDiscardsSamplesWithoutRecognition() {
        var command = RecordingCommand.RECORD
        val source = FakeMicrophone { samples, offset, _ ->
            samples[offset] = 123
            command = RecordingCommand.CANCEL
            1
        }
        assertFailure("cancelled", source) { command }
        assertArrayEquals(ShortArray(8), source.buffer)
    }

    @Test
    fun cancellingBeforeStartSkipsMicrophoneStartup() {
        val source = FakeMicrophone { _, _, _ -> error("Unexpected read") }
        assertFailure("cancelled", source) { RecordingCommand.CANCEL }
        assertFalse(source.started)
    }

    @Test
    fun reachingTheLimitDiscardsTheIncompleteReport() {
        val source = FakeMicrophone { samples, offset, length ->
            samples.fill(123.toShort(), offset, offset + length)
            length
        }
        assertFailure("recording_too_long", source) { RecordingCommand.RECORD }
        assertArrayEquals(ShortArray(8), source.buffer)
    }

    @Test
    fun microphoneReadFailureClosesTheInput() {
        val source = FakeMicrophone { _, _, _ -> -3 }
        assertFailure("recording_failed", source) { RecordingCommand.RECORD }
    }

    @Test
    fun silenceDoesNotReachRecognition() {
        var command = RecordingCommand.RECORD
        val source = FakeMicrophone { _, _, _ ->
            command = RecordingCommand.STOP
            1
        }
        assertFailure("empty_transcript", source) { command }
    }

    @Test
    fun recognizingFailureStillClearsBuffer() {
        var command = RecordingCommand.RECORD
        val source = FakeMicrophone { samples, offset, _ ->
            samples[offset] = 123
            command = RecordingCommand.STOP
            1
        }
        assertThrows(IllegalStateException::class.java) {
            DictationAudio(8).capture(source, { command }, {}) { _, _ -> error("Recognition failed") }
        }
        assertTrue(source.closed)
        assertArrayEquals(ShortArray(8), source.buffer)
    }

    private fun assertFailure(code: String, source: FakeMicrophone, command: () -> RecordingCommand) {
        val failure = assertThrows(DictationCaptureException::class.java) {
            DictationAudio(8).capture(source, command, {}) { _, _ -> error("Unexpected recognition") }
        }
        assertEquals(code, failure.code)
        assertTrue(source.closed)
    }

    private class FakeMicrophone(private val readSamples: (ShortArray, Int, Int) -> Int) : Microphone {
        var started = false
        var closed = false
        var buffer: ShortArray? = null

        override fun start() {
            started = true
        }

        override fun read(samples: ShortArray, offset: Int, length: Int): Int {
            buffer = samples
            return readSamples(samples, offset, length)
        }

        override fun close() {
            closed = true
        }
    }
}

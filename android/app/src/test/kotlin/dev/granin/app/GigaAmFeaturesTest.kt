package dev.granin.app

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.ln
import kotlin.math.sin

class GigaAmFeaturesTest {
    @Test
    fun extractsOnlyValidSamples() {
        val samples = ShortArray(800) { if (it >= 480) Short.MAX_VALUE else 0 }
        val features = GigaAmFeatures.extract(samples, 480) {}

        assertEquals(2, features.frames)
        assertArrayEquals(FloatArray(128) { ln(1e-9f) }, features.values, 1e-6f)
    }

    @Test
    fun placesToneInCorrespondingMelBand() {
        val samples = ShortArray(480) { index ->
            (16_000 * sin(2 * PI * 1000 * index / GigaAmFeatures.SAMPLE_RATE)).toInt().toShort()
        }
        val features = GigaAmFeatures.extract(samples, samples.size) {}

        val firstFrame = (0 until GigaAmFeatures.MEL_BINS).maxBy { features.values[it * features.frames] }
        val secondFrame = (0 until GigaAmFeatures.MEL_BINS).maxBy { features.values[it * features.frames + 1] }
        assertEquals(22, firstFrame)
        assertEquals(firstFrame, secondFrame)
    }

    @Test
    fun gatesQuietAudioAndIgnoresUnusedBufferCapacity() {
        val samples = ShortArray(4800) { if (it >= 3200) 8000 else 100 }

        assertFalse(GigaAmSpeechGate.hasSpeechLevel(samples, 3200))
        assertTrue(GigaAmSpeechGate.hasSpeechLevel(samples, samples.size))
    }
}

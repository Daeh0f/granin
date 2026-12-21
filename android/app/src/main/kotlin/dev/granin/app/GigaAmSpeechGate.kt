package dev.granin.app

internal object GigaAmSpeechGate {
    private const val WINDOW = GigaAmFeatures.SAMPLE_RATE / 10
    private const val MIN_MEAN_SQUARE = 0.0001 // -40 dBFS

    fun hasSpeechLevel(samples: ShortArray, sampleCount: Int): Boolean {
        if (sampleCount < WINDOW) return false
        for (start in 0..(sampleCount - WINDOW) step (WINDOW / 2)) {
            var squares = 0.0
            for (index in start until start + WINDOW) {
                val value = samples[index] / 32768.0
                squares += value * value
            }
            if (squares >= WINDOW * MIN_MEAN_SQUARE) return true
        }
        return false
    }
}

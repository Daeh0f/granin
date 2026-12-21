package dev.granin.app

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.sin

// Adapted from GigaPisar Android's FeatureExtractor. See dev/gigaam/README.md.
internal object GigaAmFeatures {
    const val SAMPLE_RATE = 16_000
    const val MEL_BINS = 64
    private const val WINDOW_SIZE = 320
    private const val HOP = 160
    private const val SPECTRUM_SIZE = WINDOW_SIZE / 2 + 1
    private const val RADIX = 5
    private const val FFT_SIZE = WINDOW_SIZE / RADIX

    private val window = FloatArray(WINDOW_SIZE) { index ->
        (0.5 - 0.5 * cos(2 * PI * index / WINDOW_SIZE)).toFloat()
    }
    private val reverseBits = IntArray(FFT_SIZE) { Integer.reverse(it) ushr 26 }
    private val cosRadix = FloatArray(RADIX * RADIX) { index ->
        cos(2 * PI * (index / RADIX) * (index % RADIX) / RADIX).toFloat()
    }
    private val sinRadix = FloatArray(RADIX * RADIX) { index ->
        sin(-2 * PI * (index / RADIX) * (index % RADIX) / RADIX).toFloat()
    }
    private val cosTwiddle = FloatArray(WINDOW_SIZE) { index ->
        cos(2 * PI * (index / FFT_SIZE) * (index % FFT_SIZE) / WINDOW_SIZE).toFloat()
    }
    private val sinTwiddle = FloatArray(WINDOW_SIZE) { index ->
        sin(-2 * PI * (index / FFT_SIZE) * (index % FFT_SIZE) / WINDOW_SIZE).toFloat()
    }
    private val cosFft = FloatArray(FFT_SIZE / 2) { cos(2 * PI * it / FFT_SIZE).toFloat() }
    private val sinFft = FloatArray(FFT_SIZE / 2) { sin(-2 * PI * it / FFT_SIZE).toFloat() }
    private val melFilters = createMelFilters()

    data class Features(val values: FloatArray, val frames: Int)

    fun extract(samples: ShortArray, sampleCount: Int, checkCancellation: () -> Unit): Features {
        require(sampleCount in WINDOW_SIZE..samples.size)
        val frames = (sampleCount - WINDOW_SIZE) / HOP + 1
        val values = FloatArray(MEL_BINS * frames)
        val input = FloatArray(WINDOW_SIZE)
        val real = FloatArray(FFT_SIZE)
        val imaginary = FloatArray(FFT_SIZE)
        val power = FloatArray(SPECTRUM_SIZE)

        for (frame in 0 until frames) {
            checkCancellation()
            for (index in input.indices) {
                input[index] = (samples[frame * HOP + index] / 32768f) * window[index]
            }
            for (radix in 0 until RADIX) {
                for (column in 0 until FFT_SIZE) {
                    var sumReal = 0f
                    var sumImaginary = 0f
                    for (row in 0 until RADIX) {
                        val sample = input[row * FFT_SIZE + column]
                        val coefficient = radix * RADIX + row
                        sumReal += sample * cosRadix[coefficient]
                        sumImaginary += sample * sinRadix[coefficient]
                    }
                    val twiddle = radix * FFT_SIZE + column
                    val index = reverseBits[column]
                    real[index] = sumReal * cosTwiddle[twiddle] - sumImaginary * sinTwiddle[twiddle]
                    imaginary[index] = sumReal * sinTwiddle[twiddle] + sumImaginary * cosTwiddle[twiddle]
                }
                fft(real, imaginary)
                for (bin in 0 until (SPECTRUM_SIZE - radix + RADIX - 1) / RADIX) {
                    power[radix + RADIX * bin] = real[bin] * real[bin] + imaginary[bin] * imaginary[bin]
                }
            }
            for (mel in 0 until MEL_BINS) {
                var energy = 0.0
                for (bin in power.indices) {
                    energy += power[bin] * melFilters[mel][bin]
                }
                values[mel * frames + frame] = ln(energy.coerceAtLeast(1e-9f.toDouble())).toFloat()
            }
        }
        return Features(values, frames)
    }

    private fun fft(real: FloatArray, imaginary: FloatArray) {
        var blockSize = 2
        while (blockSize <= FFT_SIZE) {
            val half = blockSize / 2
            for (block in 0 until FFT_SIZE step blockSize) {
                for (offset in 0 until half) {
                    val coefficient = offset * (FFT_SIZE / blockSize)
                    val left = block + offset
                    val right = left + half
                    val rotatedReal = cosFft[coefficient] * real[right] - sinFft[coefficient] * imaginary[right]
                    val rotatedImaginary = cosFft[coefficient] * imaginary[right] + sinFft[coefficient] * real[right]
                    real[right] = real[left] - rotatedReal
                    imaginary[right] = imaginary[left] - rotatedImaginary
                    real[left] += rotatedReal
                    imaginary[left] += rotatedImaginary
                }
            }
            blockSize *= 2
        }
    }

    private fun createMelFilters(): Array<FloatArray> {
        val maxMel = 2595.0 * log10(1.0 + SAMPLE_RATE / 2.0 / 700.0)
        val points = DoubleArray(MEL_BINS + 2) { index ->
            700.0 * (10.0.pow(maxMel * index / (MEL_BINS + 1) / 2595.0) - 1.0)
        }
        return Array(MEL_BINS) { mel ->
            val left = points[mel]
            val center = points[mel + 1]
            val right = points[mel + 2]
            FloatArray(SPECTRUM_SIZE) { bin ->
                val frequency = bin * SAMPLE_RATE.toDouble() / WINDOW_SIZE
                minOf((frequency - left) / (center - left), (right - frequency) / (right - center))
                    .coerceIn(0.0, 1.0).toFloat()
            }
        }
    }
}

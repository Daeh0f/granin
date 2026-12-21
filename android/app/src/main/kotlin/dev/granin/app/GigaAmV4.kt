package dev.granin.app

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import java.nio.ByteBuffer
import java.nio.FloatBuffer
import java.nio.LongBuffer

internal class GigaAmV4(
    encoderModel: () -> ByteBuffer,
    advanceModel: () -> ByteBuffer,
    private val vocabulary: List<String>,
) : AutoCloseable {
    private val environment = OrtEnvironment.getEnvironment().apply { setTelemetry(false) }
    private val encoder: OrtSession
    private val advance: OrtSession

    init {
        OrtSession.SessionOptions().use { options ->
            options.setIntraOpNumThreads(Runtime.getRuntime().availableProcessors().coerceIn(1, 4))
            encoder = environment.createSession(encoderModel(), options)
            advance = try {
                environment.createSession(advanceModel(), options)
            } catch (error: Exception) {
                encoder.close()
                throw error
            }
        }
    }

    fun transcribe(samples: ShortArray, sampleCount: Int, checkCancellation: () -> Unit): String {
        val extracted = GigaAmFeatures.extract(samples, sampleCount, checkCancellation)
        val frames = extracted.frames.toLong()
        val signal = OnnxTensor.createTensor(
            environment,
            FloatBuffer.wrap(extracted.values),
            longArrayOf(1, GigaAmFeatures.MEL_BINS.toLong(), frames),
        )
        signal.use {
            OnnxTensor.createTensor(environment, LongBuffer.wrap(longArrayOf(frames)), longArrayOf(1)).use { length ->
                checkCancellation()
                encoder.run(mapOf("audio_signal" to signal, "length" to length)).use { encoded ->
                    checkCancellation()
                    val inputs = mapOf("lengths" to encoded[0] as OnnxTensor, "projected" to encoded[1] as OnnxTensor)
                    advance.run(inputs).use { advanced ->
                        checkCancellation()
                        return decode(advanced[0] as OnnxTensor)
                    }
                }
            }
        }
    }

    private fun decode(tokens: OnnxTensor): String {
        val shape = tokens.info.shape
        // This export emits [steps, heads, batch], with the punctuation-aware head first.
        check(shape.size == 3 && shape[1] == 2L && shape[2] == 1L)
        val ids = tokens.longBuffer
        return buildString {
            for (step in 0 until shape[0].toInt()) {
                val id = ids.get(step * 2)
                if (id == -1L) continue
                check(id in 0 until vocabulary.size.toLong())
                val piece = vocabulary[id.toInt()]
                if (!piece.startsWith('<')) append(piece)
            }
        }.replace('▁', ' ').trim()
    }

    override fun close() {
        try {
            advance.close()
        } finally {
            encoder.close()
        }
    }
}

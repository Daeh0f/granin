package dev.granin.app

import android.content.Context
import java.io.File
import java.io.FileNotFoundException
import java.nio.ByteBuffer
import java.nio.channels.FileChannel

internal class DictationRecognitionException(val code: String) : Exception(code)

internal class DictationRecognizer(context: Context) : AutoCloseable {
    private val modelStore = DictationModelStore(context)
    private var model: GigaAmV4? = null

    @Synchronized
    fun prepare() {
        if (model != null) return
        try {
            if (!modelStore.migrateBundledModel()) throw FileNotFoundException()
            val directory = modelStore.installedDirectory() ?: throw FileNotFoundException()
            val vocabulary = GigaAmVocabulary.parse(File(directory, "v4_rnnt_e2e_tokenizer.model").readBytes())
            model = GigaAmV4(
                encoderModel = { mapModel(directory, "v4_rnnt_encoder.onnx") },
                advanceModel = { mapModel(directory, "v4_rnnt_advance.onnx") },
                vocabulary = vocabulary,
            )
        } catch (_: FileNotFoundException) {
            throw DictationRecognitionException("model_missing")
        } catch (_: Exception) {
            val damaged = runCatching { modelStore.discardIfDamaged() }.getOrDefault(false)
            throw DictationRecognitionException(if (damaged) "model_missing" else "recognition_failed")
        } catch (_: LinkageError) {
            throw DictationRecognitionException("recognition_failed")
        }
    }

    @Synchronized
    fun transcribe(samples: ShortArray, sampleCount: Int, isCancelled: () -> Boolean = { false }): String {
        fun checkCancellation() {
            if (isCancelled()) throw DictationRecognitionException("recognition_cancelled")
        }
        checkCancellation()
        if (sampleCount !in 0..minOf(samples.size, MAX_SAMPLES)) {
            throw DictationRecognitionException("recognition_failed")
        }
        if (!GigaAmSpeechGate.hasSpeechLevel(samples, sampleCount)) {
            throw DictationRecognitionException("empty_transcript")
        }
        prepare()
        val transcript = try {
            checkNotNull(model).transcribe(samples, sampleCount, ::checkCancellation)
        } catch (error: DictationRecognitionException) {
            throw error
        } catch (_: Exception) {
            throw DictationRecognitionException("recognition_failed")
        }
        if (transcript.isBlank()) throw DictationRecognitionException("empty_transcript")
        return transcript
    }

    private fun mapModel(directory: File, name: String): ByteBuffer =
        File(directory, name).inputStream().use { stream ->
            stream.channel.map(FileChannel.MapMode.READ_ONLY, 0, stream.channel.size())
        }

    @Synchronized
    override fun close() {
        val opened = model
        model = null
        opened?.close()
    }

    private companion object {
        const val MAX_SAMPLES = 25 * GigaAmFeatures.SAMPLE_RATE
    }
}

package dev.granin.app

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel
import java.util.Locale
import javax.sound.sampled.AudioFormat
import javax.sound.sampled.AudioSystem

fun main(args: Array<String>) {
    val directory = File(args[0])
    val expected = args[2].trim().lowercase(Locale.ROOT).replace('ё', 'е')
    require(expected.isNotEmpty()) { "Expected phrase must not be blank" }
    fun mapped(name: String) = File(directory, name).inputStream().use { file ->
        file.channel.map(FileChannel.MapMode.READ_ONLY, 0, file.channel.size())
    }
    val audio = AudioSystem.getAudioInputStream(File(args[1])).use { input ->
        val format = input.format
        check(format.encoding == AudioFormat.Encoding.PCM_SIGNED && format.channels == 1 &&
            format.sampleSizeInBits == 16 && format.sampleRate == 16000f && !format.isBigEndian)
        val bytes = input.readNBytes(25 * 16000 * 2 + 1)
        check(bytes.isNotEmpty() && bytes.size <= 25 * 16000 * 2 && bytes.size % 2 == 0)
        ShortArray(bytes.size / 2).also {
            ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(it)
        }
    }
    check(GigaAmSpeechGate.hasSpeechLevel(audio, audio.size))
    val start = System.nanoTime()
    val vocabulary = GigaAmVocabulary.parse(File(directory, "v4_rnnt_e2e_tokenizer.model").readBytes())
    GigaAmV4({ mapped("v4_rnnt_encoder.onnx") }, { mapped("v4_rnnt_advance.onnx") }, vocabulary).use { model ->
        val loaded = System.nanoTime()
        val result = model.transcribe(audio, audio.size) {}
        val normalized = result.lowercase(Locale.ROOT).replace('ё', 'е')
        check(expected in normalized) { "Expected phrase was absent from the sample transcription" }
        println("GigaAM CPU smoke passed. Load ${(loaded - start) / 1_000_000} ms, " +
            "inference ${(System.nanoTime() - loaded) / 1_000_000} ms.")
    }
}

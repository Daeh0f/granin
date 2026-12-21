package dev.granin.app

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import javax.net.ssl.HttpsURLConnection

internal object DictationModelDownload {
    private const val RELEASE_URL =
        "https://github.com/moznoazachem/giga-pisar-cli/releases/download/v1.1/gigaam-v4-onnx-int8.tar.gz"
    private const val RELEASE_BYTES = 171_505_977L
    private const val RELEASE_SHA256 = "dfbb74697a53c9d30d5f2ac840352e7876f7dfdaa8d556bc9472a978ccb1b165"
    private const val VERIFIED_ARCHIVE = "gigaam-v4-rnnt-int8.verified.tar.gz"
    private const val PARTIAL_ARCHIVE = "gigaam-v4-rnnt-int8.partial"
    private const val BUFFER_SIZE = 64 * 1024
    private val redirectHosts = setOf("github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com")
    private val progressInterval = TimeUnit.MILLISECONDS.toNanos(250)

    fun clearCache(cacheDir: File) {
        File(cacheDir, VERIFIED_ARCHIVE).delete()
        File(cacheDir, PARTIAL_ARCHIVE).delete()
    }

    fun getVerifiedArchive(cacheDir: File, onProgress: (Long, Long?) -> Unit): File {
        val archive = File(cacheDir, VERIFIED_ARCHIVE)
        val partial = File(cacheDir, PARTIAL_ARCHIVE)
        // Reuse a verified download if publication failed or the process exited between steps.
        if (archive.isFile && archive.length() == RELEASE_BYTES &&
            archive.inputStream().use { checkDigest(it) }
        ) {
            onProgress(RELEASE_BYTES, RELEASE_BYTES)
            return archive
        }
        try {
            val connection = openRelease()
            try {
                val statedBytes = connection.getHeaderField("Content-Length")
                if (statedBytes != null && statedBytes.toLongOrNull() != RELEASE_BYTES) {
                    throw InvalidDictationModelException("Unexpected model download size")
                }
                onProgress(0, RELEASE_BYTES)
                var lastProgress = System.nanoTime()
                val matches = connection.inputStream.use { input ->
                    partial.outputStream().use { output ->
                        checkDigest(input) { buffer, count, received ->
                            output.write(buffer, 0, count)
                            val now = System.nanoTime()
                            if (now - lastProgress >= progressInterval || received == RELEASE_BYTES) {
                                lastProgress = now
                                onProgress(received, RELEASE_BYTES)
                            }
                        }
                    }
                }
                if (!matches) throw InvalidDictationModelException("Model archive checksum did not match")
                if (!partial.renameTo(archive)) throw IOException("Couldn't save verified model archive")
                return archive
            } finally {
                connection.disconnect()
            }
        } finally {
            partial.delete()
        }
    }

    private fun checkDigest(
        input: InputStream,
        onChunk: ((ByteArray, Int, Long) -> Unit)? = null,
    ): Boolean {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(BUFFER_SIZE)
        var received = 0L
        while (true) {
            val count = input.read(buffer)
            if (count == -1) break
            received += count
            if (received > RELEASE_BYTES) return false
            digest.update(buffer, 0, count)
            onChunk?.invoke(buffer, count, received)
        }
        return received == RELEASE_BYTES && digest.digest().joinToString("") { "%02x".format(it) } == RELEASE_SHA256
    }

    private fun openRelease(): HttpsURLConnection {
        var url = URL(RELEASE_URL)
        repeat(5) {
            if (url.protocol != "https" || url.host !in redirectHosts ||
                url.userInfo != null || url.port !in setOf(-1, 443)
            ) {
                throw IOException("Unsafe model download redirect")
            }
            val connection = (url.openConnection() as HttpsURLConnection).apply {
                connectTimeout = 15_000
                readTimeout = 30_000
                instanceFollowRedirects = false
                setRequestProperty("Accept-Encoding", "identity")
            }
            try {
                val status = connection.responseCode
                if (status == HttpURLConnection.HTTP_OK) return connection
                val redirect = connection.getHeaderField("Location")
                if (status !in setOf(301, 302, 303, 307, 308) || redirect.isNullOrEmpty()) {
                    throw IOException("Model download returned HTTP $status")
                }
                url = URL(url, redirect)
            } catch (error: IOException) {
                connection.disconnect()
                throw error
            }
            connection.disconnect()
        }
        throw IOException("Too many model download redirects")
    }
}

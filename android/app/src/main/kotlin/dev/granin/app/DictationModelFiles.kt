package dev.granin.app

import java.io.DataInputStream
import java.io.File
import java.io.FileOutputStream
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.security.MessageDigest
import java.util.UUID
import java.util.zip.GZIPInputStream
import java.util.zip.ZipInputStream

internal class InvalidDictationModelException(message: String) : IOException(message)

internal class DictationModelFiles(
    private val root: File,
    version: String = "gigaam-v4-rnnt-int8",
    private val entries: List<Entry> = GIGAAM_FILES,
    private val archiveLimit: Long = 1L shl 30,
) {
    internal data class Entry(val name: String, val size: Long, val sha256: String)

    private val directory = File(root, version)
    private val entriesByName = entries.associateBy { it.name }

    fun installedDirectory(): File? =
        directory.takeIf { entries.all { entry -> File(it, entry.name).hasSize(entry) } }

    fun install(input: InputStream) = synchronized(INSTALL_LOCK) {
        stage { staging -> extractArchive(input, staging) }
    }

    fun installReleaseArchive(archive: File) = synchronized(INSTALL_LOCK) {
        if (installedDirectory() == null) {
            stage { staging -> extractReleaseArchive(archive, staging) }
        }
    }

    fun installAssets(open: (String) -> InputStream) = synchronized(INSTALL_LOCK) {
        if (installedDirectory() == null) {
            stage { staging ->
                for (entry in entries) {
                    open("gigaam/${entry.name}").use { copyVerified(it, staging, entry) }
                }
            }
        }
    }

    fun clearStaging() = synchronized(INSTALL_LOCK) {
        root.listFiles()?.filter { it.name.startsWith(STAGING_PREFIX) }?.forEach { it.deleteRecursively() }
    }

    fun discardIfDamaged(): Boolean = synchronized(INSTALL_LOCK) {
        if (hasVerifiedInstallation()) return@synchronized false
        removeIncompleteInstallation()
        true
    }

    private fun hasVerifiedInstallation() = installedDirectory() != null && entries.all(::isVerified)

    private fun removeIncompleteInstallation() {
        if (directory.exists() && !directory.deleteRecursively()) {
            throw IOException("Couldn't remove incomplete model")
        }
    }

    private fun stage(extract: (File) -> Unit) {
        if (!root.mkdirs() && !root.isDirectory) throw IOException("Couldn't create model directory")
        clearStaging()
        val staging = File(root, STAGING_PREFIX + UUID.randomUUID())
        if (!staging.mkdir()) throw IOException("Couldn't create staging directory")
        try {
            extract(staging)
            if (hasVerifiedInstallation()) return
            removeIncompleteInstallation()
            if (!staging.renameTo(directory)) throw IOException("Couldn't publish model")
        } finally {
            staging.deleteRecursively()
        }
    }

    private fun extractArchive(input: InputStream, staging: File) {
        val seen = mutableSetOf<String>()
        val copied = mutableSetOf<String>()
        val buffer = ByteArray(BUFFER_SIZE)
        var prefix: String? = null
        ZipInputStream(BoundedInput(input, archiveLimit)).use { zip ->
            val expanded = BoundedInput(zip, archiveLimit)
            while (true) {
                val item = zip.nextEntry ?: break
                val path = item.name.removeSuffix("/")
                if (path.length > MAX_PATH_LENGTH || '\\' in path || ':' in path || '\u0000' in path ||
                    path.split('/').any { it.isEmpty() || it == "." || it == ".." }
                ) {
                    throw InvalidDictationModelException("Unsafe archive path")
                }
                if (seen.size >= MAX_ARCHIVE_ENTRIES || !seen.add(path)) {
                    throw InvalidDictationModelException("Too many archive entries or duplicate path")
                }
                val itemPrefix = when {
                    path.startsWith("gigaam/") -> "gigaam/"
                    path.startsWith("assets/gigaam/") -> "assets/gigaam/"
                    else -> null
                }
                val entry = itemPrefix?.let { entriesByName[path.removePrefix(it)] }
                if (!item.isDirectory && entry != null) {
                    if (prefix != null && prefix != itemPrefix) {
                        throw InvalidDictationModelException("Mixed model roots")
                    }
                    prefix = itemPrefix
                    copyVerified(expanded, staging, entry)
                    copied.add(entry.name)
                } else {
                    while (expanded.read(buffer) != -1) {
                        // Drain unrelated APK or license entries and count their decoded bytes.
                    }
                }
            }
        }
        if (copied.size != entries.size) throw InvalidDictationModelException("Model archive is incomplete")
    }

    // The compressed archive is authenticated by its pinned digest before reaching this parser.
    // Read only the USTAR layout present in that release and write only the four known files.
    private fun extractReleaseArchive(archive: File, staging: File) {
        val header = ByteArray(TAR_BLOCK)
        val seen = mutableSetOf<String>()
        val copied = mutableSetOf<String>()
        archive.inputStream().use { file ->
            GZIPInputStream(file, BUFFER_SIZE).use { gzip ->
                val tar = DataInputStream(BoundedInput(gzip, archiveLimit))
                while (true) {
                    tar.readFully(header)
                    if (header.all { it == 0.toByte() }) break
                    val path = String(header, 0, 100, Charsets.US_ASCII).substringBefore('\u0000')
                    val size = String(header, 124, 12, Charsets.US_ASCII)
                        .trim('\u0000', ' ').toLongOrNull(8)
                        ?: throw InvalidDictationModelException("Invalid tar entry size")
                    if (String(header, 257, 6, Charsets.US_ASCII) != "ustar\u0000" ||
                        !seen.add(path) || header.sliceArray(345 until 500).any { it != 0.toByte() }
                    ) {
                        throw InvalidDictationModelException("Unexpected tar header")
                    }
                    val type = header[156].toInt().toChar()
                    if (path == TAR_ROOT && type == '5' && size == 0L) continue
                    val entry = entriesByName[path.removePrefix(TAR_ROOT)]
                    if (!path.startsWith(TAR_ROOT) || type != '0' || entry == null || size != entry.size) {
                        throw InvalidDictationModelException("Unexpected entry in model release")
                    }
                    copyVerified(TarEntryInput(tar, size), staging, entry)
                    copied.add(entry.name)
                    val padding = ((TAR_BLOCK - size % TAR_BLOCK) % TAR_BLOCK).toInt()
                    tar.readFully(header, 0, padding)
                }
                tar.readFully(header)
                if (header.any { it != 0.toByte() } || copied.size != entries.size || tar.read() != -1) {
                    throw InvalidDictationModelException("Incomplete model release")
                }
            }
        }
    }

    private fun copyVerified(input: InputStream, staging: File, entry: Entry) {
        val outputFile = File(staging, entry.name)
        FileOutputStream(outputFile).use { output ->
            if (!verify(input, entry, output)) {
                throw InvalidDictationModelException("Unexpected content in ${entry.name}")
            }
            output.fd.sync()
        }
    }

    private fun isVerified(entry: Entry): Boolean =
        File(directory, entry.name).inputStream().use { verify(it, entry) }

    private fun verify(input: InputStream, entry: Entry, output: FileOutputStream? = null): Boolean {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(BUFFER_SIZE)
        var total = 0L
        while (true) {
            val read = input.read(buffer)
            if (read == -1) break
            total += read
            if (total > entry.size) return false
            digest.update(buffer, 0, read)
            output?.write(buffer, 0, read)
        }
        return total == entry.size && digest.digest().joinToString("") { "%02x".format(it) } == entry.sha256
    }

    private fun File.hasSize(entry: Entry) = isFile && length() == entry.size

    private class TarEntryInput(input: InputStream, private var remaining: Long) : FilterInputStream(input) {
        override fun read(): Int {
            if (remaining == 0L) return -1
            return super.read().also { if (it != -1) remaining-- }
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            if (remaining == 0L) return -1
            return super.read(buffer, offset, minOf(length.toLong(), remaining).toInt())
                .also { if (it > 0) remaining -= it }
        }
    }

    private class BoundedInput(input: InputStream, private val maximum: Long) : FilterInputStream(input) {
        private var count = 0L

        override fun read(): Int {
            val value = super.read()
            if (value != -1) record(1)
            return value
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            val read = super.read(buffer, offset, minOf(length.toLong(), maximum - count + 1).toInt())
            if (read != -1) record(read)
            return read
        }

        private fun record(bytes: Int) {
            count += bytes
            if (count > maximum) throw InvalidDictationModelException("Model archive is too large")
        }

        override fun close() = Unit // The caller owns the archive input.
    }

    private companion object {
        const val BUFFER_SIZE = 64 * 1024
        const val TAR_BLOCK = 512
        const val TAR_ROOT = "gigaam-v4-onnx-int8/"
        const val MAX_ARCHIVE_ENTRIES = 16_384
        const val MAX_PATH_LENGTH = 4_096
        const val STAGING_PREFIX = ".staging-"
        val INSTALL_LOCK = Any()

        // Exact files from dev/gigaam/SHA256SUMS and the corresponding verified export.
        val GIGAAM_FILES = listOf(
            Entry("v4_rnnt.yaml", 1_786, "2358c44445f99054119b26f7e5360a136fa71c5e012597b950fd507525e1d02e"),
            Entry("v4_rnnt_advance.onnx", 12_753_376, "43649577e02d8141d633e225c14479d603c42ccdf7eb6ce846af37eaebe2d7cc"),
            Entry("v4_rnnt_e2e_tokenizer.model", 14_686, "f547bcb38e071694ef1ddb25d9d40c86b4ab88cd0b16ab9fd52f27dd52c48e39"),
            Entry("v4_rnnt_encoder.onnx", 240_476_065, "5eee7bfcdd08217495453f9fee1b754bc3fbc4c60ae3eec3bf678cbf1d4beaa5"),
        )
    }
}

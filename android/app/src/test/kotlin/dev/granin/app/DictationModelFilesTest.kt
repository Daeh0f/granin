package dev.granin.app

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileNotFoundException
import java.security.MessageDigest
import java.util.zip.GZIPOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class DictationModelFilesTest {
    @get:Rule val folder = TemporaryFolder()

    private val payloads = listOf("config" to "yaml", "encoder" to "onnx", "advance" to "rnnt", "tokens" to "sp")
        .map { (name, value) -> name to value.toByteArray() }
    private val entries = payloads.map { (name, bytes) ->
        val checksum = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        DictationModelFiles.Entry(name, bytes.size.toLong(), checksum)
    }

    @Test
    fun installsZipAndLegacyApkAndPreservesOpenInput() {
        for (prefix in listOf("gigaam/", "assets/gigaam/")) {
            val root = folder.newFolder()
            val files = store(root)
            val bytes = zip(model(prefix) + ("other/entry" to byteArrayOf(1, 2, 3)))
            val input = object : ByteArrayInputStream(bytes) {
                override fun close() = error("The caller owns the archive input")
            }

            files.install(input)

            assertPayloads(files)
            assertEquals(listOf("test-model"), root.list()!!.toList())
        }
    }

    @Test
    fun rejectsMissingIncorrectAndOversizedModelEntriesWithoutReplacingInstalledModel() {
        val root = folder.newFolder()
        val files = store(root)
        val valid = model()
        files.install(zip(valid).inputStream())

        for (unsafe in listOf(valid.dropLast(1), valid.dropLast(1) + (valid.last().first to "no".toByteArray()),
            valid.dropLast(1) + (valid.last().first to ByteArray(9)))) {
            assertThrows(InvalidDictationModelException::class.java) {
                files.install(zip(unsafe).inputStream())
            }
            assertPayloads(files)
            assertEquals(listOf("test-model"), root.list()!!.toList())
        }
    }

    @Test
    fun rejectsDuplicateTraversalMixedAndUnboundedUnrelatedEntries() {
        val root = folder.newFolder()
        val files = store(root, archiveLimit = 1024)
        val invalidExtraEntries = listOf(
            model() + ("gigaam/config/" to byteArrayOf()),
            model() + ("other/../entry" to byteArrayOf()),
            model() + ("\\gigaam\\tokens" to byteArrayOf()),
            model() + ("assets/gigaam/config" to payloads.first().second),
            model() + ("unrelated" to ByteArray(5000)),
        )

        for (unsafe in invalidExtraEntries) {
            assertThrows(InvalidDictationModelException::class.java) {
                files.install(zip(unsafe).inputStream())
            }
            assertNull(files.installedDirectory())
            assertEquals(emptyList<String>(), root.list()!!.toList())
        }
    }

    @Test
    fun copiesVerifiedAssetsOnceAndCleansUpMissingSources() {
        val root = folder.newFolder()
        val files = store(root)
        val assets = model().toMap()
        assertThrows(FileNotFoundException::class.java) {
            files.installAssets { name -> (assets[name]?.takeIf { name != "gigaam/tokens" }
                ?: throw FileNotFoundException(name)).inputStream() }
        }
        assertNull(files.installedDirectory())

        files.installAssets { assets.getValue(it).inputStream() }
        files.installAssets { error("A verified installation already exists") }

        assertPayloads(files)
    }

    @Test
    fun validImportRepairsDamagedFilesAndDiscardsStagingFromAnInterruptedInstall() {
        val root = folder.newFolder()
        val files = store(root)
        files.install(zip(model()).inputStream())
        File(files.installedDirectory(), "config").writeText("bad!")
        File(root, ".staging-interrupted").mkdir()

        files.install(zip(model()).inputStream())

        assertPayloads(files)
        assertEquals(listOf("test-model"), root.list()!!.toList())
    }

    @Test
    fun onlyDiscardsModelIfIntegrityCheckFails() {
        val files = store(folder.newFolder())
        files.install(zip(model()).inputStream())

        assertFalse(files.discardIfDamaged())
        assertPayloads(files)
        File(files.installedDirectory(), "config").writeText("bad!")

        assertTrue(files.discardIfDamaged())
        assertNull(files.installedDirectory())
    }

    @Test
    fun extractsOnlyExpectedRegularFilesFromReleaseTar() {
        val root = folder.newFolder()
        val files = store(root)
        val release = model("gigaam-v4-onnx-int8/")
        val archive = folder.newFile()
        for (unsafe in listOf(release + ("gigaam-v4-onnx-int8/../file" to byteArrayOf()), release.dropLast(1))) {
            writeTar(archive, unsafe)
            assertThrows(InvalidDictationModelException::class.java) { files.installReleaseArchive(archive) }
            assertNull(files.installedDirectory())
        }

        writeTar(archive, release)
        files.installReleaseArchive(archive)

        assertPayloads(files)
    }

    private fun store(root: File, archiveLimit: Long = 1L shl 30) =
        DictationModelFiles(root, "test-model", entries, archiveLimit)

    private fun assertPayloads(files: DictationModelFiles) {
        val installed = files.installedDirectory()
        assertNotNull(installed)
        for ((name, bytes) in payloads) {
            assertArrayEquals(bytes, File(installed, name).readBytes())
        }
    }

    private fun model(prefix: String = "gigaam/") = payloads.map { (name, bytes) -> prefix + name to bytes }

    private fun zip(items: List<Pair<String, ByteArray>>): ByteArray {
        val archive = ByteArrayOutputStream()
        ZipOutputStream(archive).use { zip ->
            for ((path, bytes) in items) {
                zip.putNextEntry(ZipEntry(path))
                zip.write(bytes)
                zip.closeEntry()
            }
        }
        return archive.toByteArray()
    }

    private fun writeTar(archive: File, items: List<Pair<String, ByteArray>>) {
        GZIPOutputStream(archive.outputStream()).use { tar ->
            for ((path, bytes) in items) {
                val header = ByteArray(512)
                path.toByteArray().copyInto(header)
                bytes.size.toString(8).padStart(11, '0').toByteArray().copyInto(header, 124)
                header[156] = '0'.code.toByte()
                "ustar".toByteArray().copyInto(header, 257)
                tar.write(header)
                tar.write(bytes)
                tar.write(ByteArray((512 - bytes.size % 512) % 512))
            }
            tar.write(ByteArray(1024))
        }
    }
}

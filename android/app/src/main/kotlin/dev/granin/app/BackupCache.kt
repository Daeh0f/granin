package dev.granin.app

import android.system.Os
import android.system.OsConstants
import java.io.File
import java.util.UUID

internal class BackupCache(cacheDir: File) {
    private val root = File(cacheDir, "backup-files")
    private var session: File? = null

    init {
        synchronized(BackupCache::class.java) {
            // Previous processes lost their temporary file handles when Android stopped them.
            if (!cleaned) {
                root.listFiles()?.forEach {
                    if (it.name.startsWith("session-")) it.deleteRecursively()
                }
                cleaned = true
            }
        }
    }

    @Synchronized
    fun createFile(): File {
        val directory = session?.takeIf(File::isDirectory) ?: run {
            if (!root.isDirectory) Os.mkdir(root.path, 0b111_000_000)
            val path = File(root, "session-${UUID.randomUUID()}").canonicalFile
            Os.mkdir(path.path, 0b111_000_000)
            session = path
            path
        }
        val file = File(directory, "backup-${UUID.randomUUID()}.json")
        val flags = OsConstants.O_CREAT or OsConstants.O_EXCL or OsConstants.O_WRONLY
        Os.close(Os.open(file.path, flags, 0b110_000_000))
        return file
    }

    @Synchronized
    fun findFile(path: String): File? {
        val file = File(path).canonicalFile
        return file.takeIf { it.parentFile == session && it.isFile }
    }

    @Synchronized
    fun close() {
        session?.deleteRecursively()
        session = null
    }

    private companion object {
        var cleaned = false
    }
}

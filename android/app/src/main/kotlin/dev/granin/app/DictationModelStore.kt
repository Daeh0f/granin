package dev.granin.app

import android.content.Context
import android.content.pm.PackageManager
import android.content.res.AssetManager
import java.io.File
import java.io.IOException
import java.io.InputStream

internal class DictationModelStore(context: Context) {
    private val context = context.applicationContext
    private val files = DictationModelFiles(File(this.context.noBackupFilesDir, "dictation-models"))

    fun isInstalled(): Boolean = installedDirectory() != null

    fun installedDirectory(): File? = files.installedDirectory()

    fun install(input: InputStream) = synchronized(SETUP_LOCK) {
        files.install(input)
        clearTransferFiles()
    }

    fun downloadAndInstall(onProgress: (Long, Long?) -> Unit) = synchronized(SETUP_LOCK) {
        if (!migrateBundledModel()) {
            val archive = DictationModelDownload.getVerifiedArchive(context.cacheDir, onProgress)
            files.installReleaseArchive(archive)
            clearTransferFiles()
        }
    }

    fun discardIfDamaged(): Boolean = files.discardIfDamaged()

    fun migrateBundledModel(): Boolean = synchronized(SETUP_LOCK) {
        if (!isInstalled() && !migrateLegacyAssets()) return@synchronized false
        clearTransferFiles()
        true
    }

    private fun clearTransferFiles() {
        DictationModelDownload.clearCache(context.cacheDir)
        files.clearStaging()
    }

    private fun migrateLegacyAssets(): Boolean {
        if (migrateAssets(context.assets)) return true
        if (context.packageName == LEGACY_PROBE) return false
        val probeAssets = try {
            context.packageManager.getResourcesForApplication(LEGACY_PROBE).assets
        } catch (_: PackageManager.NameNotFoundException) {
            return false
        } catch (_: SecurityException) {
            return false
        }
        return migrateAssets(probeAssets)
    }

    private fun migrateAssets(assets: AssetManager): Boolean {
        try {
            files.installAssets { name -> assets.open(name, AssetManager.ACCESS_STREAMING) }
        } catch (_: IOException) {
            return isInstalled()
        } catch (_: SecurityException) {
            return isInstalled()
        }
        return true
    }

    private companion object {
        val SETUP_LOCK = Any()
        const val LEGACY_PROBE = "dev.granin.app.dictationprobe"
    }
}

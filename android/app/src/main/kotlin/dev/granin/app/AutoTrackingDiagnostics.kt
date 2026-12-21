package dev.granin.app

import android.content.Context
import android.util.AtomicFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.util.UUID

internal object AutoTrackingDiagnostics {
    private const val MAX_RECORDS = 100
    private const val MAX_RECORD_BYTES = 1024 * 1024
    private const val RETENTION_MS = 7L * 24 * 60 * 60 * 1000
    private const val FILE_NAME = "auto-tracking-diagnostics.json"
    private val lock = Any()
    private val disabled = State(enabled = false, generation = "")

    fun getState(context: Context): Map<String, Any> = synchronized(lock) {
        val file = journal(context)
        val state = prune(file)
        state.response
    }

    fun setEnabled(context: Context, enabled: Boolean): Map<String, Any> = synchronized(lock) {
        val file = journal(context)
        if (!enabled) {
            delete(file)
            return@synchronized disabled.response
        }
        val state = prune(file)
        if (state.enabled) return@synchronized state.response
        State(enabled = true, generation = newGeneration()).also { save(file, it) }.response
    }

    fun clear(context: Context): Map<String, Any> = synchronized(lock) {
        val file = journal(context)
        try {
            val state = load(file)
            if (!state.enabled) return@synchronized disabled.response
            State(enabled = true, generation = newGeneration()).also { save(file, it) }.response
        } catch (_: Exception) {
            // An import cannot preserve an old journal when storage cannot be rewritten.
            delete(file)
            disabled.response
        }
    }

    fun record(context: Context, generation: String, decision: JSONObject) = synchronized(lock) {
        val file = journal(context)
        val now = System.currentTimeMillis()
        val state = prune(file, now)
        if (!state.enabled || state.generation != generation) return@synchronized
        if (state.records.any { it.reportId == decision.getString("reportId") }) return@synchronized

        val record = Record(now, decision)
        if (record.size > MAX_RECORD_BYTES) return@synchronized
        val records = mutableListOf<Record>()
        var bytes = 0
        for (candidate in (state.records + record).asReversed()) {
            if (records.size == MAX_RECORDS || bytes + candidate.size > MAX_RECORD_BYTES) break
            records.add(candidate)
            bytes += candidate.size
        }
        save(file, state.copy(records = records.asReversed()))
    }

    @JvmStatic
    fun readJournal(context: Context): ByteArray = synchronized(lock) {
        val state = prune(journal(context))
        JSONArray(state.records.map { it.decision }).toString().toByteArray(Charsets.UTF_8)
    }

    private fun prune(file: AtomicFile, now: Long = System.currentTimeMillis()): State {
        val state = load(file)
        val records = state.records.filter { it.storedAt > now - RETENTION_MS }
        if (records.size == state.records.size) return state
        return state.copy(records = records).also { save(file, it) }
    }

    private fun load(file: AtomicFile): State {
        val contents = try {
            file.readFully()
        } catch (_: FileNotFoundException) {
            if (file.baseFile.exists()) throw IllegalStateException("Diagnostics file unavailable")
            return disabled
        }
        val json = JSONObject(contents.toString(Charsets.UTF_8))
        if (!json.getBoolean("enabled")) return disabled
        val records = json.getJSONArray("records")
        return State(
            enabled = true,
            generation = json.getString("generation"),
            records = List(records.length()) { index ->
                val record = records.getJSONObject(index)
                Record(record.getLong("storedAt"), record.getJSONObject("decision"))
            },
        )
    }

    private fun save(file: AtomicFile, state: State) {
        val bytes = JSONObject()
            .put("enabled", state.enabled)
            .put("generation", state.generation)
            .put("records", JSONArray(state.records.map { it.json }))
            .toString()
            .toByteArray(Charsets.UTF_8)
        val output = file.startWrite()
        try {
            output.write(bytes)
            output.fd.sync()
        } catch (failure: Exception) {
            file.failWrite(output)
            throw failure
        }
        file.finishWrite(output)
        check(file.readFully().contentEquals(bytes))
    }

    private fun delete(file: AtomicFile) {
        file.delete()
        check(!file.baseFile.exists())
        // openRead recovers any remaining legacy backup before checking the base file.
        try {
            file.openRead().close()
            error("Diagnostics journal could not be removed")
        } catch (_: FileNotFoundException) {
            check(!file.baseFile.exists())
        }
    }

    private fun journal(context: Context) = AtomicFile(File(context.noBackupFilesDir, FILE_NAME))

    private fun newGeneration() = UUID.randomUUID().toString()

    private data class State(
        val enabled: Boolean,
        val generation: String,
        val records: List<Record> = emptyList(),
    ) {
        val response get() = mapOf("enabled" to enabled, "generation" to generation)
    }

    private class Record(val storedAt: Long, val decision: JSONObject) {
        val reportId: String get() = decision.getString("reportId")
        val json get() = JSONObject().put("storedAt", storedAt).put("decision", decision)
        val size: Int by lazy { json.toString().toByteArray(Charsets.UTF_8).size + 1 }
    }
}

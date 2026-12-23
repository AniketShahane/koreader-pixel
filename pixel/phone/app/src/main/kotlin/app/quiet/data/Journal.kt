package app.quiet.data

import app.quiet.core.Seal
import app.quiet.domain.Diary
import app.quiet.domain.Entry
import app.quiet.domain.Kind
import app.quiet.domain.Note
import app.quiet.domain.Verdict
import org.json.JSONObject
import java.io.File
import javax.crypto.AEADBadTagException

/**
 * Keeps the log (see [Diary]) on the phone: one file a day, locked, and gone after [Diary.DAYS] days.
 * It's collected in memory and written when the phone is awake for a send anyway, so it wakes nothing up.
 *
 * [lock] and [unlock] keep the log's own key in a file that only the phone's security chip can open.
 */
class Journal(private val dir: File, private val lock: (File, ByteArray) -> Unit, private val unlock: (File) -> ByteArray, private val on: () -> Boolean) {
    private val waiting = ArrayList<JSONObject>()
    private val known = object : LinkedHashMap<String, Boolean>() { // lately logged; true: Claude may still decide
        override fun removeEldestEntry(e: MutableMap.MutableEntry<String, Boolean>?) = size > 300
    }
    private var since = 0L
    private var key: ByteArray? = null

    /** A notification came in. True when it's time to write. */
    @Synchronized fun seen(n: Note, v: Verdict, open: Boolean, now: Long): Boolean {
        if (!on()) return false
        val id = Diary.id(n)
        if (id in known) return false // apps repeat themselves a lot
        val e = Diary.entry(n, v) ?: return false
        known[id] = open
        add(Diary.line(e), now)
        return waiting.size >= FULL || now - since > HOUR
    }

    /** Claude answered. */
    @Synchronized fun decided(n: Note, v: Verdict, now: Long) {
        val id = Diary.id(n)
        if (known[id] != true || v.kind == Kind.ASK) return
        known[id] = false
        if (on()) add(Diary.decided(id, v), now)
    }

    @Synchronized fun sent(ids: List<String>, now: Long) { if (on()) ids.forEach { add(Diary.sent(it), now) } }
    @Synchronized fun wrong(id: String, yes: Boolean, now: Long) { add(Diary.wrong(id, yes), now); write(now) }

    private fun add(o: JSONObject, now: Long) {
        if (waiting.isEmpty()) since = now
        if (waiting.size < 4 * FULL) waiting += o // more only when it can't be written
    }

    /** Write what's collected, and delete what's too old. */
    @Synchronized fun write(now: Long) {
        val today = now / 86_400
        days().filter { it < today - Diary.DAYS || it > today + 1 }.forEach { File(dir, "$it").delete() }
        if (waiting.isEmpty()) return
        val k = key() ?: make()
        val day = File(dir, "$today")
        if (day.length() < MAX_DAY) day.appendText(Seal.seal(k, waiting.joinToString("\n"), "quiet-log|$today") + "\n")
        waiting.clear()
    }

    @Synchronized fun read(now: Long): List<Entry> {
        write(now)
        val k = key() ?: return emptyList()
        val lines = days().sorted().asSequence().flatMap { day ->
            File(dir, "$day").readLines().asSequence().flatMap { sealed ->
                // A line that was cut off, by an empty battery for example, is skipped
                runCatching { Seal.open(k, sealed, "quiet-log|$day").lines().map(::JSONObject) }.getOrDefault(emptyList())
            }
        }
        return Diary.read(lines, now)
    }

    /** Without its key a file that could somehow be brought back is only noise. */
    @Synchronized fun clear(keep: Boolean = false) {
        key = null
        dir.deleteRecursively()
        if (!keep) { waiting.clear(); known.clear() }
    }

    private fun days() = dir.list().orEmpty().mapNotNull { it.toLongOrNull() }

    /** Null when there's none yet. If the chip has lost its part, the old days can't be read any more either: start over. */
    private fun key(): ByteArray? = key ?: File(dir, KEY).takeIf { it.exists() }?.let {
        try { unlock(it).also { k -> key = k } } catch (_: AEADBadTagException) { clear(keep = true); null }
    }
    private fun make(): ByteArray {
        dir.mkdirs()
        return Seal.bytes(32).also { lock(File(dir, KEY), it); key = it }
    }

    private companion object {
        const val KEY = "key"
        const val FULL = 40
        const val HOUR = 3600L
        const val MAX_DAY = 1_000_000L // some app gone mad
    }
}

package app.quiet.domain

import app.quiet.core.Seal
import org.json.JSONArray
import org.json.JSONObject

/** Everything important on the phone right now, sealed for the Kindle. */
data class Snapshot(val waiting: Int, val needs: List<Sealed>) {
    data class Sealed(val id: String, val at: Long, val box: String)

    /** Changes when the Kindle's list should. Only counting more doesn't: that isn't worth the battery. */
    val print get() = needs.joinToString(",") { it.id }

    fun toJson(phoneKey: String): String = JSONObject()
        .put("key", phoneKey)
        .put("waiting", waiting)
        .put("needs", JSONArray(needs.map { JSONObject().put("id", it.id).put("at", it.at).put("box", it.box) }))
        .toString()

    companion object {
        const val MAX_NEEDS = 10
        const val KEEP = 24 * 3600L
        /** Invisible characters that can turn text around; the one inside emoji stays. */
        private val ODD = Regex("[\\p{Cf}&&[^\\u200D]]")
        private const val BLOCK = 256

        fun of(sorted: List<Pair<Note, Verdict>>, sealKey: ByteArray, now: Long) = Snapshot(
            waiting = sorted.count { it.second.kind == Kind.COUNT },
            needs = shown(sorted, now).map { n ->
                // A changed text is a new message, so it comes back after "done"
                val id = Seal.name(sealKey, "${n.key}|${n.at}|${n.who}|${n.text}")
                val at = minOf(n.at, now)
                Sealed(id, at, Seal.seal(sealKey, inside(n), "quiet-1|$id|$at"))
            },
        )

        fun shown(sorted: List<Pair<Note, Verdict>>, now: Long) = sorted
            .filter { it.second.kind == Kind.SHOW && now - it.first.at < KEEP }
            .map { it.first }.sortedByDescending { it.at }.take(MAX_NEEDS)

        /** Padded, so the size doesn't tell how long the message is. */
        fun inside(n: Note): String {
            val json = JSONObject()
                .put("who", cut(if (n.group == null) n.who else "${n.who}, ${n.group}", 60))
                .put("app", cut(n.app, 30))
                .put("text", cut(n.text, 500)).toString()
            val size = json.toByteArray().size
            return json + " ".repeat((BLOCK - size % BLOCK) % BLOCK)
        }

        /** Counts whole characters, so an emoji is never split. */
        fun cut(s: String, max: Int): String {
            val clean = s.replace(ODD, "").replace(Regex("[\\p{Cntrl}\\s]+"), " ").trim()
            if (clean.codePointCount(0, clean.length) <= max) return clean
            return clean.substring(0, clean.offsetByCodePoints(0, max - 1)) + "…"
        }
    }
}

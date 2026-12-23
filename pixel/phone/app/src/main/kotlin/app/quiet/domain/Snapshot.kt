package app.quiet.domain

import app.quiet.core.Seal
import org.json.JSONArray
import org.json.JSONObject

/** Everything important on the phone right now, sealed for the Kindle. */
data class Snapshot(val waiting: Int, val needs: List<Sealed>) {
    data class Sealed(val id: String, val at: Long, val box: String)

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
        /** An app's logo: 48 x 48 dots, one bit each, in base64. */
        const val LOGO = 48
        const val LOGO_CHARS = LOGO * LOGO / 6

        fun of(sorted: List<Pair<Note, Verdict>>, sealKey: ByteArray, now: Long, logo: (Note) -> String? = { null }) = Snapshot(
            waiting = sorted.count { it.second.kind == Kind.COUNT },
            needs = shown(sorted, now).map { n ->
                val id = Seal.name(sealKey, "${n.key}|${mark(n)}")
                val at = minOf(n.at, now)
                Sealed(id, at, Seal.seal(sealKey, inside(n, logo(n)), "quiet-1|$id|$at"))
            },
        )

        /**
         * A changed text is a new message, so it comes back after "done". So does the same text from a person,
         * later; an app that posts the same thing again has nothing new to say.
         */
        fun mark(n: Note) = "${if (n.person) n.at else 0}|${n.who}|${n.text}"

        fun shown(sorted: List<Pair<Note, Verdict>>, now: Long) = sorted
            .filter { it.second.kind == Kind.SHOW && now - it.first.at < KEEP }
            .map { it.first }.sortedByDescending { it.at }.take(MAX_NEEDS)

        /** Padded, so the size doesn't tell how long the message is, or whether the app has a logo. */
        fun inside(n: Note, logo: String? = null): String {
            val icon = logo?.takeIf { it.length == LOGO_CHARS }.orEmpty()
            val json = JSONObject()
                .put("who", cut(if (n.group == null) n.who else "${n.who}, ${n.group}", 60))
                .put("app", cut(n.app, 30))
                .put("icon", icon)
                .put("text", cutLines(n.text, 500)).toString()
            val size = json.toByteArray().size + LOGO_CHARS - icon.length
            return json + " ".repeat(LOGO_CHARS - icon.length + (BLOCK - size % BLOCK) % BLOCK)
        }

        /** Several messages in a row, or a subject and its email, stay on lines of their own. */
        fun cutLines(s: String, max: Int): String =
            shorten(s.lines().map(::clean).filter { it.isNotEmpty() }.joinToString("\n"), max)

        fun cut(s: String, max: Int): String = shorten(clean(s), max)

        private fun clean(s: String) = s.replace(ODD, "").replace(Regex("[\\p{Cntrl}\\s]+"), " ").trim()

        /** Counts whole characters, so an emoji is never split. */
        private fun shorten(s: String, max: Int): String {
            if (s.codePointCount(0, s.length) <= max) return s
            return s.substring(0, s.offsetByCodePoints(0, max - 1)) + "…"
        }

        /**
         * The logo as dots, from how solid each pixel is (0..255), in rows of [w]. Its empty edge is cut
         * off, so all logos come out equally large. Null if there's no shape in it.
         */
        fun logo(alpha: IntArray, w: Int): ByteArray? {
            val h = alpha.size / w
            val on = alpha.indices.filter { alpha[it] > 127 }
            if (on.isEmpty()) return null
            val left = on.minOf { it % w }
            val top = on.first() / w
            val side = maxOf(on.maxOf { it % w } - left, on.last() / w - top) + 1
            if (side < w / 4) return null
            val x0 = left - (side - (on.maxOf { it % w } - left + 1)) / 2
            val y0 = top - (side - (on.last() / w - top + 1)) / 2
            val out = ByteArray(LOGO * LOGO / 8)
            var dots = 0
            for (i in 0 until LOGO * LOGO) {
                val x = x0 + (i % LOGO * 2 + 1) * side / (LOGO * 2)
                val y = y0 + (i / LOGO * 2 + 1) * side / (LOGO * 2)
                if (x in 0 until w && y in 0 until h && alpha[y * w + x] > 127) {
                    out[i / 8] = (out[i / 8].toInt() or (128 shr i % 8)).toByte()
                    dots++
                }
            }
            return out.takeIf { dots < LOGO * LOGO * 95 / 100 } // a full square is no logo
        }
    }
}

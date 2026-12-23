package app.quiet.domain

import app.quiet.core.Seal
import org.json.JSONObject
import java.security.MessageDigest

/** What the app did with one notification. */
data class Entry(
    val id: String,
    val at: Long,
    val pkg: String,
    val app: String,
    val who: String,
    val text: String,
    val person: Boolean,
    val kind: Kind,
    val why: String,
    val sent: Boolean = false,  // it reached the Kindle; else you dealt with it on the phone first
    val wrong: Boolean = false, // you said so
)

/**
 * The log: what came in, what the app did with it and why. You mark what was wrong, and it says what would help.
 *
 * Only ever added to. A later line with the same id changes an earlier one: Claude's answer, sent, wrong.
 */
object Diary {
    const val DAYS = 14
    private const val TEXT = 200

    fun id(n: Note): String = hash("${n.key}|${Snapshot.mark(n)}")
    private fun hash(s: String) = Seal.hex(MessageDigest.getInstance("SHA-256").digest(s.toByteArray())).take(20)

    /** Null for what isn't a message at all. Of a possible login code only the app's name is kept: not a word, not who, not even a fingerprint of the text. */
    fun entry(n: Note, v: Verdict): Entry? = when {
        v.kind != Kind.DROP -> Entry(id(n), n.at, n.pkg, Snapshot.cut(n.app, 40), Snapshot.cut(if (n.group == null) n.who else "${n.who}, ${n.group}", 80), Snapshot.cut(n.text, TEXT), n.person || Rules.isEmail(n), v.kind, v.why)
        v.why == Rules.CODE -> Entry(hash("${n.key}|${n.at}"), n.at, n.pkg, Snapshot.cut(n.app, 40), "", "", false, v.kind, v.why)
        else -> null
    }

    fun line(e: Entry): JSONObject = JSONObject().put("id", e.id).put("at", e.at).put("pkg", e.pkg).put("app", e.app).put("who", e.who)
        .put("text", e.text).put("person", e.person).put("kind", e.kind.name).put("why", e.why)
    fun decided(id: String, v: Verdict): JSONObject = JSONObject().put("id", id).put("kind", v.kind.name).put("why", v.why)
    fun sent(id: String): JSONObject = JSONObject().put("id", id).put("sent", true)
    fun wrong(id: String, yes: Boolean): JSONObject = JSONObject().put("id", id).put("wrong", yes)

    /** Newest first. */
    fun read(lines: Sequence<JSONObject>, now: Long): List<Entry> {
        val all = LinkedHashMap<String, Entry>()
        for (o in lines) {
            val id = o.optString("id")
            val e = all[id] ?: if (!o.has("at")) continue else Entry(
                id, o.optLong("at"), o.optString("pkg"), o.optString("app"), o.optString("who"), o.optString("text"), o.optBoolean("person"), Kind.COUNT, "",
            )
            all[id] = e.copy(
                kind = Kind.entries.firstOrNull { it.name == o.optString("kind") } ?: e.kind,
                why = if (o.has("why")) o.optString("why") else e.why,
                sent = if (o.has("sent")) o.optBoolean("sent") else e.sent,
                wrong = if (o.has("wrong")) o.optBoolean("wrong") else e.wrong,
            )
        }
        return all.values.filter { now - it.at < DAYS * 86_400L }.sortedByDescending { it.at }
    }

    /** Something you marked wrong three times or more, and the choice that would have prevented it. */
    data class Tip(val text: String, val choices: Choices)

    fun tips(log: List<Entry>, c: Choices): List<Tip> {
        val wrong = log.filter { it.wrong && it.kind != Kind.DROP }
        fun often(of: List<Entry>, key: (Entry) -> String) = of.groupBy(key).values.filter { it.size >= 3 }
        val shown = wrong.filter { it.kind == Kind.SHOW }
        val waited = wrong.filter { it.kind == Kind.COUNT }
        val people = { e: Entry -> e.person && ", " !in e.who } // not a group
        return buildList {
            for (l in often(shown.filter(people)) { it.who.lowercase() }) l[0].who.let { if (!c.canWait(it)) add(Tip("${l.size} times you said $it could have waited. Let $it wait from now on?", c.wait(it, true))) }
            for (l in often(waited.filter(people)) { it.who.lowercase() }) l[0].who.let { if (!c.isStar(it)) add(Tip("${l.size} times you said $it should have been shown. Always show $it?", c.star(it, true))) }
            for (l in often(shown.filterNot { it.person }) { it.pkg }) l[0].let { if (it.pkg !in c.never) add(Tip("${l.size} times you said ${it.app} could have waited. Never show ${it.app}?", c.never(it.pkg, true))) }
            for (l in often(waited.filterNot { it.person }) { it.pkg }) l[0].let { if (it.pkg !in c.always) add(Tip("${l.size} times you said ${it.app} should have been shown. Always show ${it.app}?", c.always(it.pkg, true))) }
        }
    }

    /** To tune the rules with. Counts only: no names and nothing anyone wrote. */
    fun report(log: List<Entry>, version: String): String = buildString {
        fun n(k: Kind) = log.count { it.kind == k }
        appendLine("Quiet $version, last $DAYS days: ${log.size} came in, ${n(Kind.SHOW)} for the Kindle (${log.count { it.sent }} sent), ${n(Kind.COUNT)} waited, ${n(Kind.DROP)} kept private, ${log.count { it.wrong }} marked wrong")
        log.groupBy { Triple(it.app, it.kind, it.why) }.entries.sortedWith(compareBy({ -it.value.count { e -> e.wrong } }, { -it.value.size })).take(60).forEach { (k, l) ->
            val wrong = l.count { it.wrong }
            val what = when (k.second) { Kind.SHOW -> "shown"; Kind.DROP -> "private"; else -> "waited" }
            appendLine("${k.first} | ${k.third} | $what ${l.size}" + if (wrong > 0) " | wrong $wrong" else "")
        }
    }
}

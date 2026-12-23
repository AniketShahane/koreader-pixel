package app.quiet

import app.quiet.domain.Choices
import app.quiet.domain.Kind
import app.quiet.domain.Note
import app.quiet.domain.Rules
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The made-up notifications in examples.tsv, sorted by the phone alone, as when Claude is off. */
class ExamplesTest {
    private val me = Choices(me = "Robin")

    private fun note(how: String, who: String, text: String) = Note("k", "com.whatsapp", "App", who, text, 1000, person = true).let {
        when {
            how == "group" -> it.copy(group = "Climbing")
            how == "work" -> it.copy(pkg = "com.Slack")
            how == "sms" || how == "number" || how == "short" -> it.copy(sms = true, pkg = "com.google.android.apps.messaging")
            how.startsWith("app:") -> how.removePrefix("app:").let { a -> if ('.' in a) it.copy(person = false, pkg = a) else it.copy(person = false, pkg = "com.x", category = a) }
            else -> it
        }
    }

    @Test fun `what gets through`() {
        val wrong = ArrayList<String>()
        val tooMany = ArrayList<String>()
        var asks = 0
        val lines = javaClass.getResource("/examples.tsv")!!.readText().lines().filter { it.isNotBlank() && !it.startsWith("#") }
        for (l in lines) {
            val (want, how, who, text) = l.split("\t")
            val n = note(how, who, text.replace("\\n", "\n"))
            val first = Rules.sort(n, me)
            if (first.kind == Kind.ASK) asks++
            val v = if (first.kind == Kind.ASK) Rules.withoutClaude(n, first) else first
            val got = when (v.kind) { Kind.SHOW -> "show"; Kind.DROP -> "code"; else -> "wait" }
            if (got != want) (if (want == "wait") tooMany else wrong) += "$l  ->  $got (${v.why})"
        }
        println("${lines.size} examples, $asks for Claude if it's on; missed ${wrong.size}, one too many ${tooMany.size}:\n${tooMany.joinToString("\n")}")
        assertEquals("", wrong.joinToString("\n")) // nothing important missed, no code let through
        assertTrue(tooMany.size <= 10) // friends' news without a question: only Claude can tell
    }
}

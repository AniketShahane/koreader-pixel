package app.quiet

import app.quiet.data.Journal
import app.quiet.domain.Choices
import app.quiet.domain.Diary
import app.quiet.domain.Kind
import app.quiet.domain.Note
import app.quiet.domain.Rules
import app.quiet.domain.Verdict
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import javax.crypto.AEADBadTagException

class DiaryTest {
    @get:Rule val tmp = TemporaryFolder()
    private val now = 1_800_000_000L
    private val day = 86_400L
    private var on = true
    private val dir get() = File(tmp.root, "log")
    private fun journal() = Journal(dir, { f, b -> f.writeBytes(b.reversedArray()) }, { it.readBytes().reversedArray() }) { on }
    private fun dm(text: String, who: String = "Maya", at: Long = now) = Note("k$who", "com.whatsapp", "WhatsApp", who, text, at, person = true)
    private fun Journal.sort(n: Note, open: Boolean = false, t: Long = n.at) = seen(n, Rules.sort(n, Choices()).let { if (it.kind == Kind.ASK) Rules.withoutClaude(n, it) else it }, open, t)
    private fun onDisk() = dir.walk().filter { it.isFile }.joinToString("\n") { it.name + it.readBytes().decodeToString() }

    @Test fun `what came in, what was done with it, and what you said`() {
        val a = journal()
        val lunch = dm("Is Friday fine for dinner with my sister?")
        a.sort(lunch, open = true)
        a.sort(lunch, open = true) // posted again
        a.sort(dm("ok", at = now + 1))
        a.decided(lunch, Verdict(Kind.COUNT, "Claude: can wait"), now + 2)
        a.decided(lunch, Verdict(Kind.SHOW, "too late"), now + 3)
        a.write(now + 3)
        val b = journal() // after a restart
        b.sent(listOf(Diary.id(lunch), "unknown"), now + 4)
        b.wrong(Diary.id(lunch), true, now + 5)
        val log = b.read(now + 6)
        assertEquals(listOf("ok", lunch.text), log.map { it.text })
        val e = log[1]
        assertEquals(listOf(Kind.COUNT, "Claude: can wait", true, true), listOf(e.kind, e.why, e.sent, e.wrong))
        for (w in listOf("Friday", "Maya", "WhatsApp", "wait")) assertFalse(w, w in onDisk())
    }

    @Test fun `nothing of a login code, and nothing that isn't a message`() {
        val a = journal()
        val code = dm("Your code is 482913", who = "Google")
        a.sort(code)
        a.sort(Note("m", "com.spotify", "Spotify", "Song", "Artist", now, category = "transport"))
        val log = a.read(now)
        assertEquals(1, log.size)
        assertEquals(listOf("WhatsApp", "", "", Rules.CODE), log[0].run { listOf(app, who, text, why) })
        assertFalse(log[0].id == Diary.id(code)) // six digits could be guessed from a fingerprint
    }

    @Test fun `days go after two weeks`() {
        val a = journal()
        for (d in 0..20) { a.sort(dm("day $d", at = now + d * day)); a.write(now + d * day) }
        val end = now + 20 * day
        val log = a.read(end)
        assertEquals("day 20", log.first().text)
        assertTrue(log.all { end - it.at < Diary.DAYS * day })
        assertTrue(dir.list()!!.size <= Diary.DAYS + 2)
        a.write(end + 40 * day) // even when nothing comes in
        assertEquals(listOf("key"), dir.list()!!.toList())
    }

    @Test fun `off keeps nothing, and a damaged or lost key does no harm`() {
        val a = journal()
        a.sort(dm("one")); a.write(now)
        File(dir, "${now / day}").appendText("half a li")
        assertEquals(1, journal().read(now).size)
        val lost = Journal(dir, { f, b -> f.writeBytes(b) }, { throw AEADBadTagException() }) { on }
        assertEquals(0, lost.read(now).size)
        lost.sort(dm("two")); lost.write(now)
        assertEquals(listOf("two"), lost.read(now).map { it.text })
        lost.clear()
        assertFalse(dir.exists())
        on = false
        lost.sort(dm("three"))
        assertEquals(0, lost.read(now).size)
        assertFalse(dir.exists())
    }

    @Test fun `tips and summary`() {
        val a = journal()
        val texts = listOf("call me", "call me now", "call me please")
        texts.forEachIndexed { i, t -> a.sort(dm(t, who = "Zed", at = now + i)); a.wrong(Diary.id(dm(t, who = "Zed", at = now + i)), true, now + i) }
        val log = a.read(now + 9)
        val tip = Diary.tips(log, Choices(stars = setOf("zed"))).single()
        assertEquals(Choices(waits = setOf("Zed")), tip.choices)
        assertEquals(0, Diary.tips(log, tip.choices).size)
        assertEquals(Kind.COUNT, Rules.sort(dm("call me", who = "zed"), tip.choices).kind)
        val r = Diary.report(log, "1.30")
        assertTrue(r, "WhatsApp | Sounds urgent | shown 3 | wrong 3" in r)
        assertFalse(r, "Zed" in r || "call" in r)
    }

    @Test fun `a busy day is quick`() {
        val a = journal()
        val start = System.nanoTime()
        for (i in 0 until 3000) if (a.sort(dm("message number $i for you", at = now + i))) a.write(now + i)
        assertEquals(3000, a.read(now + 3000).size)
        val ms = (System.nanoTime() - start) / 1_000_000
        println("3000 logged and read in $ms ms, ${File(dir, "${now / day}").length() / 1024} KB")
        assertTrue("$ms ms", ms < 4000)
    }
}

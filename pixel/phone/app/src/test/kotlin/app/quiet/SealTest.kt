package app.quiet

import app.quiet.core.PairCode
import app.quiet.core.Seal
import app.quiet.data.PairServer
import app.quiet.data.Relay
import app.quiet.domain.Kind
import app.quiet.domain.Note
import app.quiet.domain.Snapshot
import app.quiet.domain.Verdict
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.URL
import java.util.Base64

class SealTest {
    private val key = Seal.bytes(32)
    private fun note(i: Int, text: String = "Hi", at: Long = 100_000L - i) = Note("k$i", "p", "Messages", "Maya", text, at)
    private fun show(vararg n: Note) = n.map { it to Verdict(Kind.SHOW, "") }

    @Test fun `a snapshot holds sealed text only`() {
        val s = Snapshot.of(show(note(1, "Secret plan 🎉")) + (note(2) to Verdict(Kind.COUNT, "")) + (note(3) to Verdict(Kind.DROP, "")), key, 100_000)
        assertEquals(1, s.waiting)
        val json = s.toJson("pk")
        // The sealed part is random letters, so two of them can spell "k1" by chance
        val around = json.replace(s.needs[0].box, "")
        assertTrue(around.length < json.length)
        for (bad in listOf("Secret", "Maya", "Messages", "k1")) assertFalse(bad, bad in around)
        val sealed = java.util.Base64.getDecoder().decode(s.needs[0].box).toString(Charsets.ISO_8859_1)
        for (bad in listOf("Secret", "Messages")) assertFalse(bad, bad in sealed)
        // The same message keeps its name, but is never sealed the same way twice
        val again = Snapshot.of(show(note(1, "Secret plan 🎉")), key, 100_000)
        assertEquals(s.needs[0].id, again.needs[0].id)
        assertNotEquals(s.needs[0].box, again.needs[0].box)
        assertNotEquals(s.needs[0].id, Snapshot.of(show(note(1, "Other")), key, 100_000).needs[0].id)
        assertNotEquals(s.needs[0].id, Snapshot.of(show(note(1, "Secret plan 🎉")), Seal.bytes(32), 100_000).needs[0].id)
        // The size says nothing, up to a step
        assertEquals(s.needs[0].box.length, Snapshot.of(show(note(1, "x")), key, 100_000).needs[0].box.length)
    }

    @Test fun `limits`() {
        val many = Snapshot.of(show(*Array(14) { note(it, "🎉\"\\\n".repeat(400)) }), key, 100_000)
        assertEquals(10, many.needs.size)
        assertTrue(many.needs.all { it.box.length <= 4000 && Regex("[a-z0-9]{24}").matches(it.id) })
        assertTrue(many.toJson("k").length < 100_000)
        assertEquals(0, Snapshot.of(show(note(1, at = 10)), key, 100_000).needs.size) // over a day old
        assertEquals(100_000L, Snapshot.of(show(note(1, at = 100_900)), key, 100_000).needs[0].at)
        assertEquals("🎉🎉…", Snapshot.cut("🎉🎉🎉🎉", 3))
        // With the largest message there is, a logo still fits in what the relay takes
        val logo = "A".repeat(Snapshot.LOGO_CHARS)
        val most = Snapshot.of(show(Note("k", "p", "🎉".repeat(40), "🎉".repeat(90), "🎉".repeat(600), 99_999, group = "🎉".repeat(90))), key, 100_000) { logo }
        assertTrue("${most.needs[0].box.length}", most.needs[0].box.length <= 4000)
        // Whether there is a logo can't be told from the size
        assertEquals(Snapshot.inside(note(1)).length, Snapshot.inside(note(1), logo).length)
    }

    @Test fun `messages in a row stay apart`() {
        assertEquals("Hey\nyou there?\ncall me", Snapshot.cutLines("Hey \n\n  you\tthere?\r\ncall me\n", 500))
        assertEquals("Hey\nyo…", Snapshot.cutLines("Hey\nyou there?", 7))
        assertEquals("Hey you there?", Snapshot.cut("Hey\nyou there?", 500))
        assertEquals("a\nb", JSONObject(Snapshot.inside(note(1, "a\nb"))).getString("text"))
    }

    @Test fun `logos`() {
        val w = 192
        fun picture(on: (Int, Int) -> Boolean) = IntArray(w * w) { if (on(it % w, it / w)) 255 else 0 }
        fun dot(b: ByteArray, x: Int, y: Int) = b[(y * 48 + x) / 8].toInt() shr (7 - x % 8) and 1
        // A cross in the middle with an empty edge fills the whole logo
        val cross = Snapshot.logo(picture { x, y -> x in 40..151 && y in 40..151 && (x in 80..111 || y in 80..111) }, w)!!
        assertEquals(288, cross.size)
        assertEquals(listOf(0, 1, 1, 1, 0), listOf(dot(cross, 0, 0), dot(cross, 24, 0), dot(cross, 0, 24), dot(cross, 47, 24), dot(cross, 47, 47)))
        // A wide shape keeps its proportions
        val wide = Snapshot.logo(picture { x, y -> x in 20..171 && y in 90..101 }, w)!!
        assertEquals(listOf(0, 1, 0), listOf(dot(wide, 24, 5), dot(wide, 24, 24), dot(wide, 24, 42)))
        assertNull(Snapshot.logo(picture { _, _ -> false }, w))
        assertNull(Snapshot.logo(picture { _, _ -> true }, w)) // a full square says nothing
    }

    @Test fun `pairing over a real socket, and an example for the Kindle's test`() {
        val feed = JSONObject().put("url", "https://script.google.com/macros/s/AKfy-c_b/exec?key=0123abcd").put("key", Seal.hex(key)).toString()
        val code = PairCode.make(byteArrayOf(192.toByte(), 168.toByte(), 1, 23))
        assertEquals(16, code.length)
        assertNotEquals(code, PairCode.make(byteArrayOf(192.toByte(), 168.toByte(), 1, 23)))
        val answer = PairCode.answer(code, feed)
        assertFalse(answer.contains("google"))
        PairServer(InetAddress.getLoopbackAddress(), answer, port = 0).use { s ->
            val c = URL("http://127.0.0.1:${s.port}/pair").openConnection() as HttpURLConnection
            assertEquals(answer, c.inputStream.readBytes().decodeToString())
            assertEquals(404, (URL("http://127.0.0.1:${s.port}/").openConnection() as HttpURLConnection).responseCode)
        }
        val now = System.currentTimeMillis() / 1000
        val snap = Snapshot.of(show(note(1, "héllo \"👋\"\nthere", now - 60), note(2, "x".repeat(900), now - 90)) + (note(3) to Verdict(Kind.COUNT, "")), key, now)
        val m = snap.needs[0]
        System.getProperty("vector")?.let {
            File(it).writeText(JSONObject().put("code", code).put("answer", answer).put("id", m.id).put("at", m.at).put("box", m.box).put("post", snap.toJson("PK")).toString())
        }
        assertTrue(Base64.getDecoder().decode(m.box).size > 28)
    }

    @Test fun `only Google's addresses`() {
        val ok = "https://script.google.com/macros/s/AKfy-c_b/exec"
        assertEquals(ok, Relay.address(" here: $ok?key=1 "))
        for (bad in listOf("http://script.google.com/macros/s/a/exec", "https://script.google.com.evil.com/macros/s/a/exec", "https://evil.com/exec", ""))
            assertNull(bad, Relay.address(bad))
        assertTrue(Relay.allowed("https://script.googleusercontent.com/macros/echo?x=1"))
        for (bad in listOf("http://script.google.com/", "https://script.google.com@evil.com/", "https://evil.com/", "https://script.google.com:8443/", "", "//script.google.com/", "file:///etc/passwd"))
            assertFalse(bad, Relay.allowed(bad))
    }
}

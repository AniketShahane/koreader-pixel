package app.quiet

import app.quiet.domain.Note
import app.quiet.domain.Pace
import app.quiet.domain.Snapshot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Random

class PaceTest {
    @Test fun `quick when the phone lies there, patient while you're on it`() {
        assertEquals(3_000L, Pace.wait(news = true, screenOn = false))
        assertEquals(3_000L, Pace.wait(news = false, screenOn = false))
        assertEquals(120_000L, Pace.wait(news = true, screenOn = true))
        assertEquals(600_000L, Pace.wait(news = false, screenOn = true))
    }

    @Test fun `reports only after a long silence`() {
        assertTrue(Pace.mustReport(null, 5))
        assertFalse(Pace.mustReport(1_000, 1_000 + 9 * 3600))
        assertTrue(Pace.mustReport(1_000, 1_000 + 10 * 3600))
        assertTrue(Pace.mustReport(1_000, 500)) // the clock was changed
        // Reports are planned every 12 hours, at most 2 early: never more than a day of silence (the Kindle allows 26 hours)
        assertTrue(Pace.QUIET + 14 * 3600 <= 24 * 3600)
    }

    @Test fun `an app that repeats itself isn't news, a person is`() {
        val parcel = Note("k", "p", "Parcel", "Parcel", "Out for delivery", 100)
        assertEquals(Snapshot.mark(parcel), Snapshot.mark(parcel.copy(at = 900)))
        assertNotEquals(Snapshot.mark(parcel), Snapshot.mark(parcel.copy(text = "Delivered")))
        val maya = parcel.copy(person = true, text = "You there?")
        assertNotEquals(Snapshot.mark(maya), Snapshot.mark(maya.copy(at = 900)))
    }

    /** One second at a time through a made-up day, with the timing before and after. Prints how often each one sends. */
    @Test fun `a day with fewer sends`() {
        class E(val at: Int, val add: Boolean, val key: Int, val mark: Int)
        val day = 16 * 3600
        val rnd = Random(7)
        val on = BooleanArray(day + 700)
        val events = ArrayList<E>()
        fun use(from: Int, long: Int) { for (t in from until minOf(from + long, on.size)) on[t] = true }
        var key = 0
        // 60 times on the phone, 3 minutes each
        repeat(60) { use(rnd.nextInt(day), 180) }
        // 20 messages that lie there until you pick up the phone and read them
        repeat(20) {
            val t = rnd.nextInt(day - 3600); val k = key++
            events += E(t, true, k, 0)
            val read = t + 60 + rnd.nextInt(3000); use(read - 5, 60); events += E(read, false, k, 0)
        }
        // 5 chats: 10 messages each, 25 seconds apart, answered on the spot
        repeat(5) {
            val t = rnd.nextInt(day - 3600); use(t, 300); val k = key++
            repeat(10) { i -> events += E(t + i * 25, true, k, i); events += E(t + i * 25 + 12, false, k, i) }
        }
        // 2 deliveries whose app posts the same text again every 10 minutes for 2 hours
        repeat(2) { val t = rnd.nextInt(day - 8000); val k = key++; repeat(12) { i -> events += E(t + i * 600, true, k, -i - 1) } }
        events.sortBy { it.at }

        fun sends(wait: (news: Boolean, on: Boolean) -> Long, screen: Boolean, repeats: Boolean): Int {
            val now = HashMap<Int, Int>(); var kindle: Map<Int, Int> = emptyMap(); var due = Int.MAX_VALUE; var n = 0; var i = 0
            for (t in 0 until day) {
                while (i < events.size && events[i].at <= t) {
                    val e = events[i++]
                    val mark = if (repeats && e.mark < 0) -1 else e.mark
                    if (e.add) { now[e.key] = mark; if (kindle[e.key] != mark) due = minOf(due, t + (wait(true, on[t]) / 1000).toInt()) }
                    else { now.remove(e.key); if (e.key in kindle) due = minOf(due, t + (wait(false, on[t]) / 1000).toInt()) }
                }
                if (screen && due != Int.MAX_VALUE && t > 0 && on[t - 1] && !on[t]) due = t
                if (t >= due) { due = Int.MAX_VALUE; if (now != kindle) { n++; kindle = HashMap(now) } }
            }
            return n
        }
        val before = sends({ news, _ -> if (news) 4_000 else 30_000 }, screen = false, repeats = false)
        val after = sends(Pace::wait, screen = true, repeats = true)
        println("sends on a made-up day: before $before, after $after")
        assertTrue(after * 2 <= before)
    }
}

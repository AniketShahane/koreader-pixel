package app.quiet

import android.app.Application
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import app.quiet.domain.Choices
import app.quiet.domain.Entry
import app.quiet.domain.Kind
import app.quiet.domain.Note
import app.quiet.domain.Rules
import app.quiet.ui.Actions
import app.quiet.ui.QuietScreens
import com.github.takahirom.roborazzi.captureRoboImage
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Every screen, as a picture in app/build/outputs/roborazzi. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [36], qualifiers = "w412dp-h915dp-port-xhdpi", application = Application::class)
class ScreensTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()

    private fun sort(n: Note) = Rules.sort(n, Choices()).let { if (it.kind == Kind.ASK) Rules.withoutClaude(n, it) else it }
    private val now = 1_800_000_000L
    private fun note(i: Int, app: String, who: String, text: String, min: Int, person: Boolean = false, group: String? = null, category: String? = null) =
        Note("k$i", "com.$app".lowercase().replace(" ", ""), app, who, text, now - min * 60, group, person, category)
    private val notes = listOf(
        note(1, "Messages", "Maya", "Can you call me before 11? It's the flat. The agent wants an answer today and I don't want to decide without you.", 12, true),
        note(2, "Chase", "Card alert", "Was this you? $412.00 at Rail Tickets", 31),
        note(3, "Phone", "Mum", "Missed call", 64, category = "missed_call"),
        note(4, "WhatsApp", "Dr. Alexandria Featherstonehaugh", "look at this", 70, true, "Climbing"),
        note(5, "Instagram", "sam_x", "just posted a photo", 80, category = "social"),
        note(6, "Shop", "Deals", "40% off everything", 95),
    ).map { it to sort(it) }
    private val ready = State(listening = true, unlimited = true, google = true, kindle = true, sorted = notes, sentAt = now - 200)

    private fun show(name: String, s: State, tab: Int?, a: Actions = object : Actions {}, then: () -> Unit = {}) {
        rule.setContent { QuietScreens(s, a, tab) { now } }
        then()
        rule.waitForIdle()
        rule.onRoot().captureRoboImage("build/outputs/roborazzi/$name.png")
    }
    private fun see(text: String) = rule.onNode(hasText(text, substring = true, ignoreCase = true)).performScrollTo()

    @Test fun now() = show("1-now", ready, 0)
    @Test fun nothing() = show("2-nothing", ready.copy(sorted = notes.takeLast(3)), 0)
    @Test @Config(qualifiers = "+night") fun night() = show("3-night", ready, 0)
    @Test fun sorting() = show("4-sorting", ready.copy(choices = Choices(stars = setOf("Maya"), never = setOf("com.shop"))), 1) { see("sam_x").performClick() }
    @Test fun fresh() = show("5-setup", State(), null)
    @Test fun pairing() = show("7-pairing", ready.copy(kindle = false, pairing = Pairing("04BG2S0V5QJH1P15", now + 288)), 2) { see("Cancel") }
    @Test fun claude() = show("8-claude", ready.copy(claudeKey = true, claudeOn = true, problem = "Couldn't reach Google. Trying again when there's network."), 2) { see("Disconnect everything") }
    @Test @Config(qualifiers = "w360dp-h700dp") fun small() = show("9-small", ready, 0)

    @Test fun update() {
        var tapped = false
        show("10-update", ready.copy(version = "1.19", update = 20, mayUpdate = true), 0, object : Actions { override fun update() { tapped = true } })
        rule.onNode(hasText("UPDATE NOW")).performScrollTo().performClick()
        rule.waitForIdle()
        assertEquals(true, tapped)
    }
    @Test fun firstUpdate() = show("12-first-update", ready.copy(version = "1.19", update = 20), 0)
    @Test fun version() = show("11-version", ready.copy(version = "1.19"), 2) { see("Disconnect everything") }

    @Test fun log() {
        fun e(i: Int, who: String, app: String, text: String, min: Int, kind: Kind, why: String, sent: Boolean = false, wrong: Boolean = false, person: Boolean = false) =
            Entry("e$i", now - min * 60, "com.x", app, who, text, person, kind, why, sent, wrong)
        val log = listOf(
            e(1, "Maya", "Messages", "Can you call me before 11? It's the flat. The agent wants an answer today.", 12, Kind.SHOW, "Sounds urgent", sent = true, person = true),
            e(2, "Sam", "WhatsApp", "did you see the game", 40, Kind.SHOW, "Message to you", wrong = true, person = true),
            e(3, "", "Bank", "", 55, Kind.DROP, Rules.CODE),
            e(4, "Deals", "Shop", "40% off everything", 95, Kind.COUNT, "Promotion"),
            e(5, "Sam", "WhatsApp", "lunch was great", 1500, Kind.SHOW, "Message to you", sent = true, wrong = true, person = true),
            e(6, "Sam", "WhatsApp", "new song is out", 1600, Kind.SHOW, "Message to you", wrong = true, person = true),
        )
        var marked = ""
        show("13-log", ready.copy(log = log), 1, object : Actions { override fun markWrong(id: String, yes: Boolean) { marked = "$id $yes" } }) { see("40% off").performClick() }
        see("Wrong: it should have been shown").performClick()
        rule.waitForIdle()
        assertEquals("e4 true", marked)
    }

    @Test fun google() {
        var got = ""
        show("6-google", State(listening = true), 2, object : Actions {
            override fun connectGoogle(address: String, code: String) { got = "$address $code" }
        }) {
            rule.onNode(hasText("https://script.google.com/…") and hasSetTextAction()).performScrollTo().performTextInput("https://script.google.com/macros/s/x/exec")
            rule.onNode(hasText("8 digits") and hasSetTextAction()).performTextInput("12345678")
        }
        rule.onNode(hasText("CONNECT")).performScrollTo().performClick()
        rule.waitForIdle()
        assertEquals("https://script.google.com/macros/s/x/exec 12345678", got)
    }
}

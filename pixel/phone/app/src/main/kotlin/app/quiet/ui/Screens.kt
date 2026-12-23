package app.quiet.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.clearText
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.isSensitiveData
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.quiet.State
import app.quiet.core.PairCode
import app.quiet.data.Claude
import app.quiet.data.Prefs
import app.quiet.domain.Choices
import app.quiet.domain.Diary
import app.quiet.domain.Entry
import app.quiet.domain.Kind
import app.quiet.domain.Note
import app.quiet.domain.Rules
import app.quiet.domain.Snapshot
import kotlinx.coroutines.delay
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.temporal.ChronoUnit

interface Actions {
    fun allowListening() {}
    fun openAppInfo() {}
    fun allowBackground() {}
    fun connectGoogle(address: String, code: String) {}
    fun startPairing() {}
    fun stopPairing(connected: Boolean) {}
    fun setClaude(key: String?, on: Boolean, model: String) {}
    fun choose(c: Choices) {}
    fun sendNow() {}
    fun forget() {}
    fun openLog() {}
    fun closeLog() {}
    fun markWrong(id: String, yes: Boolean) {}
    fun keepLog(on: Boolean) {}
    fun copy(text: String) {}
    fun lookForUpdate() {}
    fun update() {}
    fun allowUpdates() {}
    fun updateByHand(version: Int) {}
}

private val State.ready get() = listening && google && kindle
private val TABS = listOf("Now", "Sorting", "Setup")

@Composable
fun QuietScreens(state: State, actions: Actions, first: Int? = null, clock: () -> Long = { System.currentTimeMillis() / 1000 }) {
    CompositionLocalProvider(LocalColors provides systemColors()) {
        var tab by rememberSaveable { mutableIntStateOf(first ?: if (state.ready) 0 else 2) }
        Column(Modifier.fillMaxSize().background(c.paper).semantics { isSensitiveData = true }) {
            Header(state, clock())
            Column(
                Modifier.weight(1f).imePadding().verticalScroll(rememberScrollState()).padding(horizontal = 22.dp, vertical = 20.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                state.problem?.let { Problem(it) }
                state.update?.let { Update(it, state, actions) }
                when (tab) {
                    0 -> Now(state, actions, clock()) { tab = 2 }
                    1 -> if (state.log != null) Log(state, state.log, actions, clock()) else Sorting(state, actions)
                    else -> Setup(state, actions, clock)
                }
            }
            Row(Modifier.fillMaxWidth().background(Color.Black).navigationBarsPadding().height(62.dp)) {
                TABS.forEachIndexed { i, t ->
                    Box(Modifier.weight(1f).fillMaxSize().clickable(role = Role.Tab) { tab = i }, contentAlignment = Alignment.Center) {
                        Big(if (i == tab) "▶ $t" else t, 24.sp, color = if (i == tab) Color.White else Color(0xFFA0A0A0))
                    }
                }
            }
        }
    }
}

@Composable
private fun Header(state: State, now: Long) = Box(Modifier.fillMaxWidth().background(Color.Black).statusBarsPadding().height(128.dp)) {
    NightSky(Modifier.fillMaxSize())
    val shown = Snapshot.shown(state.sorted, now).size
    // Black behind the words, so the dots never touch them
    Column(Modifier.align(Alignment.CenterStart).height(128.dp).background(Color.Black).padding(start = 22.dp, end = 18.dp), verticalArrangement = Arrangement.Center) {
        Big(if (state.ready) if (shown == 0) "All quiet" else if (shown == 1) "1 needs you" else "$shown need you" else "Quiet", 46.sp,
            Modifier.semantics { heading() }, Color.White, 1)
        Big(
            when {
                !state.ready -> "Setup isn't finished"
                state.sentAt == null -> "On your Kindle soon"
                else -> "Sent to Kindle ${ago(now - state.sentAt)}"
            }, 20.sp, color = Color(0xFFCCCCCC), lines = 1)
    }
}

private fun ago(s: Long) = when {
    s < 60 -> "just now"
    s < 3600 -> "${s / 60} min ago"
    s < 86_400 -> "${s / 3600} h ago"
    else -> "${s / 86_400} d ago"
}

@Composable
private fun Problem(text: String) = Box(Modifier.fillMaxWidth().clip(Notched()).background(c.ink).padding(16.dp)) { Body(text, color = c.paper) }

@Composable
private fun Update(version: Int, state: State, actions: Actions) = Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp)) {
    Title("Quiet 1.$version is here")
    if (state.byHand) Button("Download in browser") { actions.updateByHand(version) }
    else if (!state.mayUpdate) {
        Body("Once only: Android wants your OK before Quiet can update itself. It uses this for nothing else.")
        Button("Allow updates", onClick = actions::allowUpdates)
    } else {
        Body("Quiet closes when it's done. Open it again after that.", color = c.grey, size = 13.sp)
        Button(if (state.updating) "Updating…" else "Update now", enabled = !state.updating, onClick = actions::update)
    }
    Dashes()
}

@Composable
private fun Title(text: String) = Big(text, 34.sp, Modifier.semantics { heading() })

// ---------------------------------------------------------------- now

@Composable
private fun Now(state: State, actions: Actions, now: Long, toSetup: () -> Unit) {
    if (!state.ready) {
        Title("Almost there")
        Body("Quiet sends the few messages that need you to your Kindle, so your phone can stay in your pocket.")
        Button("Finish setup", onClick = toSetup)
        return
    }
    val shown = Snapshot.shown(state.sorted, now)
    val waiting = state.sorted.count { it.second.kind == Kind.COUNT }
    if (shown.isEmpty()) {
        Title("Nothing needs you")
        Body(if (waiting == 0) "Nothing is waiting either." else if (waiting == 1) "1 notification can wait." else "$waiting notifications can wait.")
    } else {
        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
            Tag("On your Kindle")
            if (waiting > 0) Big(if (waiting == 1) "1 can wait" else "$waiting can wait", 20.sp, color = c.grey)
        }
        shown.forEach { n ->
            Column(Modifier.fillMaxWidth()) {
                Line(n, ago(now - n.at).removeSuffix(" ago"))
                Body(n.text.ifBlank { " " }, lines = 3)
            }
        }
    }
    Dashes()
    Button("Send now", solid = false, onClick = actions::sendNow)
}

@Composable
private fun Line(n: Note, right: String) = Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.Bottom) {
    Row(Modifier.weight(1f), Arrangement.spacedBy(8.dp), Alignment.Bottom) {
        Big(n.who, 27.sp, Modifier.weight(1f, fill = false), lines = 1)
        Big(n.app, 19.sp, color = c.grey, lines = 1)
    }
    Big(right, 19.sp, color = c.grey, lines = 1)
}

// ---------------------------------------------------------------- sorting

@Composable
private fun Sorting(state: State, actions: Actions) {
    val ch = state.choices
    Title("What just came in")
    Body("Tap one to change what happens next time.", color = c.grey)
    var open by remember { mutableStateOf<String?>(null) }
    val list = state.sorted.filter { it.second.kind != Kind.DROP || it.second.why == Rules.CODE }.take(30)
    if (list.isEmpty()) Body("No notifications right now.")
    list.forEach { (n, v) ->
        Column(Modifier.fillMaxWidth().clickable { open = if (open == n.key) null else n.key }.padding(vertical = 2.dp), Arrangement.spacedBy(4.dp)) {
            Line(n, when (v.kind) { Kind.SHOW -> "● Kindle"; Kind.DROP -> "× private"; else -> "○ waits" })
            Body(v.why, color = c.grey, size = 13.sp)
            if (open == n.key) Column(Modifier.padding(top = 8.dp, bottom = 6.dp), Arrangement.spacedBy(8.dp)) {
                NextTime(if (n.person || Rules.isEmail(n)) n.who else null, n.pkg, n.app, ch, actions)
            }
        }
    }
    Dashes()
    Title("Log")
    if (state.logOn) {
        Body("Everything from the last ${Diary.DAYS} days, and what was done with it. Mark what was wrong to tune the sorting.")
        Button("Open the log", onClick = actions::openLog)
        Body("Locked on this phone, never sent anywhere. Of possible login codes only the app's name is kept.", color = c.grey, size = 13.sp)
    } else {
        Body("Off. Nothing is kept.")
        Button("Keep a log", solid = false) { actions.keepLog(true) }
    }
    Dashes()
    Title("Your name")
    val me = remember { TextFieldState(ch.me) }
    Body("So a group chat only gets through when someone means you.")
    Field(me, "What people call you", 40)
    Button("Save", solid = false, enabled = me.text.toString().trim() != ch.me) { actions.choose(ch.copy(me = me.text.toString().trim())) }
    Dashes()
    Title("Always show these people")
    ch.stars.sorted().forEach { name -> Toggle(name, true) { actions.choose(ch.star(name, false)) } }
    val name = rememberTextFieldState()
    Field(name, "Name, as your phone shows it", 60)
    Button("Add", solid = false, enabled = name.text.isNotBlank()) {
        actions.choose(ch.star(name.text.toString(), true))
        name.clearText()
    }
    if (ch.waits.isNotEmpty()) {
        Dashes()
        Title("These people can wait")
        ch.waits.sorted().forEach { who -> Toggle(who, true) { actions.choose(ch.wait(who, false)) } }
    }
    val apps = (ch.always.map { it to "Always" } + ch.never.map { it to "Never" }).sortedBy { it.first }
    if (apps.isNotEmpty()) {
        Dashes()
        Title("Apps you decided about")
        apps.forEach { (pkg, what) ->
            val label = state.sorted.firstOrNull { it.first.pkg == pkg }?.first?.app ?: pkg
            Toggle("$what show $label", true) { actions.choose(ch.copy(always = ch.always - pkg, never = ch.never - pkg)) }
        }
    }
}

@Composable
private fun Toggle(text: String, on: Boolean, onChange: (Boolean) -> Unit) = Row(
    Modifier.fillMaxWidth().clickable(role = Role.Checkbox) { onChange(!on) }.padding(vertical = 10.dp),
    Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
) {
    Big(if (on) "[X]" else "[ ]", 24.sp)
    Body(text)
}

/** What to do with the next one from the same person or app. */
@Composable
private fun NextTime(who: String?, pkg: String, app: String, ch: Choices, actions: Actions) {
    if (who != null) {
        Toggle("Always show $who", ch.isStar(who)) { actions.choose(ch.star(who, it)) }
        Toggle("$who can wait", ch.canWait(who)) { actions.choose(ch.wait(who, it)) }
    }
    Toggle("Always show $app", pkg in ch.always) { actions.choose(ch.always(pkg, it)) }
    Toggle("Never show $app", pkg in ch.never) { actions.choose(ch.never(pkg, it)) }
}

// ---------------------------------------------------------------- the log

private val FILTERS = listOf("All", "Shown", "Waited", "Wrong")

@Composable
private fun Log(state: State, log: List<Entry>, actions: Actions, now: Long) {
    var filter by rememberSaveable { mutableIntStateOf(0) }
    var many by rememberSaveable { mutableIntStateOf(40) }
    var open by remember { mutableStateOf<String?>(null) }
    var copied by remember { mutableStateOf(false) }
    var sure by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
        Title("Log")
        Big("× Close", 24.sp, Modifier.clickable(role = Role.Button, onClick = actions::closeLog).padding(8.dp))
    }
    Diary.tips(log, state.choices).take(2).forEach { tip ->
        Body(tip.text)
        Button("Yes") { actions.choose(tip.choices) }
    }
    Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
        FILTERS.forEachIndexed { i, t ->
            Big(t, 22.sp, Modifier.clickable(role = Role.Tab) { filter = i; many = 40 }.background(if (i == filter) c.ink else c.paper).padding(horizontal = 9.dp, vertical = 5.dp), if (i == filter) c.paper else c.ink, 1)
        }
    }
    val list = log.filter { when (filter) { 1 -> it.kind == Kind.SHOW; 2 -> it.kind == Kind.COUNT; 3 -> it.wrong; else -> true } }
    if (list.isEmpty()) Body(if (log.isEmpty()) "Nothing yet. It fills up as notifications come in." else "Nothing here.")
    var day = ""
    list.take(many).forEach { e ->
        val d = date(e.at, now)
        if (d != day) { day = d; Tag(d) }
        Column(Modifier.fillMaxWidth().clickable { open = if (open == e.id) null else e.id }.padding(vertical = 2.dp), Arrangement.spacedBy(3.dp)) {
            Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.Bottom) {
                Row(Modifier.weight(1f), Arrangement.spacedBy(8.dp), Alignment.Bottom) {
                    Big(e.who.ifEmpty { e.app }, 27.sp, Modifier.weight(1f, fill = false), lines = 1)
                    if (e.who.isNotEmpty()) Big(e.app, 19.sp, color = c.grey, lines = 1)
                }
                Big(clock(e.at), 19.sp, color = c.grey, lines = 1)
            }
            if (e.text.isNotEmpty()) Body(e.text, lines = if (open == e.id) 8 else 1)
            val what = when { e.kind == Kind.DROP -> "× Private"; e.kind == Kind.COUNT -> "○ Waited"; e.sent -> "● Kindle"; else -> "● Handled before it was sent" }
            Body("$what: ${e.why}" + if (e.wrong) " [marked wrong]" else "", color = c.grey, size = 13.sp)
            if (open == e.id) Column(Modifier.padding(top = 6.dp, bottom = 6.dp), Arrangement.spacedBy(4.dp)) {
                Toggle(when (e.kind) { Kind.SHOW -> "Wrong: it could have waited"; Kind.DROP -> "Wrong: it wasn't a code"; else -> "Wrong: it should have been shown" }, e.wrong) { actions.markWrong(e.id, it) }
                if (e.kind != Kind.DROP) NextTime(e.who.takeIf { e.person && ", " !in it }, e.pkg, e.app, state.choices, actions)
            }
        }
    }
    if (list.size > many) Button("Show older", solid = false) { many += 40 }
    Dashes()
    Body("To tune the rules themselves, copy a summary and paste it to Claude. It has app names, reasons and counts, but no people and no messages.", color = c.grey, size = 13.sp)
    Button(if (copied) "Copied" else "Copy summary", solid = false, enabled = log.isNotEmpty()) { actions.copy(Diary.report(log, state.version)); copied = true }
    Button(if (sure) "Tap again to delete it" else "Delete and stop the log", solid = false) {
        if (sure) { actions.keepLog(false); actions.closeLog() }
        sure = !sure
    }
}

private fun time(at: Long) = Instant.ofEpochSecond(at).atZone(ZoneId.systemDefault())
private fun clock(at: Long) = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).format(time(at))
private fun date(at: Long, now: Long): String {
    val d = time(at).toLocalDate()
    return when (ChronoUnit.DAYS.between(d, time(now).toLocalDate())) { 0L -> "Today"; 1L -> "Yesterday"; else -> DateTimeFormatter.ofPattern("EEEE d MMM").format(d) }
}

// ---------------------------------------------------------------- setup

@Composable
private fun Step(n: Int, title: String, done: Boolean, body: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(14.dp)) {
        Box(Modifier.clip(Notched()).background(if (done) c.ink else c.grey).padding(horizontal = 11.dp, vertical = 5.dp)) { Big(if (done) "✓" else "$n", 24.sp, color = c.paper) }
        Column(Modifier.weight(1f), Arrangement.spacedBy(12.dp)) {
            Big(title, 30.sp, Modifier.semantics { heading() })
            body()
        }
    }
    Dashes()
}

@Composable
private fun Setup(state: State, actions: Actions, clock: () -> Long) {
    Step(1, "Read notifications", state.listening) {
        if (state.listening) Body("On. They're sorted on this phone.")
        else {
            Body("Turn on Quiet in the list that opens. They're sorted on this phone.")
            Button("Open settings", onClick = actions::allowListening)
            Body("Is the switch grey? Open App info, tap ⋮ at the top, then Allow restricted settings.", color = c.grey, size = 13.sp)
            Button("App info", solid = false, onClick = actions::openAppInfo)
        }
    }
    Step(2, "Run in the background", state.unlimited) {
        if (state.unlimited) Body("On. It only wakes up when something important arrives.")
        else {
            Body("Without this, Android may hold a message back for hours.")
            Button("Allow", onClick = actions::allowBackground)
        }
    }
    Step(3, "Connect Google", state.google) {
        var again by rememberSaveable { mutableStateOf(false) }
        if (state.google && !again) {
            Body("Connected. Your script passes messages on, but can't read them.")
            Button("Connect again", solid = false) { again = true }
        } else {
            val address = remember { TextFieldState() } // not saved anywhere
            val code = remember { TextFieldState() }
            Body("Paste your script's address. Then run pair in the script and type the 8 digits it shows.")
            Field(address, "https://script.google.com/…", 300)
            Field(code, "8 digits", 12, digits = true)
            Button(if (state.busy) "Connecting…" else "Connect", enabled = !state.busy && address.text.isNotBlank() && code.text.count(Char::isDigit) == 8) {
                actions.connectGoogle(address.text.toString(), code.text.toString())
                code.clearText()
                again = false
            }
        }
    }
    Step(4, "Connect Kindle", state.kindle) { Kindle(state, actions, clock) }
    Step(5, "Ask Claude (optional)", state.claudeOn) { AskClaude(state, actions) }
    Big("Quiet ${state.version}", 30.sp, Modifier.semantics { heading() })
    Body("It looks for a new version when you open it, never in the background. Only updates signed with the same key as this app are installed.", color = c.grey, size = 13.sp)
    Button(if (state.looking) "Looking…" else "Check for updates", solid = false, enabled = !state.looking && !state.updating, onClick = actions::lookForUpdate)
    Dashes()
    var sure by rememberSaveable { mutableStateOf(false) }
    Body("Selling this phone, or starting over? This clears your Kindle's list and forgets every key. If a device is lost, run disconnectAll in the Google script too.", color = c.grey, size = 13.sp)
    Button(if (sure) "Tap again to disconnect" else "Disconnect everything", solid = false) {
        if (sure) actions.forget()
        sure = !sure
    }
}

@Composable
private fun Kindle(state: State, actions: Actions, clock: () -> Long) {
    val p = state.pairing
    when {
        !state.google -> Body("Connect Google first.", color = c.grey)
        p == null -> {
            Body(if (state.kindle) "Connected." else "Your Kindle and phone must be on the same Wi-Fi.")
            Button(if (state.busy) "One moment…" else if (state.kindle) "Show a new code" else "Show code", solid = !state.kindle, enabled = !state.busy, onClick = actions::startPairing)
        }
        else -> {
            var now by remember { mutableLongStateOf(clock()) }
            LaunchedEffect(p.code) { while (true) { delay(1000); now = clock() } }
            val view = LocalView.current
            DisposableEffect(Unit) {
                view.keepScreenOn = true
                onDispose { view.keepScreenOn = false; actions.stopPairing(connected = false) } // another tab ends it too
            }
            Body("On your Kindle, press power, tap TYPE THE CODE, and enter:")
            val pretty = PairCode.pretty(p.code)
            Box(Modifier.fillMaxWidth().clip(Notched()).background(c.ink).padding(vertical = 16.dp), contentAlignment = Alignment.Center) {
                Big(pretty.take(9) + "\n" + pretty.drop(10), 44.sp, color = c.paper, align = TextAlign.Center)
            }
            val left = (p.until - now).coerceAtLeast(0)
            Body("Works for %d:%02d more, while this screen is open.".format(left / 60, left % 60), color = c.grey, size = 13.sp)
            Button("My Kindle says Connected") { actions.stopPairing(connected = true) }
            Button("Cancel", solid = false) { actions.stopPairing(connected = false) }
        }
    }
}

@Composable
private fun AskClaude(state: State, actions: Actions) {
    val key = remember { TextFieldState() }
    Body("The phone decides most messages itself. For unclear ones, and emails that sound urgent, it can ask Claude: would you regret seeing this three hours late?")
    Body("Claude sees the text, the hour and the weekday, but not the sender's name, phone numbers, links or addresses. Messages with words about codes, money or health stay here, but a list of words can't catch everything.", color = c.grey, size = 13.sp)
    if (state.claudeKey) {
        Toggle("Ask Claude", state.claudeOn) { actions.setClaude(null, it, state.model) }
        Toggle("Use Haiku, about 20 times cheaper than Sonnet", state.model == Claude.HAIKU) { actions.setClaude(null, state.claudeOn, if (it) Claude.HAIKU else Claude.SONNET) }
        val about = remember { TextFieldState(state.choices.about) }
        Body("What matters to you right now? Claude reads this with every question.")
        Field(about, "I'm moving house, so the landlord and movers matter. Work can wait after 6.", 500)
        Button("Save", solid = false, enabled = about.text.toString().trim() != state.choices.about) { actions.choose(state.choices.copy(about = about.text.toString().trim())) }
        Body("Names of people don't help here, because Claude doesn't see who wrote. Choose people under Sorting.", color = c.grey, size = 13.sp)
        Body("At most ${Prefs.DAILY} questions a day.", color = c.grey, size = 13.sp)
        Button("Remove key", solid = false) { actions.setClaude("", false, state.model) }
    } else {
        Field(key, "Anthropic API key", 300, secret = true)
        Body("Make a separate key with a low spending limit for this.", color = c.grey, size = 13.sp)
        Button(if (state.busy) "Checking…" else "Save key", enabled = !state.busy && key.text.trim().startsWith("sk-")) {
            actions.setClaude(key.text.toString(), true, state.model)
            key.clearText()
        }
    }
}

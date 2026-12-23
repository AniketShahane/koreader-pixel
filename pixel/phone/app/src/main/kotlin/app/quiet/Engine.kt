package app.quiet

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.PowerManager
import app.quiet.core.PairCode
import app.quiet.core.Seal
import app.quiet.data.Claude
import app.quiet.data.Keys
import app.quiet.data.PairServer
import app.quiet.data.Prefs
import app.quiet.data.Relay
import app.quiet.data.Secrets
import app.quiet.domain.Choices
import app.quiet.domain.Kind
import app.quiet.domain.Note
import app.quiet.domain.Rules
import app.quiet.domain.Snapshot
import app.quiet.domain.Verdict
import app.quiet.notify.Listener
import app.quiet.notify.SyncWorker
import com.anthropic.errors.AnthropicException
import com.anthropic.errors.UnauthorizedException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject
import java.io.IOException
import java.net.Inet4Address

data class Pairing(val code: String, val until: Long)

/** Everything the screens show. It lives in memory only. */
data class State(
    val listening: Boolean = false,
    val unlimited: Boolean = false,
    val google: Boolean = false,
    val kindle: Boolean = false,
    val claudeKey: Boolean = false,
    val claudeOn: Boolean = false,
    val model: String = Claude.SONNET,
    val sorted: List<Pair<Note, Verdict>> = emptyList(),
    val choices: Choices = Choices(),
    val sentAt: Long? = null,
    val problem: String? = null,
    val busy: Boolean = false,
    val pairing: Pairing? = null,
)

/** Decides what goes to the Kindle, and sends it. */
class Engine(private val app: Context) {
    private val secrets = Secrets(app)
    private val prefs = Prefs(app)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val one = Mutex()
    val state = MutableStateFlow(State())

    @Volatile var keys: Keys = secrets.load()
        private set
    @Volatile private var choices = prefs.choices
    @Volatile private var shown: Set<String> = emptySet()   // keys of what's on the Kindle
    private var lastPrint: String? = null
    private val answers = object : LinkedHashMap<String, Boolean>() { // Claude's, by message
        override fun removeEldestEntry(e: MutableMap.MutableEntry<String, Boolean>) = size > 200
    }

    init { publish() }

    private fun now() = System.currentTimeMillis() / 1000

    fun rule(n: Note) = Rules.sort(n, choices)
    fun isShown(key: String) = key in shown

    // ------------------------------------------------------------ sending

    private var job: Job? = null
    private var due = 0L

    /** Something changed. Important news goes out in seconds; tidying up can wait half a minute. */
    @Synchronized fun changed(soon: Boolean) {
        val at = System.currentTimeMillis() + if (soon) 4_000 else 30_000
        if (job?.isActive == true && due <= at) return
        job?.cancel()
        due = at
        // Keep the phone awake just long enough to send
        val lock = if (soon && keys.connected) app.getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "quiet:send").apply { acquire(45_000) } else null
        job = scope.launch {
            try {
                delay(at - System.currentTimeMillis())
                synchronized(this@Engine) { job = null } // a change from here on starts a new round
                sync()
            } finally {
                lock?.let { if (it.isHeld) it.release() }
            }
        }
    }

    /** Send what's important now, if that changed. False means: try again later. */
    suspend fun sync(force: Boolean = false): Boolean = one.withLock {
        // Without a list from Android, sending would wipe the Kindle's
        val notes = Listener.instance?.notes() ?: return@withLock false
        val sorted = notes.map { it to verdict(it) }
        state.update { it.copy(sorted = sorted.sortedByDescending { p -> p.first.at }) }
        val k = keys
        if (!k.connected) return@withLock true
        val snap = Snapshot.of(sorted, Seal.unhex(k.seal), now())
        if (!force && snap.print == lastPrint) return@withLock true
        try {
            val r = Relay.post(k.address, snap.toJson(k.phone))
            if (r.optBoolean("ok")) {
                lastPrint = snap.print
                shown = Snapshot.shown(sorted, now()).mapTo(HashSet()) { it.key }
                state.update { it.copy(sentAt = now(), problem = null) }
            } else {
                state.update { it.copy(problem = "Google no longer knows this phone. Connect it again in Setup.") }
            }
            true
        } catch (_: IOException) {
            state.update { it.copy(problem = "Couldn't reach Google. Trying again when there's network.") }
            SyncWorker.retry(app)
            false
        }
    }

    private fun verdict(n: Note): Verdict {
        val v = rule(n)
        if (v.kind != Kind.ASK) return v
        val fallback = Rules.withoutClaude(n, v)
        if (!prefs.claudeOn || keys.claude.isEmpty() || !Rules.mayAskClaude(n)) return fallback
        val id = "${n.key}|${n.text.hashCode()}"
        val yes = answers[id] ?: run {
            if (!prefs.mayAsk(now() / 86_400)) return fallback
            runCatching { Claude(keys.claude, prefs.model).use { it.needsYou(n) } }.getOrNull()?.also { answers[id] = it }
        } ?: return fallback
        return if (yes) Verdict(Kind.SHOW, "Claude: needs you") else Verdict(Kind.COUNT, "Claude: can wait")
    }

    // ------------------------------------------------------------ the screens

    /** Tell the screens what's true now. */
    fun publish() {
        val notes = Listener.instance?.notes()
        state.update { s ->
            val known = s.sorted.associate { (n, v) -> n to v }
            s.copy(
                listening = Listener.instance != null,
                unlimited = app.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(app.packageName),
                google = keys.connected, kindle = keys.connected && prefs.kindle,
                claudeKey = keys.claude.isNotEmpty(), claudeOn = prefs.claudeOn, model = prefs.model,
                choices = choices,
                sorted = notes?.map { n -> n to rule(n).let { r -> if (r.kind != Kind.ASK) r else known[n] ?: Rules.withoutClaude(n, r) } }
                    ?.sortedByDescending { it.first.at } ?: s.sorted,
            )
        }
    }

    fun choose(c: Choices) {
        choices = c
        prefs.choices = c
        publish()
        changed(soon = true)
    }

    // ------------------------------------------------------------ connecting

    fun connectGoogle(pasted: String, code: String) {
        val address = Relay.address(pasted)
        if (address == null) {
            state.update { it.copy(problem = "That isn't the script's address. It starts with https://script.google.com/macros/ and ends in /exec.") }
            return
        }
        state.update { it.copy(busy = true, problem = null) }
        scope.launch {
            val problem = try {
                val r = Relay.post(address, JSONObject().put("pair", code.filter(Char::isDigit)).toString())
                val phone = r.optString("phone")
                val kindle = r.optString("kindle")
                val fine = Regex("[0-9a-f]{32}")
                if (fine.matches(phone) && fine.matches(kindle)) {
                    one.withLock {
                        val k = Keys(address, phone, kindle, Seal.hex(Seal.bytes(32)), keys.claude)
                        secrets.save(k)
                        keys = k
                        prefs.kindle = false // it needs the new key too
                        lastPrint = null
                    }
                    SyncWorker.heartbeat(app)
                    changed(soon = true)
                    null
                } else if (r.optString("error") == "code") "Wrong code. After five tries you need a new one."
                else "That code has expired. Run pair in the script for a new one."
            } catch (_: IOException) {
                "Couldn't reach the script. Check the address and your network."
            }
            state.update { it.copy(busy = false, problem = problem) }
            publish()
        }
    }

    private var server: PairServer? = null
    private var pairing: Job? = null

    /** Show a code and wait for the Kindle, for five minutes at most. */
    @Synchronized fun startPairing() {
        stopPairing()
        val k = keys
        val address = wifiAddress()
        if (!k.connected || address == null) {
            state.update { it.copy(problem = "Connect your phone to the Wi-Fi your Kindle uses.") }
            return
        }
        state.update { it.copy(busy = true, problem = null) }
        pairing = scope.launch {
            val code = PairCode.make(address.address)
            val feed = JSONObject().put("url", "${k.address}?key=${k.kindle}").put("key", k.seal).toString()
            val answer = PairCode.answer(code, feed)
            val until = now() + PAIR_SECONDS
            synchronized(this@Engine) {
                if (!isActive) return@launch // the screen was left meanwhile
                server = try { PairServer(address, answer) } catch (_: IOException) { null }
                state.update {
                    if (server == null) it.copy(busy = false, problem = "Couldn't open the connection. Try again in a minute.")
                    else it.copy(busy = false, pairing = Pairing(code, until))
                }
            }
            delay(PAIR_SECONDS * 1000)
            stopPairing()
        }
    }

    /** [connected] when you say the Kindle does. Only you can see that. */
    @Synchronized fun stopPairing(connected: Boolean = false) {
        if (connected) prefs.kindle = true
        val job = pairing ?: return
        pairing = null
        server?.close()
        server = null
        state.update { it.copy(pairing = null, busy = false) }
        job.cancel()
        publish()
    }

    private fun wifiAddress(): Inet4Address? {
        val net = app.getSystemService(ConnectivityManager::class.java)
        @Suppress("DEPRECATION")
        return net.allNetworks.filter {
            val c = net.getNetworkCapabilities(it)
            c != null && c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) && !c.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        }.firstNotNullOfOrNull { n ->
            net.getLinkProperties(n)?.linkAddresses?.firstNotNullOfOrNull { it.address as? Inet4Address }
        }
    }

    // ------------------------------------------------------------ Claude

    fun setClaude(key: String?, on: Boolean, model: String) {
        if (key != null) state.update { it.copy(busy = true, problem = null) }
        scope.launch {
            one.withLock {
                if (key != null) saveClaude(key.trim())
                prefs.claudeOn = on && keys.claude.isNotEmpty()
                prefs.model = model
                answers.clear()
            }
            // Try it with a made-up message, so a key that doesn't work shows now
            val problem = if (key.isNullOrBlank()) null else try {
                Claude(keys.claude, model).use { it.needsYou(Note("", "", "", "", "Can you bring the tent on Friday?", 0, person = true)) }
                null
            } catch (_: UnauthorizedException) {
                one.withLock { saveClaude(""); prefs.claudeOn = false }
                "Anthropic didn't accept that key."
            } catch (_: AnthropicException) {
                "The key is saved, but Claude didn't answer. Check your network, and that your account has credit."
            }
            state.update { it.copy(busy = false, problem = problem) }
            publish()
            changed(soon = false)
        }
    }

    private fun saveClaude(key: String) {
        val k = keys.copy(claude = key)
        secrets.save(k)
        keys = k
    }

    /** Take everything off the Kindle and the script, then forget every key and choice. */
    fun forget() {
        stopPairing()
        scope.launch {
            one.withLock {
                val k = keys
                if (k.connected) runCatching { Relay.post(k.address, Snapshot(0, emptyList()).toJson(k.phone)) }
                SyncWorker.stop(app)
                secrets.forget()
                prefs.forget()
                keys = Keys()
                choices = Choices()
                shown = emptySet()
                lastPrint = null
                answers.clear()
                state.value = State()
            }
            publish()
        }
    }

    private companion object { const val PAIR_SECONDS = 300L }
}

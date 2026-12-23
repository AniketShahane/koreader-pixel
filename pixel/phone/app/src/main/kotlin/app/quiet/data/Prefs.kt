package app.quiet.data

import android.content.Context
import androidx.core.content.edit
import app.quiet.domain.Choices

/** Your choices. No message, and nothing about one, is ever written here: see [Journal] for the log. */
class Prefs(context: Context) {
    private val p = context.getSharedPreferences("quiet", Context.MODE_PRIVATE)

    var choices: Choices
        get() = Choices(set("stars"), set("always"), set("never"), set("waits"), text("me"), text("about"))
        set(c) = p.edit { putStringSet("stars", c.stars); putStringSet("always", c.always); putStringSet("never", c.never); putStringSet("waits", c.waits); putString("me", c.me); putString("about", c.about) }

    var kindle by flag("kindle")       // the Kindle has picked up its code
    var beat by flag("beat_2")         // the twice-a-day report is planned the current way
    var logOff by flag("log_off")
    var claudeOn by flag("claude_on")
    var model: String
        get() = if (p.getString("model", null) == Claude.HAIKU) Claude.HAIKU else Claude.SONNET
        set(v) = p.edit { putString("model", v) }

    /** One more question to Claude today? Keeps a flood of messages from costing money. */
    fun mayAsk(today: Long): Boolean {
        val n = if (p.getLong("asked_day", 0) == today) p.getInt("asked", 0) else 0
        if (n >= DAILY) return false
        p.edit { putLong("asked_day", today); putInt("asked", n + 1) }
        return true
    }

    fun forget() = p.edit { clear() }

    private fun set(name: String): Set<String> = p.getStringSet(name, null)?.toSet() ?: emptySet()
    private fun text(name: String) = p.getString(name, null).orEmpty()
    private fun flag(name: String) = object {
        operator fun getValue(t: Any?, x: Any?) = p.getBoolean(name, false)
        operator fun setValue(t: Any?, x: Any?, v: Boolean) = p.edit { putBoolean(name, v) }
    }

    companion object { const val DAILY = 60 }
}

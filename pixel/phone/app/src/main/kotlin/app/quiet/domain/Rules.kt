package app.quiet.domain

/** One notification, without anything from Android in it. */
data class Note(
    val key: String,
    val pkg: String,
    val app: String,
    val who: String,
    val text: String,
    val at: Long,                  // seconds
    val group: String? = null,     // name of the group chat
    val person: Boolean = false,   // someone wrote this to you directly
    val category: String? = null,
    val priority: Boolean = false, // a conversation you marked as priority in Android
    val silent: Boolean = false,
    val background: Boolean = false, // ongoing, a summary of others, or our own
    val hidden: Boolean = false,   // Android hid the text because it holds a code
)

enum class Kind { SHOW, COUNT, DROP, ASK }

/** [why] is shown in the app, so a wrong decision is easy to spot and correct. */
data class Verdict(val kind: Kind, val why: String)

/** What you told the app yourself. */
data class Choices(
    val stars: Set<String> = emptySet(),
    val always: Set<String> = emptySet(),
    val never: Set<String> = emptySet(),
)

object Rules {
    private fun words(vararg w: String) = Regex("\\b(" + w.joinToString("|") + ")\\b", RegexOption.IGNORE_CASE)

    private val CODE = listOf(
        Regex("(?i)\\b(one[- ]?time|verification|security|log[- ]?in|sign[- ]?in|access|auth\\w*|confirmation|2fa|two[- ]factor)\\b.{0,40}\\b(code|pin|password|passcode|token)\\b"),
        Regex("(?i)\\b(code|pin|otp|passcode|password|token)\\b\\D{0,25}\\b[A-Z]?-?\\d[\\d -]{2,9}\\b"),
        Regex("(?i)\\b\\d{3,4}[- ]?\\d{0,4}\\b.{0,30}\\b(is your|code|otp|passcode)\\b"),
        Regex("(?i)\\botp\\b|\\b(password|passcode) (reset|is)\\b|\\breset (your|the) password\\b"),
    )
    private val DANGER = words("fraud\\w*", "suspicious", "unusual", "unauthori[sz]ed", "declined", "was this you",
        "did you (make|try|attempt)", "not you", "overdrawn", "locked", "blocked", "new (device|sign[- ]?in|log[- ]?in)")
    private val MONEY = Regex("(?i)[$£€₹]\\s?\\d|\\b(bank|banking|card|account|payment|paid|transaction|charged|debit\\w*|credit\\w*|balance|transfer\\w*|deposit\\w*|invoice|refund|iban|ssn|social security|paypal|venmo|zelle)\\b")
    private val MONEY_APP = Regex("(?i)bank|chase|citi|capitalone|enterprisemobile|amex|americanexpress|wellsfargo|infonow|usaa|discover|paypal|venmo|zelle|squareup\\.cash|wallet|robinhood|fidelity|schwab|vanguard|coinbase|revolut|wise|monarch|mint|finance")
    private val PROMO = words("\\d+% off", "sale", "deal", "deals", "offer", "offers", "coupon", "promo\\w*", "discount\\w*", "save up to",
        "limited time", "unsubscribe", "newsletter", "rewards?", "cashback", "recommended for you", "just posted", "trending")
    private val DELIVERY = words("out for delivery", "arriving (today|now|soon)", "arrives today", "delivered", "delivery attempt\\w*",
        "ready for pick[- ]?up", "ready to collect", "your (driver|courier|dasher|order) (is|has) (here|arriv\\w*|nearby|outside)", "has arrived")
    private val TRAVEL = words("flight .{0,30}(delayed|cancell?ed)", "gate (change|changed)", "boarding", "train .{0,20}(delayed|cancell?ed)")
    private val URGENT = words("urgent\\w*", "asap", "emergency", "hospital", "ambulance", "call me", "call back", "ring me", "right now", "immediately",
        "help me", "need you", "are you (ok|okay|safe|coming|here|there)", "where are you", "i'?m (outside|here)", "locked out")
    private val SMALL_TALK = Regex("(?i)^[\\W_]*(ok(ay)?|k+|lol|lmao|ha(ha)+|thanks?|thank you|thx|ty|cool|nice|great|yes|yep|yeah|no|nope|sure|good ?night|gn|good morning|gm|bye|np|same|wow|congrats|liked .*|loved .*|laughed at .*|reacted .*|sent a (sticker|gif|photo))?[\\W_]*$")
    private val BACKGROUND = setOf("transport", "progress", "service", "sys", "navigation", "stopwatch", "location_sharing", "workout", "status", "call")
    private val NOISE = setOf("promo", "social", "recommendation")

    /** Long enough for everything that is sent on (see [Snapshot]), short enough for the patterns. */
    private fun Note.all() = who.take(100) + " " + text.take(1000)

    fun sort(n: Note, c: Choices): Verdict {
        val all = n.all()
        fun show(why: String) = Verdict(Kind.SHOW, why)
        fun count(why: String) = Verdict(Kind.COUNT, why)
        // Codes first: nothing below, not even your own choices, may send one anywhere
        if (n.hidden || CODE.any { it.containsMatchIn(all) }) return Verdict(Kind.DROP, "Login code, never sent")
        if (n.background || n.category in BACKGROUND || n.who.isBlank()) return Verdict(Kind.DROP, "Not a message")
        if (n.pkg in c.never) return count("You turned this app off")
        if (c.stars.any { it.equals(n.who.trim(), ignoreCase = true) }) return show("A person you chose")
        if (n.priority) return show("Priority conversation")
        if (n.pkg in c.always) return show("You always want this app")
        if (n.category == "missed_call") return show("Missed call")
        if (n.silent) return count("Silent notification")
        if (n.category in NOISE) return count("Promotion or social")

        if (!n.person && MONEY_APP.containsMatchIn(n.pkg) || !n.person && MONEY.containsMatchIn(all)) {
            return if (DANGER.containsMatchIn(all)) show("Money warning") else count("Money, nothing wrong")
        }
        if (PROMO.containsMatchIn(all) && !(n.person && n.group == null)) return count("Promotion")
        if (!n.person) {
            if (DELIVERY.containsMatchIn(all)) return show("Delivery today")
            if (TRAVEL.containsMatchIn(all)) return show("Travel change")
            return if (URGENT.containsMatchIn(all) || DANGER.containsMatchIn(all)) ask("Sounds urgent") else count("Can wait")
        }
        if (SMALL_TALK.matches(n.text.take(1000))) return count("Small talk")
        if (URGENT.containsMatchIn(n.text.take(1000))) return if (n.group == null) show("Sounds urgent") else ask("Sounds urgent")
        return if (n.group == null) ask("Message to you") else count("Group chat")
    }

    private fun ask(why: String) = Verdict(Kind.ASK, why)

    /** When Claude is off, unreachable, or isn't allowed to see it. */
    fun withoutClaude(n: Note, asked: Verdict) =
        if (n.person && n.group == null) Verdict(Kind.SHOW, asked.why) else Verdict(Kind.COUNT, "Can wait")

    /** Money, passwords and health never go to Claude, whoever wrote them. */
    private val PRIVATE = words("password", "passcode", "pin", "code", "passport", "licen[cs]e number", "diagnos\\w*", "prescription", "test results?")
    fun mayAskClaude(n: Note): Boolean {
        val all = n.all()
        return !n.hidden && !MONEY_APP.containsMatchIn(n.pkg) && !MONEY.containsMatchIn(all) &&
            !PRIVATE.containsMatchIn(all) && CODE.none { it.containsMatchIn(all) }
    }
}

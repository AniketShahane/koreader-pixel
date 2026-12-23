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
    val sms: Boolean = false,      // companies send codes this way too
    val hidden: Boolean = false,   // Android or the app itself marked it as secret
)

enum class Kind { SHOW, COUNT, DROP, ASK }

/** [why] is shown in the app, so a wrong decision is easy to spot and correct. */
data class Verdict(val kind: Kind, val why: String)

/** What you told the app yourself. */
data class Choices(
    val stars: Set<String> = emptySet(),
    val always: Set<String> = emptySet(),
    val never: Set<String> = emptySet(),
    val waits: Set<String> = emptySet(), // people who can wait
) {
    fun isStar(who: String) = stars.has(who)
    fun canWait(who: String) = waits.has(who)
    fun star(who: String, on: Boolean) = copy(stars = stars.with(who, on), waits = if (on) waits.with(who, false) else waits)
    fun wait(who: String, on: Boolean) = copy(waits = waits.with(who, on), stars = if (on) stars.with(who, false) else stars)
    fun always(pkg: String, on: Boolean) = copy(always = if (on) always + pkg else always - pkg, never = never - pkg)
    fun never(pkg: String, on: Boolean) = copy(never = if (on) never + pkg else never - pkg, always = always - pkg)

    private fun Set<String>.has(who: String) = any { it.equals(who.trim(), ignoreCase = true) }
    private fun Set<String>.with(who: String, on: Boolean) = filterNot { it.equals(who.trim(), ignoreCase = true) }.toSet() + if (on) setOf(who.trim()) else emptySet()
}

object Rules {
    const val CODE = "May hold a login code: stays on this phone"

    private fun words(vararg w: String) = Regex("\\b(" + w.joinToString("|") + ")\\b", RegexOption.IGNORE_CASE)

    /** 482913, 482 913, 482-913, G-482913, 9F3K-22LM */
    private val TOKEN = Regex("(?<![\\w.,:/$€£₹#-])(?:[A-Z]{1,3}-)?(?:\\d{4,8}|\\d{2,4}(?:[ -]\\d{2,4}){1,3}|(?=[A-Z0-9-]*\\d)[A-Z0-9]{3,6}(?:-[A-Z0-9]{3,6}){1,2}|(?=[A-Z]*\\d)(?=\\d*[A-Z])[A-Z0-9]{5,8})(?![\\w%]|[.,:/]\\d)")
    private val YEAR = Regex("(19|20)\\d\\d")

    /** Next to one of these a token is a login code, whoever sent it. In a few languages. */
    private val CODE_WORD = Regex("(?i)code|c[oó]digo|codice|\\bkod|код|验证|驗證|認証|인증|\\bpin\\b|\\botp\\b|\\b[2m]fa\\b|two[- ](factor|step)|passw|passcode|passphrase|verif|vérif|authent|" +
        "(sign|log|logging|signing)[- ]?in|access key|\\btokens?\\b|(don'?t|do not|never) share|one[- ]?time|security (number|key)|best[äa]tig|контрол")
    /** And next to one of these when no friend would write it. */
    private val CODE_HINT = Regex("(?i)\\b(enter|use|type|confirm\\w*|expires?|valid for|minutes)\\b")
    private val SECRET = listOf(
        Regex("(?i)\\b(your|the|my|new) [\\w ]{0,20}(password|passcode|pin|otp|pw|pwd)\\b[\\s\\S]{0,12}\\S"),
        Regex("(?i)\\b(password|passcode|pwd|pw|otp)s?\\s*(is|:|=)"),
        Regex("(?i)(reset|change|forgot)[\\s\\S]{0,20}password"),
        Regex("(?i)(sign|log)[- ]?in[\\s\\S]{0,200}https?://|https?://\\S*(magic|verify|token|login|signin|auth|reset)"),
        Regex("(?i)\\b(one[- ]?time|verification|security|authentication|access|login|log[- ]in|sign[- ]in)\\b[\\s\\S]{0,40}\\b(codes?|pins?|passwords?|passcodes?|tokens?)\\b"),
    )

    /** Better one message too few on the Kindle than one code. */
    fun holdsCode(who: String, text: String, friend: Boolean): Boolean {
        val all = "$who $text"
        if (SECRET.any { it.containsMatchIn(all) }) return true
        if (TOKEN.findAll(text).none { !YEAR.matches(it.value) }) return false
        val stranger = who.none(Char::isLetter) // a bare number wrote this
        return stranger || CODE_WORD.containsMatchIn(all) || !friend && CODE_HINT.containsMatchIn(all)
    }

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

    private fun Note.code() = holdsCode(who.take(100), text.take(1000), friend = person && !sms)

    fun sort(n: Note, c: Choices): Verdict {
        val all = n.all()
        fun show(why: String) = Verdict(Kind.SHOW, why)
        fun count(why: String) = Verdict(Kind.COUNT, why)
        // Codes first: nothing below, not even your own choices, may send one anywhere
        if (n.hidden || n.code()) return Verdict(Kind.DROP, CODE)
        if (n.background || n.category in BACKGROUND || n.who.isBlank()) return Verdict(Kind.DROP, "Not a message")
        if (n.pkg in c.never) return count("You turned this app off")
        if (n.person && c.canWait(n.who)) return count("A person you let wait")
        if (c.isStar(n.who)) return show("A person you chose")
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

    /** Money, health and secrets are kept from Claude as well as a list of words can. */
    private val PRIVATE = Regex("(?i)\\b(passport|licen[cs]e|password\\w*|passcode\\w*|pin|pwd?|pass(es)? (is|are)|codes?|secret\\w*|private\\w*|confidential|(don'?t|do not) tell|between us|" +
        "owe[sd]?|owing|dollars?|bucks|euros?|pounds?|quid|rupees?|cash|money|pay|pays|payday|salary|wages?|rent|mortgage|loans?|debts?|tax(es)?|price|wire|loaned|lend|lent|borrow\\w*|broke|bankrupt\\w*|fired|laid off|insurance|" +
        "doctor\\w*|dr|nurse|clinic\\w*|hospital\\w*|surger\\w*|surgeon|operation|therap\\w*|psych\\w*|counsel\\w*|diagnos\\w*|prescri\\w*|medic\\w*|meds|pills?|dose|drugs?|symptoms?|sick\\w*|ill|illness|disease|infect\\w*|" +
        "cancer|tumou?r|biops\\w*|chemo\\w*|scan|x-?ray|mri|ultrasound|blood|positive|negative|hiv|std|sti|covid|pregnan\\w*|miscarr\\w*|abort\\w*|period|ivf|birth control|condoms?|sex\\w*|" +
        "depress\\w*|anti-?depress\\w*|anxi\\w*|panic|suicid\\w*|self[- ]harm|rehab|sober|drunk|addict\\w*|overdos\\w*|died|dead|death|funeral|" +
        "lawyer|attorney|court|police|arrest\\w*|divorc\\w*|custody|visa|immigration|test(s|ed)?|results?|appointment)\\b|\\d\\s?[$€£₹]")
    fun mayAskClaude(n: Note): Boolean {
        val all = n.all()
        return n.person && !n.hidden && !n.code() && !MONEY_APP.containsMatchIn(n.pkg) && !MONEY.containsMatchIn(all) && !PRIVATE.containsMatchIn(all)
    }
}

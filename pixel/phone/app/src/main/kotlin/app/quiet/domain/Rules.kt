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
    val me: String = "",                 // your name, to see when a group means you
    val about: String = "",              // what matters to you, for Claude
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
    const val TASK = "task"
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

    /** News about a password, not the password: a warning you want to see. */
    private val CHANGED = Regex("(?i)\\bpassword (was|has been|was just|just got) (changed|updated|reset)(?= (on|for|from|at|if)\\b|[.,;!]|\\s*$)")
    private val LINK = Regex("(?i)https?://|www\\.|\\b[\\w-]+\\.(com|net|org|info|top|xyz|io|co|me|ly|gl|app|link|site|online|shop|vip|cc)\\b")

    /** Better one message too few on the Kindle than one code. */
    fun holdsCode(who: String, text: String, friend: Boolean): Boolean {
        val all = "$who $text"
        val token = TOKEN.findAll(text).any { !YEAR.matches(it.value) }
        if (!token && CHANGED.containsMatchIn(text) && !LINK.containsMatchIn(text)) return false
        if (SECRET.any { it.containsMatchIn(all) }) return true
        if (!token) return false
        val stranger = who.none(Char::isLetter) // a bare number wrote this
        return stranger || CODE_WORD.containsMatchIn(all) || !friend && CODE_HINT.containsMatchIn(all)
    }

    // The question behind everything below: would you regret seeing this three hours late?

    private val DANGER = words("fraud\\w*", "suspicious", "unusual", "unauthori[sz]ed", "declined", "was this you",
        "did you (make|try|attempt|authori[sz]e)", "not you", "overdrawn", "overdraft", "locked", "blocked", "frozen", "new (device|sign[- ]?in|log[- ]?in)",
        "payment (failed|is due today|due today|was returned)", "(is|bill|payment) (over)?due today", "insufficient funds")
    private val MONEY = Regex("(?i)[$£€₹]\\s?\\d|\\b(bank|banking|card|account|payment|paid|transaction|charged|debit\\w*|credit\\w*|balance|transfer\\w*|deposit\\w*|invoice|bill|refund|iban|ssn|social security|paypal|venmo|zelle)\\b")
    private val MONEY_APP = Regex("(?i)bank|chase|citi|capitalone|enterprisemobile|amex|americanexpress|wellsfargo|infonow|usaa|discover|paypal|venmo|zelle|squareup\\.cash|wallet|robinhood|fidelity|schwab|vanguard|coinbase|revolut|wise|monarch|mint|finance")
    private val SECURITY = words("new (sign[- ]?in|log[- ]?in)", "new device (signed|logged|was added|added|is using|used)", "(suspicious|unusual) (activity|sign[- ]?in|log[- ]?in|attempt)", "password (was|has been|was just) (changed|updated|reset)",
        "someone (has|may have|tried to|just)( \\w+)? (your|sign|log|access)\\w*", "account (was|has been|is) (compromised|locked|hacked)")
    /** Your home, your safety. */
    private val SAFETY = words("smoke", "carbon monoxide", "co alarm", "fire alarm", "gas leak", "water leak", "leak detected", "alarm (triggered|is going off|went off)", "glass break\\w*",
        "(tornado|flash flood|hurricane|tsunami|earthquake|evacuation|wildfire|shelter)( \\w+)? (warning|order|alert|in place)", "evacuate", "(fall|crash|sos) detected", "may need help", "sos", "amber alert")
    private val PROMO = words("\\d+% off", "sale", "deal", "deals", "offer", "offers", "coupon", "promo\\w*", "discount\\w*", "save up to", "save \\d+%",
        "limited time", "unsubscribe", "newsletter", "rewards?", "cashback", "recommended for you", "just posted", "trending", "pre-?approved", "you'?ve won", "free trial")
    /** Someone is at the door or waiting in the street. A parcel isn't. */
    private val HERE = words("(driver|courier|dasher|rider|ride|uber|lyft|taxi|cab|shopper|technician) (is|has)( \\w+)? (here|arriving|arrived|outside|nearby|waiting|at your (door|location|pickup))",
        "your (driver|ride|uber|lyft|taxi|cab|courier|dasher) .{0,30}(here|arriving|arrived|outside|waiting|minutes? away)", "meet (your|the) (driver|courier|dasher|rider)", "waiting (outside|for you)", "delivery attempt\\w*", "signature (is )?(required|needed)")
    /** In these apps it's a name: "Marco has arrived". */
    private val RIDE_APP = Regex("(?i)ubercab|lyft|bolt|olacabs|grab|doordash|dd\\.|instacart|grubhub|gopuff|deliveroo")
    private val ARRIVED = words("(is|has)( \\w+)? (here|arriving|arrived|outside|nearby|waiting)")
    private val PARCEL = words("package", "parcel", "shipment", "order", "delivered", "delivery", "mail")
    private val TRAVEL = words("(flight|train|bus|departure)\\b.{0,40}\\b(delayed|cancell?ed|diverted|rebooked|new time)", "(delayed|cancell?ed).{0,20}(flight|train|bus)", "gate (change|changed|is now)", "(now|final|last call for|last) boarding", "boarding (now|has started|closes|soon)", "boarding call", "missed connection")

    private val EMERGENCY = words("emergency", "ambulance", "accident", "(in|to|at) (the )?(hospital|er|a&e|icu)", "heart attack", "stroke", "collapsed", "unconscious", "not breathing", "passed away", "(has |just )?died", "call (911|999|112|108)", "(been |got )?(robbed|mugged|arrested|attacked)", "missing since")
    private val URGENT = words("urgent\\w*", "asap", "call me", "call back", "call (us|mum|mom|dad|home)", "ring me", "pick up( the phone)?!*$", "help me", "i need (your )?help", "need you (to|here|now)", "are you (ok|okay|safe|coming|here|there|home|on your way|close|nearby)",
        "where are (you|u)", "where (r|are) (you|u)", "i'?m (outside|here|downstairs|at the door|lost|stuck|stranded)", "we'?re (outside|here|downstairs|waiting)", "(waiting|wait) for you", "locked out", "at your (door|place|gate)", "open the (door|gate)")
    /** News that matters, but that Claude doesn't get to see. */
    private val SERIOUS = words("cancer", "tumou?r", "biops\\w*", "surgery", "miscarr\\w*", "funeral", "died", "(is|was|found) dead", "death", "dying", "overdos\\w*", "suicid\\w*", "self[- ]harm", "fired", "laid off", "arrest\\w*", "police", "divorc\\w*", "evict\\w*", "broke (his|her|my|their) \\w+", "stolen", "diagnos\\w*", "test results?")
    private val REQUEST = Regex("(?i)\\b((can|could|would|will) (you|u)(?! (believe|imagine))|please|pls|plz|let me know|lmk|need (you|your|to know|an? answer)|waiting (on|for) (you|your)|(send|give|bring|get|grab|buy|tell|text|forward|check|confirm|sign|book|pick) (me|us|up|the|it|this|that|your|if|some|a)|do (you|u) (want|need|have|mind)|should (i|we)|(want|are you free|free) to|rsvp|confirm|remember to|don'?t forget|did (you|u) (get|send|pay|sign|book|finish|manage|pick|remember))\\b")
    private val SOON = Regex("(?i)\\b(today|tonight|tomorrow|tmrw|tmr|2moro|now|soon|this (morning|afternoon|evening)|in (an?|\\d+|a few|five|ten|twenty|half an?) ?(h|hrs?|hours?|m|mins?|minutes?)|(at|by|before|until|till|around) (\\d{1,2}([:.]\\d\\d)?( ?[ap]m)?|noon|midnight|lunch)|\\d{1,2}([:.]\\d\\d)? ?[ap]m|\\d{1,2}:\\d\\d|leaving|last (day|chance|minute)|deadline|closes)\\b")
    /** A plan that changes while you may already be on your way. */
    private val CHANGE = Regex("(?i)\\b((running|be|i'?m|im|gonna be) (\\w+ )?(\\w+ )?late|on (my|the|our) way|omw|be there (in|at|by|soon)|(have|need|gotta|got) to (cancel|resched\\w*|postpone|move)|cancel(l?ed|l?ing)?|resched\\w*|postponed?|moved to|instead of|(can'?t|cannot|won'?t|not gonna|can no longer) (make it|come|be there)|change of plans?|plans? (have |has )?changed|new (time|address|place)|started without)\\b")

    /** At work: someone is stuck right now. */
    private val BLOCKED = words("is down", "are down", "outage", "incident", "blocking (us|me|the)", "blocked on you", "asking for you", "on the line", "join (the|this|us|now)", "in the (call|meeting|room)", "(starts?|begins?|due) (in \\d+ min\\w*|now)")
    /** Talk that is as good tonight as now. */
    private val CHATTER = Regex("(?i)https?://|www\\.|\\b(love[ds]?|loving|lovely|amazing|awesome|funny|hilarious|gorgeous|beautiful|cute|delicious|yummy|so (good|true|tired|cool|nice|bored|happy|proud|excited)|such (a|an) (good|great|nice|fun)|" +
        "songs?|playlist|album|podcast|memes?|reels?|tiktok|movies?|season|episode|series|show|game|match|article|books?|recipe|photos?|pics?|pictures?|vacation|weekend|sunset|weather|" +
        "remember (when|that|the)|last (night|week|weekend|month|year|summer)|next (month|year|summer|winter)|some ?(time|day)|one day|look (at|what|how)|check (out|this)|(have|did) (you|u) (ever |even )?(see|seen|watch\\w*|hear|heard|read)|" +
        "how (was|is|are|were|did|have)|what'?s (up|new)|can (you|u) (believe|imagine)|(been|was) (thinking|wondering|reading|watching)|thinking (about|of)|this is|that'?s|ugh|omg|lol|lmao|haha\\w*|i'?m (dead|dying|eating|bored|watching|reading)|fyi|btw|just (got|finished|saw|had|heard)|finished|congrat\\w*|guess what|fun fact|no rush|whenever|when you (have|get) (time|a (chance|minute|moment))|good (morning|night|evening))\\b")

    private val SMALL_TALK = Regex("(?i)^[^\\p{L}\\p{N}]*(ok(ay)?|k+|lol+|lmao|rofl|ha(ha)+h?|he(he)+|thanks?( (so much|a lot|you|man|bro))?|thank you( so much)?|thx|ty|cool|nice( one)?|great|perfect|awesome|sounds good|got it|will do|sure( thing)?|of course|no (problem|worries)|np|yes|yep|yeah|yup|no|nope|good ?night|gn|good morning|gm|good evening|bye|see (you|ya|u)( (soon|later|there|tomorrow))?|same|wow|omg|congrats|congratulations|happy (birthday|new year|diwali|holi|christmas|anniversary)|merry christmas|love (you|it|this)|miss you|(what'?s|wass?) ?up|sup|hi|hey+|hello|yo|how (are|r) (you|u)( doing)?|" +
        "liked .*|loved .*|laughed at .*|emphasized .*|disliked .*|questioned .*|reacted .*|(sent|shared) (a|an|you a|you an|\\d+) .*|(photo|video|gif|sticker|image|voice message|audio|📷.*|🎥.*|🎤.*))?[^\\p{L}\\p{N}]*$")
    private val BACKGROUND = setOf("transport", "progress", "service", "sys", "navigation", "stopwatch", "location_sharing", "workout", "status", "call")
    private val NOISE = setOf("promo", "social", "recommendation")
    private val REMINDER = setOf("alarm", "event", "reminder")
    private val EMAIL_APP = Regex("(?i)android\\.gm$|outlook|mail|superhuman|\\.k9|readdle\\.spark")
    /** The start of an email: the subject and the first lines. */
    private const val SUBJECT = 300
    private val EMAIL_URGENT = words("urgent\\w*", "asap", "as soon as possible", "immediate(ly)?", "time[- ]sensitive", "emergency", "call me", "right away",
        "(action|response|reply|signature|approval) (is )?(required|needed)( by)? (today|tonight|tomorrow|now)", "(due|deadline|respond|reply|expires?)( is| by)? (today|tonight|tomorrow)",
        "(closed|closing|closes|dismissal|cancell?ed|moved|rescheduled|delayed|postponed)\\b.{0,40}\\b(today|tonight|tomorrow|this (morning|afternoon|evening))", "(today|tonight|tomorrow)('s)?\\b.{0,40}\\b(is |has been |was )?(closed|cancell?ed|moved|rescheduled|delayed|postponed)")
    /** Sent to thousands: its hurry isn't yours. */
    private val BULK = words("unsubscribe", "view (this |it )?(email )?(in|online)( your)? ?(browser)?", "newsletter", "digest", "webinar", "last chance", "(ends?|ending) (today|tonight|tomorrow|soon|in \\d+)", "(hours?|days?) (left|only)", "don'?t miss", "hurry", "shop", "new arrivals", "survey", "exclusive", "early access", "free", "tickets? (on sale|available)", "register now", "sign up", "subscribe\\w*", "upgrade")
    /** What scam emails say. A real one comes from the bank's own app too. */
    private val SCAM = words("accounts?", "suspend\\w*", "verify", "verification", "prize", "winner", "won", "gift cards?", "crypto", "bitcoin", "wire", "invoice", "customs", "package", "parcel", "inherit\\w*", "irs", "tax refund", "storage (is )?(almost )?full", "antivirus", "wallet", "log ?in", "sign ?in")
    private val TASKS = Regex("(?i)^com\\.google\\.android\\.apps\\.tasks$")
    private val WORK_APP = Regex("(?i)slack|microsoft\\.teams|apps\\.dynamite|webex|mattermost|rocket\\.chat|zoom|discord|asana|jira|atlassian|linear|github|gitlab|figma|trello|basecamp")
    fun isEmail(n: Note) = n.category == "email" || EMAIL_APP.containsMatchIn(n.pkg)
    fun isWork(n: Note) = WORK_APP.containsMatchIn(n.pkg)
    private val SPAM_CALL = words("spam", "scam", "telemarket\\w*", "robocall", "fraud risk")

    /** Long enough for everything that is sent on (see [Snapshot]), short enough for the patterns. */
    private fun Note.all() = who.take(100) + " " + text.take(1000)
    private fun Note.words() = text.take(1000)
    private fun Note.number() = who.none(Char::isLetter)
    /** A five or six digit sender is a company's machine, not a person. */
    private fun Note.company() = sms && number() && who.count(Char::isDigit) in 3..6
    private fun Note.stranger() = number() && !company()
    private fun Note.means(me: String) = me.isNotBlank() && Regex("(?i)(?<!\\p{L})" + Regex.escape(me.trim()) + "(?!\\p{L})").containsMatchIn(words())

    private fun Note.code() = holdsCode(who.take(100), text.take(1000), friend = person && !sms)

    fun sort(n: Note, c: Choices): Verdict {
        val all = n.all()
        fun show(why: String) = Verdict(Kind.SHOW, why)
        fun count(why: String) = Verdict(Kind.COUNT, why)
        // Codes first: nothing below, not even your own choices, may send one anywhere
        if (n.hidden || n.code()) return Verdict(Kind.DROP, CODE)
        if (n.background || n.category in BACKGROUND || n.who.isBlank()) return Verdict(Kind.DROP, "Not a message")

        // Then what you chose
        if (n.pkg in c.never) return count("You turned this app off")
        if ((n.person || isEmail(n)) && c.canWait(n.who)) return count("A person you let wait")
        if (c.isStar(n.who)) return show("A person you chose")
        if (n.priority) return show("Priority conversation")
        if (n.pkg in c.always) return show("You always want this app")

        if (n.category == "missed_call") return if (SPAM_CALL.containsMatchIn(all)) count("Likely a spam call") else show("Missed call")
        if (n.silent) return count("Silent notification")
        if (n.category in NOISE) return count("Promotion or social")
        // You asked to be told at this very moment. (Events are on the Kindle's calendar already.)
        if (TASKS.containsMatchIn(n.pkg) || n.category == TASK) return show("Your reminder")
        if (n.category in REMINDER) return count("Reminder")
        if (isEmail(n)) return email(n)

        val link = LINK.containsMatchIn(all)
        val danger = DANGER.containsMatchIn(all)
        if (n.sms && link && (danger || n.stranger() || PARCEL.containsMatchIn(all))) return count("Could be a scam: a link from a number")
        val money = MONEY.containsMatchIn(all)
        if (n.sms && danger && money) return show("Money warning")

        if (!n.person || n.company()) {
            if (PROMO.containsMatchIn(all)) return count("Promotion")
            if (SECURITY.containsMatchIn(all)) return show("Security alert")
            if (MONEY_APP.containsMatchIn(n.pkg) || money) return if (danger) show("Money warning") else count("Money, nothing wrong")
            if (SAFETY.containsMatchIn(all)) return show("Safety alert")
            if (TRAVEL.containsMatchIn(all)) return show("Travel change")
            if ((HERE.containsMatchIn(n.words()) || RIDE_APP.containsMatchIn(n.pkg) && ARRIVED.containsMatchIn(n.words())) && !Regex("(?i)\\b(package|parcel|shipment)\\b").containsMatchIn(all)) return show("Someone is at the door")
            return count(if (PARCEL.containsMatchIn(all)) "Order or parcel" else "Can wait")
        }
        if (SMALL_TALK.matches(n.words())) return count("Small talk")
        if (EMERGENCY.containsMatchIn(n.words())) return if (n.group == null) show("Sounds like an emergency") else ask("Sounds like an emergency")
        if (n.group != null) return when {
            PROMO.containsMatchIn(all) -> count("Promotion")
            n.means(c.me) -> ask("Mentions you")
            URGENT.containsMatchIn(n.words()) -> ask("Sounds urgent")
            else -> count("Group chat")
        }
        if (URGENT.containsMatchIn(n.words())) return show("Sounds urgent")
        return ask("Message to you")
    }

    /** Most email can wait, and anyone can call theirs urgent. */
    private fun email(n: Note): Verdict {
        val t = n.who.take(100) + " " + n.text.take(SUBJECT)
        return when {
            PROMO.containsMatchIn(n.all()) || BULK.containsMatchIn(n.all()) -> Verdict(Kind.COUNT, "Newsletter or offer")
            SCAM.containsMatchIn(t) || MONEY.containsMatchIn(t) -> Verdict(Kind.COUNT, "Email about an account or money")
            SAFETY.containsMatchIn(t) || EMERGENCY.containsMatchIn(t) || TRAVEL.containsMatchIn(t) || EMAIL_URGENT.containsMatchIn(t) -> ask("Urgent email")
            (REQUEST.containsMatchIn(t) || CHANGE.containsMatchIn(t) || "?" in t) && SOON.containsMatchIn(t) -> ask("Email about today")
            else -> Verdict(Kind.COUNT, "Email can wait")
        }
    }

    private fun ask(why: String) = Verdict(Kind.ASK, why)

    /** When Claude is off, unreachable, or isn't allowed to see it. */
    fun withoutClaude(n: Note, asked: Verdict): Verdict {
        val t = n.words()
        val wants = REQUEST.containsMatchIn(t)
        val soon = SOON.containsMatchIn(t)
        fun show(why: String) = Verdict(Kind.SHOW, why)
        return when {
            asked.why == "Sounds like an emergency" || isEmail(n) -> show(asked.why)
            n.group != null -> if (asked.why == "Mentions you" && (wants || soon || "?" in t)) show(asked.why) else Verdict(Kind.COUNT, "Group chat")
            SERIOUS.containsMatchIn(t) -> show("Sounds serious")
            CHANGE.containsMatchIn(t) -> show("A plan changes")
            wants && soon -> show("Needs you today")
            n.stranger() -> Verdict(Kind.COUNT, "A number you don't know")
            isWork(n) -> if (BLOCKED.containsMatchIn(t)) show("Someone is stuck") else Verdict(Kind.COUNT, "Work, no hurry")
            soon && "?" in t -> show("Asks about today")
            CHATTER.containsMatchIn(t) -> Verdict(Kind.COUNT, "No hurry")
            wants -> show("Asks you for something")
            // Someone wrote to you and nothing says it can wait: better one too many than "you left the stove on" too late
            else -> show(if (readable(t)) "Written to you" else "Can't judge this language")
        }
    }

    private val COMMON = words("the", "a", "an", "to", "you", "u", "i", "i'?m", "is", "are", "it", "it'?s", "and", "in", "on", "for", "me", "my", "we", "of", "at", "that", "this", "do", "did", "have", "can", "be", "so", "not", "what", "when", "how", "who", "will", "was", "with", "your", "just", "got", "from", "he", "she", "they", "but", "if", "all", "new", "good", "love", "see")
    /** The rules only know English. */
    private fun readable(t: String): Boolean {
        val w = Regex("\\p{L}[\\p{L}\\p{M}']*").findAll(t).count()
        return w < 3 || COMMON.containsMatchIn(t)
    }

    /** Money, health and secrets are kept from Claude as well as a list of words can. */
    private val PRIVATE = Regex("(?i)\\b(passport|licen[cs]e|password\\w*|passcode\\w*|pin|pwd?|pass(es)? (is|are)|codes?|secret\\w*|private\\w*|confidential|(don'?t|do not) tell|between us|" +
        "owe[sd]?|owing|dollars?|bucks|euros?|pounds?|quid|rupees?|cash|money|pay|pays|payday|salary|wages?|rent|mortgage|loans?|debts?|tax(es)?|price|wire|loaned|lend|lent|borrow\\w*|broke|bankrupt\\w*|fired|laid off|insurance|" +
        "doctor\\w*|dr|nurse|clinic\\w*|hospital\\w*|surger\\w*|surgeon|operation|therap\\w*|psych\\w*|counsel\\w*|diagnos\\w*|prescri\\w*|medic\\w*|meds|pills?|dose|drugs?|symptoms?|sick\\w*|ill|illness|disease|infect\\w*|" +
        "cancer|tumou?r|biops\\w*|chemo\\w*|scan|x-?ray|mri|ultrasound|blood|positive|negative|hiv|std|sti|covid|pregnan\\w*|miscarr\\w*|abort\\w*|period|ivf|birth control|condoms?|sex\\w*|" +
        "depress\\w*|anti-?depress\\w*|anxi\\w*|panic|suicid\\w*|self[- ]harm|rehab|sober|drunk|addict\\w*|overdos\\w*|died|dead|death|funeral|" +
        "lawyer|attorney|court|police|arrest\\w*|divorc\\w*|custody|visa|immigration|test(s|ed)?|results?|appointment)\\b|\\d\\s?[$€£₹]")
    fun mayAskClaude(n: Note): Boolean {
        val all = n.all()
        return (n.person || isEmail(n)) && !n.hidden && !n.code() && !MONEY_APP.containsMatchIn(n.pkg) && !MONEY.containsMatchIn(all) && !PRIVATE.containsMatchIn(all)
    }
}

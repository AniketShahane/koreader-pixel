package app.quiet.domain

/**
 * When to send. The costly part is switching the phone's radio on, so a send happens while it's still on
 * anyway: right after a message came in, or when you put the phone away.
 */
object Pace {
    /** Let the rest of a burst ("Hey" "you there?") come in, but be done before the radio goes back to sleep. */
    const val BURST = 3_000L
    /** You're on the phone, so you see the message there. Most are answered before the screen goes off, and never sent. */
    const val NEWS_AT_MOST = 2 * 60_000L
    /** An answered message may stay on the Kindle this long, if the screen doesn't go off first. */
    const val TIDY_AT_MOST = 10 * 60_000L

    /** How long to wait; with the screen on, going dark ends the wait early. */
    fun wait(news: Boolean, screenOn: Boolean) = when {
        !screenOn -> BURST
        news -> NEWS_AT_MOST
        else -> TIDY_AT_MOST
    }

    /** "Still here" is only worth a send when nothing else said so for a while. */
    const val QUIET = 10 * 3600L
    fun mustReport(sentAt: Long?, now: Long) = sentAt == null || now - sentAt !in 0 until QUIET
}

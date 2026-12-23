package app.quiet.notify

import android.app.Notification
import android.content.ComponentName
import android.content.Context
import android.content.res.Resources
import android.graphics.Canvas
import android.graphics.drawable.Icon
import android.os.Process
import android.provider.Telephony
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import androidx.core.app.NotificationCompat
import androidx.core.graphics.createBitmap
import app.quiet.QuietApp
import app.quiet.domain.Note
import app.quiet.domain.Rules
import app.quiet.domain.Snapshot
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap

/** Android tells this service about every notification. It keeps nothing itself: it reads the list when asked. */
class Listener : NotificationListenerService() {
    private val engine get() = (application as QuietApp).engine

    override fun onListenerConnected() {
        instance = this
        engine.start()
    }

    override fun onListenerDisconnected() {
        if (instance === this) instance = null
        engine.publish()
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification, ranking: RankingMap) {
        if (sbn.isOngoing) return // music, downloads and maps update all the time
        val note = note(sbn, ranking)
        if (note != null) engine.log(note)
        when {
            note != null && engine.mayShow(note) -> if (!engine.knows(note)) engine.changed(news = true)
            engine.isShown(sbn.key) -> engine.changed(news = false)
            // Most notifications end here, without waking anything else up
        }
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        if (engine.isShown(sbn.key)) engine.changed(news = false)
    }

    /** What's in the notification shade right now, or null if Android doesn't answer. */
    fun notes(): List<Note>? = runCatching {
        val ranking = currentRanking
        activeNotifications.mapNotNull { note(it, ranking) }
    }.getOrNull()

    private fun note(sbn: StatusBarNotification, ranking: RankingMap): Note? = runCatching {
        if (sbn.user != Process.myUserHandle()) return@runCatching null // a work profile keeps its messages
        val n = sbn.notification
        val rank = Ranking().takeIf { ranking.getRanking(sbn.key, it) }
        val chat = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(n)
        val last = chat?.messages?.lastOrNull { it.person != null }
        val title = n.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val plain = (n.extras.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: n.extras.getCharSequence(Notification.EXTRA_TEXT))?.toString().orEmpty()
        // Everything the last person wrote in a row: "Hey" "you there?" "call me"
        val text = if (last == null) plain else chat.messages.takeLastWhile { it.person?.name?.toString() == last.person?.name?.toString() }
            .takeLast(5).joinToString("\n") { it.text?.toString().orEmpty() }
        val answered = last != null && chat.messages.last().person == null // your own reply came last
        val message = n.category == Notification.CATEGORY_MESSAGE
        Note(
            key = sbn.key,
            pkg = sbn.packageName,
            app = appName(sbn.packageName),
            who = (last?.person?.name?.toString() ?: title).ifBlank { appName(sbn.packageName) },
            text = text.ifBlank { plain },
            at = (last?.timestamp?.takeIf { it > 0 } ?: sbn.postTime) / 1000,
            group = if (chat?.isGroupConversation == true) (chat.conversationTitle?.toString() ?: title).ifBlank { "Group" } else null,
            person = last != null || message,
            // Google Calendar may tell you about a task when the Tasks app isn't installed
            category = if (sbn.packageName.startsWith("com.google.") && rank?.channel?.let { "task" in "${it.id} ${it.name}".lowercase() } == true) Rules.TASK else n.category,
            priority = rank?.channel?.isImportantConversation == true,
            silent = (rank?.importance ?: DEFAULT) < DEFAULT,
            background = sbn.isOngoing || answered || sbn.packageName == packageName || n.flags and Notification.FLAG_GROUP_SUMMARY != 0,
            sms = sbn.packageName == Telephony.Sms.getDefaultSmsPackage(this),
            hidden = n.visibility == Notification.VISIBILITY_SECRET || HIDDEN.any { plain == it || text == it },
        )
    }.getOrNull()

    /**
     * The app's own one-colour logo, the one in the status bar, for the Kindle. Asked only for what is
     * sent, and drawn once for each app.
     */
    fun logo(note: Note): String? = logos[note.pkg] ?: runCatching {
        drawLogo(this, activeNotifications.first { it.key == note.key }.notification.smallIcon)
    }.getOrNull()?.also { logos[note.pkg] = it }

    private fun appName(pkg: String) = names.getOrPut(pkg) {
        runCatching { packageManager.getApplicationLabel(packageManager.getApplicationInfo(pkg, 0)).toString() }
            .getOrElse { pkg.substringAfterLast('.').replaceFirstChar(Char::uppercase) }
    }

    companion object {
        private const val DEFAULT = 3 // NotificationManager.IMPORTANCE_DEFAULT
        private val names = HashMap<String, String>()
        private val logos = ConcurrentHashMap<String, String>()

        /** What Android 15+ puts in place of a text with a login code, in the phone's language. */
        private val HIDDEN: Set<String> by lazy {
            val r = Resources.getSystem()
            @Suppress("DiscouragedApi")
            val id = r.getIdentifier("redacted_notification_message", "string", "android")
            setOfNotNull("Sensitive notification content hidden", if (id != 0) r.getString(id) else null)
        }

        @Volatile var instance: Listener? = null
            private set

        /** Empty if the icon has no shape to show. */
        fun drawLogo(c: Context, icon: Icon): String {
            val size = Snapshot.LOGO * 4
            val picture = createBitmap(size, size)
            icon.loadDrawable(c)?.run {
                setBounds(0, 0, size, size)
                draw(Canvas(picture))
            }
            val pixels = IntArray(size * size)
            picture.getPixels(pixels, 0, size, 0, 0, size, size)
            return Snapshot.logo(IntArray(pixels.size) { pixels[it] ushr 24 }, size)?.let(Base64.getEncoder()::encodeToString).orEmpty()
        }

        fun name(c: Context) = ComponentName(c, Listener::class.java)
        fun wakeUp(c: Context) = requestRebind(name(c))
    }
}

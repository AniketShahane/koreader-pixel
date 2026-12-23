package app.quiet

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.os.SystemClock
import app.quiet.data.Updates
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.io.File
import java.io.IOException

/**
 * Updates the app from inside the app. It looks only while the app is open, and installs only when you tap.
 *
 * Android wants you to allow that once in its settings. It then lets the app replace itself without
 * another question, but still asks you before anything else is installed. This class never tries that.
 */
class Updater(private val app: Context, private val scope: CoroutineScope, private val state: MutableStateFlow<State>) {
    private val dir = File(app.cacheDir, "update")
    private val one = Mutex()
    private val me = app.packageManager.getPackageInfo(app.packageName, FLAGS)
    private var looked: Long? = null

    /** [asked]: you tapped the button, so say what came of it. */
    fun look(asked: Boolean) {
        val t = SystemClock.elapsedRealtime()
        if (!asked && looked?.let { t - it < EVERY } == true) return
        looked = t
        if (asked) state.update { it.copy(looking = true, problem = null) }
        scope.launch {
            one.withLock {
                // Downloaded earlier, but not installed
                val here = dir.listFiles().orEmpty().mapNotNull { f -> f.name.removeSuffix(".apk").toIntOrNull()?.takeIf { genuine(f, it) } }.maxOrNull()
                val there = try { Updates.newest() } catch (_: IOException) { null }
                val new = listOfNotNull(here, there).maxOrNull()?.takeIf { it > me.longVersionCode }
                if (new == null) dir.deleteRecursively()
                state.update {
                    it.copy(
                        update = new, looking = false,
                        problem = if (!asked || new != null) it.problem else if (there == null) "Couldn't look for updates. Check your network." else "You have the newest version.",
                    )
                }
            }
        }
    }

    fun install() {
        val version = state.value.update ?: return
        if (state.value.updating) return
        state.update { it.copy(updating = true, problem = null) }
        scope.launch {
            one.withLock {
                val problem = try {
                    val file = File(dir, "$version.apk")
                    if (!genuine(file, version)) {
                        dir.deleteRecursively()
                        dir.mkdirs()
                        Updates.download(version, file)
                    }
                    if (genuine(file, version)) { hand(file); null }
                    else { dir.deleteRecursively(); "That download isn't a genuine Quiet update, so it wasn't installed." }
                } catch (_: IOException) {
                    "Couldn't download the update. Check your network and try again."
                } catch (_: SecurityException) {
                    BLOCKED
                }
                if (problem != null) state.update { it.copy(updating = false, problem = problem) }
            }
        }
    }

    /** This app, exactly the version it says it is, newer than this one, and signed with the same key. */
    private fun genuine(file: File, version: Int): Boolean {
        if (!file.isFile) return false
        val it = app.packageManager.getPackageArchiveInfo(file.path, FLAGS) ?: return false
        return it.packageName == me.packageName && it.longVersionCode == version.toLong() && version > me.longVersionCode &&
            signers(it).let { s -> s.isNotEmpty() && s == signers(me) }
    }

    private fun signers(p: PackageInfo) = p.signingInfo?.apkContentsSigners.orEmpty().map { it.toCharsString() }.toSet()

    /** Over to Android, which checks the signature again, then closes the app and replaces it. */
    private fun hand(file: File) {
        val installer = app.packageManager.packageInstaller
        installer.mySessions.forEach { runCatching { installer.abandonSession(it.sessionId) }.getOrNull() }
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(me.packageName)
            setSize(file.length())
            setInstallReason(PackageManager.INSTALL_REASON_USER)
            setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = installer.createSession(params)
        installer.openSession(id).use { s ->
            s.openWrite("quiet", 0, file.length()).use { out ->
                file.inputStream().use { it.copyTo(out) }
                s.fsync(out)
            }
            app.registerReceiver(Answer(id), IntentFilter(ANSWER), Context.RECEIVER_NOT_EXPORTED)
            val answer = PendingIntent.getBroadcast(
                app, id, Intent(ANSWER).setPackage(app.packageName),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE, // Android writes its answer into it
            )
            s.commit(answer.intentSender)
        }
    }

    /** Android has a question first, or it didn't work. When it works, this version of the app is gone by then. */
    private inner class Answer(private val id: Int) : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            if (i.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1) != id) return
            val status = i.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
            if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                val question = i.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                if (question != null && runCatching { app.startActivity(question.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }.isSuccess) return
            }
            app.unregisterReceiver(this)
            runCatching { app.packageManager.packageInstaller.abandonSession(id) }.getOrNull()
            val no = status == PackageInstaller.STATUS_FAILURE_ABORTED // you tapped Cancel
            state.update { it.copy(updating = false, byHand = !no, problem = if (no) null else BLOCKED) }
        }
    }

    private companion object {
        const val EVERY = 6 * 3_600_000L
        const val ANSWER = "app.quiet.INSTALLED"
        const val BLOCKED = "Your phone didn't let Quiet update itself. Download it in your browser instead, and open the file."
        val FLAGS: PackageManager.PackageInfoFlags = PackageManager.PackageInfoFlags.of(PackageManager.GET_SIGNING_CERTIFICATES.toLong())
    }
}

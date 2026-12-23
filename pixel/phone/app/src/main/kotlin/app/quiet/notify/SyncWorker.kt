package app.quiet.notify

import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.ListenableWorker
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequest
import androidx.work.PeriodicWorkRequest
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import app.quiet.QuietApp
import kotlinx.coroutines.runBlocking
import java.util.concurrent.TimeUnit

/** Tries again when there's network, and says "still here" when nothing else did for half a day. */
class SyncWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): ListenableWorker.Result {
        val engine = (applicationContext as QuietApp).engine
        if (!engine.keys.connected) return Result.success()
        if (Listener.instance == null) {
            Listener.wakeUp(applicationContext)
            Thread.sleep(5_000)
        }
        return if (runBlocking { engine.sync(report = true) } || runAttemptCount >= 6) Result.success() else Result.retry()
    }

    companion object {
        private val online = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

        fun retry(c: Context) {
            val work = OneTimeWorkRequest.Builder(SyncWorker::class.java).setConstraints(online)
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 1, TimeUnit.MINUTES).build()
            WorkManager.getInstance(c).enqueueUniqueWork("retry", ExistingWorkPolicy.KEEP, work)
        }

        fun heartbeat(c: Context) {
            val work = PeriodicWorkRequest.Builder(SyncWorker::class.java, 12, TimeUnit.HOURS, 2, TimeUnit.HOURS)
                .setConstraints(online).build()
            WorkManager.getInstance(c).enqueueUniquePeriodicWork("heartbeat", ExistingPeriodicWorkPolicy.UPDATE, work)
        }

        fun stop(c: Context) = WorkManager.getInstance(c).cancelAllWork()
    }
}

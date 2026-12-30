package app.prism.next.prism_client

import android.content.Context
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequest
import androidx.work.PeriodicWorkRequest
import androidx.work.WorkManager
import java.util.concurrent.TimeUnit

internal object WidgetSyncScheduler {
    private const val PERIODIC = "prism_widget_sync"
    private const val BOOT = "prism_widget_boot_sync"

    fun shouldSchedulePeriodicSync(syncEnabled: Boolean, hasScheduleWidgets: Boolean) =
        syncEnabled && hasScheduleWidgets

    fun enabled(context: Context) =
        shouldSchedulePeriodicSync(WidgetSuite.syncEnabled(context), WidgetSuite.hasScheduleWidgets(context))

    @Synchronized
    fun reconcile(context: Context, isBoot: Boolean = false) {
        val manager = WorkManager.getInstance(context.applicationContext)
        if (!enabled(context)) {
            manager.cancelUniqueWork(PERIODIC)
            manager.cancelUniqueWork(BOOT)
            return
        }
        val connected = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED)
        val periodic = PeriodicWorkRequest.Builder(WidgetSyncWorker::class.java, 30, TimeUnit.MINUTES)
            .setConstraints(connected.setRequiresBatteryNotLow(true).build())
            .build()
        manager.enqueueUniquePeriodicWork(PERIODIC, ExistingPeriodicWorkPolicy.KEEP, periodic)
        if (isBoot) {
            // Collapse boot broadcasts from the reminder and widget receivers.
            val once = OneTimeWorkRequest.Builder(WidgetSyncWorker::class.java)
                .setInitialDelay(10, TimeUnit.SECONDS)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .build()
            manager.enqueueUniqueWork(BOOT, ExistingWorkPolicy.KEEP, once)
        }
    }
}

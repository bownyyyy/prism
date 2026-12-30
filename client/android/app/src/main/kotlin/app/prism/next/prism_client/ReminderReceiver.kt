package app.prism.next.prism_client

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import java.util.concurrent.Executors

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        val alarm = ReminderAlarm(context.applicationContext)
        val action = intent.action
        val token = intent.data?.lastPathSegment
        executor.execute {
            try {
                if (action == ReminderAlarm.FIRE) {
                    if (token != null) alarm.fire(token)
                } else {
                    try {
                        alarm.recover()
                    } finally {
                        WidgetSuite.onSystemEvent(context, isBoot = action == Intent.ACTION_BOOT_COMPLETED)
                    }
                }
            } catch (_: Exception) {
                // An uncertain delivery remains consumed. Never log private inputs.
            } finally {
                pending.finish()
            }
        }
    }
    private companion object { val executor = Executors.newSingleThreadExecutor() }
}

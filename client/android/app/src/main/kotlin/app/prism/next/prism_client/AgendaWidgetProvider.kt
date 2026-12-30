package app.prism.next.prism_client

import android.app.AlarmManager
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.RemoteViews

/** Each component receives the clock/package broadcasts. A single alarm covers the suite. */
abstract class PrismWidgetProvider internal constructor(private val kind: WidgetKind) : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_DATE_CHANGED, Intent.ACTION_TIMEZONE_CHANGED, Intent.ACTION_TIME_CHANGED,
            AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED -> WidgetSuite.update(context, kind)
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> {
                WidgetSuite.update(context, kind)
                WidgetSyncScheduler.reconcile(context, isBoot = intent.action == Intent.ACTION_BOOT_COMPLETED)
            }
            WidgetSuite.EXPIRY -> WidgetSuite.update(context)
            else -> super.onReceive(context, intent)
        }
    }

    override fun onEnabled(context: Context) {
        WidgetSyncScheduler.reconcile(context)
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        if (ids.isNotEmpty()) WidgetSuite.update(context, kind, ids)
        WidgetSyncScheduler.reconcile(context)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context, manager: AppWidgetManager, id: Int, options: Bundle
    ) {
        WidgetSuite.update(context, kind, intArrayOf(id), options)
    }

    override fun onDisabled(context: Context) {
        // Removing one of the two schedule widgets must not cancel the other's alarm.
        if (kind.showsSchedule) WidgetSuite.update(context)
        WidgetSyncScheduler.reconcile(context)
    }
}

// Preserve the component and QA entry points across upgrades.
class AgendaWidgetProvider : PrismWidgetProvider(WidgetKind.AGENDA) {
    companion object {
        fun publish(context: Context, input: String) = WidgetSuite.publish(context, input)
        fun update(context: Context) = WidgetSuite.update(context)
        fun build(context: Context): RemoteViews = WidgetSuite.build(context, WidgetKind.AGENDA)
    }
}

class QuickBarWidgetProvider : PrismWidgetProvider(WidgetKind.QUICK_BAR)
class CompactTodayWidgetProvider : PrismWidgetProvider(WidgetKind.COMPACT)
class PinnedNoteWidgetProvider : PrismWidgetProvider(WidgetKind.NOTE)

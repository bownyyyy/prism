package app.prism.next.prism_client

import android.app.AlarmManager
import android.app.PendingIntent
import android.os.Build
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZonedDateTime

/** This allow-list is shared with the provider's JVM privacy tests. */
internal object PublicAgenda {
    private fun label(value: Any?) = (value as? String)?.takeIf {
        it.length <= 200 && it.none { c -> c < ' ' }
    } ?: ""

    fun nextExpiry(snapshot: JSONObject, now: ZonedDateTime): Long? {
        val rows = snapshot.getJSONArray("items")
        return (0 until rows.length()).map {
            val wall = LocalTime.parse(rows.getJSONObject(it).getString("time"))
            now.with(wall)
        }.filter { it.isAfter(now) }.minOfOrNull { it.toInstant().toEpochMilli() }
    }

    fun filtered(source: String, date: LocalDate, time: LocalTime, publishing: Boolean): JSONObject {
        val out = JSONObject().put("date", date.toString()).put("items", JSONArray()).put("direction", "")
        val input = if (source.length <= 8192) runCatching { JSONObject(source) }.getOrNull() else null
        if (input == null || !publishing && input.optString("date") != date.toString()) return out
        val rows = input.optJSONArray("items") ?: return out
        val safe = out.getJSONArray("items")
        for (i in 0 until minOf(2, rows.length())) {
            val row = rows.optJSONObject(i) ?: continue
            val hour = row.optString("time")
            val title = label(row.opt("title"))
            if (title.isBlank() || !hour.matches(Regex("(?:[01][0-9]|2[0-3]):[0-5][0-9]"))) continue
            if (!LocalTime.parse(hour).isAfter(time)) continue
            safe.put(JSONObject().put("title", title).put("time", hour))
        }
        return out.put("direction", label(input.opt("direction")))
    }
}

class AgendaWidgetProvider : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_DATE_CHANGED, Intent.ACTION_TIMEZONE_CHANGED, Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_MY_PACKAGE_REPLACED, REFRESH -> update(context)
            else -> super.onReceive(context, intent)
        }
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        if (ids.isNotEmpty()) render(context, manager, ids)
    }

    override fun onDisabled(context: Context) {
        scheduleExpiry(context, null)
    }

    companion object {
        private const val REFRESH = "app.prism.next.WIDGET_EXPIRY"
        private const val PREFS = "prism_public_widget"
        private const val KEY = "agenda"
        private fun action(context: Context, capture: Boolean): PendingIntent {
            val intent = Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra("capture", capture)
            return PendingIntent.getActivity(context, if (capture) 2 else 1, intent,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }

        fun publish(context: Context, input: String) {
            val snapshot = PublicAgenda.filtered(input, LocalDate.now(), LocalTime.now(), true).toString()
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            if (snapshot != prefs.getString(KEY, null)) {
                check(prefs.edit().putString(KEY, snapshot).commit())
                update(context)
            }
        }

        fun update(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val provider = ComponentName(context, AgendaWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(provider)
            if (ids.isNotEmpty()) render(context, manager, ids)
        }

        // The system's regular widget update interval can be 30 minutes.
        // Drop stale public rows at their wall time even after the UI exits.
        // This never wakes the device, requests access or posts a notification.
        private fun scheduleExpiry(context: Context, next: Long?) {
            val alarms = context.getSystemService(AlarmManager::class.java)
            val intent = Intent(context, AgendaWidgetProvider::class.java).setAction(REFRESH)
            val flags = PendingIntent.FLAG_IMMUTABLE or if (next == null)
                PendingIntent.FLAG_NO_CREATE else PendingIntent.FLAG_UPDATE_CURRENT
            val operation = PendingIntent.getBroadcast(context, 0, intent, flags) ?: return
            if (next == null) {
                alarms.cancel(operation)
                operation.cancel()
                return
            }
            if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) {
                try {
                    alarms.setExact(AlarmManager.RTC, next, operation)
                    return
                } catch (_: SecurityException) { /* Access may have changed. */ }
            }
            alarms.set(AlarmManager.RTC, next, operation)
        }

        @Synchronized private fun render(context: Context, manager: AppWidgetManager, ids: IntArray) {
            val now = ZonedDateTime.now()
            val snapshot = read(context, now)
            manager.updateAppWidget(ids, views(context, now.toLocalDate(), snapshot))
            // Keep the regular update path even when the OS limits alarms.
            runCatching { scheduleExpiry(context, PublicAgenda.nextExpiry(snapshot, now)) }
        }

        private fun read(context: Context, now: ZonedDateTime): JSONObject {
            val source = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, "") ?: ""
            return PublicAgenda.filtered(source, now.toLocalDate(), now.toLocalTime(), false)
        }

        fun build(context: Context): RemoteViews {
            val now = ZonedDateTime.now()
            return views(context, now.toLocalDate(), read(context, now))
        }

        private fun views(context: Context, date: LocalDate, snapshot: JSONObject): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.agenda_widget)
            views.setTextViewText(R.id.agenda_date, "${date.monthValue} 月 ${date.dayOfMonth} 日")
            views.setOnClickPendingIntent(R.id.agenda_card, action(context, false))
            views.setOnClickPendingIntent(R.id.agenda_write, action(context, true))
            views.setImageViewResource(R.id.agenda_mark, R.drawable.agenda_mark)
            val items = snapshot.getJSONArray("items")
            val targets = intArrayOf(R.id.agenda_first, R.id.agenda_second)
            // Launchers may reapply RemoteViews to an existing layout. Always
            // replace all text, including revoked or expired rows, before hiding.
            for ((i, target) in targets.withIndex()) {
                val item = items.optJSONObject(i)
                val text = when {
                    item != null -> item.getString("time") + "   " + item.getString("title")
                    i == 0 -> context.getString(R.string.widget_empty)
                    else -> ""
                }
                views.setTextViewText(target, text)
                views.setViewVisibility(target, if (text.isNotEmpty()) View.VISIBLE else View.GONE)
            }
            val direction = snapshot.getString("direction")
            views.setTextViewText(R.id.agenda_direction,
                if (direction.isEmpty()) "" else "长期目标   $direction")
            views.setViewVisibility(R.id.agenda_direction, if (direction.isEmpty()) View.GONE else View.VISIBLE)
            return views
        }
    }
}

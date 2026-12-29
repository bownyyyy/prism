package app.prism.next.prism_client

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.widget.RemoteViews
import org.json.JSONObject
import java.time.ZonedDateTime

internal enum class WidgetKind(
    val provider: Class<out AppWidgetProvider>,
    val layout: Int,
    val width: Int,
    val height: Int
) {
    QUICK_BAR(QuickBarWidgetProvider::class.java, R.layout.widget_quick_bar, 240, 52),
    AGENDA(AgendaWidgetProvider::class.java, R.layout.agenda_widget, 316, 168),
    COMPACT(CompactTodayWidgetProvider::class.java, R.layout.widget_compact_today, 144, 144),
    NOTE(PinnedNoteWidgetProvider::class.java, R.layout.widget_pinned_note, 316, 168);

    val showsSchedule get() = this == AGENDA || this == COMPACT
}

/** Providers never start the engine or consult the vault. Publish and refresh
 * are serialized so a slow resize cannot reapply a snapshot after revocation. */
internal object WidgetSuite {
    const val EXPIRY = "app.prism.next.WIDGET_EXPIRY"
    private const val PREFS = "prism_public_widget"
    private const val LEGACY = "agenda"
    private const val SUITE = "suite_v1"

    @Synchronized
    fun publish(context: Context, input: String) {
        val now = ZonedDateTime.now()
        val date = now.toLocalDate()
        val time = now.toLocalTime()
        val suite = PublicWidgetSnapshot.filtered(input, date, time, true).toString()
        val agenda = PublicAgenda.filtered(suite, date, time, true).toString()
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val previous = prefs.all
        if (suite == previous[SUITE] && agenda == previous[LEGACY]) return
        check(prefs.edit().putString(LEGACY, agenda).putString(SUITE, suite).commit())
        update(context)
    }

    private fun read(context: Context, now: ZonedDateTime) =
        read(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).all, now)

    internal fun read(prefs: Map<String, *>, now: ZonedDateTime): JSONObject {
        val date = now.toLocalDate()
        val time = now.toLocalTime()
        // On upgrade, never promote additional fields found in a legacy value.
        // A revoked or damaged suite key must never fall back to older data.
        val source = if (prefs.containsKey(SUITE)) {
            prefs[SUITE] as? String
        } else {
            PublicAgenda.filtered(prefs[LEGACY] as? String ?: "", date, time, false).toString()
        }
        return PublicWidgetSnapshot.filtered(source.orEmpty(), date, time, false)
    }

    fun build(context: Context, kind: WidgetKind, width: Int = kind.width, height: Int = kind.height): RemoteViews {
        val now = ZonedDateTime.now()
        return WidgetViews(context, now, read(context, now)).build(kind, width, height)
    }

    @Synchronized
    fun update(context: Context, only: WidgetKind? = null, ids: IntArray? = null, options: Bundle? = null) {
        val manager = AppWidgetManager.getInstance(context)
        val now = ZonedDateTime.now()
        val snapshot = read(context, now)
        val renderer = WidgetViews(context, now, snapshot)
        var needsExpiry = false
        for (kind in WidgetKind.entries) {
            if (only != null && only != kind) continue
            val instances = ids ?: manager.getAppWidgetIds(ComponentName(context, kind.provider))
            for (id in instances) {
                val size = options ?: manager.getAppWidgetOptions(id)
                manager.updateAppWidget(id, renderer.forHost(kind, size))
                if (kind.showsSchedule) needsExpiry = true
            }
        }
        if (needsExpiry || only == null) {
            val next = if (needsExpiry) PublicAgenda.nextExpiry(snapshot, now) else null
            // A launcher still has its periodic refresh if the OS restricts alarms.
            runCatching { scheduleExpiry(context, next) }
        }
    }

    private fun WidgetViews.forHost(kind: WidgetKind, options: Bundle): RemoteViews {
        val width = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH).takeIf { it > 0 } ?: kind.width
        val height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT).takeIf { it > 0 } ?: kind.height
        // A launcher can report the narrowest portrait width and the shortest
        // landscape height together. Use real sizes for text and spacing,
        // keeping row and action thresholds stable across rotations.
        if (Build.VERSION.SDK_INT >= 31) {
            val key = AppWidgetManager.OPTION_APPWIDGET_SIZES
            @Suppress("DEPRECATION")
            val sizes = if (Build.VERSION.SDK_INT >= 33) options.getParcelableArrayList(key, SizeF::class.java)
                else options.getParcelableArrayList<SizeF>(key)
            if (!sizes.isNullOrEmpty() && sizes.size <= 16 && sizes.all { it.width > 0 && it.height > 0 }) {
                return RemoteViews(sizes.associateWith {
                    build(kind, it.width.toInt(), it.height.toInt(), width, height)
                })
            }
        }
        return build(kind, width, height)
    }

    // A non-waking wall-clock alarm. Keep the original operation identity for upgrades.
    private fun scheduleExpiry(context: Context, next: Long?) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        val intent = Intent(context, AgendaWidgetProvider::class.java).setAction(EXPIRY)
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
}

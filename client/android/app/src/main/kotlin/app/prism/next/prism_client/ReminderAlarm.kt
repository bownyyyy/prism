package app.prism.next.prism_client

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject

internal data class AlarmRow(val id: String, val token: String, val epochMs: Long) {
    init {
        require(id.matches(Regex("[a-zA-Z0-9_:.-]{1,256}")))
        require(token.matches(Regex("[a-zA-Z0-9_-]{1,96}")))
        require(epochMs > 0)
    }
    fun json() = JSONObject().put("id", id).put("token", token).put("epochMs", epochMs)
    fun expired(now: Long) = now - epochMs >= GRACE
    companion object {
        const val GRACE = 10 * 60_000L
        fun from(json: JSONObject) =
            AlarmRow(json.getString("id"), json.getString("token"), json.getLong("epochMs"))
    }
}

/** Serialize scheduling, boot recovery and one-shot receipt consumption. */
internal class ReminderAlarm(context: Context) {
    private val app = context.applicationContext
    private val prefs = app.getSharedPreferences("prism_reminders_v2", Context.MODE_PRIVATE)
    private val alarms = app.getSystemService(AlarmManager::class.java)
    private val notifications = app.getSystemService(NotificationManager::class.java)

    private fun pending() = JSONObject(prefs.getString("pending", "{}")!!)
    private fun history() = JSONArray(prefs.getString("receipts", "[]")!!)
    private fun commit(rows: JSONObject, receipts: JSONArray? = null) {
        val edit = prefs.edit().putString("pending", rows.toString())
        if (receipts != null) {
            while (receipts.length() > 4096) receipts.remove(0)
            edit.putString("receipts", receipts.toString())
        }
        check(edit.commit())
    }

    private fun enabled(): Boolean {
        if (Build.VERSION.SDK_INT >= 33 &&
            app.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return false
        if (!notifications.areNotificationsEnabled()) return false
        return notifications.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
    }

    private fun exact() = Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()
    fun precision() = if (!enabled()) "unavailable" else if (exact()) "exact" else "approximate"

    private fun operation(token: String): PendingIntent {
        val intent = Intent(app, ReminderReceiver::class.java).setAction(FIRE)
            .setData(Uri.Builder().scheme("prism-reminder").authority("once").appendPath(token).build())
        return PendingIntent.getBroadcast(app, 0, intent, FLAGS)
    }

    private fun remove(row: AlarmRow) {
        val pi = operation(row.token)
        alarms.cancel(pi)
        pi.cancel()
        notifications.cancel(row.token, 1)
    }

    private fun register(row: AlarmRow): String {
        if (!enabled()) return "unavailable"
        val pi = operation(row.token)
        if (exact()) {
            try {
                alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, row.epochMs, pi)
                return "exact"
            } catch (_: SecurityException) {
                // Special access can be withdrawn between check and registration.
            }
        }
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, row.epochMs, pi)
        return "approximate"
    }

    fun schedule(row: AlarmRow): String = synchronized(lock) {
        require(row.epochMs > System.currentTimeMillis())
        val rows = pending()
        val sent = history()
        if ((0 until sent.length()).any { sent.getJSONObject(it).getString("token") == row.token }) {
            return@synchronized "unavailable"
        }
        require(rows.keys().asSequence().none { it != row.id && rows.getJSONObject(it).getString("token") == row.token })
        val old = rows.optJSONObject(row.id)?.let(AlarmRow::from)
        // Persist the generation before calling AlarmManager. A stale broadcast
        // cannot match it and recovery can retry an interrupted registration.
        commit(rows.put(row.id, row.json()))
        if (old != null && old.token != row.token) remove(old)
        register(row)
    }

    fun cancel(id: String) = synchronized(lock) {
        val rows = pending()
        val old = rows.optJSONObject(id)?.let(AlarmRow::from) ?: return@synchronized
        rows.remove(id)
        commit(rows)
        remove(old)
    }

    fun receipts(): List<Map<String, Any>> = synchronized(lock) {
        val history = history()
        (0 until history.length()).map {
            val receipt = history.getJSONObject(it)
            mapOf("id" to receipt.getString("id"), "token" to receipt.getString("token"),
                "deliveredAt" to receipt.getLong("deliveredAt"), "status" to receipt.getString("status"))
        }
    }

    fun recover() = synchronized(lock) {
        val rows = pending()
        val now = System.currentTimeMillis()
        val history = history()
        for (id in rows.keys().asSequence().toList()) {
            val row = AlarmRow.from(rows.getJSONObject(id))
            if (row.epochMs > now) {
                runCatching { register(row) }
            } else if (row.expired(now)) {
                rows.remove(id)
                history.put(receipt(row, now, "expired"))
            }
            // A due alarm in the grace period may already be in flight.
        }
        commit(rows, history)
    }

    private fun receipt(row: AlarmRow, now: Long, status: String) =
        JSONObject().put("id", row.id).put("token", row.token).put("deliveredAt", now).put("status", status)

    fun fire(token: String) = synchronized(lock) {
        val rows = pending()
        val row = rows.keys().asSequence().map { AlarmRow.from(rows.getJSONObject(it)) }
            .firstOrNull { it.token == token } ?: return@synchronized
        val now = System.currentTimeMillis()
        if (now < row.epochMs) {
            register(row)
            return@synchronized
        }
        val history = history()
        rows.remove(row.id)
        val state = when {
            row.expired(now) -> "expired"
            !enabled() -> "failed"
            else -> "unknown"
        }
        val claim = receipt(row, now, state)
        history.put(claim)
        commit(rows, history)
        if (state != "unknown") return@synchronized
        val status = try {
            notifications.notify(row.token, 1, notification(AlarmRow.GRACE - (now - row.epochMs)))
            "delivered"
        } catch (_: Exception) { "failed" }
        claim.put("status", status)
        commit(rows, history)
    }

    private fun notification(timeout: Long): Notification {
        val channel = NotificationChannel(CHANNEL, app.getString(R.string.reminder_channel),
            NotificationManager.IMPORTANCE_DEFAULT).apply {
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            enableVibration(false)
            setSound(null, null)
        }
        notifications.createNotificationChannel(channel)
        fun generic() = NotificationCompat.Builder(app, CHANNEL)
            .setSmallIcon(R.drawable.prism_notification)
            .setContentTitle("Prism")
            .setContentText(app.getString(R.string.reminder_text))
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setLocalOnly(true).setSilent(true).setOnlyAlertOnce(true).setAutoCancel(true)
        val public = generic().setVisibility(NotificationCompat.VISIBILITY_PUBLIC).build()
        return generic().setVisibility(NotificationCompat.VISIBILITY_PRIVATE).setPublicVersion(public)
            .setTimeoutAfter(timeout).setContentIntent(PendingIntent.getActivity(
                app, 0, Intent(app, MainActivity::class.java), FLAGS
            )).build()
    }

    companion object {
        const val FIRE = "app.prism.next.REMINDER"
        const val CHANNEL = "prism_arranged_v2"
        private const val FLAGS = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        private val lock = Any()
    }
}

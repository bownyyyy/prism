package app.prism.next.prism_client

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.os.Parcel
import android.view.View
import android.widget.TextView
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.os.Bundle
import android.os.Debug
import android.util.Log
import android.view.Gravity
import android.widget.FrameLayout
import androidx.core.content.FileProvider
import app.prism.generation.LegacyWriter
import java.io.File
import java.security.MessageDigest
import java.util.UUID
import kotlin.concurrent.thread
import kotlin.math.roundToInt
import org.json.JSONObject

/** Installed only in the isolated flavor. Emits counts and booleans only. */
class FixtureActivity : Activity() {
    private fun rss() = File("/proc/self/status").readLines().first { it.startsWith("VmRSS:") }
        .substringAfter(":").trim().substringBefore(" ").toInt()
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        check(packageName.endsWith(".qa"))
        val action = intent.getStringExtra("action")
        if (action == "widget-suite") {
            WidgetSuiteFixture.show(this)
            return
        }
        if (action == "baseline") {
            // A native-only Activity from the same package and image. No
            // Flutter, SQLCipher, remote views or fixture payload.
            setContentView(FrameLayout(this))
            window.decorView.postDelayed({
                val modules = File("/proc/self/maps").readText()
                check(!modules.contains("libflutter.so") && !modules.contains("libsqlcipher.so"))
                Log.i("PrismQA", "baseline_no_engine=true")
            }, 700)
            return
        }
        if (action == "pin") {
            val manager = AppWidgetManager.getInstance(this)
            val kind = WidgetKind.entries.firstOrNull { it.name == intent.getStringExtra("kind") }
                ?: WidgetKind.AGENDA
            val provider = ComponentName(this, kind.provider)
            val ids = manager.getAppWidgetIds(provider)
            val accepted = ids.isNotEmpty() || manager.isRequestPinAppWidgetSupported &&
                manager.requestPinAppWidget(provider, null, null)
            Log.i("PrismQA", "pin_supported=$accepted pinned_count=${ids.size}")
            if (ids.isNotEmpty() || !accepted) finish()
            return
        }
        if (action == "widget" || action == "reapply") {
            val density = resources.displayMetrics.density
            val root = FrameLayout(this).apply { setBackgroundColor(getColor(R.color.agenda_subtle)) }
            setContentView(root)
            root.postDelayed({
                val before = Debug.getPss()
                val rssBefore = rss()
                val remote = AgendaWidgetProvider.build(applicationContext)
                val parcel = Parcel.obtain()
                val bytes = try {
                    remote.writeToParcel(parcel,0)
                    parcel.dataSize()
                } finally { parcel.recycle() }
                val hostRss = rss()
                val hostPss = Debug.getPss()
                val card = remote.apply(this, root)
                // The trial deliberately reuses a previously inflated card.
                // A revoked item has to disappear from the TextView itself.
                if (action == "reapply") {
                    val prefs = getSharedPreferences("prism_public_widget", MODE_PRIVATE)
                    val original = prefs.getString("agenda", null)
                    val originalSuite = prefs.getString("suite_v1", null)
                    try {
                        val first = card.findViewById<TextView>(R.id.agenda_first)
                        val second = card.findViewById<TextView>(R.id.agenda_second)
                        val direction = card.findViewById<TextView>(R.id.agenda_direction)
                        check(second.visibility == View.VISIBLE && direction.text.isNotEmpty())
                        AgendaWidgetProvider.publish(applicationContext, JSONObject()
                            .put("items", org.json.JSONArray()).put("direction", "").toString())
                        AgendaWidgetProvider.build(applicationContext).reapply(this, card)
                        check(first.text == getString(R.string.widget_empty))
                        check(second.text.isEmpty() && second.visibility == View.GONE)
                        check(direction.text.isEmpty() && direction.visibility == View.GONE)
                        Log.i("PrismQA", "reapply_cleared=true")
                    } finally {
                        check(prefs.edit().putString("agenda", original)
                            .putString("suite_v1", originalSuite).commit())
                        AgendaWidgetProvider.update(applicationContext)
                        finish()
                    }
                    return@postDelayed
                }
                Log.i("PrismQA", "provider_rss_delta_kib=" + (hostRss-rssBefore) +
                    " provider_pss_delta_kib=" + (hostPss-before) + " parcel_bytes=$bytes")
                root.addView(card, FrameLayout.LayoutParams((316 * density).roundToInt(),
                    (168 * density).roundToInt(), Gravity.CENTER))
                root.postDelayed({
                    val rssDelta = rss() - rssBefore
                    Log.i("PrismQA", "widget_rss_delta_kib=$rssDelta widget_pss_delta_kib=" + (Debug.getPss() - before))
                    val prepared = rss()
                    val next = AgendaWidgetProvider.build(applicationContext).apply(this,root)
                    root.addView(next, FrameLayout.LayoutParams((316 * density).roundToInt(),
                        (168 * density).roundToInt(), Gravity.CENTER))
                    root.postDelayed({
                        Log.i("PrismQA", "warm_card_rss_delta_kib=" + (rss() - prepared))
                        root.removeView(next)
                    }, 350)
                }, 350)
            }, 350)
            return
        }
        thread {
            try {
                when (action) {
                    "expire-widget" -> {
                        val now = java.time.ZonedDateTime.now()
                        val first = now.plusMinutes(if (now.second >= 45) 2 else 1).withSecond(0).withNano(0)
                        val second = first.plusMinutes(10)
                        check(second.toLocalDate() == now.toLocalDate())
                        fun item(date: java.time.ZonedDateTime, label: String) = JSONObject()
                            .put("time", date.toLocalTime().toString()).put("title", label)
                        val items = org.json.JSONArray().put(item(first, "看样稿")).put(item(second, "取书"))
                        AgendaWidgetProvider.publish(applicationContext, JSONObject().put("items",items).toString())
                        Log.i("PrismQA","expire_widget_in_ms=" +
                            (first.toInstant().toEpochMilli()-System.currentTimeMillis()))
                    }
                    "missing-legacy" -> {
                        val store = java.security.KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                        val prefs = getSharedPreferences("seal", MODE_PRIVATE)
                        check(!prefs.contains("key") && !store.containsAlias(KeyEnvelope.legacy))
                        check(runCatching { KeystoreBridge(applicationContext).unwrapLegacyKey() }.isFailure)
                        check(!prefs.contains("key") && !store.containsAlias(KeyEnvelope.legacy))
                    }
                    "inbox-empty" -> {
                        val folder = File(cacheDir, "shared_inbox")
                        check(folder.isDirectory && folder.listFiles()?.isEmpty() == true)
                    }
                    "legacy" -> LegacyWriter.write(applicationContext)
                    "guard" -> {
                        val bridge = KeystoreBridge(applicationContext)
                        check(File(bridge.privateDirectory,"prism_v2.sqlite").exists())
                        val prefs = getSharedPreferences("prism_next_v2", 0)
                        val sealed = checkNotNull(prefs.getString(KeyEnvelope.current, null))
                        try {
                            check(prefs.edit().remove(KeyEnvelope.current).commit())
                            check(runCatching { bridge.getOrCreateMasterKey(KeyEnvelope.current) }.isFailure)
                            check(prefs.edit().putString(KeyEnvelope.current, "invalid").commit())
                            check(runCatching { bridge.getOrCreateMasterKey(KeyEnvelope.current) }.isFailure)
                        } finally {
                            check(prefs.edit().putString(KeyEnvelope.current, sealed).commit())
                        }
                        bridge.getOrCreateMasterKey(KeyEnvelope.current).fill(0)
                        val v1 = getSharedPreferences("seal", MODE_PRIVATE)
                        val envelope = checkNotNull(v1.getString("key", null))
                        try {
                            check(v1.edit().remove("key").commit())
                            check(runCatching { bridge.unwrapLegacyKey() }.isFailure)
                            check(!v1.contains("key"))
                            check(v1.edit().putString("key", "corrupt").commit())
                            check(runCatching { bridge.unwrapLegacyKey() }.isFailure)
                            check(v1.getString("key", null) == "corrupt")
                        } finally {
                            check(v1.edit().putString("key", envelope).commit())
                        }
                        bridge.unwrapLegacyKey().fill(0)
                    }
                    "recovery" -> {
                        val controller = ReminderAlarm(applicationContext)
                        val row = AlarmRow("recovery", UUID.randomUUID().toString(),
                            System.currentTimeMillis() + 3600_000)
                        check(controller.schedule(row) == "exact")
                        val prefs = getSharedPreferences("prism_reminders_v2", MODE_PRIVATE)
                        val pending = JSONObject(checkNotNull(prefs.getString("pending", null)))
                        val saved = pending.getJSONObject("recovery")
                        check(saved.length() == 3 && AlarmRow.from(saved) == row)
                    }
                    "cancel-recovery" -> {
                        val controller = ReminderAlarm(applicationContext)
                        controller.cancel("recovery")
                        val prefs = getSharedPreferences("prism_reminders_v2", MODE_PRIVATE)
                        val pending = JSONObject(checkNotNull(prefs.getString("pending", null)))
                        check(pending.length() == 0 && controller.receipts().isEmpty())
                    }
                    "alarm" -> {
                        val controller = ReminderAlarm(applicationContext)
                        val row = AlarmRow("isolated-alarm", UUID.randomUUID().toString(),
                            System.currentTimeMillis() + 4500)
                        Log.i("PrismQA", "alarm_precision=" + controller.schedule(row))
                    }
                    "time-recovery" -> {
                        // Simulate an interrupted registration without changing
                        // the system clock. Invoke the same recovery method used
                        // by ACTION_TIME_CHANGED and check the 10-day quiet rule.
                        val controller = ReminderAlarm(applicationContext)
                        val prefs = getSharedPreferences("prism_reminders_v2", MODE_PRIVATE)
                        val old = AlarmRow("old", UUID.randomUUID().toString(),
                            System.currentTimeMillis() - 10 * 86400_000L)
                        val pending = JSONObject().put(old.id, old.json())
                        check(prefs.edit().putString("pending", pending.toString()).commit())
                        controller.recover()
                        controller.recover()
                        controller.fire(old.token)
                        val one = controller.receipts().single()
                        check(one["status"] == "expired" && one["id"] == old.id)
                        check(JSONObject(checkNotNull(prefs.getString("pending", null))).length() == 0)
                    }
                    "receipt" -> {
                        val alarm = ReminderAlarm(applicationContext)
                        val entry = alarm.receipts().filter { it["id"] == "isolated-alarm" }.last()
                        val size = alarm.receipts().size
                        alarm.fire(entry["token"] as String)
                        check(alarm.receipts().size == size && entry["status"] == "delivered")
                    }
                    "original" -> {
                        val source = File(noBackupFilesDir,"prism.sqlite")
                        val checks = JSONObject(File(noBackupFilesDir,"fixture-checks.json").readText())
                        val hash = MessageDigest.getInstance("SHA-256").digest(source.readBytes())
                            .joinToString("") { "%02x".format(it) }
                        check(checks.getString("source") == hash)
                        check(!File(source.path + "-wal").exists() && !File(source.path + "-shm").exists())
                        Log.i("PrismQA", "source_sha256=$hash")
                    }
                    "image" -> {
                        val output = File(cacheDir, "qa_source").apply { mkdirs() }
                        val file = File(output,"shared.png")
                        val bytes = Bitmap.createBitmap(180,120,Bitmap.Config.ARGB_8888)
                        val canvas = Canvas(bytes)
                        canvas.drawColor(getColor(R.color.agenda_subtle))
                        canvas.drawCircle(90f,60f,32f, Paint().apply { color = getColor(R.color.agenda_ink) })
                        file.outputStream().use { bytes.compress(Bitmap.CompressFormat.PNG,100,it) }
                        val uri = FileProvider.getUriForFile(this, "$packageName.qa.inbox", file)
                        startActivity(Intent(this, MainActivity::class.java).apply {
                            this.action = Intent.ACTION_SEND
                            type = "image/png"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            putExtra(Intent.EXTRA_TEXT, "收到一张照片")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        })
                    }
                    else -> return@thread
                }
                Log.i("PrismQA", "fixture_$action=ok")
            } catch (e: Throwable) {
                Log.e("PrismQA", "fixture_failed=" + e.javaClass.simpleName)
            } finally {
                runOnUiThread { finish() }
            }
        }
    }
}

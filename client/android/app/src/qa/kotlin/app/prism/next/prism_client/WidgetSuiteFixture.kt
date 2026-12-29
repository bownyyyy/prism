package app.prism.next.prism_client

import android.app.Activity
import android.util.Log
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONObject
import java.io.File
import java.time.ZonedDateTime
import kotlin.math.roundToInt

/** QA-only RemoteViews host. Never reads or changes the user's public snapshot. */
internal object WidgetSuiteFixture {
    private val now = ZonedDateTime.parse("2026-12-30T15:45:00+08:00[Asia/Shanghai]")
    private val sample = """
        {
          "items":[{"time":"16:30","title":"校对样稿"},{"time":"17:20","title":"取装帧样书"},
                   {"time":"18:00","title":"沿河散步"},{"time":"20:30","title":"整理照片"}],
          "direction":"把今年的照片做成一本小画册",
          "note":{"title":"散步灵感","snippet":"走得慢一点，才能看见路旁的东西。下次带上相机，沿着河岸走到那座小桥。"},
          "accent":"#235C47"
        }
    """.trimIndent()

    // Launch FixtureActivity with action=widget-suite, size=small|tall,
    // theme=system|light|dark, and optionally empty=true or long=true.
    fun show(activity: Activity) = with(activity) {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(getColor(R.color.agenda_subtle))
        }
        setContentView(root)
        val density = resources.displayMetrics.density
        fun dp(value: Int) = (density * value).roundToInt()
        fun renderer(theme: String, empty: Boolean): WidgetViews {
            val input = JSONObject(if (empty) "{}" else sample).put("theme", theme)
            if (!empty && intent.getBooleanExtra("long", false)) {
                input.put("note", JSONObject().put("title", "从河畔散步到山脚，记下沿途的光线和树影".repeat(3))
                    .put("snippet", "从清晨走到傍晚，沿途经过桥梁、田野和人家。".repeat(8)))
            }
            return WidgetViews(this, now, PublicWidgetSnapshot.filtered(input.toString(),
                now.toLocalDate(), now.toLocalTime(), true))
        }

        val populated = renderer("dark", false)
        val revoked = renderer("light", true)
        val current = renderer(intent.getStringExtra("theme") ?: "system", intent.getBooleanExtra("empty", false))
        for (kind in WidgetKind.entries) {
            val card = populated.build(kind, kind.width, 220).apply(this, root)
            fun field(id: Int) = card.findViewById<TextView>(id)
            val hidden = when (kind) {
                WidgetKind.QUICK_BAR -> listOf(R.id.quick_prompt, R.id.quick_ai_label)
                WidgetKind.AGENDA -> listOf(R.id.agenda_first_time, R.id.agenda_second, R.id.agenda_second_time,
                    R.id.agenda_third, R.id.agenda_third_time, R.id.agenda_fourth, R.id.agenda_fourth_time,
                    R.id.agenda_direction)
                WidgetKind.COMPACT -> listOf(R.id.compact_time)
                WidgetKind.NOTE -> listOf(R.id.note_title, R.id.note_snippet)
            }
            check(hidden.all { field(it).text.isNotEmpty() && field(it).visibility == View.VISIBLE })
            revoked.build(kind, 110, 110).reapply(this, card)
            check(hidden.all { field(it).text.isEmpty() && field(it).visibility == View.GONE })
            if (kind == WidgetKind.COMPACT) check(field(R.id.compact_detail).text == getString(R.string.widget_empty))
            if (kind == WidgetKind.AGENDA) check(field(R.id.agenda_first).text == getString(R.string.widget_empty))

            val (width, height) = when (intent.getStringExtra("size")) {
                "small" -> when (kind) {
                    WidgetKind.QUICK_BAR -> 110 to 48
                    WidgetKind.AGENDA -> 240 to 132
                    else -> 110 to 110
                }
                "tall" -> when (kind) {
                    WidgetKind.AGENDA, WidgetKind.NOTE -> 316 to 220
                    WidgetKind.COMPACT -> 180 to 144
                    WidgetKind.QUICK_BAR -> 316 to 52
                }
                else -> kind.width to kind.height
            }
            current.build(kind, width, height).reapply(this, card)
            if (!intent.getBooleanExtra("empty", false)) {
                when (kind) {
                    WidgetKind.AGENDA -> check(field(R.id.agenda_fourth).text.isNotEmpty() == (height >= 200))
                    WidgetKind.QUICK_BAR -> check(field(R.id.quick_prompt).text.isNotEmpty() == (width >= 190))
                    WidgetKind.COMPACT -> check(field(R.id.compact_time).text.toString() == "16:30")
                    WidgetKind.NOTE -> check(field(R.id.note_empty).text.isEmpty())
                }
            }
            root.addView(card, LinearLayout.LayoutParams(dp(width), dp(height)).apply {
                topMargin = dp(12)
            })
        }
        val modules = File("/proc/self/maps").readText()
        val nativeOnly = !modules.contains("libflutter.so") && !modules.contains("libsqlcipher.so")
        Log.i("PrismQA", "widget_suite_reapply=true native_only=$nativeOnly")
    }
}

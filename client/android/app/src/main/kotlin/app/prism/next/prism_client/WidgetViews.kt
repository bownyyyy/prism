package app.prism.next.prism_client

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.os.Build
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.time.LocalTime
import java.time.ZonedDateTime
import kotlin.math.roundToInt

/** A fresh set of RemoteViews actions is applied even when a launcher reuses its layout. */
internal class WidgetViews(
    private val context: Context,
    private val now: ZonedDateTime,
    private val snapshot: JSONObject
) {
    private val theme = snapshot.getString("theme")
    private val accent = snapshot.getString("accent").takeIf { it.isNotEmpty() }?.let(Color::parseColor)
    private val weekday = context.resources.getStringArray(R.array.widget_weekdays)[now.dayOfWeek.value - 1]
    private val density = context.resources.displayMetrics.density
    private val actions = mutableMapOf<WidgetAction, PendingIntent>()

    private fun themed(system: Int, light: Int, dark: Int) = when (theme) {
        "light" -> light
        "dark" -> dark
        else -> system
    }

    private val paper = themed(R.drawable.agenda_paper, R.drawable.agenda_paper_light, R.drawable.agenda_paper_dark)
    private val group = themed(R.drawable.agenda_group, R.drawable.agenda_group_light, R.drawable.agenda_group_dark)
    private val button = themed(R.drawable.agenda_button, R.drawable.agenda_button_light, R.drawable.agenda_button_dark)
    private val soft = themed(R.drawable.widget_soft_button, R.drawable.widget_soft_button_light, R.drawable.widget_soft_button_dark)
    private val ink = themed(R.color.agenda_ink, R.color.agenda_ink_light, R.color.agenda_ink_dark)
    private val secondary = themed(R.color.agenda_secondary, R.color.agenda_secondary_light, R.color.agenda_secondary_dark)
    private val muted = themed(R.color.agenda_muted, R.color.agenda_muted_light, R.color.agenda_muted_dark)
    private val line = themed(R.color.agenda_line, R.color.agenda_line_light, R.color.agenda_line_dark)
    private val onPrimary = themed(R.color.agenda_on_primary, R.color.agenda_on_primary_light, R.color.agenda_on_primary_dark)

    fun build(
        kind: WidgetKind, width: Int, height: Int,
        minWidth: Int = width, minHeight: Int = height
    ): RemoteViews {
        return RemoteViews(context.packageName, kind.layout).apply {
            when (kind) {
                WidgetKind.QUICK_BAR -> quickBar(width, minWidth < 190)
                WidgetKind.AGENDA -> agenda(width, height, minHeight >= 200)
                WidgetKind.COMPACT -> compact(width, height)
                WidgetKind.NOTE -> note(width, height)
            }
        }
    }

    private fun RemoteViews.click(id: Int, action: WidgetAction) {
        val operation = actions.getOrPut(action) {
            val intent = Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra(WidgetAction.EXTRA, action.value)
            PendingIntent.getActivity(context, action.requestCode, intent,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }
        setOnClickPendingIntent(id, operation)
    }

    private fun RemoteViews.show(id: Int, visible: Boolean) =
        setViewVisibility(id, if (visible) View.VISIBLE else View.GONE)

    private fun RemoteViews.text(id: Int, value: String, color: Int = ink) {
        // Do this before hiding either a TextView or its parent. A revoked
        // string must not remain in a launcher or its accessibility tree.
        setTextViewText(id, value)
        tint(id, color, "setTextColor")
        show(id, value.isNotEmpty())
    }

    private fun RemoteViews.tint(id: Int, color: Int, method: String = "setColorFilter") {
        // On S+ let the host resolve day/night resources at apply time.
        if (Build.VERSION.SDK_INT >= 31) setColor(id, method, color)
        else setInt(id, method, context.getColor(color))
    }

    private fun RemoteViews.accentIcon(id: Int) {
        val color = accent ?: return tint(id, ink)
        // An arbitrary custom accent must remain visible against either surface.
        val light = if (Color.luminance(color) <= 0.27f) color else context.getColor(R.color.agenda_ink_light)
        val dark = if (Color.luminance(color) >= 0.16f) color else context.getColor(R.color.agenda_ink_dark)
        if (theme == "system" && Build.VERSION.SDK_INT >= 31) {
            setColorInt(id, "setColorFilter", light, dark)
        } else {
            val night = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
                Configuration.UI_MODE_NIGHT_YES
            setInt(id, "setColorFilter", themed(if (night) dark else light, light, dark))
        }
    }

    private fun RemoteViews.background(id: Int, drawable: Int) = setInt(id, "setBackgroundResource", drawable)
    // The launcher fixes the card's height. Respect font scaling up to the
    // space available for each line, so neither a time nor a button is cut off.
    private fun RemoteViews.size(id: Int, sp: Int, maxDp: Int) {
        val px = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, sp.toFloat(), context.resources.displayMetrics)
        setTextViewTextSize(id, TypedValue.COMPLEX_UNIT_PX, minOf(px, maxDp * density))
    }
    private fun dp(value: Int) = (value * density).roundToInt()
    private fun RemoteViews.inset(id: Int, horizontal: Int, vertical: Int) =
        setViewPadding(id, dp(horizontal), dp(vertical), dp(horizontal), dp(vertical))

    private fun RemoteViews.quickBar(width: Int, narrow: Boolean) {
        background(R.id.quick_bar, paper)
        val margin = when {
            narrow -> maxOf(0, (width - 120) / 2)
            width >= 300 -> 12
            else -> 6
        }
        inset(R.id.quick_bar, margin, 0)
        click(R.id.quick_write, WidgetAction.WRITE)
        val markWidth = if (context.resources.configuration.fontScale > 1.05f) 264 else 240
        show(R.id.quick_mark, !narrow && width >= markWidth)
        tint(R.id.quick_mark, ink)
        show(R.id.quick_pen, narrow)
        background(R.id.quick_pen, if (width >= 120) soft else 0)
        tint(R.id.quick_pen, ink)
        text(R.id.quick_prompt, if (narrow) "" else context.getString(R.string.widget_prompt), secondary)
        size(R.id.quick_prompt, 13, if (width < 215) 13 else 16)
        if (narrow) inset(R.id.quick_ai, 4, 4)
        else setViewPadding(R.id.quick_ai, 0, 0, dp(5), 0)
        background(R.id.quick_ai_pill, soft)
        inset(R.id.quick_ai_pill, if (narrow) 6 else 10, 0)
        click(R.id.quick_ai, WidgetAction.ASK_AI)
        accentIcon(R.id.quick_ai_icon)
        text(R.id.quick_ai_label, if (narrow) "" else context.getString(R.string.widget_ask))
        size(R.id.quick_ai_label, 12, if (width < 215) 12 else 15)
        val padding = if (narrow) 4 else 0
        inset(R.id.quick_voice, padding, padding)
        background(R.id.quick_mic, button)
        inset(R.id.quick_mic, 9 - padding, 9 - padding)
        tint(R.id.quick_mic, onPrimary)
        click(R.id.quick_voice, WidgetAction.VOICE)
    }

    private fun timeLabel(item: JSONObject?): String {
        if (item == null) return ""
        if (item.has("allDay")) return context.getString(R.string.widget_all_day)
        val start = item.getString("time")
        // The read projection has already removed intervals ending at or before now.
        if (item.has("end") && !LocalTime.parse(start).isAfter(now.toLocalTime())) {
            return context.getString(R.string.widget_ongoing)
        }
        return start
    }

    private fun RemoteViews.agenda(width: Int, height: Int, tall: Boolean) {
        val short = height < 150
        background(R.id.agenda_card, paper)
        inset(R.id.agenda_card, if (width < 265) 9 else 14, if (short) 6 else 10)
        click(R.id.agenda_card, WidgetAction.TODAY)
        text(R.id.agenda_date, context.getString(R.string.widget_date, now.monthValue, now.dayOfMonth))
        val narrow = width < 265
        size(R.id.agenda_date, if (narrow) 13 else 16, ((width - 145) / 7).coerceIn(12, 21))
        text(R.id.agenda_weekday, weekday, secondary)
        size(R.id.agenda_weekday, if (narrow) 10 else 12, if (narrow) 10 else 14)
        background(R.id.agenda_ai, soft)
        accentIcon(R.id.agenda_ai)
        click(R.id.agenda_ai, WidgetAction.ASK_AI)
        background(R.id.agenda_voice, soft)
        tint(R.id.agenda_voice, ink)
        click(R.id.agenda_voice, WidgetAction.VOICE)
        background(R.id.agenda_write, button)
        tint(R.id.agenda_write, onPrimary, "setTextColor")
        size(R.id.agenda_write, 12, 14)
        click(R.id.agenda_write, WidgetAction.WRITE)
        setProgressBar(R.id.agenda_daylight, 1440, now.hour * 60 + now.minute, false)

        background(R.id.agenda_rows, group)
        inset(R.id.agenda_rows, if (tall) 14 else 10, if (short) 1 else 4)
        val items = snapshot.getJSONArray("items")
        val limit = if (tall) 4 else 3
        for ((i, row) in rows.withIndex()) {
            val item = if (i < limit) items.optJSONObject(i) else null
            val title = when {
                item != null -> item.getString("title")
                i == 0 -> context.getString(R.string.widget_empty)
                else -> ""
            }
            text(row.time, timeLabel(item), secondary)
            text(row.title, title, if (item == null) secondary else ink)
            size(row.time, if (tall) 13 else 12, if (short) 12 else 14)
            size(row.title, if (tall) 15 else if (short) 12 else 13, if (short) 12 else 16)
            row.divider?.let {
                setImageViewResource(it, line)
                show(it, tall && item != null)
            }
            show(row.container, title.isNotEmpty())
        }
        tint(R.id.agenda_calendar, secondary)
        show(R.id.agenda_calendar, items.length() == 0)
        val direction = snapshot.getString("direction").ifBlank { "" }
        text(R.id.agenda_direction, direction, secondary)
        size(R.id.agenda_direction, 12, 13)
        tint(R.id.agenda_mark, muted)
        show(R.id.agenda_footer, direction.isNotEmpty())
    }

    private fun RemoteViews.compact(width: Int, height: Int) {
        background(R.id.compact_card, paper)
        inset(R.id.compact_card, if (width < 135) 8 else 12, if (height < 130) 5 else 10)
        click(R.id.compact_card, WidgetAction.TODAY)
        text(R.id.compact_month, context.getString(R.string.widget_month_day, now.monthValue, weekday), secondary)
        val narrow = width < 135
        val short = height < 130
        size(R.id.compact_month, if (narrow) 10 else 12, if (narrow) 11 else 15)
        tint(R.id.compact_mark, muted)
        text(R.id.compact_day, now.dayOfMonth.toString())
        size(R.id.compact_day, 28, if (narrow || short) 28 else 34)
        val item = snapshot.getJSONArray("items").optJSONObject(0)
        val detail = item?.getString("title") ?: snapshot.getString("direction").ifBlank {
            context.getString(R.string.widget_empty)
        }
        text(R.id.compact_time, timeLabel(item), secondary)
        size(R.id.compact_time, 12, if (narrow) 12 else 16)
        show(R.id.compact_dot, item != null)
        text(R.id.compact_detail, detail, if (item == null) secondary else ink)
        size(R.id.compact_detail, 12, if (short) 12 else 16)
        background(R.id.compact_write, button)
        tint(R.id.compact_write, onPrimary, "setTextColor")
        size(R.id.compact_write, 12, if (narrow) 12 else 15)
        click(R.id.compact_write, WidgetAction.WRITE)
        background(R.id.compact_ai, soft)
        tint(R.id.compact_ai, ink, "setTextColor")
        size(R.id.compact_ai, 12, if (narrow) 12 else 15)
        click(R.id.compact_ai, WidgetAction.ASK_AI)
    }

    private fun RemoteViews.note(width: Int, height: Int) {
        val pinned = snapshot.optJSONObject("note")
        val title = pinned?.getString("title").orEmpty().ifBlank { "" }
        val snippet = pinned?.getString("snippet").orEmpty().ifBlank { "" }
        // Reserve room for two lines of CJK title and a complete final
        // excerpt line. A host clips the last line if the text box overflows.
        val wraps = title.length * 19 > width - 41 && snippet.isNotEmpty()
        val small = height < 160 || wraps && height < 185
        background(R.id.note_card, paper)
        inset(R.id.note_card, if (width < 160) 8 else 15, if (small || wraps) 6 else 12)
        click(R.id.note_card, if (pinned == null) WidgetAction.WRITE else WidgetAction.NOTES)
        tint(R.id.note_icon, secondary)
        show(R.id.note_icon, width >= 205)
        tint(R.id.note_label, secondary, "setTextColor")
        size(R.id.note_label, if (width < 125) 11 else 12, if (width < 125) 11 else 16)
        show(R.id.note_mark, width >= 175)
        tint(R.id.note_mark, muted)
        background(R.id.note_write, soft)
        tint(R.id.note_write, ink)
        click(R.id.note_write, WidgetAction.WRITE)
        background(R.id.note_ai, soft)
        accentIcon(R.id.note_ai)
        click(R.id.note_ai, WidgetAction.ASK_AI)

        setViewPadding(R.id.note_body, 0, dp(if (small) 4 else 8), 0, dp(1))
        text(R.id.note_title, title)
        size(R.id.note_title, if (small) 15 else 17, if (small) 15 else 19)
        setInt(R.id.note_title, "setMaxLines", if (height < 156 && snippet.isNotEmpty()) 1 else 2)
        text(R.id.note_snippet, snippet, secondary)
        size(R.id.note_snippet, if (small) 12 else 13, if (small) 12 else 14)
        val lines = when {
            height >= 200 -> 4
            height < 142 && title.isNotEmpty() -> 2
            else -> 3
        }
        setInt(R.id.note_snippet, "setMaxLines", lines)
        setViewPadding(R.id.note_snippet, 0, dp(if (title.isEmpty()) 0 else if (small) 3 else 6), 0, 0)
        text(R.id.note_empty, if (pinned == null) context.getString(R.string.widget_note_empty) else "", secondary)
        size(R.id.note_empty, if (small) 11 else 13, if (small) 11 else 16)
    }

    private data class Row(val container: Int, val time: Int, val title: Int, val divider: Int? = null)

    private companion object {
        val rows = listOf(
            Row(R.id.agenda_first_row, R.id.agenda_first_time, R.id.agenda_first),
            Row(R.id.agenda_second_row, R.id.agenda_second_time, R.id.agenda_second, R.id.agenda_second_line),
            Row(R.id.agenda_third_row, R.id.agenda_third_time, R.id.agenda_third, R.id.agenda_third_line),
            Row(R.id.agenda_fourth_row, R.id.agenda_fourth_time, R.id.agenda_fourth, R.id.agenda_fourth_line)
        )
    }
}

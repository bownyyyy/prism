package app.prism.next.prism_client

import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZonedDateTime

/** Only the explicitly projected widget fields may cross the preference boundary. */
internal object PublicWidgetSnapshot {
    private val accent = Regex("#[0-9A-Fa-f]{6}")

    fun filtered(source: String, date: LocalDate, time: LocalTime, publishing: Boolean): JSONObject {
        val out = emptyAgenda(date).put("theme", "system").put("accent", "")
        val input = widgetObject(source, 16384) ?: return out
        val theme = input.opt("theme")
        if (theme == "light" || theme == "dark") out.put("theme", theme)
        val color = input.opt("accent") as? String
        if (color != null && accent.matches(color)) out.put("accent", color)
        out.put("direction", label(input.opt("direction"), 200))

        // Flutter only includes this projection for an opted-in note. Do not
        // copy the object itself, even on reads from our private preferences.
        input.optJSONObject("note")?.takeIf { it.canDisplay() }?.let { note ->
            val title = label(note.opt("title"), 120)
            val snippet = label(note.opt("snippet"), 220)
            if (title.isNotBlank() || snippet.isNotBlank()) {
                out.put("note", JSONObject().put("title", title).put("snippet", snippet))
            }
        }

        // A pinned note and direction outlive today's schedule.
        if (!publishing && input.opt("date") != date.toString()) return out
        val items = input.optJSONArray("items") ?: return out
        val rows = out.getJSONArray("items")
        (0 until items.length()).mapNotNull { futureItem(items.optJSONObject(it), time) }
            .sortedBy { it.getString("time") }
            .take(4)
            .forEach { rows.put(it) }
        return out
    }
}

/** The v1 key retains its two-row limit and whole-document rollover. */
internal object PublicAgenda {
    fun filtered(source: String, date: LocalDate, time: LocalTime, publishing: Boolean): JSONObject {
        val out = emptyAgenda(date)
        val input = widgetObject(source, 8192) ?: return out
        if (!publishing && input.optString("date") != date.toString()) return out
        val items = input.optJSONArray("items") ?: return out
        val safe = out.getJSONArray("items")
        for (i in 0 until minOf(2, items.length())) {
            futureItem(items.optJSONObject(i), time)?.let { safe.put(it) }
        }
        return out.put("direction", label(input.opt("direction"), 200))
    }

    fun nextExpiry(snapshot: JSONObject, now: ZonedDateTime): Long? {
        val rows = snapshot.getJSONArray("items")
        return (0 until rows.length()).map {
            val wall = LocalTime.parse(rows.getJSONObject(it).getString("time"))
            now.with(wall)
        }.filter { it.isAfter(now) }.minOfOrNull { it.toInstant().toEpochMilli() }
    }
}

private fun emptyAgenda(date: LocalDate) =
    JSONObject().put("date", date.toString()).put("items", JSONArray()).put("direction", "")

private fun label(value: Any?, limit: Int) = (value as? String)?.takeIf {
    it.length <= limit && it.none { c -> c < ' ' }
}.orEmpty()

private val hourMinute = Regex("(?:[01][0-9]|2[0-3]):[0-5][0-9]")

// A projected object needs no metadata. Fail closed if a source accidentally
// supplies an unopted or private record instead of the public projection.
private fun JSONObject.canDisplay() = (!has("widget") || opt("widget") == true) &&
    opt("private") != true && opt("local") != true && opt("deleted") != true

private fun futureItem(row: JSONObject?, time: LocalTime): JSONObject? {
    val hour = row?.opt("time") as? String ?: return null
    val title = label(row.opt("title"), 200)
    if (!row.canDisplay() || title.isBlank() || !hourMinute.matches(hour) || !LocalTime.parse(hour).isAfter(time)) return null
    return JSONObject().put("time", hour).put("title", title)
}

private fun widgetObject(source: String, limit: Int): JSONObject? {
    if (source.length > limit || !WidgetJson(source).valid()) return null
    return runCatching { JSONObject(source) }.getOrNull()
}

// Android's JSONObject accepts comments, bare strings, single quotes and
// trailing data. Check the grammar and bound recursion before decoding.
private class WidgetJson(private val source: String) {
    private var pos = 0

    private fun next(): Char? {
        while (pos < source.length && source[pos] in " \r\n\t") pos++
        return source.getOrNull(pos)
    }

    private fun consume(c: Char): Boolean {
        if (next() != c) return false
        pos++
        return true
    }

    private fun token(pattern: Regex): Boolean {
        val match = pattern.matchAt(source, pos) ?: return false
        pos = match.range.last + 1
        return true
    }

    fun valid() = next() == '{' && value(0) && next() == null

    private fun value(depth: Int): Boolean {
        if (depth > 32) return false
        val first = next()
        if (first == '"') return token(string)
        if (first != '{' && first != '[') return token(literal)
        pos++
        val end = if (first == '{') '}' else ']'
        if (consume(end)) return true
        do {
            if (first == '{' && (next() != '"' || !token(string) || !consume(':'))) return false
            if (!value(depth + 1)) return false
        } while (consume(','))
        return consume(end)
    }

    private companion object {
        val string = Regex(""""(?:[^"\\\x00-\x1f]|\\(?:["\\/bfnrt]|u[0-9a-fA-F]{4}))*+"""")
        val literal = Regex("""true|false|null|-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[Ee][+-]?[0-9]+)?""")
    }
}

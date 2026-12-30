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
        val input = widgetObject(source, 32768)?.takeIf { it.canDisplay() } ?: return out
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

        // A present but malformed/empty days map must never revive stale items.
        val today = date.toString()
        if (!input.has("days")) {
            if (publishing || input.opt("date") == today) {
                out.put("items", JSONArray(rows(input.optJSONArray("items")).filter { it.active(time) }.take(4)))
            }
            return out
        }
        val days = JSONObject()
        out.put("days", days)
        val sourceDays = input.optJSONObject("days") ?: return out
        val start = if (publishing) date else {
            val raw = input.opt("date") as? String ?: return out
            if (raw.length != 10) return out
            runCatching { LocalDate.parse(raw) }.getOrNull() ?: return out
        }
        var remaining = 32
        for (offset in 0L..6L) {
            val key = start.plusDays(offset).toString()
            val list = sourceDays.optJSONArray(key) ?: continue
            val valid = rows(list).take(minOf(12, remaining))
            remaining -= valid.size
            if (publishing) days.put(key, JSONArray(valid))
            if (key == today) {
                val active = valid.filter { it.active(time) }
                out.put("items", JSONArray(active.take(4)))
                // Only the in-memory read projection is narrowed to today.
                if (!publishing) days.put(key, JSONArray(active))
            }
        }
        return out
    }

    private fun rows(items: JSONArray?): List<JSONObject> {
        if (items == null) return emptyList()
        return (0 until items.length()).mapNotNull { item(items.optJSONObject(it)) }
            .sortedWith(compareBy({ it.has("allDay") }, { it.getString("time") },
                { it.optString("end") }, { it.getString("title") }))
    }

    fun nextRefreshEpochMs(snapshot: JSONObject, now: ZonedDateTime): Long {
        val date = now.toLocalDate()
        val midnight = date.plusDays(1).atStartOfDay(now.zone).plusSeconds(1)
        val rows = if (snapshot.has("days")) snapshot.optJSONObject("days")?.optJSONArray(date.toString())
            else snapshot.optJSONArray("items")
        val next = nextBoundary(rows, now)
        return minOf(midnight.toInstant().toEpochMilli(), next ?: Long.MAX_VALUE)
    }
}

/** The v1 key retains its two-row limit and whole-document rollover. */
internal object PublicAgenda {
    fun filtered(source: String, date: LocalDate, time: LocalTime, publishing: Boolean): JSONObject {
        val out = emptyAgenda(date)
        val input = widgetObject(source, if (publishing) 32768 else 8192)?.takeIf { it.canDisplay() } ?: return out
        if (!publishing && input.optString("date") != date.toString()) return out
        val items = input.optJSONArray("items") ?: return out
        val safe = out.getJSONArray("items")
        for (i in 0 until minOf(2, items.length())) {
            item(items.optJSONObject(i))?.takeIf { it.active(time) }?.let { safe.put(it) }
        }
        return out.put("direction", label(input.opt("direction"), 200))
    }

    fun nextExpiry(snapshot: JSONObject, now: ZonedDateTime) =
        nextBoundary(snapshot.optJSONArray("items"), now)
}

private fun nextBoundary(rows: JSONArray?, now: ZonedDateTime): Long? {
    if (rows == null) return null
    var next: Long? = null
    for (i in 0 until rows.length()) {
        val row = rows.optJSONObject(i) ?: continue
        if (row.opt("allDay") == true) continue
        for (key in listOf("time", "end")) {
            val value = row.opt(key) as? String ?: continue
            if (!hourMinute.matches(value)) continue
            val wall = LocalTime.parse(value)
            if (!wall.isAfter(now.toLocalTime())) continue
            val boundary = now.with(wall)
            if (boundary.isAfter(now)) next = minOf(next ?: Long.MAX_VALUE, boundary.toInstant().toEpochMilli())
        }
    }
    return next
}

private fun emptyAgenda(date: LocalDate) =
    JSONObject().put("date", date.toString()).put("items", JSONArray()).put("direction", "")

private fun label(value: Any?, limit: Int) = (value as? String)?.takeIf {
    it.length <= limit && it.none { c -> c.isISOControl() || c in '\u202a'..'\u202e' || c in '\u2066'..'\u2069' }
}.orEmpty()

private val hourMinute = Regex("(?:[01][0-9]|2[0-3]):[0-5][0-9]")

// A projected object needs no metadata. Fail closed if a source accidentally
// supplies an unopted or private record instead of the public projection.
private fun JSONObject.canDisplay() = (!has("widget") || opt("widget") == true) &&
    opt("private") != true && opt("local") != true && opt("deleted") != true

private fun JSONObject.active(time: LocalTime) = has("allDay") ||
    LocalTime.parse(optString("end", getString("time"))).isAfter(time)

private fun item(row: JSONObject?): JSONObject? {
    val hour = row?.opt("time") as? String ?: return null
    val title = label(row.opt("title"), 200)
    if (!row.canDisplay() || title.isBlank()) return null
    val out = JSONObject().put("time", hour).put("title", title)
    if (row.has("allDay")) {
        if (row.opt("allDay") != true || hour.isNotEmpty() || row.has("end")) return null
        return out.put("allDay", true)
    }
    if (!hourMinute.matches(hour)) return null
    if (row.has("end")) {
        val end = row.opt("end") as? String ?: return null
        if (!hourMinute.matches(end) || end <= hour) return null
        out.put("end", end)
    }
    return out
}

private fun widgetObject(source: String, limit: Int): JSONObject? {
    if (source.length > limit || source.toByteArray().size > limit || !WidgetJson(source).valid()) return null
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

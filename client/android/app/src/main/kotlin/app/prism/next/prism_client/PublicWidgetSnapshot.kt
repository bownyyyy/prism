package app.prism.next.prism_client

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter

/** Only the explicitly projected widget fields may cross the preference boundary. */
internal object PublicWidgetSnapshot {
    private val accent = Regex("#[0-9A-Fa-f]{6}")

    fun filtered(source: String, date: LocalDate, time: LocalTime, publishing: Boolean) =
        filtered(source, ZonedDateTime.of(date, time, ZoneId.systemDefault()), publishing)

    fun filtered(source: String, now: ZonedDateTime, publishing: Boolean): JSONObject {
        val date = now.toLocalDate()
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
        val active = mutableListOf<JSONObject>()
        val seen = mutableSetOf<Triple<Long, Long?, String>>()
        val nowMs = now.toInstant().toEpochMilli()
        val nextDay = date.plusDays(1).atStartOfDay(now.zone).toInstant().toEpochMilli()
        fun collect(valid: List<JSONObject>, sameDay: Boolean) {
            for (row in valid) {
                val start = row.opt("startMs") as? Long
                if (start == null) {
                    if (sameDay && row.active(now.toLocalTime())) active.add(row)
                    continue
                }
                val end = row.opt("endMs") as? Long
                if (start >= nextDay || (end ?: start) <= nowMs) continue
                if (!seen.add(Triple(start, end, row.getString("title")))) continue
                // Don't rewrite the persisted day buckets when projecting a read.
                val projected = JSONObject().put("title", row.getString("title"))
                    .put("startMs", start).put("time", localTime(start, now.zone))
                if (end != null) projected.put("endMs", end).put("end", localTime(end, now.zone))
                active.add(projected)
            }
        }
        if (!input.has("days")) {
            collect(rows(input.optJSONArray("items"), now), publishing || input.opt("date") == today)
            out.put("items", JSONArray(active.take(4)))
            return out
        }
        val days = JSONObject()
        out.put("days", days)
        val sourceDays = input.optJSONObject("days") ?: return out
        // A zone change can race the channel write. Keep the source buckets
        // if the publisher and receiver are on adjacent calendar dates.
        val raw = (input.opt("date") as? String)?.takeIf { it.length == 10 }
        val origin = raw?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
        val start = if (publishing) {
            origin?.takeIf { it in date.minusDays(2)..date.plusDays(2) } ?: date
        } else origin ?: return out
        if (publishing) out.put("date", start.toString())
        var remaining = 32
        for (offset in 0L..6L) {
            val key = start.plusDays(offset).toString()
            val list = sourceDays.optJSONArray(key) ?: continue
            val valid = rows(list, now).take(minOf(12, remaining))
            remaining -= valid.size
            if (publishing) days.put(key, JSONArray(valid))
            collect(valid, key == today)
        }
        active.sortWith(order(now))
        out.put("items", JSONArray(active.take(4)))
        if (!publishing) days.put(today, JSONArray(active))
        return out
    }

    private val formatter = DateTimeFormatter.ofPattern("HH:mm", java.util.Locale.ROOT)
    private fun localTime(ms: Long, zone: ZoneId) = Instant.ofEpochMilli(ms).atZone(zone).format(formatter)

    private fun order(now: ZonedDateTime) = compareBy<JSONObject>(
        { it.has("allDay") },
        { row -> (row.opt("startMs") as? Long) ?: if (row.has("allDay")) Long.MAX_VALUE
            else now.with(LocalTime.parse(row.getString("time"))).toInstant().toEpochMilli() },
        { it.optLong("endMs", 0L) }, { it.optString("end") }, { it.getString("title") }
    )

    fun ongoing(row: JSONObject, now: ZonedDateTime): Boolean {
        val start = row.opt("startMs") as? Long
        if (start == null) return row.has("end") && !LocalTime.parse(row.getString("time")).isAfter(now.toLocalTime())
        val end = row.opt("endMs") as? Long ?: return false
        val current = now.toInstant().toEpochMilli()
        return start <= current && current < end
    }

    private fun rows(items: JSONArray?, now: ZonedDateTime): List<JSONObject> {
        if (items == null) return emptyList()
        return (0 until items.length()).mapNotNull { item(items.optJSONObject(it)) }
            .sortedWith(order(now))
    }

    fun nextRefreshEpochMs(snapshot: JSONObject, now: ZonedDateTime): Long {
        val date = now.toLocalDate()
        val midnight = date.plusDays(1).atStartOfDay(now.zone).plusSeconds(1)
        var next = midnight.toInstant().toEpochMilli()
        if (!snapshot.has("days")) return minOf(next, nextBoundary(snapshot.optJSONArray("items"), now) ?: next)
        val days = snapshot.optJSONObject("days") ?: return next
        for (day in days.keys()) {
            val boundary = nextBoundary(days.optJSONArray(day), now, day == date.toString())
            if (boundary != null) next = minOf(next, boundary)
        }
        return next
    }
}

/** The v1 key retains its two-row limit and whole-document rollover. */
internal object PublicAgenda {
    fun filtered(source: String, date: LocalDate, time: LocalTime, publishing: Boolean) =
        filtered(source, ZonedDateTime.of(date, time, ZoneId.systemDefault()), publishing)

    fun filtered(source: String, now: ZonedDateTime, publishing: Boolean): JSONObject {
        val date = now.toLocalDate()
        val out = emptyAgenda(date)
        val input = widgetObject(source, if (publishing) 32768 else 8192)?.takeIf { it.canDisplay() } ?: return out
        if (!publishing && input.optString("date") != date.toString()) return out
        val items = input.optJSONArray("items") ?: return out
        val safe = out.getJSONArray("items")
        for (i in 0 until minOf(2, items.length())) {
            val row = item(items.optJSONObject(i)) ?: continue
            val boundary = (row.opt("endMs") ?: row.opt("startMs")) as? Long
            if (boundary?.let { it > now.toInstant().toEpochMilli() } ?: row.active(now.toLocalTime())) {
                safe.put(row)
            }
        }
        return out.put("direction", label(input.opt("direction"), 200))
    }

    fun nextExpiry(snapshot: JSONObject, now: ZonedDateTime) =
        nextBoundary(snapshot.optJSONArray("items"), now)
}

private fun nextBoundary(rows: JSONArray?, now: ZonedDateTime, sameDay: Boolean = true): Long? {
    if (rows == null) return null
    var next: Long? = null
    for (i in 0 until rows.length()) {
        val row = item(rows.optJSONObject(i)) ?: continue
        if (row.opt("allDay") == true) continue
        if (row.has("startMs")) {
            for (key in listOf("startMs", "endMs")) {
                val epoch = row.opt(key) as? Long ?: continue
                if (epoch > now.toInstant().toEpochMilli()) next = minOf(next ?: Long.MAX_VALUE, epoch)
            }
            continue
        }
        if (!sameDay) continue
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
        if (row.opt("allDay") != true || hour.isNotEmpty() || row.has("end") ||
            row.has("startMs") || row.has("endMs")) return null
        return out.put("allDay", true)
    }
    if (!hourMinute.matches(hour)) return null
    if (row.has("startMs")) {
        val start = row.opt("startMs") as? Long ?: return null
        if (start !in 1_000_000_000_000L..4_102_444_800_000L) return null
        out.put("startMs", start)
        if (row.has("endMs")) {
            val end = row.opt("endMs") as? Long ?: return null
            if (end <= start || end > 4_102_444_800_000L || end - start > 366L * 86_400_000L) return null
            out.put("endMs", end)
        } else if (row.has("end")) return null
    } else if (row.has("endMs")) return null
    if (row.has("end")) {
        val end = row.opt("end") as? String ?: return null
        if (!hourMinute.matches(end) || !row.has("endMs") && end <= hour) return null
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

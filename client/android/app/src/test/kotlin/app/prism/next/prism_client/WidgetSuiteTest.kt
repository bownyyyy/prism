package app.prism.next.prism_client

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import kotlinx.coroutines.runBlocking
import java.time.Instant
import java.time.ZoneId
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZonedDateTime
import java.util.concurrent.Semaphore

class WidgetSuiteTest {
    private val day = LocalDate.of(2026, 12, 30)
    private val time = LocalTime.of(11, 0)

    private fun filter(source: String, publishing: Boolean = true) =
        PublicWidgetSnapshot.filtered(source, day, time, publishing)

    private fun row(hour: Any, title: Any = "校对样稿") =
        JSONObject().put("time", hour).put("title", title)

    private fun JSONObject.keysSet() = keys().asSequence().toSet()

    private fun JSONObject.hours(): List<String> {
        val rows = getJSONArray("items")
        return (0 until rows.length()).map { rows.getJSONObject(it).getString("time") }
    }

    @Test fun onlyProjectedFieldsSurviveBothPublishAndRead() {
        val input = """
            {
              "date":"2026-12-30","items":[{"time":"16:30","title":"校对样稿",
                "text":"private-data","id":"private-data","refs":["private-data"]}],
              "direction":"做一本小画册","note":{"title":"散步灵感","snippet":"走得慢一点",
                "id":"private-data","text":"private-data","refs":["private-data"]},
              "theme":"dark","accent":"#1abcEF","dark":false,"draft":"private-data",
              "notes":[{"title":"private-data"}],"text":"private-data","id":"private-data"
            }
        """.trimIndent()
        for (publishing in listOf(true, false)) {
            val out = filter(input, publishing)
            assertEquals(setOf("date", "items", "direction", "note", "theme", "accent"), out.keysSet())
            assertEquals(day.toString(), out.getString("date"))
            assertEquals(setOf("time", "title"), out.getJSONArray("items").getJSONObject(0).keysSet())
            assertEquals(listOf("16:30"), out.hours())
            assertEquals("做一本小画册", out.getString("direction"))
            assertEquals(setOf("title", "snippet"), out.getJSONObject("note").keysSet())
            assertEquals("散步灵感", out.getJSONObject("note").getString("title"))
            assertEquals("走得慢一点", out.getJSONObject("note").getString("snippet"))
            assertEquals("dark", out.getString("theme"))
            assertEquals("#1abcEF", out.getString("accent"))
            assertFalse(out.toString().contains("private-data"))
        }
    }

    @Test fun malformedOrOversizedInputFailsClosedWithoutKeepingPreviousContent() {
        val doc = """{"note":{"title":"public"},"direction":"ok"}"""
        assertTrue(filter(doc.padEnd(32768)).has("note"))
        val bad = listOf(
            doc.padEnd(32769), doc.replace("ok", "文".repeat(11000)), "", "[]", "null", doc + "{}", doc + "x", doc + "\u0000",
            """{"direction":"ok","note":}""", """{direction:"ok"}""", """{'direction':'ok'}""",
            """{"direction":"ok",}""", """{"direction":"ok","bad":01}""",
            """{"direction":"ok","bad":"\q"}""", """{"direction":"ok"/*comment*/}""",
            """{"direction":"ok","bad":""" + "[".repeat(2000) + "]".repeat(2000) + "}"
        )
        for (value in bad) {
            val out = filter(value)
            assertFalse(out.has("note"))
            assertEquals("", out.getString("direction"))
            assertEquals("system", out.getString("theme"))
            assertEquals("", out.getString("accent"))
            assertTrue(out.hours().isEmpty())
        }
        val large = JSONObject().put("draft", "x".repeat(16000)).put("direction", "ok").toString()
        assertEquals("ok", filter(large).getString("direction"))
    }

    @Test fun timeMustBeStrictlyFutureZeroPaddedAndAtMostFourValidRowsSurvive() {
        val items = JSONArray().put("not a row").put(row(1234))
        for (hour in listOf("10:59", "11:00", "9:30", "12:1", "24:00", "23:60", "11:05:00",
                "11:05 ", " 12:30", "11:05\n", "１２:３０", "23:59", "14:00", "12:30", "11:01", "15:11")) {
            items.put(row(hour))
        }
        val snapshot = filter(JSONObject().put("items", items).toString())
        assertEquals(listOf("11:01", "12:30", "14:00", "15:11"), snapshot.hours())
        val atBoundary = PublicWidgetSnapshot.filtered(snapshot.toString(), day, LocalTime.of(12, 30), false)
        assertEquals(listOf("14:00", "15:11"), atBoundary.hours())
        val end = filter(JSONObject().put("items", JSONArray().put(row("23:59"))).toString())
        assertEquals(listOf("23:59"), end.hours())
    }

    @Test fun labelsRespectLengthTypeAndControlCharacterBoundaries() {
        for (bad in listOf<Any>(" ", "\n", "ok\tbad", "x\u0000y", "x\u001fy", "x".repeat(201),
                true, 7, JSONArray(), JSONObject(), JSONObject.NULL)) {
            val source = JSONObject().put("direction", bad).put("items", JSONArray().put(row("13:31", bad)))
            val out = filter(source.toString())
            assertTrue(out.hours().isEmpty())
            assertTrue(out.getString("direction").isBlank())
            assertFalse(out.toString().contains("bad"))
        }
        val max = "文".repeat(200)
        val doc = filter(JSONObject().put("direction", max).put("items", JSONArray().put(row("12:00", max))).toString())
        assertEquals(max, doc.getString("direction"))
        assertEquals(max, doc.getJSONArray("items").getJSONObject(0).getString("title"))
    }

    @Test fun notesAreOptionalAndEachFieldIsValidatedIndependently() {
        fun note(value: Any) = filter(JSONObject().put("note", value).toString()).optJSONObject("note")
        for (bad in listOf<Any>(false, "not a note", JSONArray(), JSONObject.NULL, JSONObject(),
                JSONObject().put("text", "private"), JSONObject().put("title", "  ").put("snippet", ""),
                JSONObject().put("title", "x".repeat(121)).put("snippet", "x".repeat(221)),
                JSONObject().put("title", "a\nb").put("snippet", "a\u001fb"))) {
            assertNull(note(bad))
        }
        val title = "文".repeat(120)
        val snippet = "文".repeat(220)
        val titleOnly = checkNotNull(note(JSONObject().put("title", title).put("snippet", "a\rb")))
        assertEquals(title, titleOnly.getString("title"))
        assertEquals("", titleOnly.getString("snippet"))
        val snippetOnly = checkNotNull(note(JSONObject().put("title", 42).put("snippet", snippet)))
        assertEquals("", snippetOnly.getString("title"))
        assertEquals(snippet, snippetOnly.getString("snippet"))
    }

    @Test fun accidentalPrivateOrUnoptedObjectsAreRejected() {
        for ((field, value) in listOf("widget" to false, "widget" to "true", "private" to true,
                "local" to true, "deleted" to true)) {
            val item = row("14:30").put(field, value)
            val doc = filter(JSONObject().put("note", item).put("items", JSONArray().put(item)).toString())
            assertFalse(doc.has("note"))
            assertTrue(doc.hours().isEmpty())
        }
    }

    @Test fun themeAndAccentAreExactNotCoercedAndLegacyDarkFlagIsIgnored() {
        for (theme in listOf("system", "light", "dark")) {
            val result = filter(JSONObject().put("theme", theme).put("accent", "#Ff7a00").toString())
            assertEquals(theme, result.getString("theme"))
            assertEquals("#Ff7a00", result.getString("accent"))
        }
        for (bad in listOf<Any>("Dark", " light", "dark\n", "#fff", "123abc", "#11223344",
                "#abcd00\n", "#zzzzzz", true, 123456, JSONArray(), JSONObject.NULL)) {
            val doc = filter(JSONObject().put("dark", true).put("theme", bad).put("accent", bad).toString())
            assertEquals("system", doc.getString("theme"))
            assertEquals("", doc.getString("accent"))
            assertFalse(doc.has("dark"))
        }
    }

    @Test fun dateRolloverDropsOnlyTheSuiteScheduleAndClearsAllLegacyContent() {
        val source = JSONObject().put("items", JSONArray().put(row("15:30")))
            .put("direction", "做一本画册").put("note", JSONObject().put("snippet", "散步"))
            .put("theme", "dark").put("accent", "#ABCDEF").put("date", "invalid")
        val published = filter(source.toString())
        assertEquals(day.toString(), published.getString("date"))
        assertEquals(listOf("15:30"), published.hours())
        val next = day.plusDays(1)
        val out = PublicWidgetSnapshot.filtered(published.toString(), next, LocalTime.MIDNIGHT, false)
        assertTrue(out.hours().isEmpty())
        assertEquals(next.toString(), out.getString("date"))
        assertEquals("做一本画册", out.getString("direction"))
        assertEquals("散步", out.getJSONObject("note").getString("snippet"))
        assertEquals("dark", out.getString("theme"))
        assertEquals("#ABCDEF", out.getString("accent"))
        val legacy = PublicAgenda.filtered(published.toString(), next, LocalTime.MIDNIGHT, false)
        assertTrue(legacy.hours().isEmpty())
        assertEquals("", legacy.getString("direction"))
        assertEquals(setOf("date", "items", "direction"), legacy.keysSet())
    }

    @Test fun upgradeOnlyImportsTheLegacyKeysAndHonorsTheirOldRollover() {
        val now = ZonedDateTime.parse("2026-12-30T11:00:00+08:00[Asia/Shanghai]")
        val legacy = JSONObject().put("date", day.toString()).put("direction", "做一本画册")
            .put("items", JSONArray().put(row("12:00")).put(row("13:00")).put(row("14:00")))
            .put("note", JSONObject().put("title", "not a legacy field")).put("theme", "dark")
        val prefs = mapOf("agenda" to legacy.toString())
        val migrated = WidgetSuite.read(prefs, now)
        assertEquals(listOf("12:00", "13:00"), migrated.hours())
        assertEquals("做一本画册", migrated.getString("direction"))
        assertFalse(migrated.has("note"))
        assertEquals("system", migrated.getString("theme"))
        val tomorrow = WidgetSuite.read(prefs, now.plusDays(1))
        assertTrue(tomorrow.hours().isEmpty())
        assertEquals("", tomorrow.getString("direction"))
    }

    @Test fun damagedOrRevokedSuiteNeverResurrectsOlderPublicData() {
        val now = ZonedDateTime.parse("2026-12-30T11:00:00+08:00[Asia/Shanghai]")
        val legacy = JSONObject().put("date", day.toString()).put("direction", "revoked")
            .put("items", JSONArray().put(row("12:00", "revoked"))).toString()
        for (value in listOf(null, false, 42, "", "{}", "{malformed", "[".repeat(16385))) {
            val result = WidgetSuite.read(mapOf("suite_v1" to value, "agenda" to legacy), now)
            assertTrue(result.hours().isEmpty())
            assertEquals("", result.getString("direction"))
            assertFalse(result.has("note"))
        }
        val newSuite = JSONObject().put("note", JSONObject().put("snippet", "散步")).toString()
        val result = WidgetSuite.read(mapOf("suite_v1" to newSuite, "agenda" to legacy), now)
        assertEquals("散步", result.getJSONObject("note").getString("snippet"))
        assertFalse(result.toString().contains("revoked"))
    }

    @Test fun expiryAdvancesThroughAllFourRowsInWallClockOrder() {
        val now = ZonedDateTime.parse("2026-12-30T11:00:00+08:00[Asia/Shanghai]")
        val rows = JSONArray().put(row("11:07")).put(row("11:04")).put(row("11:01")).put(row("11:12"))
        val out = filter(JSONObject().put("items", rows).toString())
        var cursor = now
        for (minutes in listOf(1L, 4L, 7L, 12L)) {
            val target = now.plusMinutes(minutes)
            assertEquals(target.toInstant().toEpochMilli(), PublicAgenda.nextExpiry(out, cursor))
            cursor = target
        }
        assertNull(PublicAgenda.nextExpiry(out, cursor))
    }

    @Test fun rollingRowsSurviveRebootAndPromoteAfterAnOngoingInterval() {
        val now = ZonedDateTime.parse("2026-12-30T11:00:00+08:00[Asia/Shanghai]")
        val today = JSONArray().put(row("10:00").put("end", "11:05"))
        for (hour in 12..16) today.put(row("$hour:00").put("id", "never-copy"))
        val days = JSONObject().put(day.toString(), today)
            .put(day.plusDays(1).toString(), JSONArray().put(row("00:40")).put(row("").put("allDay", true)))
            .put(day.plusDays(3).toString(), JSONArray().put(row("09:45")))
            .put(day.plusDays(6).toString(), JSONArray().put(row("18:00")))
            .put(day.plusDays(7).toString(), JSONArray().put(row("16:00", "never-copy")))
        val published = filter(JSONObject().put("days", days).put("items", JSONArray().put(row("12:00", "never-copy"))).toString())
        assertFalse(published.toString().contains("never-copy"))
        assertEquals(listOf("10:00", "12:00", "13:00", "14:00"), published.hours())
        assertEquals(6, published.getJSONObject("days").getJSONArray(day.toString()).length())
        val prefs = mapOf("suite_v1" to published.toString())
        val first = WidgetSuite.read(prefs, now)
        assertEquals(6, first.getJSONObject("days").getJSONArray(day.toString()).length())
        assertEquals(now.plusMinutes(5).toInstant().toEpochMilli(), PublicWidgetSnapshot.nextRefreshEpochMs(first, now))
        assertEquals(listOf("12:00", "13:00", "14:00", "15:00"), WidgetSuite.read(prefs, now.plusMinutes(5)).hours())
        val tomorrow = now.plusDays(1).with(LocalTime.MIDNIGHT)
        assertEquals(listOf("00:40", ""), WidgetSuite.read(prefs, tomorrow).hours())
        assertEquals(listOf(""), WidgetSuite.read(prefs, tomorrow.plusMinutes(40)).hours())
        assertEquals(listOf("09:45"), WidgetSuite.read(prefs, tomorrow.plusDays(2)).hours())
        assertEquals(listOf("18:00"), WidgetSuite.read(prefs, tomorrow.plusDays(5)).hours())
        assertTrue(WidgetSuite.read(prefs, tomorrow.plusDays(6)).hours().isEmpty())
        assertEquals(published.toString(), prefs["suite_v1"])
        val legacy = PublicAgenda.filtered(published.toString(), day, time, true)
        assertEquals(listOf("10:00", "12:00"), legacy.hours())
        assertFalse(legacy.has("days"))
    }

    @Test fun rollingSchemaRejectsPrivateAndMalformedRowsAndEnforcesBothCaps() {
        val bad = JSONArray()
        for (end in listOf<Any>("10:00", "13:00", "24:00", "9:45", 1400, JSONObject.NULL)) {
            bad.put(row("13:00").put("end", end))
        }
        for (flag in listOf("private", "local", "deleted", "widget")) bad.put(row("13:15").put(flag, flag != "widget"))
        bad.put(row("12:00").put("allDay", true)).put(row("").put("allDay", "true"))
            .put(row("").put("allDay", true).put("end", "11:05")).put(row(""))
        val days = JSONObject().put(day.toString(), bad).put("2026-13-32", bad)
        val input = JSONObject().put("items", JSONArray().put(row("15:00", "stale"))).put("days", days)
        assertTrue(filter(input.toString()).hours().isEmpty())
        for (invalid in listOf(JSONObject.NULL, "bad", JSONObject())) {
            assertTrue(filter(input.put("days", invalid).put("date", day.toString()).toString(), false).hours().isEmpty())
        }
        for (i in -1L..7L) {
            val rows = JSONArray()
            repeat(14) { rows.put(row("12:01").put("refs", "never-copy")) }
            days.put(day.plusDays(i).toString(), rows)
        }
        val result = filter(input.put("days", days).toString()).getJSONObject("days")
        assertEquals(7, result.length())
        assertEquals(12, result.getJSONArray(day.toString()).length())
        assertEquals(32, result.keysSet().sumOf { result.getJSONArray(it).length() })
        assertFalse(result.toString().contains("never-copy"))
    }

    @Test fun alarmIncludesOffscreenBoundariesAndLocalMidnightOnAnEmptyDay() {
        val now = ZonedDateTime.parse("2026-03-08T01:00:00-05:00[America/New_York]")
        val date = now.toLocalDate()
        val rows = JSONArray()
        repeat(4) { rows.put(row("00:00").put("end", "12:00")) }
        rows.put(row("01:07").put("end", "01:20")).put(row("").put("allDay", true))
        val input = JSONObject().put("days", JSONObject().put(date.toString(), rows))
        val doc = PublicWidgetSnapshot.filtered(input.toString(), date, now.toLocalTime(), true)
        assertEquals(now.plusMinutes(7).toInstant().toEpochMilli(), PublicWidgetSnapshot.nextRefreshEpochMs(doc, now))
        assertEquals(now.plusMinutes(20).toInstant().toEpochMilli(),
            PublicWidgetSnapshot.nextRefreshEpochMs(doc, now.plusMinutes(7)))
        val midnight = date.plusDays(1).atStartOfDay(now.zone).plusSeconds(1).toInstant().toEpochMilli()
        assertEquals(midnight, PublicWidgetSnapshot.nextRefreshEpochMs(doc, now.with(LocalTime.NOON)))
        assertEquals(midnight, PublicWidgetSnapshot.nextRefreshEpochMs(JSONObject(), now))
    }

    @Test fun attachedJobsUseTheOwnerAndFailedHandoffsRetryWithoutAnExtraWriter() = runBlocking {
        val vault = Semaphore(1, true)
        var handoffs = 0
        var engines = 0
        suspend fun run(attached: Boolean, success: Boolean) = runWidgetJob(attached, vault,
            handoff = { handoffs++; success },
            cold = { assertEquals(0, vault.availablePermits()); engines++; success })
        assertTrue(run(true, true))
        assertFalse(run(true, false))
        assertEquals(2, handoffs)
        assertEquals(0, engines)
        assertTrue(vault.tryAcquire())
        assertFalse(run(false, true))
        assertEquals(0, engines)
        vault.release()
        assertTrue(run(false, true))
        assertFalse(run(false, false))
        assertEquals(2, engines)
        assertEquals(1, vault.availablePermits())
    }

    private fun ms(iso: String) = Instant.parse(iso).toEpochMilli()
    private fun instant(start: String, end: String? = null, name: String = "event"): JSONObject =
        row(start.substring(11, 16), name).put("startMs", ms(start)).apply {
            if (end != null) put("endMs", ms(end)).put("end", end.substring(11, 16))
        }

    private fun cache(at: String, vararg rows: JSONObject): String {
        val now = ZonedDateTime.parse(at)
        val days = JSONObject().put(now.toLocalDate().toString(), JSONArray(rows.toList()))
        val raw = JSONObject().put("days", days).toString()
        return PublicWidgetSnapshot.filtered(raw, now, true).toString()
    }

    private fun read(cache: String, now: ZonedDateTime) =
        WidgetSuite.read(mapOf("suite_v1" to cache), now)

    @Test fun intervalsEndAtTheirExactMidnightOrOvernightBoundary() {
        val doc = cache("2026-12-30T20:00Z",
            instant("2026-12-30T22:00:00Z", "2026-12-31T01:00:00Z", "long"),
            instant("2026-12-30T23:00:00Z", "2026-12-31T00:00:00Z", "midnight"),
            instant("2026-12-30T23:30:00Z", "2026-12-30T23:59:00Z", "early"),
            instant("2026-12-30T23:59:00Z"))
        val late = ZonedDateTime.parse("2026-12-30T23:58:59Z")
        assertEquals(listOf("22:00", "23:00", "23:30", "23:59"), read(doc, late).hours())
        val last = late.plusSeconds(1)
        val visible = read(doc, last)
        assertEquals(listOf("22:00", "23:00"), visible.hours())
        for (i in 0..1) assertTrue(PublicWidgetSnapshot.ongoing(visible.getJSONArray("items").getJSONObject(i), last))
        val midnight = last.plusMinutes(1)
        assertEquals(midnight.toInstant().toEpochMilli(), PublicWidgetSnapshot.nextRefreshEpochMs(visible, last))
        val continued = read(doc, midnight)
        assertEquals(listOf("22:00"), continued.hours())
        assertTrue(PublicWidgetSnapshot.ongoing(continued.getJSONArray("items").getJSONObject(0), midnight))
        assertEquals(midnight.plusHours(1).toInstant().toEpochMilli(), PublicWidgetSnapshot.nextRefreshEpochMs(continued, midnight))
        assertTrue(read(doc, midnight.plusHours(1)).hours().isEmpty())
    }

    @Test fun repeatedHoursUseExactInstantsForOrderingOngoingAndAlarm() {
        val zone = ZoneId.of("America/New_York")
        val end = "2026-11-01T06:15:00Z"
        val doc = cache("2026-11-01T04:00Z", instant("2026-11-01T05:45:00Z", end))
        for (at in listOf("2026-11-01T05:50:00Z", "2026-11-01T06:05:00Z")) {
            val now = Instant.parse(at).atZone(zone)
            val live = read(doc, now)
            assertEquals(listOf("01:45"), live.hours())
            val item = live.getJSONArray("items").getJSONObject(0)
            assertEquals("01:15", item.getString("end"))
            assertTrue(PublicWidgetSnapshot.ongoing(item, now))
            assertEquals(ms(end), PublicWidgetSnapshot.nextRefreshEpochMs(live, now))
        }
        assertTrue(read(doc, Instant.parse(end).atZone(zone)).hours().isEmpty())
    }

    @Test fun cachedLongIntervalsRemainOngoingUntilTheirExactEnd() {
        for ((zone, start, end) in listOf(
            Triple("UTC", "2026-12-29T09:00:00Z", "2027-01-06T09:00:00Z"),
            Triple("America/New_York", "2026-10-29T13:00:00Z", "2026-11-05T14:00:00Z"),
            Triple("UTC", "2026-01-01T09:00:00Z", "2027-01-02T09:00:00Z")
        )) {
            val first = Instant.parse(start).atZone(ZoneId.of(zone))
            val until = Instant.parse(end).atZone(first.zone)
            val doc = cache(first.toString(), instant(start, end))
            val last = until.minusNanos(1_000_000)
            for (now in listOf(first, first.plusDays(1), first.plusDays(6), last)) {
                val live = read(doc, now)
                assertEquals(listOf("09:00"), live.hours())
                val item = live.getJSONArray("items").getJSONObject(0)
                assertEquals(ms(start), item.getLong("startMs"))
                assertEquals(ms(end), item.getLong("endMs"))
                assertEquals("09:00", item.getString("end"))
                assertTrue(PublicWidgetSnapshot.ongoing(item, now))
            }
            assertEquals(ms(end), PublicWidgetSnapshot.nextRefreshEpochMs(read(doc, last), last))
            assertTrue(read(doc, until).hours().isEmpty())
        }
    }

    @Test fun cachedInstantsReprojectAcrossDatesAndAllDayRowsStayOnTheCalendar() {
        val doc = cache("2026-12-30T08:00Z",
            instant("2026-12-30T09:00:00Z"), instant("2026-12-30T20:00:00Z"),
            row("").put("allDay", true), row("18:30"))
        val now = Instant.parse("2026-12-30T08:30:00Z").atZone(ZoneId.of("Asia/Shanghai"))
        assertEquals(listOf("17:00", "18:30", ""), read(doc, now).hours())
        assertEquals(listOf("04:00"), read(doc, now.plusHours(8)).hours())
        // A late channel write must retain the earlier UTC bucket too.
        val delayed = PublicWidgetSnapshot.filtered(doc, now.plusHours(8), true)
        assertEquals(listOf("04:00"), read(delayed.toString(), now.plusHours(8)).hours())
    }

    @Test fun malformedEpochFieldsCannotFallBackToWallTimeOrExposeMetadata() {
        val start = ms("2026-12-30T14:00:00Z")
        val rows = JSONArray()
        for (bad in listOf<Any>(start.toString(), start + 0.5, true, -1L, 4102444800001L, JSONObject.NULL)) {
            rows.put(row("12:00", "bad").put("startMs", bad))
        }
        for (end in listOf(start, start - 1, start + 366L * 86_400_000L + 1)) {
            rows.put(row("12:00", "bad").put("startMs", start).put("endMs", end))
        }
        rows.put(row("12:00", "bad").put("endMs", start))
        rows.put(row("", "bad").put("allDay", true).put("startMs", start))
        rows.put(row("12:00", "ok").put("startMs", start).put("id", "bad").put("refs", "bad"))
        val doc = PublicWidgetSnapshot.filtered(JSONObject().put("items", rows).toString(),
            ZonedDateTime.parse("2026-12-30T11:00Z"), true)
        assertEquals(listOf("14:00"), doc.hours())
        assertFalse(doc.toString().contains("bad"))
    }

    @Test fun workRequiresBothPairingAndAScheduleWidget() {
        assertTrue(WidgetSyncScheduler.shouldSchedulePeriodicSync(true, true))
        assertFalse(WidgetSyncScheduler.shouldSchedulePeriodicSync(false, true))
        assertFalse(WidgetSyncScheduler.shouldSchedulePeriodicSync(true, false))
        assertFalse(WidgetSyncScheduler.shouldSchedulePeriodicSync(false, false))
    }

    @Test fun widgetActionsUseDistinctStableRequestsAndKeepCaptureAndShareSeparate() {
        val accepted = listOf("today", "write", "voice", "ask_ai", "notes")
        assertEquals(accepted.toSet(), WidgetAction.entries.map { it.value }.toSet())
        assertEquals(accepted.size, WidgetAction.entries.map { it.requestCode }.distinct().size)
        for (action in accepted) {
            assertEquals(mapOf("type" to "widget_action", "action" to action),
                WidgetAction.event(action, capture = false, share = false))
            assertNull(WidgetAction.event(action, capture = true, share = true))
        }
        for (bad in listOf(null, "", "WRITE", "voice ", "ask_ai\n", "today?id=x", "write\u0000notes",
                "settings", "capture", "share", "notes/123", "voice;write")) {
            assertNull(WidgetAction.event(bad, capture = false, share = false))
        }
        assertEquals(mapOf("capture" to true), WidgetAction.event(null, capture = true, share = false))
        assertNull(WidgetAction.event(null, capture = true, share = true))
    }
}

package app.prism.next.prism_client

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZonedDateTime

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
        assertTrue(filter(doc.padEnd(16384)).has("note"))
        val bad = listOf(
            doc.padEnd(16385), "", "[]", "null", doc + "{}", doc + "x", doc + "\u0000",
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

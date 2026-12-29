package app.prism.next.prism_client

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import java.security.SecureRandom
import java.sql.DriverManager
import java.time.LocalDate
import java.time.LocalTime
import java.util.Base64
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.SecretKeySpec

class NativeContractsTest {
    @get:Rule val temporary = TemporaryFolder()
    private fun random() = ByteArray(32).also { SecureRandom().nextBytes(it) }
    private fun hash(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes)
    private fun key() = KeyGenerator.getInstance("AES").run { init(256); generateKey() }

    // Independent Vault.java-compatible writer. Kotlin's production KeyEnvelope
    // reads its output, including the 12-byte IV prefix and alias-bound AAD.
    private fun legacy(key: SecretKey, aad: String, data: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key)
        cipher.updateAAD(aad.toByteArray(Charsets.UTF_8))
        return cipher.iv + cipher.doFinal(data)
    }

    @Test fun v1MasterAndChunkedReadOnlySqlite() {
        val wrap = key()
        val raw = random()
        val sealed = Base64.getEncoder().encodeToString(legacy(wrap, "prism.generation.local.v1", raw))
        val db = temporary.newFile("prism.sqlite")
        val rows = linkedMapOf(
            "auth" to JSONObject().put("url", "http://127.0.0.1").put("id", "qa-device")
                .put("vault", UUID.randomUUID().toString()).put("token", UUID.randomUUID().toString()),
            "head/remote" to JSONObject().put("type", "record").put("v", 2),
            "local/private" to JSONObject().put("local", true).put("text", "本地资料🌙".repeat(90000)),
            "draft/chat:prism:main" to JSONObject().put("text", "草稿"),
            "draft/work/q/2/reply" to JSONObject().put("text", "答复"),
            "pending/00000000000000000001" to JSONObject().put("command", JSONObject().put("id", "op")),
            "conflict/item" to JSONObject().put("local", JSONObject()).put("remote", JSONObject()),
            "log/op" to JSONObject().put("id", "op"),
            "alarm" to JSONObject().put("status", "scheduled").put("at", System.currentTimeMillis()+3600000)
        )
        Class.forName("org.sqlite.JDBC")
        val url = "jdbc:sqlite:" + db.absolutePath
        val chunk = 512 * 1024
        DriverManager.getConnection(url).use { conn ->
            conn.createStatement().use {
                it.execute("CREATE TABLE kv(scope TEXT, k TEXT, i INTEGER, payload BLOB, PRIMARY KEY(scope,k,i))")
            }
            conn.prepareStatement("INSERT INTO kv VALUES(?,?,?,?)").use { stmt ->
                for ((id, value) in rows) {
                    val scope = if (id == "alarm") "alarms" else "native"
                    val name = Base64.getEncoder().encodeToString(hash("$scope/$id".toByteArray()))
                    val pair = JSONArray().put(id).put(value.toString()).toString().toByteArray()
                    val bytes = legacy(SecretKeySpec(raw, "AES"), "$scope/$name", pair)
                    for (i in bytes.indices step chunk) {
                        stmt.setString(1, scope)
                        stmt.setString(2, name)
                        stmt.setInt(3, i / chunk)
                        stmt.setBytes(4, bytes.copyOfRange(i, minOf(i + chunk, bytes.size)))
                        stmt.executeUpdate()
                    }
                }
            }
        }
        val before = hash(db.readBytes())
        val restored = KeyEnvelope.unwrap(wrap, KeyEnvelope.legacy, sealed)
        assertTrue(raw.contentEquals(restored))
        val digests = mutableMapOf<String, ByteArray>()
        var largest = 0
        DriverManager.getConnection("jdbc:sqlite:" + db.toURI().toASCIIString() + "?mode=ro&immutable=1").use { conn ->
            val groups = mutableMapOf<Pair<String, String>, ByteArrayOutputStream>()
            conn.createStatement().use { query ->
                query.executeQuery("SELECT * FROM kv ORDER BY scope,k,i").use { cursor ->
                    while (cursor.next()) {
                        val group = cursor.getString(1) to cursor.getString(2)
                        val buffer = groups.getOrPut(group) { ByteArrayOutputStream() }
                        assertEquals(buffer.size(), cursor.getInt(3) * chunk)
                        buffer.write(cursor.getBytes(4))
                        largest = maxOf(largest, cursor.getInt(3) + 1)
                    }
                }
            }
            for ((group, buffer) in groups) {
                val (scope, name) = group
                val plain = KeyEnvelope.open(SecretKeySpec(restored, "AES"), "$scope/$name", buffer.toByteArray())
                try {
                    val pair = JSONArray(plain.toString(Charsets.UTF_8))
                    val id = pair.getString(0)
                    assertTrue(hash("$scope/$id".toByteArray()).contentEquals(Base64.getDecoder().decode(name)))
                    digests[id] = hash(pair.getString(1).toByteArray())
                } finally { plain.fill(0) }
            }
        }
        restored.fill(0)
        raw.fill(0)
        assertTrue(largest >= 3)
        assertTrue(rows.keys == digests.keys)
        assertTrue(rows.all { hash(it.value.toString().toByteArray()).contentEquals(digests[it.key]) })
        assertArrayEquals(before, hash(db.readBytes()))
        assertEquals(listOf("prism.sqlite"), db.parentFile?.list()?.toList())
    }

    @Test fun malformedWrongAliasAndWrongKeyFailClosed() {
        val wrap = key()
        val payload = KeyEnvelope.seal(wrap, KeyEnvelope.current, random())
        val encoded = Base64.getEncoder().encodeToString(payload)
        assertThrows(Exception::class.java) { KeyEnvelope.unwrap(wrap, KeyEnvelope.legacy, encoded) }
        assertThrows(Exception::class.java) { KeyEnvelope.unwrap(key(), KeyEnvelope.current, encoded) }
        assertThrows(Exception::class.java) { KeyEnvelope.unwrap(wrap, KeyEnvelope.current, encoded.drop(4)) }
        payload[payload.lastIndex] = (payload.last() + 1).toByte()
        assertThrows(Exception::class.java) { KeyEnvelope.open(wrap, KeyEnvelope.current, payload) }
    }

    @Test fun widgetAllowsOnlyShortFutureRowsAndOneDirection() {
        val date = LocalDate.of(2026,12,29)
        val now = LocalTime.of(11,0)
        val root = JSONObject().put("draft", "never-copy").put("notes", "never-copy").put("direction","方向")
        val items = JSONArray()
        for (t in listOf("11:20", "12:00", "13:00")) {
            items.put(JSONObject().put("time", t).put("title", "日程").put("text", "never-copy"))
        }
        root.put("items",items)
        val doc = PublicAgenda.filtered(root.toString(),date,now,true)
        assertEquals(2, doc.getJSONArray("items").length())
        assertEquals("方向", doc.getString("direction"))
        assertFalse(doc.toString().contains("never-copy"))
        assertEquals(1, PublicAgenda.filtered(doc.toString(),date,LocalTime.of(11,30),false).getJSONArray("items").length())
        assertEquals(0, PublicAgenda.filtered(doc.toString(),date.plusDays(1),now,false).getJSONArray("items").length())
        assertEquals(0, PublicAgenda.filtered("{}",date,now,true).getJSONArray("items").length())
    }

    @Test fun expiredWidgetRowsRescheduleOnlyTheNextPublicBoundary() {
        val now = java.time.ZonedDateTime.parse("2026-12-29T11:21:00+08:00[Asia/Shanghai]")
        val input = JSONObject().put("items", JSONArray()
            .put(JSONObject().put("time","12:00").put("title","later"))
            .put(JSONObject().put("time","11:22").put("title","next")))
        fun rows(at: java.time.ZonedDateTime) = PublicAgenda.filtered(input.toString(),
            at.toLocalDate(), at.toLocalTime(), true)
        assertEquals(now.plusMinutes(1).toInstant().toEpochMilli(),PublicAgenda.nextExpiry(rows(now),now))
        val next = now.plusMinutes(1)
        assertEquals(now.plusMinutes(39).toInstant().toEpochMilli(),PublicAgenda.nextExpiry(rows(next),next))
        val empty = now.plusMinutes(39)
        assertNull(PublicAgenda.nextExpiry(rows(empty),empty))
    }

    @Test fun alarmGenerationIsOpaqueAndTenDaysNeverReplays() {
        val now = System.currentTimeMillis()
        val row = AlarmRow("r:1", UUID.randomUUID().toString(), now)
        assertEquals(setOf("id","token","epochMs"), row.json().keys().asSequence().toSet())
        assertEquals(row, AlarmRow.from(row.json()))
        assertFalse(row.expired(now + 599999L))
        assertTrue(row.expired(now + 600000L))
        assertTrue(row.expired(now + 10 * 86400000L))
        assertThrows(IllegalArgumentException::class.java) { AlarmRow("r", "note content", now) }
    }

    @Test fun sharedStreamRejectsEmptyAndOversizeContent() {
        val target = ByteArrayOutputStream()
        assertThrows(IllegalArgumentException::class.java) {
            BoundedCopy.transfer(ByteArrayInputStream(byteArrayOf()),target)
        }
        assertEquals(32, BoundedCopy.transfer(ByteArrayInputStream(random()),target))
        assertThrows(IllegalArgumentException::class.java) {
            BoundedCopy.transfer(ByteArrayInputStream(ByteArray(BoundedCopy.limit + 1)), ByteArrayOutputStream())
        }
    }
}

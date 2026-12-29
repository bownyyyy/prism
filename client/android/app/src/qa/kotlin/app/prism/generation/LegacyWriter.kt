package app.prism.generation

import android.content.Context
import java.io.File
import java.security.MessageDigest
import java.time.Instant
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

object LegacyWriter {
    private fun digest(value: ByteArray) = MessageDigest.getInstance("SHA-256")
        .digest(value).joinToString("") { "%02x".format(it) }

    fun write(context: Context) {
        check(context.packageName.endsWith(".qa"))
        val source = File(context.noBackupFilesDir, "prism.sqlite")
        check(!source.exists() && !File(context.filesDir, "prism-next/v2/prism_v2.sqlite").exists())
        // The standalone 2.0 checkout has no 1.3 sources. Only this optional
        // fixture command requires the original package-private Vault class.
        val vault = Class.forName("app.prism.generation.Vault")
        val store = vault.getDeclaredMethod("open", Context::class.java).invoke(null, context)
        val stamp = Instant.now().toString()
        val token = UUID.randomUUID().toString()
        val rows = JSONArray()
        fun obj(vararg fields: Pair<String, Any>) = JSONObject().apply {
            for (field in fields) put(field.first, field.second)
        }
        fun add(id: String, value: JSONObject) { rows.put(JSONArray().put(id).put(value.toString())) }
        fun record(id: String, text: String, v: Int = 1) = obj(
            "id" to id, "v" to v, "type" to "record", "created" to stamp, "updated" to stamp,
            "author" to "user", "data" to obj("text" to text))
        add("auth", obj("url" to "http://127.0.0.1:9", "token" to token, "vault" to "fixture-library", "id" to "paired-device"))
        add("device", obj("id" to "offline-device"))
        add("cursor", obj("n" to 41))
        add("counter", obj("n" to 5))
        add("purgeAfter", obj("mark" to "512.qa"))
        add("head/remote", record("remote", "河边的蓝色长椅"))
        add("local/private", record("private", "本地资料🌙".repeat(90000)).put("local", true))
        add("draft/chat:prism:main", obj("text" to "沿河走了两站路"))
        add("draft/work/w/3/reply", obj("text" to "三分钟"))
        add("draft/record:new", obj("text" to "散步笔记"))
        val pending = record("edit", "另一段修改", 2)
        add("pending/00000000000000000005", obj(
            "object" to pending,
            "command" to obj("id" to "command-1", "changes" to JSONArray().put(obj(
                "id" to "edit", "operationId" to "change-1", "expected" to 1, "type" to "record",
                "at" to stamp, "data" to pending.getJSONObject("data"))))))
        add("conflict/item", obj("id" to "item", "local" to record("item","左"),
            "remote" to record("item","右"), "reason" to "conflict"))
        add("log/op", obj("id" to "op", "at" to stamp, "operationId" to "op", "workId" to "w"))
        vault.getDeclaredMethod("commit", String::class.java, JSONArray::class.java, JSONArray::class.java)
            .invoke(store, "native", rows, JSONArray())
        val due = System.currentTimeMillis() + 3600_000
        val alarmToken = UUID.randomUUID().toString()
        vault.getDeclaredMethod("save", String::class.java, String::class.java, JSONObject::class.java)
            .invoke(store, "alarms", "legacy", obj("id" to "legacy", "token" to alarmToken,
            "status" to "scheduled", "at" to due))
        File(context.noBackupFilesDir, "fixture-checks.json").writeText(obj(
            "source" to digest(source.readBytes()), "token" to digest(token.toByteArray()),
            "alarmHash" to digest(alarmToken.toByteArray()), "at" to due, "rows" to rows.length() + 1).toString())
        check(source.length() > 1024 * 1024)
        check(!File(source.path + "-wal").exists() && !File(source.path + "-shm").exists())
    }
}

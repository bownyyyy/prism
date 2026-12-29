package app.prism.generation

import android.app.Activity
import android.os.Bundle
import android.util.Log
import java.io.File
import kotlin.concurrent.thread
import org.json.JSONObject

/** No network, Flutter engine, v2 classes, real package or user files. */
class SeedActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        check(packageName == "app.prism.generation.nativeapp.qa")
        val app = applicationContext
        thread {
            try {
                LegacyWriter.write(app)
                val checks = JSONObject(File(app.noBackupFilesDir, "fixture-checks.json").readText())
                Log.i("PrismQA", "original_source_sha256=" + checks.getString("source"))
            } catch (e: Exception) {
                Log.e("PrismQA", "fixture_failed=" + e.javaClass.simpleName)
            } finally {
                runOnUiThread { finish() }
            }
        }
    }
}

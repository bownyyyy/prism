package app.prism.next.prism_client

import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import java.security.MessageDigest

// A distinct provider class also keeps the QA inbox authority separate.
class UpdateFileProvider : FileProvider()

internal data class ApkIdentity(val id: String, val version: Long, val signer: String)

internal object ApkChecks {
    private val sha256 = Regex("[0-9a-f]{64}")
    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }

    fun signer(certificate: ByteArray): String {
        require(certificate.isNotEmpty())
        return hex(MessageDigest.getInstance("SHA-256").digest(certificate))
    }

    fun staged(directory: File, path: String): File {
        val file = File(path)
        require(directory.canonicalFile == directory.absoluteFile)
        require(file.isAbsolute && file.canonicalFile == file && file.parentFile == directory)
        require(file.isFile && file.extension == "apk")
        return file
    }

    fun verifyBytes(file: File, expected: String) {
        require(sha256.matches(expected))
        val hash = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered().use { stream ->
            val block = ByteArray(64 * 1024)
            while (true) {
                val count = stream.read(block)
                if (count < 0) break
                hash.update(block, 0, count)
            }
        }
        require(hex(hash.digest()) == expected)
    }

    fun verifyIdentity(installed: ApkIdentity, archive: ApkIdentity, expected: String, build: Long?) {
        require(installed.id == archive.id && archive.version > installed.version)
        require(build == null || archive.version == build)
        require(sha256.matches(expected) && expected == installed.signer && expected == archive.signer)
    }

    fun install(granted: Boolean, launch: () -> Unit): String {
        if (!granted) return "needs_permission"
        launch()
        return "launched"
    }
}

@Suppress("DEPRECATION")
internal class UpdateInstaller(private val app: Context) {
    private val pm = app.packageManager
    private val root = File(app.noBackupFilesDir.canonicalFile, "updates")
    private val staging = File(root, "staging")
    private val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
                        else PackageManager.GET_SIGNATURES

    private fun identity(info: PackageInfo): ApkIdentity {
        require(info.packageName == app.packageName)
        val current = if (Build.VERSION.SDK_INT >= 28) {
            checkNotNull(info.signingInfo).apkContentsSigners
        } else info.signatures
        // Do not accept a second signer or an old key from signing history.
        val signer = ApkChecks.signer(checkNotNull(current).single().toByteArray())
        val version = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
        return ApkIdentity(info.packageName, version, signer)
    }

    private fun installed() = identity(pm.getPackageInfo(app.packageName, flags))

    fun capabilities(): Map<String, Any> {
        val current = installed()
        check(root.canonicalFile == root)
        return mapOf(
            "updatesDir" to root.path,
            "versionCode" to current.version,
            "installedSignerSha256" to current.signer,
            "canRequestInstalls" to pm.canRequestPackageInstalls()
        )
    }

    fun openInstallPermissionSettings() {
        app.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.fromParts("package", app.packageName, null)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    // Called on the serial I/O executor. No URI or permission prompt before
    // both the installed package and the exact archive have been checked.
    fun verifyAndInstallApk(path: String, expected: String, signer: String, build: Long?): String {
        val apk = ApkChecks.staged(staging, path)
        try {
            ApkChecks.verifyBytes(apk, expected)
            val archive = identity(checkNotNull(pm.getPackageArchiveInfo(apk.path, flags)))
            ApkChecks.verifyIdentity(installed(), archive, signer, build)
        } catch (_: Exception) {
            apk.delete()
            return "rejected"
        }
        return ApkChecks.install(pm.canRequestPackageInstalls()) {
            val uri = FileProvider.getUriForFile(app, app.packageName + ".updateprovider", apk)
            app.startActivity(Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }

    fun cleanupUpdates() {
        check(staging.canonicalFile == staging)
        staging.listFiles()?.forEach { file ->
            val stalePartial = file.name.endsWith(".apk.part") &&
                System.currentTimeMillis() - file.lastModified() > 7L * 24 * 60 * 60 * 1000
            if ((file.extension == "apk" || stalePartial) && file.isFile && file.canonicalFile == file) {
                check(file.delete())
            }
        }
    }
}

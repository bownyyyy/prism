package app.prism.next.prism_client

import java.io.File
import java.security.MessageDigest
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class UpdateInstallerTest {
    @get:Rule val temp = TemporaryFolder()
    private val installed = ApkIdentity("app.prism.generation.nativeapp", 20000,
        ApkChecks.signer("certificate".toByteArray()))
    private val newer = installed.copy(version = 20001)

    @Test fun verifiesEntireDownloadAndRejectsChangedOrMalformedDigest() {
        val apk = temp.newFile("Prism.apk")
        val data = ByteArray(130001) { it.toByte() }
        apk.writeBytes(data)
        val hash = MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }
        ApkChecks.verifyBytes(apk, hash)
        assertThrows(IllegalArgumentException::class.java) { ApkChecks.verifyBytes(apk, hash.take(63)) }
        apk.appendBytes(byteArrayOf(0))
        assertThrows(IllegalArgumentException::class.java) { ApkChecks.verifyBytes(apk, hash) }
    }

    @Test fun onlyCurrentSignerAndExactNewVersionOfSamePackageAreAccepted() {
        fun verify(archive: ApkIdentity, expected: String = installed.signer, build: Long? = null) =
            ApkChecks.verifyIdentity(installed, archive, expected, build)
        verify(newer, build = newer.version)
        val other = "0".repeat(64)
        assertThrows(IllegalArgumentException::class.java) { verify(newer, other) }
        assertThrows(IllegalArgumentException::class.java) { verify(newer.copy(signer = other), other) }
        assertThrows(IllegalArgumentException::class.java) { verify(newer.copy(signer = other)) }
        assertThrows(IllegalArgumentException::class.java) { verify(newer.copy(id = "different")) }
        assertThrows(IllegalArgumentException::class.java) { verify(newer, build = 20002) }
        assertThrows(IllegalArgumentException::class.java) { verify(installed) }
        assertThrows(IllegalArgumentException::class.java) { verify(newer.copy(version = 1)) }
    }

    @Test fun refusesTraversalSiblingsAndPartialFiles() {
        val staging = temp.newFolder("staging").canonicalFile
        val valid = File(staging, "Prism.apk").apply { writeText("1") }
        assertEquals(valid, ApkChecks.staged(staging, valid.path))
        val outside = temp.newFile("other.apk")
        val part = File(staging, "Prism.apk.part").apply { writeText("1") }
        for (path in listOf(outside.path, part.path, File(staging, "../other.apk").path,
            File(staging, "../staging/Prism.apk").path, "Prism.apk")) {
            assertThrows(IllegalArgumentException::class.java) { ApkChecks.staged(staging, path) }
        }
    }

    @Test fun waitsForUserGrantAndOnlyReportsAnActualLaunch() {
        var calls = 0
        assertEquals("needs_permission", ApkChecks.install(false) { calls++ })
        assertEquals(0, calls)
        assertEquals("launched", ApkChecks.install(true) { calls++ })
        assertEquals(1, calls)
        assertThrows(IllegalStateException::class.java) { ApkChecks.install(true) { error("missing installer") } }
    }
}

package app.prism.next.prism_client

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.security.Key
import java.security.KeyStore
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.spec.GCMParameterSpec

internal object KeyEnvelope {
    const val legacy = "prism.generation.local.v1"
    const val current = "prism.next.local.v2"

    fun seal(key: Key, aad: String, bytes: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key)
        cipher.updateAAD(aad.toByteArray(Charsets.UTF_8))
        check(cipher.iv.size == 12)
        return cipher.iv + cipher.doFinal(bytes)
    }

    fun open(key: Key, aad: String, payload: ByteArray): ByteArray {
        require(payload.size >= 12 + 16)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, payload, 0, 12))
        cipher.updateAAD(aad.toByteArray(Charsets.UTF_8))
        return cipher.doFinal(payload, 12, payload.size - 12)
    }

    fun unwrap(key: Key, alias: String, encoded: String): ByteArray {
        val payload = Base64.getDecoder().decode(encoded)
        require(payload.size == 12 + 32 + 16)
        return open(key, alias, payload)
    }
}

internal class KeystoreBridge(context: Context) {
    private val app = context.applicationContext
    val privateDirectory get() = File(app.filesDir, "prism-next/v2")
    val legacyVault get() = File(app.noBackupFilesDir, "prism.sqlite")
    private fun keystore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    fun unwrapLegacyKey(): ByteArray {
        // Deliberately no code path to create a v1 identity or edit "seal".
        val envelope = checkNotNull(app.getSharedPreferences("seal", 0).getString("key", null))
        val key = checkNotNull(keystore().getKey(KeyEnvelope.legacy, null))
        return KeyEnvelope.unwrap(key, KeyEnvelope.legacy, envelope)
    }

    fun getOrCreateMasterKey(alias: String): ByteArray = synchronized(lock) {
        require(alias == KeyEnvelope.current)
        val prefs = app.getSharedPreferences("prism_next_v2", Context.MODE_PRIVATE)
        val store = keystore()
        val previous = prefs.getString(alias, null)
        if (previous != null) {
            val key = checkNotNull(store.getKey(alias, null))
            return@synchronized KeyEnvelope.unwrap(key, alias, previous)
        }
        check(!File(privateDirectory, "prism_v2.sqlite").exists())
        // A crash between AndroidKeyStore generation and the preference commit
        // can only leave an orphaned wrapping key, never an overwritten vault.
        val wrapping = store.getKey(alias, null) ?: KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore"
        ).run {
            init(KeyGenParameterSpec.Builder(
                alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            ).setKeySize(256).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
        val bytes = ByteArray(32).also { SecureRandom().nextBytes(it) }
        try {
            val encoded = Base64.getEncoder().encodeToString(KeyEnvelope.seal(wrapping, alias, bytes))
            check(prefs.edit().putString(alias, encoded).commit())
            bytes
        } catch (e: Exception) {
            bytes.fill(0)
            throw e
        }
    }

    private companion object { val lock = Any() }
}

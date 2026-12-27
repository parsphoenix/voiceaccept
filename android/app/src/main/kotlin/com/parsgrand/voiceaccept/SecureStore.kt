package com.parsgrand.voiceaccept

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.security.SecureRandom
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Encrypted storage for cloud provider API keys (v1.4.0).
 *
 * Values are encrypted with an AES-256-GCM key that lives inside the Android
 * Keystore and stored as Base64(iv + ciphertext) in a private SharedPreferences
 * file. The key material never leaves the Keystore and values are never logged.
 */
class SecureStore(private val context: Context) : MethodChannel.MethodCallHandler {

    private val prefs by lazy {
        context.getSharedPreferences("voiceaccept_secure", Context.MODE_PRIVATE)
    }
    private val executor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "voiceaccept-secure").apply { isDaemon = true }
    }
    private val main = android.os.Handler(android.os.Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val key = call.argument<String>("key") ?: ""
        when (call.method) {
            "get" -> executor.execute {
                val value = try {
                    readSecret(key)
                } catch (_: Throwable) {
                    null
                }
                main.post { result.success(value) }
            }
            "set" -> {
                val value = call.argument<String>("value") ?: ""
                executor.execute {
                    try {
                        writeSecret(key, value)
                        main.post { result.success(null) }
                    } catch (t: Throwable) {
                        main.post { result.error("secure_store_failed", "ذخیرهٔ امن کلید ناموفق بود", null) }
                    }
                }
            }
            "delete" -> executor.execute {
                try {
                    prefs.edit().remove(key).apply()
                    main.post { result.success(null) }
                } catch (_: Throwable) {
                    main.post { result.success(null) }
                }
            }
            else -> result.notImplemented()
        }
    }

    fun shutdown() {
        executor.shutdownNow()
    }

    @Synchronized
    private fun secretKey(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = ks.getKey(KEY_ALIAS, null)
        if (existing is SecretKey) return existing
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return gen.generateKey()
    }

    private fun writeSecret(key: String, value: String) {
        if (key.isEmpty()) return
        if (value.isEmpty()) {
            prefs.edit().remove(key).apply()
            return
        }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        val packed = ByteArray(iv.size + ciphertext.size)
        System.arraycopy(iv, 0, packed, 0, iv.size)
        System.arraycopy(ciphertext, 0, packed, iv.size, ciphertext.size)
        val encoded = Base64.encodeToString(packed, Base64.NO_WRAP)
        prefs.edit().putString(key, encoded).apply()
    }

    private fun readSecret(key: String): String? {
        if (key.isEmpty()) return null
        val encoded = prefs.getString(key, null) ?: return null
        val packed = Base64.decode(encoded, Base64.NO_WRAP)
        if (packed.size <= GCM_IV_BYTES) return null
        val iv = packed.copyOfRange(0, GCM_IV_BYTES)
        val ciphertext = packed.copyOfRange(GCM_IV_BYTES, packed.size)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, iv))
        return String(cipher.doFinal(ciphertext), Charsets.UTF_8)
    }

    companion object {
        private const val KEY_ALIAS = "voiceaccept_cloud_master_v1"
        private const val GCM_IV_BYTES = 12
    }
}

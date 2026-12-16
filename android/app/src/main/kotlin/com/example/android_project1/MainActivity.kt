package com.example.android_project1

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    private val store by lazy { getSharedPreferences("cmp177_offline_grant", MODE_PRIVATE) }
    private val alias = "cmp177.offline.itinerary.v1"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cmp177/offline_itinerary_grant")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "clock" -> result.success(listOf(
                            android.os.SystemClock.elapsedRealtime(),
                            android.provider.Settings.Global.getInt(contentResolver, "boot_count")
                        ))
                        "read" -> result.success(readGrant())
                        "write" -> {
                            val grant = call.arguments as String
                            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                            cipher.init(Cipher.ENCRYPT_MODE, key(create = true))
                            val blob = cipher.iv + cipher.doFinal(grant.toByteArray(Charsets.UTF_8))
                            check(store.edit().putString("grant", Base64.encodeToString(blob, Base64.NO_WRAP)).commit())
                            result.success(null)
                        }
                        "clear" -> {
                            check(store.edit().remove("grant").commit())
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    result.error("OFFLINE_STORE", "Không thể sử dụng bộ nhớ bảo mật.", null)
                }
            }
    }

    private fun readGrant(): String? {
        val encoded = store.getString("grant", null) ?: return null
        val blob = Base64.decode(encoded, Base64.NO_WRAP)
        require(blob.size >= 28)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(create = false), GCMParameterSpec(128, blob.copyOfRange(0, 12)))
        return String(cipher.doFinal(blob, 12, blob.size - 12), Charsets.UTF_8)
    }

    private fun key(create: Boolean): SecretKey {
        val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keys.getKey(alias, null) as? SecretKey)?.let { return it }
        check(create)
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(
                KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build()
            )
        }.generateKey()
    }
}

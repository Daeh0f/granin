package dev.granin.app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.net.URI
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class ParserSettingsChannel(context: Context, messenger: BinaryMessenger) {
    private val preferences = context.getSharedPreferences("parser_settings", Context.MODE_PRIVATE)
    private val channel = MethodChannel(messenger, "granin/parser_settings")

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "read" -> result.success(read(includeKey = false))
                    "readForRequest" -> result.success(read(includeKey = true))
                    "save" -> {
                        save(
                            requireNotNull(call.argument<String>("baseUrl")),
                            requireNotNull(call.argument<String>("model")),
                            call.argument<String>("key"),
                        )
                        result.success(null)
                    }
                    "clear" -> {
                        check(preferences.edit().clear().commit())
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: IllegalArgumentException) {
                result.error("invalid_parser_settings", null, null)
            } catch (_: Exception) {
                result.error("parser_settings_unavailable", null, null)
            }
        }
    }

    fun close() = channel.setMethodCallHandler(null)

    private fun read(includeKey: Boolean): Map<String, Any?>? {
        val url = preferences.getString("base_url", null) ?: return null
        val model = preferences.getString("model", null) ?: return null
        val ciphertext = preferences.getString("key_ciphertext", null)
        val fields = mutableMapOf<String, Any?>(
            "baseUrl" to url,
            "model" to model,
            "hasKey" to (ciphertext != null),
        )
        if (includeKey && ciphertext != null) {
            val iv = checkNotNull(preferences.getString("key_iv", null))
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, checkNotNull(secretKey()), GCMParameterSpec(128, decode(iv)))
            cipher.updateAAD(url.toByteArray(Charsets.UTF_8))
            fields["key"] = cipher.doFinal(decode(ciphertext)).toString(Charsets.UTF_8)
        }
        return fields
    }

    // A null key preserves the existing credential only at the identical URL.
    // An empty key explicitly removes it.
    private fun save(url: String, model: String, key: String?) {
        val uri = URI.create(url)
        require(uri.scheme in listOf("https", "http") && uri.host != null)
        require(uri.rawUserInfo == null && uri.rawQuery == null && uri.rawFragment == null)
        require(model.isNotBlank())
        require(key.isNullOrEmpty() || (uri.scheme == "https" && key.all { it in '!'..'~' }))
        val editor = preferences.edit().putString("base_url", url).putString("model", model)
        when {
            !key.isNullOrEmpty() -> {
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.ENCRYPT_MODE, secretKey() ?: generateKey())
                cipher.updateAAD(url.toByteArray(Charsets.UTF_8))
                editor.putString("key_iv", encode(cipher.iv))
                editor.putString("key_ciphertext", encode(cipher.doFinal(key.toByteArray(Charsets.UTF_8))))
            }
            key != null || url != preferences.getString("base_url", null) -> {
                editor.remove("key_iv").remove("key_ciphertext")
            }
        }
        check(editor.commit())
    }

    private fun secretKey(): SecretKey? = KeyStore.getInstance("AndroidKeyStore").run {
        load(null)
        getKey(KEY_ALIAS, null) as? SecretKey
    }

    private fun generateKey(): SecretKey =
        KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(
                KeyGenParameterSpec.Builder(
                    KEY_ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build(),
            )
            generateKey()
        }

    private fun encode(bytes: ByteArray) = Base64.encodeToString(bytes, Base64.NO_WRAP)
    private fun decode(text: String) = Base64.decode(text, Base64.NO_WRAP)

    private companion object {
        const val KEY_ALIAS = "granin.parser_settings.v1"
    }
}

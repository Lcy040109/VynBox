package com.appshub.bettbox

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Encrypts local proxy resources without exporting the per-installation key. */
internal object ResourceVault {
    private const val PROVIDER = "AndroidKeyStore"
    private const val ALIAS = "com.vynbox.resource-vault.1"
    private const val IV_BYTES = 12
    private const val TAG_BITS = 128

    fun register(messenger: BinaryMessenger) {
        val channel = MethodChannel(
            messenger, "vynbox/resource-vault", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        )
        channel.setMethodCallHandler { call, result ->
            try {
                val input = call.arguments as ByteArray
                when (call.method) {
                    "seal" -> result.success(transform(input, true))
                    "open" -> result.success(transform(input, false))
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("vault", "凭据保护失败，请检查设备密钥及资源库完整性。", null)
            }
        }
    }

    @Synchronized
    private fun key(create: Boolean): SecretKey {
        val store = KeyStore.getInstance(PROVIDER).apply { load(null) }
        val existing = store.getKey(ALIAS, null)
        if (existing is SecretKey) return existing
        check(create && !store.containsAlias(ALIAS))
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER)
        val spec = KeyGenParameterSpec.Builder(
            ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        ).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    private fun transform(input: ByteArray, seal: Boolean): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        if (seal) {
            cipher.init(Cipher.ENCRYPT_MODE, key(true))
            check(cipher.iv.size == IV_BYTES)
            return cipher.iv + cipher.doFinal(input)
        }
        require(input.size >= IV_BYTES + TAG_BITS / 8)
        val spec = GCMParameterSpec(TAG_BITS, input, 0, IV_BYTES)
        cipher.init(Cipher.DECRYPT_MODE, key(false), spec)
        return cipher.doFinal(input, IV_BYTES, input.size - IV_BYTES)
    }
}
package dev.blasto.command.center

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

object BlastoAccountsStore {
    const val key = "blasto_accounts_v1"
    private const val prefs = "blasto_accounts"
    private const val alias = "dev.blasto.shared.accounts"
    private val empty = """{"activeAccountId":"","accounts":[]}"""

    fun read(context: Context): String {
        val stored = context.getSharedPreferences(prefs, Context.MODE_PRIVATE).getString(key, null) ?: return empty
        return decrypt(stored) ?: empty
    }

    fun write(context: Context, value: String) {
        val json = if (value.isBlank()) empty else value
        context.getSharedPreferences(prefs, Context.MODE_PRIVATE).edit().putString(key, encrypt(json)).commit()
    }

    fun merge(context: Context, incoming: String): String {
        val merged = mergeJson(read(context), incoming)
        write(context, merged)
        return merged
    }

    fun mergeJson(local: String, incoming: String): String {
        val left = parse(local)
        val right = parse(incoming)
        val accounts = linkedMapOf<String, JSONObject>()
        fun take(source: JSONObject) {
            val rows = source.optJSONArray("accounts") ?: JSONArray()
            for (i in 0 until rows.length()) {
                val row = rows.optJSONObject(i) ?: continue
                val id = row.optString("id")
                if (id.isBlank() || row.optString("accessToken").isBlank()) continue
                val current = accounts[id]
                if (current == null || newer(row, current)) accounts[id] = row
            }
        }
        take(left)
        take(right)
        var active = left.optString("activeAccountId")
        if (accounts[active] == null) active = right.optString("activeAccountId")
        if (accounts[active] == null) active = accounts.keys.firstOrNull() ?: ""
        val out = JSONObject()
        out.put("activeAccountId", active)
        val list = JSONArray()
        for (row in accounts.values) list.put(row)
        out.put("accounts", list)
        return out.toString()
    }

    private fun parse(value: String): JSONObject = try {
        JSONObject(value)
    } catch (_: Exception) {
        JSONObject(empty)
    }

    private fun newer(incoming: JSONObject, current: JSONObject): Boolean {
        val next = incoming.optString("expiresAt")
        val prev = current.optString("expiresAt")
        if (next.isNotBlank() && prev.isNotBlank() && next != prev) return next > prev
        return incoming.optString("addedAt") > current.optString("addedAt")
    }

    private fun secret(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build(),
        )
        return generator.generateKey()
    }

    private fun encrypt(value: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secret())
        val packed = cipher.iv + cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(packed, Base64.NO_WRAP)
    }

    private fun decrypt(value: String): String? = try {
        val packed = Base64.decode(value, Base64.NO_WRAP)
        if (packed.size < 13) null
        else {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, secret(), GCMParameterSpec(128, packed.copyOfRange(0, 12)))
            String(cipher.doFinal(packed.copyOfRange(12, packed.size)), Charsets.UTF_8)
        }
    } catch (_: Exception) {
        null
    }
}

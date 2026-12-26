package dev.blasto.command.center

import android.content.ContentValues
import android.content.Context
import android.net.Uri

object BlastoAccountsSync {
    val packages = listOf(
        "dev.blasto.bots_app",
        "dev.blasto.vibe_app",
        "dev.blasto.pulse_mobile",
        "dev.blasto.command.center",
    )

    fun uri(packageName: String): Uri = Uri.parse("content://$packageName.blasto_accounts/${BlastoAccountsStore.key}")

    fun sync(context: Context): String {
        var merged = BlastoAccountsStore.read(context)
        val self = context.packageName
        for (name in packages) {
            if (name == self) continue
            try {
                context.contentResolver.query(uri(name), arrayOf(BlastoAccountsStore.key), null, null, null)?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val json = cursor.getString(0)
                        if (!json.isNullOrBlank()) merged = BlastoAccountsStore.mergeJson(merged, json)
                    }
                }
            } catch (_: Exception) {
                // A missing or older peer app is ignored.
            }
        }
        BlastoAccountsStore.write(context, merged)
        push(context, merged)
        return merged
    }

    fun push(context: Context, json: String) {
        val self = context.packageName
        for (name in packages) {
            if (name == self) continue
            try {
                val values = ContentValues().apply { put(BlastoAccountsStore.key, json) }
                context.contentResolver.update(uri(name), values, null, null)
            } catch (_: Exception) {
                // Peers that are not installed stay unchanged.
            }
        }
    }
}

package dev.blasto.command.center

import android.content.ContentProvider
import android.content.ContentValues
import android.content.UriMatcher
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri

class BlastoAccountsProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor {
        val context = context ?: return MatrixCursor(arrayOf(BlastoAccountsStore.key))
        return MatrixCursor(arrayOf(BlastoAccountsStore.key)).apply {
            addRow(arrayOf(BlastoAccountsStore.read(context)))
        }
    }

    override fun getType(uri: Uri): String = "vnd.android.cursor.item/vnd.dev.blasto.accounts"

    override fun insert(uri: Uri, values: ContentValues?): Uri? {
        val context = context ?: return null
        val json = values?.getAsString(BlastoAccountsStore.key) ?: return null
        BlastoAccountsStore.write(context, json)
        return uri
    }

    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int {
        val context = context ?: return 0
        val json = values?.getAsString(BlastoAccountsStore.key) ?: return 0
        BlastoAccountsStore.write(context, json)
        return 1
    }

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    companion object {
        val matcher = UriMatcher(UriMatcher.NO_MATCH)
    }
}

package com.nexlia.phone

import android.content.ContentProviderOperation
import android.content.ContentUris
import android.content.Context
import android.os.Build
import android.provider.ContactsContract

/**
 * Guarda un contacto nuevo en la cuenta correcta del teléfono.
 *
 * Antes se insertaba siempre con cuenta nula. En varios teléfonos (p. ej. con una
 * cuenta de Google o de Xiaomi como predeterminada, o una cuenta local propia del
 * fabricante) ese contacto no se guardaba o quedaba oculto, y el error se perdía
 * sin aviso. Ahora se prueban, en orden, las cuentas donde Android espera los
 * contactos nuevos, y se comprueba que el contacto exista de verdad.
 */
object ContactWriter {
    /** Cuenta de contactos: tipo y nombre (los dos nulos = cuenta local por defecto). */
    data class Target(val type: String?, val name: String?)

    /** Resultado para Dart: "ok", "permission" o "error". */
    data class Result(val code: String, val detail: String = "")

    private val LOCAL_NULL = Target(null, null)

    /**
     * Orden de cuentas a probar, sin repetidas:
     * 1. la cuenta predeterminada para contactos nuevos (Android 16, nube o SIM),
     * 2. la cuenta local del fabricante (Android 11+),
     * 3. la cuenta local nula.
     */
    fun candidates(defaultAccount: Target?, localAccount: Target?): List<Target> {
        val out = LinkedHashSet<Target>()
        if (defaultAccount != null && defaultAccount.type != null && defaultAccount.name != null) out.add(defaultAccount)
        if (localAccount != null && localAccount.type != null && localAccount.name != null) out.add(localAccount)
        out.add(LOCAL_NULL)
        return out.toList()
    }

    /** Nombre y número ya limpios, o null si no se puede guardar. */
    fun clean(name: String, number: String): Pair<String, String>? {
        val n = name.trim()
        val p = number.trim()
        if (n.isEmpty() || p.isEmpty()) return null
        return n to p
    }

    private fun defaultAccount(ctx: Context): Target? {
        if (Build.VERSION.SDK_INT < 36) return null
        return try {
            val st = ContactsContract.RawContacts.DefaultAccount.getDefaultAccountForNewContacts(ctx.contentResolver)
            val acc = st.account ?: return null
            Target(acc.type, acc.name)
        } catch (t: Throwable) {
            null
        }
    }

    private fun localAccount(ctx: Context): Target? = try {
        Target(
            ContactsContract.RawContacts.getLocalAccountType(ctx),
            ContactsContract.RawContacts.getLocalAccountName(ctx),
        )
    } catch (t: Throwable) {
        null
    }

    private fun ops(t: Target, name: String, number: String): ArrayList<ContentProviderOperation> {
        val ops = ArrayList<ContentProviderOperation>()
        ops.add(
            ContentProviderOperation.newInsert(ContactsContract.RawContacts.CONTENT_URI)
                .withValue(ContactsContract.RawContacts.ACCOUNT_TYPE, t.type)
                .withValue(ContactsContract.RawContacts.ACCOUNT_NAME, t.name)
                .build()
        )
        ops.add(
            ContentProviderOperation.newInsert(ContactsContract.Data.CONTENT_URI)
                .withValueBackReference(ContactsContract.Data.RAW_CONTACT_ID, 0)
                .withValue(ContactsContract.Data.MIMETYPE, ContactsContract.CommonDataKinds.StructuredName.CONTENT_ITEM_TYPE)
                .withValue(ContactsContract.CommonDataKinds.StructuredName.DISPLAY_NAME, name)
                .build()
        )
        ops.add(
            ContentProviderOperation.newInsert(ContactsContract.Data.CONTENT_URI)
                .withValueBackReference(ContactsContract.Data.RAW_CONTACT_ID, 0)
                .withValue(ContactsContract.Data.MIMETYPE, ContactsContract.CommonDataKinds.Phone.CONTENT_ITEM_TYPE)
                .withValue(ContactsContract.CommonDataKinds.Phone.NUMBER, number)
                .withValue(ContactsContract.CommonDataKinds.Phone.TYPE, ContactsContract.CommonDataKinds.Phone.TYPE_MOBILE)
                .build()
        )
        return ops
    }

    /** El contacto existe y tiene el número guardado (no basta con que no haya error). */
    private fun saved(ctx: Context, rawId: Long): Boolean {
        val cr = ctx.contentResolver
        cr.query(
            ContactsContract.Data.CONTENT_URI,
            arrayOf(ContactsContract.Data._ID),
            "${ContactsContract.Data.RAW_CONTACT_ID}=? AND ${ContactsContract.Data.MIMETYPE}=?",
            arrayOf(rawId.toString(), ContactsContract.CommonDataKinds.Phone.CONTENT_ITEM_TYPE),
            null,
        )?.use { return it.count > 0 }
        return false
    }

    private fun discard(ctx: Context, rawId: Long) {
        try {
            ctx.contentResolver.delete(ContentUris.withAppendedId(ContactsContract.RawContacts.CONTENT_URI, rawId), null, null)
        } catch (e: Exception) {
        }
    }

    /** Se llama desde un hilo de fondo. */
    fun add(ctx: Context, name: String, number: String): Result {
        val data = clean(name, number) ?: return Result("error", "Falta el nombre o el número")
        var last = ""
        for (t in candidates(defaultAccount(ctx), localAccount(ctx))) {
            try {
                val res = ctx.contentResolver.applyBatch(ContactsContract.AUTHORITY, ops(t, data.first, data.second))
                val uri = res.firstOrNull()?.uri
                val rawId = if (uri != null) ContentUris.parseId(uri) else -1L
                if (rawId > 0 && saved(ctx, rawId)) return Result("ok")
                if (rawId > 0) discard(ctx, rawId)
                last = "El teléfono no guardó el contacto en ${t.type ?: "la cuenta local"}"
            } catch (e: SecurityException) {
                return Result("permission", e.message ?: "")
            } catch (e: Exception) {
                last = e.message ?: e.javaClass.simpleName
            }
        }
        return Result("error", last)
    }
}

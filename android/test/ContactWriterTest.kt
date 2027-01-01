package com.nexlia.phone

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ContactWriterTest {
    private val nullLocal = ContactWriter.Target(null, null)

    @Test
    fun sinCuentasConocidasUsaLaLocalNula() {
        assertEquals(listOf(nullLocal), ContactWriter.candidates(null, null))
    }

    @Test
    fun primeroLaPredeterminadaLuegoLaLocalDelFabricanteYAlFinalLaNula() {
        val google = ContactWriter.Target("com.google", "prueba@example.invalid")
        val xiaomi = ContactWriter.Target("com.xiaomi", "Teléfono")
        assertEquals(listOf(google, xiaomi, nullLocal), ContactWriter.candidates(google, xiaomi))
    }

    @Test
    fun cuentasIncompletasOSinTipoSeIgnoranYNoSeRepiten() {
        val local = ContactWriter.Target("vnd.sec.contact.phone", "vnd.sec.contact.phone")
        assertEquals(listOf(local, nullLocal), ContactWriter.candidates(local, local))
        assertEquals(listOf(nullLocal), ContactWriter.candidates(ContactWriter.Target("tipo", null), ContactWriter.Target(null, null)))
    }

    @Test
    fun limpiaNombreYNumero() {
        assertEquals("Ana" to "+51900000001", ContactWriter.clean("  Ana ", " +51900000001 "))
        assertNull(ContactWriter.clean("   ", "123"))
        assertNull(ContactWriter.clean("Ana", "  "))
    }
}

package com.nexlia.phone

import org.junit.Assert.assertEquals
import org.junit.Test

class CallTaskPolicyTest {
    @Test
    fun llamadaConPantallaBloqueadaAbreLaApp() {
        assertEquals(true, CallTaskPolicy.openedByCall(appInForeground = false, keyguardLocked = true))
        // Aunque NEXLIA fuera la última app, con el teléfono bloqueado la abrió la llamada.
        assertEquals(true, CallTaskPolicy.openedByCall(appInForeground = true, keyguardLocked = true))
    }

    @Test
    fun llamadaDesdeOtraAppAbreLaApp() {
        assertEquals(true, CallTaskPolicy.openedByCall(appInForeground = false, keyguardLocked = false))
    }

    @Test
    fun siElUsuarioYaUsabaNexliaNoLaAbrioLaLlamada() {
        assertEquals(false, CallTaskPolicy.openedByCall(appInForeground = true, keyguardLocked = false))
    }

    @Test
    fun alColgarSeVaAlFondoSoloSiLaAbrioLaLlamada() {
        assertEquals(true, CallTaskPolicy.moveToBackOnEnd(hadCall = true, hasCall = false, openedByCall = true))
        assertEquals(false, CallTaskPolicy.moveToBackOnEnd(hadCall = true, hasCall = false, openedByCall = false))
    }

    @Test
    fun noSeMueveMientrasSigueLaLlamadaNiSinLlamadaPrevia() {
        assertEquals(false, CallTaskPolicy.moveToBackOnEnd(hadCall = true, hasCall = true, openedByCall = true))
        assertEquals(false, CallTaskPolicy.moveToBackOnEnd(hadCall = false, hasCall = false, openedByCall = true))
        assertEquals(false, CallTaskPolicy.moveToBackOnEnd(hadCall = false, hasCall = true, openedByCall = true))
    }
}

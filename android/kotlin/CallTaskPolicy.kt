package com.nexlia.phone

/**
 * Qué hacer con la ventana de NEXLIA cuando termina una llamada.
 *
 * Si la llamada abrió NEXLIA (la app no estaba en primer plano, o el teléfono estaba
 * bloqueado), al colgar la app se va al fondo: así, al desbloquear, el usuario vuelve
 * a lo que tenía antes y no ve un parpadeo de NEXLIA abierta con la pantalla de llamada
 * a medio cerrar. Si el usuario ya estaba usando NEXLIA, la app sigue abierta.
 */
object CallTaskPolicy {
    /** Al empezar la llamada: ¿la abrió la llamada? */
    fun openedByCall(appInForeground: Boolean, keyguardLocked: Boolean): Boolean =
        !appInForeground || keyguardLocked

    /** Al cambiar el estado: ¿hay que mandar la app al fondo? Solo al pasar de llamada a ninguna. */
    fun moveToBackOnEnd(hadCall: Boolean, hasCall: Boolean, openedByCall: Boolean): Boolean =
        hadCall && !hasCall && openedByCall
}

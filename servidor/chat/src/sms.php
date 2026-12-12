<?php
// Envío del código de verificación. Para añadir un proveedor real: un caso más en estas funciones.
declare(strict_types=1);

/**
 * Modo 'prueba' (sin SMS): el código fijo de un número autorizado, o null.
 * Se rechazan los códigos fáciles de adivinar (todas las cifras iguales o escaleras).
 */
function codigo_de_prueba(array $cfg, string $telefono): ?string
{
    if ($cfg['sms'] !== 'prueba') {
        return null;
    }
    $codigo = (string)($cfg['numeros_prueba'][$telefono] ?? '');
    if (preg_match('/^[0-9]{6}$/D', $codigo) !== 1 || preg_match('/^(\d)\1{5}$/D', $codigo) === 1
        || str_contains('0123456789', $codigo) || str_contains('9876543210', $codigo)) {
        return null;
    }
    return $codigo;
}

/** true si el servidor puede dar un código a ese número. */
function sms_disponible(array $cfg, string $telefono): bool
{
    // 'archivo' escribe el código en disco: solo vale en las pruebas automáticas.
    if ($cfg['sms'] === 'archivo') {
        return getenv('NEXLIA_CHAT_PRUEBAS') === '1';
    }
    return codigo_de_prueba($cfg, $telefono) !== null;
}

function codigo_nuevo(array $cfg, string $telefono): string
{
    return codigo_de_prueba($cfg, $telefono) ?? str_pad((string)random_int(0, 999999), 6, '0', STR_PAD_LEFT);
}

function enviar_sms(array $cfg, string $telefono, string $codigo): void
{
    if (!sms_disponible($cfg, $telefono)) {
        throw new ErrorApi(503, 'sms_unavailable');
    }
    if ($cfg['sms'] === 'archivo') {
        file_put_contents($cfg['sms_archivo'], "$telefono $codigo\n", FILE_APPEND | LOCK_EX);
    }
    // En modo 'prueba' no se envía nada: el dueño del servidor ya le dio el código a esa persona.
}

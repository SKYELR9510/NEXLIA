<?php
// Envío del código de verificación. Para añadir un proveedor real: un caso más en enviar_sms().
declare(strict_types=1);

function sms_disponible(array $cfg): bool
{
    // 'archivo' escribe el código en disco: solo vale en las pruebas automáticas.
    return $cfg['sms'] === 'archivo' && getenv('NEXLIA_CHAT_PRUEBAS') === '1';
}

function enviar_sms(array $cfg, string $telefono, string $codigo): void
{
    if (!sms_disponible($cfg)) {
        throw new ErrorApi(503, 'sms_unavailable');
    }
    file_put_contents($cfg['sms_archivo'], "$telefono $codigo\n", FILE_APPEND | LOCK_EX);
}

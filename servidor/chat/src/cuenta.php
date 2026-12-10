<?php
// Perfil propio, cambio de número, borrado de cuenta y sesiones abiertas.
declare(strict_types=1);

/** GET /v1/me */
function ver_perfil(PDO $pdo): void
{
    responder(200, perfil(autenticar($pdo)));
}

/** PATCH /v1/me */
function cambiar_nombre(PDO $pdo): void
{
    $yo = autenticar($pdo);
    $v = cuerpo_json()['displayName'] ?? null;
    $nombre = exigir(is_string($v) ? trim($v) : null, '/^[^\p{Cc}]{1,40}$/Du', 'invalid_name');
    sql($pdo, 'UPDATE chat_users SET display_name = ? WHERE id = ?', [$nombre, $yo['id']]);
    responder(200, perfil(['display_name' => $nombre] + $yo));
}

/** POST /v1/me/phone */
function cambiar_telefono(PDO $pdo, array $cfg): void
{
    $yo = autenticar($pdo);
    limitar($pdo, "phone:user:{$yo['id']}", 10, 3600);
    $telefono = consumir_codigo($pdo, $cfg, cuerpo_json(), 'change_phone');
    try {
        sql($pdo, 'UPDATE chat_users SET phone_e164 = ?, phone_verified_at = CURRENT_TIMESTAMP(3) WHERE id = ?',
            [$telefono, $yo['id']]);
    } catch (PDOException $e) {
        if ($e->getCode() === '23000') {
            throw new ErrorApi(409, 'phone_in_use');
        }
        throw $e;
    }
    foreach (sql($pdo, 'SELECT id FROM chat_devices WHERE user_id = ? AND id <> ? AND revoked_at IS NULL',
        [$yo['id'], $yo['device_id']])->fetchAll() as $d) {
        revocar_dispositivo($pdo, (int)$d['id']);
    }
    evento($pdo, 'phone_changed', (int)$yo['id'], (int)$yo['device_id'], huella_ip($cfg));
    responder(200, perfil(['phone_e164' => $telefono] + $yo));
}

/** DELETE /v1/me: borrado lógico. Libera el número, anonimiza el nombre y cierra todas las sesiones. */
function borrar_cuenta(PDO $pdo, array $cfg): void
{
    $yo = autenticar($pdo);
    transaccion($pdo, function () use ($pdo, $cfg, $yo): void {
        foreach (sql($pdo, 'SELECT id FROM chat_devices WHERE user_id = ?', [$yo['id']])->fetchAll() as $d) {
            revocar_dispositivo($pdo, (int)$d['id']);
        }
        sql($pdo, "UPDATE chat_users SET phone_e164 = NULL, phone_verified_at = NULL, display_name = 'Cuenta borrada',
            status = 'disabled', deleted_at = CURRENT_TIMESTAMP(3) WHERE id = ?", [$yo['id']]);
        evento($pdo, 'account_deleted', (int)$yo['id'], null, huella_ip($cfg));
    });
    responder(204);
}

/** GET /v1/devices */
function listar_dispositivos(PDO $pdo): void
{
    $yo = autenticar($pdo);
    $filas = sql($pdo, 'SELECT public_id, label, platform, last_seen_at, created_at FROM chat_devices
        WHERE user_id = ? AND revoked_at IS NULL AND refresh_expires_at > CURRENT_TIMESTAMP(3) ORDER BY id', [$yo['id']])
        ->fetchAll();
    responder(200, ['devices' => array_map(fn(array $f): array => [
        'id' => $f['public_id'],
        'label' => $f['label'],
        'platform' => $f['platform'],
        'current' => $f['public_id'] === $yo['device_public_id'],
        'lastSeenAt' => str_replace(' ', 'T', (string)($f['last_seen_at'] ?? $f['created_at'])) . 'Z',
    ], $filas)]);
}

/** DELETE /v1/devices/{id}: solo dispositivos propios; uno ajeno responde igual que uno inexistente. */
function cerrar_dispositivo(PDO $pdo, array $cfg, string $idPublico): void
{
    $yo = autenticar($pdo);
    $id = sql($pdo, 'SELECT id FROM chat_devices WHERE public_id = ? AND user_id = ? AND revoked_at IS NULL',
        [$idPublico, $yo['id']])->fetchColumn();
    if ($id === false) {
        throw new ErrorApi(404, 'not_found');
    }
    revocar_dispositivo($pdo, (int)$id);
    evento($pdo, 'device_revoked', (int)$yo['id'], (int)$id, huella_ip($cfg));
    responder(204);
}

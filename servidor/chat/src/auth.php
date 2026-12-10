<?php
// Inicio de sesión por código (OTP), sesiones por dispositivo y rotación de tokens.
declare(strict_types=1);

const OTP_VIGENCIA = 300;
const ACCESO_VIGENCIA = 3600;
const RENOVACION_VIGENCIA = 60 * 86400;

function hash_codigo(array $cfg, string $codigo): string
{
    return hash_hmac('sha256', $codigo, $cfg['otp_pepper'], true);
}

/** POST /v1/auth/otp/request */
function pedir_codigo(PDO $pdo, array $cfg): void
{
    $d = cuerpo_json();
    $telefono = exigir($d['phone'] ?? null, PATRON_TELEFONO, 'invalid_phone');
    $motivo = exigir($d['purpose'] ?? null, '/^(login|change_phone)$/D', 'invalid_purpose');
    if (!sms_disponible($cfg)) {
        throw new ErrorApi(503, 'sms_unavailable');
    }
    $ip = huella_ip($cfg);

    // Tres retos agotados en una hora: el número queda bloqueado.
    $agotados = (int)sql($pdo, 'SELECT COUNT(*) FROM chat_otp_challenges WHERE phone_e164 = ?
        AND attempts >= max_attempts AND created_at > CURRENT_TIMESTAMP(3) - INTERVAL 1 HOUR', [$telefono])->fetchColumn();
    if ($agotados >= 3) {
        throw new ErrorApi(429, 'rate_limited', 3600);
    }
    limitar($pdo, 'otp:ip:' . substr(bin2hex($ip), 0, 40), 10, 3600);
    $quedan = limitar($pdo, "otp:phone:$telefono", 3, 900);

    $codigo = str_pad((string)random_int(0, 999999), 6, '0', STR_PAD_LEFT);
    $id = ulid();
    sql($pdo, 'INSERT INTO chat_otp_challenges (public_id, phone_e164, purpose, code_hash, ip_hash, expires_at)
        VALUES (?, ?, ?, ?, ?, CURRENT_TIMESTAMP(3) + INTERVAL ' . OTP_VIGENCIA . ' SECOND)',
        [$id, $telefono, $motivo, hash_codigo($cfg, $codigo), $ip]);
    enviar_sms($cfg, $telefono, $codigo);
    evento($pdo, 'otp_requested', null, null, $ip);

    responder(202, ['challengeId' => $id, 'expiresIn' => OTP_VIGENCIA, 'retryAfter' => $quedan > 0 ? 0 : 900 - time() % 900]);
}

/**
 * Comprueba el código de un reto y lo consume. Devuelve el teléfono verificado.
 * El intento fallido se guarda aunque la petición termine en error.
 */
function consumir_codigo(PDO $pdo, array $cfg, array $d, string $motivo): string
{
    $id = exigir($d['challengeId'] ?? null, PATRON_ID, 'invalid_challenge');
    $codigo = exigir($d['code'] ?? null, PATRON_CODIGO, 'invalid_code_format');

    $telefono = transaccion($pdo, function () use ($pdo, $cfg, $id, $codigo, $motivo): ?string {
        $r = sql($pdo, 'SELECT id, phone_e164, code_hash FROM chat_otp_challenges
            WHERE public_id = ? AND purpose = ? AND consumed_at IS NULL AND attempts < max_attempts
              AND expires_at > CURRENT_TIMESTAMP(3) FOR UPDATE', [$id, $motivo])->fetch();
        if (!$r) {
            return null;
        }
        $bien = hash_equals($r['code_hash'], hash_codigo($cfg, $codigo));
        sql($pdo, 'UPDATE chat_otp_challenges SET attempts = attempts + 1'
            . ($bien ? ', consumed_at = CURRENT_TIMESTAMP(3)' : '') . ' WHERE id = ?', [$r['id']]);
        return $bien ? $r['phone_e164'] : null;
    });

    if ($telefono === null) {
        evento($pdo, 'otp_failed', null, null, huella_ip($cfg));
        throw new ErrorApi(401, 'invalid_code');
    }
    return $telefono;
}

function perfil(array $u, bool $esNuevo = false): array
{
    return ['id' => $u['public_id'], 'displayName' => $u['display_name'], 'phone' => $u['phone_e164'], 'isNew' => $esNuevo];
}

function sesion(string $acceso, string $renovacion, array $usuario): array
{
    return ['accessToken' => $acceso, 'refreshToken' => $renovacion, 'expiresIn' => ACCESO_VIGENCIA, 'user' => $usuario];
}

/** POST /v1/auth/otp/verify */
function verificar_codigo(PDO $pdo, array $cfg): void
{
    $d = cuerpo_json();
    $disp = is_array($d['device'] ?? null) ? $d['device'] : [];
    $etiqueta = exigir($disp['label'] ?? null, '/^[^\x00-\x1F\x7F]{1,80}$/Du', 'invalid_device');
    exigir($disp['platform'] ?? null, '/^android$/D', 'invalid_device');
    $version = exigir($disp['appVersion'] ?? null, '/^[0-9A-Za-z.+_-]{0,20}$/D', 'invalid_device');
    $telefono = consumir_codigo($pdo, $cfg, $d, 'login');

    // Crea la cuenta si no existía. INSERT IGNORE evita duplicarla si llegan dos peticiones a la vez.
    $creada = sql($pdo, 'INSERT IGNORE INTO chat_users (public_id, phone_e164, phone_verified_at, display_name)
        VALUES (?, ?, CURRENT_TIMESTAMP(3), ?)', [ulid(), $telefono, 'Usuario NEXLIA'])->rowCount() === 1;
    $u = sql($pdo, 'SELECT * FROM chat_users WHERE phone_e164 = ?', [$telefono])->fetch();
    if ($u['status'] !== 'active') {
        throw new ErrorApi(403, 'account_disabled');
    }

    $acceso = token_nuevo();
    $renovacion = token_nuevo();
    sql($pdo, 'INSERT INTO chat_devices (user_id, public_id, token_hash, access_expires_at, refresh_hash,
            refresh_family, refresh_expires_at, label, platform, app_version, last_seen_at)
        VALUES (?, ?, ?, CURRENT_TIMESTAMP(3) + INTERVAL ' . ACCESO_VIGENCIA . ' SECOND, ?, ?,
            CURRENT_TIMESTAMP(3) + INTERVAL ' . RENOVACION_VIGENCIA . " SECOND, ?, 'android', ?, CURRENT_TIMESTAMP(3))",
        [$u['id'], ulid(), hash_token($acceso), hash_token($renovacion), random_bytes(16), $etiqueta, $version]);
    evento($pdo, 'login', (int)$u['id'], (int)$pdo->lastInsertId(), huella_ip($cfg));

    responder(200, sesion($acceso, $renovacion, perfil($u, $creada)));
}

/** POST /v1/auth/refresh */
function renovar(PDO $pdo, array $cfg): void
{
    $viejo = hash_token(exigir(cuerpo_json()['refreshToken'] ?? null, PATRON_TOKEN, 'invalid_token'));
    $acceso = token_nuevo();
    $renovacion = token_nuevo();

    $usuario = transaccion($pdo, function () use ($pdo, $viejo, $acceso, $renovacion): ?array {
        $f = sql($pdo, "SELECT d.id AS device_id, d.refresh_family, u.* FROM chat_devices d
            JOIN chat_users u ON u.id = d.user_id
            WHERE d.refresh_hash = ? AND d.revoked_at IS NULL AND d.refresh_expires_at > CURRENT_TIMESTAMP(3)
              AND u.status = 'active' FOR UPDATE", [$viejo])->fetch();
        if (!$f) {
            return null;
        }
        sql($pdo, 'INSERT INTO chat_refresh_used (refresh_hash, refresh_family) VALUES (?, ?)', [$viejo, $f['refresh_family']]);
        sql($pdo, 'UPDATE chat_devices SET token_hash = ?, refresh_hash = ?, last_seen_at = CURRENT_TIMESTAMP(3),
            access_expires_at = CURRENT_TIMESTAMP(3) + INTERVAL ' . ACCESO_VIGENCIA . ' SECOND,
            refresh_expires_at = CURRENT_TIMESTAMP(3) + INTERVAL ' . RENOVACION_VIGENCIA . ' SECOND WHERE id = ?',
            [hash_token($acceso), hash_token($renovacion), $f['device_id']]);
        return $f;
    });

    if ($usuario === null) {
        $familia = sql($pdo, 'SELECT refresh_family FROM chat_refresh_used WHERE refresh_hash = ?', [$viejo])->fetchColumn();
        if ($familia !== false) {
            sql($pdo, 'UPDATE chat_devices SET revoked_at = CURRENT_TIMESTAMP(3)
                WHERE refresh_family = ? AND revoked_at IS NULL', [$familia]);
            evento($pdo, 'refresh_reuse', null, null, huella_ip($cfg));
        }
        throw new ErrorApi(401, 'invalid_token');
    }
    responder(200, sesion($acceso, $renovacion, perfil($usuario)));
}

/** Usuario y dispositivo del token de acceso (cabecera Authorization), o 401. */
function autenticar(PDO $pdo): array
{
    $cabecera = (string)($_SERVER['HTTP_AUTHORIZATION'] ?? $_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '');
    if (preg_match('/^Bearer ([A-Za-z0-9_-]{43})$/Di', $cabecera, $m) !== 1) {
        throw new ErrorApi(401, 'unauthorized');
    }
    $f = sql($pdo, "SELECT d.id AS device_id, d.public_id AS device_public_id, u.* FROM chat_devices d
        JOIN chat_users u ON u.id = d.user_id
        WHERE d.token_hash = ? AND d.revoked_at IS NULL AND d.access_expires_at > CURRENT_TIMESTAMP(3)
          AND u.status = 'active'", [hash_token($m[1])])->fetch();
    if (!$f) {
        throw new ErrorApi(401, 'unauthorized');
    }
    sql($pdo, 'UPDATE chat_devices SET last_seen_at = CURRENT_TIMESTAMP(3) WHERE id = ?', [$f['device_id']]);
    return $f;
}

/** Cierra un dispositivo y olvida su token push. */
function revocar_dispositivo(PDO $pdo, int $id): void
{
    sql($pdo, 'UPDATE chat_devices SET revoked_at = CURRENT_TIMESTAMP(3) WHERE id = ? AND revoked_at IS NULL', [$id]);
    sql($pdo, 'DELETE FROM chat_push_endpoints WHERE device_id = ?', [$id]);
}

/** POST /v1/auth/logout */
function cerrar_sesion(PDO $pdo, array $cfg): void
{
    $yo = autenticar($pdo);
    revocar_dispositivo($pdo, (int)$yo['device_id']);
    evento($pdo, 'logout', (int)$yo['id'], (int)$yo['device_id'], huella_ip($cfg));
    responder(204);
}

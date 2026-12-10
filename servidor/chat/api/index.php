<?php
// Punto de entrada del API de NEXLIA Chat. Esta carpeta es la única que debe ser pública.
declare(strict_types=1);

require dirname(__DIR__) . '/src/base.php';
require dirname(__DIR__) . '/src/sms.php';
require dirname(__DIR__) . '/src/auth.php';
require dirname(__DIR__) . '/src/cuenta.php';
require dirname(__DIR__) . '/src/mensajeria.php';

ini_set('display_errors', '0');

try {
    $cfg = cargar_config();

    $https = (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off')
        || ($cfg['proxy_confiable'] && ($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '') === 'https');
    // Sin HTTPS no se atiende. La excepción es solo para las pruebas automáticas.
    if (!$https && getenv('NEXLIA_CHAT_PRUEBAS') !== '1') {
        throw new ErrorApi(403, 'https_required');
    }
    if ($https) {
        header('Strict-Transport-Security: max-age=31536000');
    }

    // Admite instalaciones en subcarpetas: la ruta empieza en /v1/.
    $ruta = (string)parse_url((string)($_SERVER['REQUEST_URI'] ?? ''), PHP_URL_PATH);
    $desde = strpos($ruta, '/v1/');
    $ruta = $desde === false ? '' : substr($ruta, $desde);
    $metodo = (string)($_SERVER['REQUEST_METHOD'] ?? 'GET');

    $pdo = conectar($cfg);
    $id = '([0-9A-HJKMNP-TV-Z]{26})';
    if ($metodo === 'DELETE' && preg_match("#^/v1/devices/$id$#D", $ruta, $m)) {
        cerrar_dispositivo($pdo, $cfg, $m[1]);
    } elseif (($metodo === 'GET' || $metodo === 'POST') && preg_match("#^/v1/conversations/$id/messages$#D", $ruta, $m)) {
        $metodo === 'GET' ? listar_mensajes($pdo, $m[1]) : enviar_mensaje($pdo, $m[1]);
    } elseif ($metodo === 'POST' && preg_match("#^/v1/conversations/$id/receipts$#D", $ruta, $m)) {
        marcar_recibo($pdo, $m[1]);
    } elseif (($metodo === 'PUT' || $metodo === 'DELETE') && preg_match("#^/v1/blocks/$id$#D", $ruta, $m)) {
        cambiar_bloqueo($pdo, $m[1], $metodo === 'PUT');
    } else {
        match ("$metodo $ruta") {
            'POST /v1/auth/otp/request' => pedir_codigo($pdo, $cfg),
            'POST /v1/auth/otp/verify' => verificar_codigo($pdo, $cfg),
            'POST /v1/auth/refresh' => renovar($pdo, $cfg),
            'POST /v1/auth/logout' => cerrar_sesion($pdo, $cfg),
            'GET /v1/me' => ver_perfil($pdo),
            'PATCH /v1/me' => cambiar_nombre($pdo),
            'DELETE /v1/me' => borrar_cuenta($pdo, $cfg),
            'POST /v1/me/phone' => cambiar_telefono($pdo, $cfg),
            'GET /v1/devices' => listar_dispositivos($pdo),
            'GET /v1/conversations' => listar_conversaciones($pdo),
            'POST /v1/conversations' => abrir_conversacion($pdo),
            'GET /v1/sync' => sincronizar($pdo),
            default => throw new ErrorApi(404, 'not_found'),
        };
    }
} catch (ErrorApi $e) {
    if ($e->reintentarEn > 0) {
        header("Retry-After: {$e->reintentarEn}");
    }
    responder($e->estado, ['error' => $e->codigo]);
} catch (Throwable $e) {
    error_log('nexlia-chat: ' . get_class($e) . ' en ' . basename($e->getFile()) . ':' . $e->getLine() . (getenv('NEXLIA_CHAT_PRUEBAS') === '1' ? ' ' . $e->getMessage() : ''));
    responder(500, ['error' => 'internal']);
}

<?php
// Base de datos de spam en linea para el marcador. Requiere PHP 8.0+ y MySQL 5.7+/MariaDB 10.3+.
// Instalacion: ver LEEME.md (config.example.php, migrar.php). No guardes secretos en este archivo.

declare(strict_types=1);

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');

function salir(array $data, int $code = 200, array $cabeceras = []): void {
    http_response_code($code);
    foreach ($cabeceras as $c) header($c);
    echo json_encode($data, JSON_UNESCAPED_UNICODE);
    exit;
}

function cargar_config(): array {
    $candidatos = [];
    $env = getenv('NEXLIA_SPAM_CONFIG');
    if (is_string($env) && $env !== '') $candidatos[] = $env;
    $candidatos[] = dirname(__DIR__) . '/nexlia_spam_config.php';
    $candidatos[] = __DIR__ . '/config.php';
    foreach ($candidatos as $ruta) {
        if (is_file($ruta)) {
            $c = require $ruta;
            if (is_array($c)) return $c + config_por_defecto();
        }
    }
    salir(['ok' => false, 'error' => 'servidor sin configurar'], 500);
}

function config_por_defecto(): array {
    return [
        'db_host' => 'localhost', 'db_name' => '', 'db_user' => '', 'db_pass' => '', 'api_clave' => '',
        'clave_en_url' => true, 'proxy_confiable' => false,
        'limite_consultas_por_minuto' => 120, 'limite_reportes_por_hora' => 30,
        'limite_reportes_por_dia_dispositivo' => 20, 'limite_apelaciones_por_hora' => 5,
        'caducidad_dias' => 180,
    ];
}

/** Clave recibida: cabecera X-Api-Key, Authorization: Bearer, cuerpo del POST o (si se permite) la URL. */
function clave_recibida(array $cfg): string {
    $h = $_SERVER['HTTP_X_API_KEY'] ?? '';
    if ($h !== '') return (string)$h;
    $a = $_SERVER['HTTP_AUTHORIZATION'] ?? '';
    if (stripos($a, 'Bearer ') === 0) return trim(substr($a, 7));
    if (isset($_POST['clave'])) return (string)$_POST['clave'];
    if ($cfg['clave_en_url'] && isset($_GET['clave'])) return (string)$_GET['clave'];
    return '';
}

/** Huella de la IP (no se guarda la IP en claro). */
function huella_ip(array $cfg): string {
    $ip = (string)($_SERVER['REMOTE_ADDR'] ?? '');
    if ($cfg['proxy_confiable'] && !empty($_SERVER['HTTP_X_FORWARDED_FOR'])) {
        $ip = trim(explode(',', (string)$_SERVER['HTTP_X_FORWARDED_FOR'])[0]);
    }
    return hash('sha256', $ip . '|' . $cfg['api_clave']);
}

/** Cuenta una operacion en la ventana actual; responde 429 si se supera el maximo. */
function limitar(PDO $pdo, string $ambito, string $sujeto, int $segundos, int $maximo): void {
    $ahora = time();
    $ventana = intdiv($ahora, $segundos);
    $expira = ($ventana + 1) * $segundos;
    $pdo->prepare(
        'INSERT INTO spam_limites (ambito, sujeto, ventana, cuenta, expira) VALUES (?, ?, ?, 1, ?)
         ON DUPLICATE KEY UPDATE cuenta = cuenta + 1'
    )->execute([$ambito, $sujeto, $ventana, $expira]);
    $st = $pdo->prepare('SELECT cuenta FROM spam_limites WHERE ambito = ? AND sujeto = ? AND ventana = ?');
    $st->execute([$ambito, $sujeto, $ventana]);
    if ((int)$st->fetchColumn() > $maximo) {
        $espera = max(1, $expira - $ahora);
        salir(['ok' => false, 'error' => 'demasiadas solicitudes'], 429, ['Retry-After: ' . $espera]);
    }
}

$cfg = cargar_config();

if ($cfg['api_clave'] === '' || !hash_equals((string)$cfg['api_clave'], clave_recibida($cfg))) {
    salir(['ok' => false, 'error' => 'clave incorrecta'], 403);
}

try {
    $pdo = new PDO(
        'mysql:host=' . $cfg['db_host'] . (!empty($cfg['db_port']) ? ';port=' . (int)$cfg['db_port'] : '') . ';dbname=' . $cfg['db_name'] . ';charset=utf8mb4',
        (string)$cfg['db_user'], (string)$cfg['db_pass'],
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC]
    );
} catch (Throwable $e) {
    salir(['ok' => false, 'error' => 'sin conexion a la base de datos'], 500);
}

$in = array_merge($_GET, $_POST);
$metodo = $_SERVER['REQUEST_METHOD'] ?? 'GET';
$accion = (string)($in['accion'] ?? '');
$numero = preg_replace('/\D+/', '', (string)($in['numero'] ?? ''));
$ip = huella_ip($cfg);
$caduca = date('Y-m-d H:i:s', time() - (int)$cfg['caducidad_dias'] * 86400);

try {
    // Limpieza ocasional de contadores vencidos.
    if (random_int(1, 100) === 1) {
        $pdo->prepare('DELETE FROM spam_limites WHERE expira < ?')->execute([time()]);
    }

    switch ($accion) {
        case 'estado':
            limitar($pdo, 'consulta', $ip, 60, (int)$cfg['limite_consultas_por_minuto']);
            $n = (int)$pdo->query('SELECT COUNT(*) FROM spam_numeros')->fetchColumn();
            salir(['ok' => true, 'numeros' => $n]);

        case 'consultar':
            if ($numero === '') salir(['ok' => false, 'error' => 'falta numero'], 400);
            limitar($pdo, 'consulta', $ip, 60, (int)$cfg['limite_consultas_por_minuto']);
            $st = $pdo->prepare('SELECT reportes, etiqueta, confirmado, ultimo_reporte FROM spam_numeros WHERE numero = ?');
            $st->execute([$numero]);
            $row = $st->fetch();
            $vigente = $row && ((int)$row['confirmado'] === 1
                || ($row['ultimo_reporte'] !== null && $row['ultimo_reporte'] >= $caduca));
            salir([
                'ok' => true,
                'reportes' => $vigente ? (int)$row['reportes'] : 0,
                'etiqueta' => $vigente ? (string)$row['etiqueta'] : '',
            ]);

        case 'reportar':
            if ($metodo !== 'POST') salir(['ok' => false, 'error' => 'usa POST'], 405, ['Allow: POST']);
            $dispositivo = substr((string)($in['dispositivo'] ?? ''), 0, 64);
            $etiqueta = mb_substr(trim((string)($in['etiqueta'] ?? '')), 0, 60);
            if (strlen($numero) < 6 || strlen($numero) > 15 || $dispositivo === '') {
                salir(['ok' => false, 'error' => 'datos incompletos'], 400);
            }
            limitar($pdo, 'rep_ip', $ip, 3600, (int)$cfg['limite_reportes_por_hora']);
            limitar($pdo, 'rep_disp', hash('sha256', $dispositivo), 86400, (int)$cfg['limite_reportes_por_dia_dispositivo']);

            $pdo->beginTransaction();
            // Un reporte caducado de este mismo telefono se renueva en lugar de bloquear el nuevo.
            $pdo->prepare('DELETE FROM spam_reportes WHERE numero = ? AND dispositivo = ? AND fecha < ?')
                ->execute([$numero, $dispositivo, $caduca]);
            // Cada telefono cuenta una sola vez por numero.
            $st = $pdo->prepare('INSERT IGNORE INTO spam_reportes (numero, dispositivo, etiqueta, ip_huella) VALUES (?, ?, ?, ?)');
            $st->execute([$numero, $dispositivo, $etiqueta, $ip]);
            if ($st->rowCount() > 0) {
                // Sin VALUES(): compatible con MySQL 8 y MariaDB.
                $pdo->prepare('INSERT IGNORE INTO spam_numeros (numero, reportes, etiqueta, confirmado, ultimo_reporte)
                               VALUES (?, 0, "", 0, NULL)')->execute([$numero]);
                $pdo->prepare(
                    'UPDATE spam_numeros SET
                        reportes = IF(confirmado = 0 AND (ultimo_reporte IS NULL OR ultimo_reporte < ?), 1, reportes + 1),
                        etiqueta = IF(? <> "", ?, etiqueta),
                        ultimo_reporte = NOW()
                     WHERE numero = ?'
                )->execute([$caduca, $etiqueta, $etiqueta, $numero]);
            }
            $pdo->commit();
            salir(['ok' => true]);

        case 'apelar':
            if ($metodo !== 'POST') salir(['ok' => false, 'error' => 'usa POST'], 405, ['Allow: POST']);
            $dispositivo = substr((string)($in['dispositivo'] ?? ''), 0, 64);
            $motivo = mb_substr(trim((string)($in['motivo'] ?? '')), 0, 300);
            if (strlen($numero) < 6 || strlen($numero) > 15 || $dispositivo === '') {
                salir(['ok' => false, 'error' => 'datos incompletos'], 400);
            }
            limitar($pdo, 'apelar_ip', $ip, 3600, (int)$cfg['limite_apelaciones_por_hora']);
            // Solo se guarda para revision manual: nunca quita un numero automaticamente.
            $pdo->prepare('INSERT IGNORE INTO spam_apelaciones (numero, dispositivo, motivo, ip_huella) VALUES (?, ?, ?, ?)')
                ->execute([$numero, $dispositivo, $motivo, $ip]);
            salir(['ok' => true, 'estado' => 'pendiente de revision']);

        default:
            salir(['ok' => false, 'error' => 'accion desconocida'], 400);
    }
} catch (Throwable $e) {
    if (isset($pdo) && $pdo->inTransaction()) $pdo->rollBack();
    error_log('spam_api: ' . get_class($e) . ': ' . $e->getMessage());
    salir(['ok' => false, 'error' => 'error interno'], 500);
}

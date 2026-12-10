<?php
// Utilidades comunes: configuración, base de datos, respuestas, validación y límites de frecuencia.
declare(strict_types=1);

/** Error que se devuelve al cliente como {"error": código}. */
final class ErrorApi extends Exception
{
    public function __construct(public int $estado, public string $codigo, public int $reintentarEn = 0)
    {
        parent::__construct($codigo);
    }
}

function cargar_config(): array
{
    $ruta = getenv('NEXLIA_CHAT_CONFIG') ?: dirname(__DIR__) . '/config.php';
    if (!is_file($ruta)) {
        throw new RuntimeException('Falta el archivo de configuración del chat');
    }
    $cfg = (require $ruta) + ['db_port' => 3306, 'sms' => 'ninguno', 'proxy_confiable' => false];
    foreach (['otp_pepper', 'ip_pepper'] as $k) {
        if (strlen((string)($cfg[$k] ?? '')) < 32) {
            throw new RuntimeException("El secreto $k debe tener 32 caracteres o más");
        }
    }
    return $cfg;
}

function conectar(array $cfg): PDO
{
    $pdo = new PDO(
        "mysql:host={$cfg['db_host']};port={$cfg['db_port']};dbname={$cfg['db_name']};charset=utf8mb4",
        $cfg['db_user'],
        $cfg['db_pass'],
        [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
            PDO::ATTR_EMULATE_PREPARES => false,
        ]
    );
    $pdo->exec("SET time_zone = '+00:00'");
    return $pdo;
}

/** Ejecuta una sentencia preparada. */
function sql(PDO $pdo, string $consulta, array $params = []): PDOStatement
{
    $st = $pdo->prepare($consulta);
    $st->execute($params);
    return $st;
}

/** Ejecuta $f dentro de una transacción. */
function transaccion(PDO $pdo, callable $f): mixed
{
    $pdo->beginTransaction();
    try {
        $r = $f();
        $pdo->commit();
        return $r;
    } catch (Throwable $e) {
        if ($pdo->inTransaction()) {
            $pdo->rollBack();
        }
        throw $e;
    }
}

function responder(int $estado, ?array $cuerpo = null): void
{
    http_response_code($estado);
    header('Cache-Control: no-store');
    header('X-Content-Type-Options: nosniff');
    if ($cuerpo !== null) {
        header('Content-Type: application/json; charset=utf-8');
        echo json_encode($cuerpo, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    }
}

/** Cuerpo JSON de la petición (máximo 64 KB: cabe un mensaje de 4000 emojis escapados). */
function cuerpo_json(): array
{
    $crudo = (string)file_get_contents('php://input', false, null, 0, 65537);
    if (strlen($crudo) > 65536) {
        throw new ErrorApi(400, 'body_too_large');
    }
    $d = json_decode($crudo, true);
    if (!is_array($d)) {
        throw new ErrorApi(400, 'invalid_json');
    }
    return $d;
}

/** Texto que cumple $patron, o error 400 con $codigo. */
function exigir(mixed $v, string $patron, string $codigo): string
{
    if (!is_string($v) || preg_match($patron, $v) !== 1) {
        throw new ErrorApi(400, $codigo);
    }
    return $v;
}

const PATRON_TELEFONO = '/^\+[1-9][0-9]{7,14}$/D';
const PATRON_ID = '/^[0-9A-HJKMNP-TV-Z]{26}$/D';
const PATRON_TOKEN = '/^[A-Za-z0-9_-]{43}$/D';
const PATRON_CODIGO = '/^[0-9]{6}$/D';

/** Identificador público opaco (ULID). */
function ulid(): string
{
    $letras = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
    $ms = (int)(microtime(true) * 1000);
    $tiempo = '';
    for ($i = 0; $i < 10; $i++) {
        $tiempo = $letras[$ms % 32] . $tiempo;
        $ms = intdiv($ms, 32);
    }
    $azar = '';
    for ($i = 0; $i < 16; $i++) {
        $azar .= $letras[random_int(0, 31)];
    }
    return $tiempo . $azar;
}

/** Token de 256 bits en base64url (43 caracteres). */
function token_nuevo(): string
{
    return rtrim(strtr(base64_encode(random_bytes(32)), '+/', '-_'), '=');
}

function hash_token(string $token): string
{
    return hash('sha256', $token, true);
}

/** Huella de la IP: no se guarda la IP en claro. */
function huella_ip(array $cfg): string
{
    $ip = (string)($_SERVER['REMOTE_ADDR'] ?? '');
    if ($cfg['proxy_confiable'] && !empty($_SERVER['HTTP_X_FORWARDED_FOR'])) {
        // El último valor lo añade el proxy propio; los anteriores los puede inventar el cliente.
        $partes = explode(',', (string)$_SERVER['HTTP_X_FORWARDED_FOR']);
        $ip = trim(end($partes));
    }
    return hash_hmac('sha256', $ip, $cfg['ip_pepper'], true);
}

/** Cuenta un uso en la ventana actual y lanza 429 si pasa de $maximo. Devuelve los usos que quedan. */
function limitar(PDO $pdo, string $cubo, int $maximo, int $segundos): int
{
    $ahora = time();
    $inicio = gmdate('Y-m-d H:i:s', $ahora - $ahora % $segundos);
    sql($pdo, 'INSERT INTO chat_rate_limits (bucket, window_start, hits) VALUES (?, ?, 1)
               ON DUPLICATE KEY UPDATE hits = hits + 1', [$cubo, $inicio]);
    $usos = (int)sql($pdo, 'SELECT hits FROM chat_rate_limits WHERE bucket = ? AND window_start = ?', [$cubo, $inicio])
        ->fetchColumn();
    if ($usos > $maximo) {
        throw new ErrorApi(429, 'rate_limited', $segundos - $ahora % $segundos);
    }
    return $maximo - $usos;
}

function evento(PDO $pdo, string $tipo, ?int $usuario, ?int $dispositivo, string $ipHash): void
{
    sql($pdo, 'INSERT INTO chat_security_events (user_id, device_id, kind, ip_hash) VALUES (?, ?, ?, ?)',
        [$usuario, $dispositivo, $tipo, $ipHash]);
}

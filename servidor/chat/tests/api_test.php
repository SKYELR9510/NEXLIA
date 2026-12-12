<?php
// Pruebas del API de NEXLIA Chat contra una base de datos real (MySQL o MariaDB) y el servidor
// integrado de PHP. Uso:  php servidor/chat/tests/api_test.php
// Variables: TEST_DB_HOST (127.0.0.1) TEST_DB_PORT (3306) TEST_DB_USER (root) TEST_DB_PASS ('')
//            TEST_DB_NAME (nexlia_chat_test: se BORRA y se vuelve a crear) TEST_HTTP_PORT (8098)
declare(strict_types=1);

$raiz = dirname(__DIR__);
$host = getenv('TEST_DB_HOST') ?: '127.0.0.1';
$port = (int)(getenv('TEST_DB_PORT') ?: 3306);
$user = getenv('TEST_DB_USER') ?: 'root';
$pass = getenv('TEST_DB_PASS') ?: '';
$db = getenv('TEST_DB_NAME') ?: 'nexlia_chat_test';
$puerto = (int)(getenv('TEST_HTTP_PORT') ?: 8098);

$fallos = 0;
$total = 0;
function ok(bool $cond, string $nombre, mixed $detalle = null): void
{
    global $fallos, $total;
    $total++;
    if ($cond) {
        echo "PASS | $nombre\n";
        return;
    }
    $fallos++;
    echo "FAIL | $nombre" . ($detalle !== null ? '  (' . json_encode($detalle) . ')' : '') . "\n";
}

$srv = new PDO("mysql:host=$host;port=$port", $user, $pass, [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);
$srv->exec("DROP DATABASE IF EXISTS `$db`");
$srv->exec("CREATE DATABASE `$db` CHARACTER SET utf8mb4");
$pdo = new PDO("mysql:host=$host;port=$port;dbname=$db;charset=utf8mb4", $user, $pass,
    [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC]);

$tmp = sys_get_temp_dir();
$cfgFile = "$tmp/nexlia_chat_test_" . getmypid() . '.php';
$smsFile = "$tmp/nexlia_chat_test_" . getmypid() . '.sms';
function escribir_config(array $extra = []): void
{
    global $cfgFile, $smsFile, $host, $port, $user, $pass, $db;
    $c = $extra + ['db_host' => $host, 'db_port' => $port, 'db_user' => $user, 'db_pass' => $pass, 'db_name' => $db,
        'otp_pepper' => str_repeat('o', 40), 'ip_pepper' => str_repeat('i', 40), 'sms' => 'archivo', 'sms_archivo' => $smsFile];
    file_put_contents($cfgFile, '<?php return ' . var_export($c, true) . ';');
    clearstatcache();
}
escribir_config();
putenv("NEXLIA_CHAT_CONFIG=$cfgFile");
putenv('NEXLIA_CHAT_PRUEBAS=1');

// --- migraciones ---
$migrar = escapeshellarg(PHP_BINARY) . ' ' . escapeshellarg("$raiz/migrar.php") . ' 2>&1';
$m1 = (string)shell_exec($migrar);
ok(str_contains($m1, '001_chat_base') && str_contains($m1, '004_eventos') && str_contains($m1, 'Listo.'), 'migrar.php aplica 001 a 004', $m1);
ok(str_contains((string)shell_exec($migrar), 'Nada que aplicar'), 'migrar.php es idempotente');
$pdo->exec((string)preg_replace('/^\s*--.*$/m', '', 'DROP TABLE chat_refresh_used'));
$pdo->exec('ALTER TABLE chat_devices DROP KEY uq_chat_devices_public, DROP COLUMN public_id');
$pdo->exec("DELETE FROM chat_migraciones WHERE nombre = '003_sesiones.up.sql'");
ok(str_contains((string)shell_exec($migrar), '003_sesiones'), 'la 003 se puede volver a subir tras bajarla');

// --- servidor ---
$proc = proc_open([PHP_BINARY, '-d', 'opcache.enable=0', '-S', "127.0.0.1:$puerto", "$raiz/api/index.php"],
    [1 => ['file', "$tmp/nexlia_chat_server.log", 'w'], 2 => ['file', "$tmp/nexlia_chat_server.log", 'a']], $pipes);
register_shutdown_function(function () use ($proc, $cfgFile, $smsFile): void {
    proc_terminate($proc);
    @unlink($cfgFile);
    @unlink($smsFile);
});
for ($i = 0; $i < 50 && !@fsockopen('127.0.0.1', $puerto); $i++) {
    usleep(100000);
}

/** @return array{0:int,1:array,2:string} estado, cuerpo y cabeceras */
function api(string $metodo, string $ruta, ?array $cuerpo = null, ?string $token = null, string $extra = ''): array
{
    global $puerto;
    $cab = "Content-Type: application/json\r\n" . ($token ? "Authorization: Bearer $token\r\n" : '');
    $cab .= $extra !== '' ? "$extra\r\n" : '';
    $ctx = stream_context_create(['http' => [
        'method' => $metodo, 'header' => $cab, 'ignore_errors' => true, 'timeout' => 10,
        'content' => $cuerpo === null ? '' : json_encode($cuerpo),
    ]]);
    $r = file_get_contents("http://127.0.0.1:$puerto$ruta", false, $ctx);
    preg_match('#\s(\d{3})\s#', $http_response_header[0], $m);
    return [(int)$m[1], json_decode((string)$r, true) ?? [], implode("\n", $http_response_header)];
}

function ultimo_codigo(string $telefono): string
{
    global $smsFile;
    $codigo = '';
    foreach (file($smsFile, FILE_IGNORE_NEW_LINES) ?: [] as $l) {
        [$t, $c] = explode(' ', $l);
        if ($t === $telefono) {
            $codigo = $c;
        }
    }
    return $codigo;
}

function sin_limites(): void
{
    global $pdo;
    $pdo->exec('DELETE FROM chat_rate_limits');
}

function entrar(string $telefono, string $equipo = 'Teléfono de prueba'): array
{
    sin_limites();
    [, $r] = api('POST', '/v1/auth/otp/request', ['phone' => $telefono, 'purpose' => 'login']);
    return api('POST', '/v1/auth/otp/verify', [
        'challengeId' => $r['challengeId'] ?? '', 'code' => ultimo_codigo($telefono),
        'device' => ['label' => $equipo, 'platform' => 'android', 'appVersion' => '1.0.0'],
    ]);
}

function otro_codigo(string $c): string
{
    return str_pad((string)(((int)$c + 1) % 1000000), 6, '0', STR_PAD_LEFT);
}

const A = '+51987654321';
const B = '+51912345678';

// --- pedir código ---
[$s, $r] = api('POST', '/v1/auth/otp/request', ['phone' => '987654321', 'purpose' => 'login']);
ok($s === 400 && $r['error'] === 'invalid_phone', 'rechaza un teléfono sin formato internacional', [$s, $r]);
[$s, $r] = api('POST', '/v1/auth/otp/request', ['phone' => A, 'purpose' => 'otro']);
ok($s === 400, 'rechaza un propósito desconocido', [$s, $r]);
[$s, $r] = api('POST', '/v1/auth/otp/request', ['phone' => A, 'purpose' => 'login']);
ok($s === 202 && preg_match('/^[0-9A-Z]{26}$/', $r['challengeId'] ?? '') === 1 && $r['expiresIn'] === 300, 'pide un código: 202', [$s, $r]);
$reto = $r['challengeId'];
$codigo = ultimo_codigo(A);
$fila = $pdo->query('SELECT * FROM chat_otp_challenges')->fetch();
ok(strlen($codigo) === 6 && !str_contains($fila['code_hash'], $codigo), 'el código no se guarda en claro');

// --- verificar ---
$equipo = ['label' => 'Pixel', 'platform' => 'android', 'appVersion' => '1.0.0'];
[$s, $r] = api('POST', '/v1/auth/otp/verify', ['challengeId' => $reto, 'code' => otro_codigo($codigo), 'device' => $equipo]);
ok($s === 401 && $r['error'] === 'invalid_code', 'un código incorrecto da 401', [$s, $r]);
ok((int)$pdo->query('SELECT attempts FROM chat_otp_challenges')->fetchColumn() === 1, 'el intento fallido queda contado');
[$s, $sa] = api('POST', '/v1/auth/otp/verify', ['challengeId' => $reto, 'code' => $codigo, 'device' => $equipo]);
ok($s === 200 && $sa['user']['isNew'] === true && $sa['user']['phone'] === A && strlen($sa['accessToken']) === 43
    && strlen($sa['refreshToken']) === 43 && $sa['expiresIn'] === 3600, 'el código correcto crea la cuenta y abre sesión', [$s, $sa]);
[$s] = api('POST', '/v1/auth/otp/verify', ['challengeId' => $reto, 'code' => $codigo, 'device' => $equipo]);
ok($s === 401, 'un código no se puede usar dos veces', $s);
$d = $pdo->query('SELECT token_hash, refresh_hash FROM chat_devices')->fetch();
ok($d['token_hash'] === hash('sha256', $sa['accessToken'], true) && $d['refresh_hash'] === hash('sha256', $sa['refreshToken'], true),
    'de los tokens solo se guarda el hash');

// Cinco fallos agotan el reto, incluso si luego llega el código correcto.
sin_limites();
[, $r] = api('POST', '/v1/auth/otp/request', ['phone' => B, 'purpose' => 'login']);
$c = ultimo_codigo(B);
for ($i = 0; $i < 5; $i++) {
    api('POST', '/v1/auth/otp/verify', ['challengeId' => $r['challengeId'], 'code' => otro_codigo($c), 'device' => $equipo]);
}
[$s] = api('POST', '/v1/auth/otp/verify', ['challengeId' => $r['challengeId'], 'code' => $c, 'device' => $equipo]);
ok($s === 401, 'tras 5 intentos el reto queda agotado', $s);
$pdo->exec('DELETE FROM chat_otp_challenges');

sin_limites();
[, $r] = api('POST', '/v1/auth/otp/request', ['phone' => B, 'purpose' => 'login']);
$pdo->exec('UPDATE chat_otp_challenges SET expires_at = CURRENT_TIMESTAMP(3) - INTERVAL 1 DAY');
$pdo->exec("SET time_zone = '+00:00'");
$pdo->exec('UPDATE chat_otp_challenges SET expires_at = CURRENT_TIMESTAMP(3) - INTERVAL 1 MINUTE');
[$s] = api('POST', '/v1/auth/otp/verify', ['challengeId' => $r['challengeId'], 'code' => ultimo_codigo(B), 'device' => $equipo]);
ok($s === 401, 'un código caducado no sirve', $s);

// --- límites ---
sin_limites();
$pdo->exec('DELETE FROM chat_otp_challenges');
$estados = [];
for ($i = 0; $i < 4; $i++) {
    [$s, , $cab] = api('POST', '/v1/auth/otp/request', ['phone' => '+51900000001', 'purpose' => 'login']);
    $estados[] = $s;
}
ok($estados === [202, 202, 202, 429] && stripos($cab, 'Retry-After:') !== false, 'máximo 3 códigos por número cada 15 min', $estados);
sin_limites();
$estados = [];
for ($i = 0; $i < 11; $i++) {
    [$estados[]] = api('POST', '/v1/auth/otp/request', ['phone' => '+5190000010' . str_pad((string)$i, 2, '0', STR_PAD_LEFT), 'purpose' => 'login']);
}
ok($estados[9] === 202 && $estados[10] === 429, 'máximo 10 códigos por IP cada hora', $estados);
sin_limites();
$pdo->exec('DELETE FROM chat_otp_challenges');
for ($i = 0; $i < 3; $i++) {
    api('POST', '/v1/auth/otp/request', ['phone' => '+51900000002', 'purpose' => 'login']);
}
$pdo->exec('UPDATE chat_otp_challenges SET attempts = max_attempts');
sin_limites();
[$s] = api('POST', '/v1/auth/otp/request', ['phone' => '+51900000002', 'purpose' => 'login']);
ok($s === 429, 'tres retos agotados bloquean el número una hora', $s);
$pdo->exec('DELETE FROM chat_otp_challenges');

// --- perfil ---
$ta = $sa['accessToken'];
[$s, $r] = api('GET', '/v1/me', null, $ta);
ok($s === 200 && $r['phone'] === A && $r['isNew'] === false, 'GET /v1/me', [$s, $r]);
[$s] = api('GET', '/v1/me');
ok($s === 401, 'sin token: 401', $s);
[$s] = api('GET', '/v1/me', null, str_repeat('x', 43));
ok($s === 401, 'token inventado: 401', $s);
[$s, $r] = api('PATCH', '/v1/me', ['displayName' => '  José Ñandú  '], $ta);
ok($s === 200 && $r['displayName'] === 'José Ñandú', 'cambia el nombre y recorta espacios', [$s, $r]);
[$s1] = api('PATCH', '/v1/me', ['displayName' => '   '], $ta);
[$s2] = api('PATCH', '/v1/me', ['displayName' => str_repeat('a', 41)], $ta);
[$s3] = api('PATCH', '/v1/me', ['displayName' => "a\nb"], $ta);
ok([$s1, $s2, $s3] === [400, 400, 400], 'rechaza nombres vacíos, largos o con caracteres de control', [$s1, $s2, $s3]);

// --- renovación y reutilización ---
[$s, $n] = api('POST', '/v1/auth/refresh', ['refreshToken' => $sa['refreshToken']]);
ok($s === 200 && $n['refreshToken'] !== $sa['refreshToken'] && $n['accessToken'] !== $ta, 'renovar entrega tokens nuevos', [$s, $n]);
[$s] = api('GET', '/v1/me', null, $ta);
ok($s === 401, 'el token de acceso anterior deja de valer', $s);
[$s] = api('GET', '/v1/me', null, $n['accessToken']);
ok($s === 200, 'el token de acceso nuevo vale', $s);
[$s] = api('POST', '/v1/auth/refresh', ['refreshToken' => $sa['refreshToken']]);
ok($s === 401, 'reutilizar un token de renovación: 401', $s);
[$s1] = api('GET', '/v1/me', null, $n['accessToken']);
[$s2] = api('POST', '/v1/auth/refresh', ['refreshToken' => $n['refreshToken']]);
ok($s1 === 401 && $s2 === 401, 'la reutilización revoca toda la sesión (posible robo)', [$s1, $s2]);
ok((int)$pdo->query("SELECT COUNT(*) FROM chat_security_events WHERE kind = 'refresh_reuse'")->fetchColumn() === 1,
    'queda registrado el evento de reutilización');

// --- dispositivos ---
[, $uno] = entrar(A, 'Uno');
[, $dos] = entrar(A, 'Dos');
ok($uno['user']['isNew'] === false && $uno['user']['id'] === $sa['user']['id'], 'volver a entrar usa la misma cuenta');
[$s, $r] = api('GET', '/v1/devices', null, $uno['accessToken']);
$etiquetas = array_column($r['devices'] ?? [], 'current', 'label');
ok($s === 200 && $etiquetas === ['Uno' => true, 'Dos' => false], 'lista las sesiones y marca la actual', $r);
$idDos = array_column($r['devices'], 'id', 'label')['Dos'];
[, $ajeno] = entrar(B, 'Ajeno');
[$s] = api('DELETE', "/v1/devices/$idDos", null, $ajeno['accessToken']);
ok($s === 404, 'no se puede cerrar el dispositivo de otra persona', $s);
[$s] = api('DELETE', "/v1/devices/$idDos", null, $uno['accessToken']);
[$s2] = api('GET', '/v1/me', null, $dos['accessToken']);
ok($s === 204 && $s2 === 401, 'cierra otra sesión propia', [$s, $s2]);
[$s] = api('POST', '/v1/auth/logout', null, $uno['accessToken']);
[$s2] = api('POST', '/v1/auth/refresh', ['refreshToken' => $uno['refreshToken']]);
ok($s === 204 && $s2 === 401, 'cerrar sesión invalida también la renovación', [$s, $s2]);

// --- cambio de número ---
[, $uno] = entrar(A, 'Uno');
[, $dos] = entrar(A, 'Dos');
sin_limites();
[, $r] = api('POST', '/v1/auth/otp/request', ['phone' => B, 'purpose' => 'change_phone']);
[$s] = api('POST', '/v1/me/phone', ['challengeId' => $r['challengeId'], 'code' => ultimo_codigo(B)], $uno['accessToken']);
ok($s === 409, 'no se puede tomar el número de otra cuenta', $s);
[, $r] = api('POST', '/v1/auth/otp/request', ['phone' => '+51955555555', 'purpose' => 'login']);
[$s] = api('POST', '/v1/me/phone', ['challengeId' => $r['challengeId'], 'code' => ultimo_codigo('+51955555555')], $uno['accessToken']);
ok($s === 401, 'un código de inicio de sesión no sirve para cambiar de número', $s);
[, $r] = api('POST', '/v1/auth/otp/request', ['phone' => '+51944444444', 'purpose' => 'change_phone']);
[$s, $me] = api('POST', '/v1/me/phone', ['challengeId' => $r['challengeId'], 'code' => ultimo_codigo('+51944444444')], $uno['accessToken']);
[$s2] = api('GET', '/v1/me', null, $dos['accessToken']);
ok($s === 200 && $me['phone'] === '+51944444444' && $s2 === 401, 'cambia el número y cierra las demás sesiones', [$s, $me, $s2]);

// --- borrar cuenta ---
[$s] = api('DELETE', '/v1/me', null, $uno['accessToken']);
[$s2] = api('GET', '/v1/me', null, $uno['accessToken']);
$u = $pdo->query("SELECT phone_e164, display_name, status, deleted_at FROM chat_users WHERE public_id = '{$sa['user']['id']}'")->fetch();
ok($s === 204 && $s2 === 401 && $u['phone_e164'] === null && $u['display_name'] === 'Cuenta borrada' && $u['status'] === 'disabled'
    && $u['deleted_at'] !== null, 'borrar la cuenta libera el número, anonimiza y cierra sesiones', [$s, $s2, $u]);
[, $nueva] = entrar('+51944444444');
ok(($nueva['user']['isNew'] ?? false) === true && $nueva['user']['id'] !== $sa['user']['id'], 'el número liberado crea una cuenta nueva');

require __DIR__ . '/mensajeria_casos.php';

// --- rutas, limpieza y configuración ---
[$s1] = api('GET', '/v1/no-existe');
[$s2] = api('GET', '/');
ok($s1 === 404 && $s2 === 404, 'rutas desconocidas: 404', [$s1, $s2]);
$l = (string)shell_exec(escapeshellarg(PHP_BINARY) . ' ' . escapeshellarg("$raiz/limpiar.php") . ' 2>&1');
ok(str_contains($l, 'Limpieza hecha'), 'limpiar.php se ejecuta', $l);

escribir_config(['sms' => 'ninguno']);
sin_limites();
[$s, $r] = api('POST', '/v1/auth/otp/request', ['phone' => A, 'purpose' => 'login']);
ok($s === 503 && $r['error'] === 'sms_unavailable', 'sin proveedor de SMS responde 503, no finge el envío', [$s, $r]);
// --- modo de prueba sin SMS ---
escribir_config(['sms' => 'prueba', 'numeros_prueba' => ['+51933000001' => '482915', '+51933000002' => '111111', '+51933000003' => '123456']]);
sin_limites();
$antesSms = (string)@file_get_contents($smsFile);
[$s, $r] = api('POST', '/v1/auth/otp/request', ['phone' => '+51933000001', 'purpose' => 'login']);
[$s2, $r2] = api('POST', '/v1/auth/otp/verify', ['challengeId' => $r['challengeId'] ?? '', 'code' => '482915', 'device' => $equipo]);
ok($s === 202 && $s2 === 200 && $r2['user']['phone'] === '+51933000001', 'modo prueba: un número autorizado entra con su código', [$s, $s2]);
ok((string)@file_get_contents($smsFile) === $antesSms, 'modo prueba: no se envía nada');
sin_limites();
[, $r] = api('POST', '/v1/auth/otp/request', ['phone' => '+51933000001', 'purpose' => 'login']);
[$s] = api('POST', '/v1/auth/otp/verify', ['challengeId' => $r['challengeId'] ?? '', 'code' => '482916', 'device' => $equipo]);
ok($s === 401, 'modo prueba: un código equivocado no entra', $s);
[$s1] = api('POST', '/v1/auth/otp/request', ['phone' => '+51933000009', 'purpose' => 'login']);
ok($s1 === 503, 'modo prueba: un número no autorizado no puede entrar', $s1);
[$s2] = api('POST', '/v1/auth/otp/request', ['phone' => '+51933000002', 'purpose' => 'login']);
[$s3] = api('POST', '/v1/auth/otp/request', ['phone' => '+51933000003', 'purpose' => 'login']);
ok($s2 === 503 && $s3 === 503, 'modo prueba: rechaza códigos fáciles (111111, 123456)', [$s2, $s3]);

escribir_config(['otp_pepper' => 'corto']);
[$s, $r] = api('GET', '/v1/me');
ok($s === 500 && $r === ['error' => 'internal'], 'configuración insegura: 500 sin detalles', [$s, $r]);

echo "\n== $total comprobaciones, $fallos fallos\n";
exit($fallos ? 1 : 0);

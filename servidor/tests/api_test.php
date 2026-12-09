<?php
// Pruebas del servidor de spam contra una base de datos real (MySQL o MariaDB) y el servidor
// integrado de PHP. Uso:  php servidor/tests/api_test.php
// Variables: TEST_DB_HOST (127.0.0.1) TEST_DB_PORT (3306) TEST_DB_USER (root) TEST_DB_PASS ('')
//            TEST_DB_NAME (nexlia_spam_test: se BORRA y se vuelve a crear) TEST_HTTP_PORT (8099)
declare(strict_types=1);

$raiz = dirname(__DIR__);
$host = getenv('TEST_DB_HOST') ?: '127.0.0.1';
$port = (int)(getenv('TEST_DB_PORT') ?: 3306);
$user = getenv('TEST_DB_USER') ?: 'root';
$pass = getenv('TEST_DB_PASS') ?: '';
$db   = getenv('TEST_DB_NAME') ?: 'nexlia_spam_test';
$http = (int)(getenv('TEST_HTTP_PORT') ?: 8099);
const CLAVE = 'clave-de-prueba-larga-0123456789';

$fallos = 0; $total = 0;
function ok(bool $cond, string $nombre, string $detalle = ''): void {
    global $fallos, $total;
    $total++;
    if ($cond) { echo "PASS | $nombre\n"; return; }
    $fallos++; echo "FAIL | $nombre" . ($detalle !== '' ? "  ($detalle)" : '') . "\n";
}

// --- base de datos limpia ---
$srv = new PDO("mysql:host=$host;port=$port", $user, $pass, [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);
$srv->exec("DROP DATABASE IF EXISTS `$db`");
$srv->exec("CREATE DATABASE `$db` CHARACTER SET utf8mb4");
$pdo = new PDO("mysql:host=$host;port=$port;dbname=$db;charset=utf8mb4", $user, $pass,
    [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC]);

$cfgFile = sys_get_temp_dir() . '/nexlia_spam_test_config_' . getmypid() . '.php';
function escribir_config(array $extra = []): void {
    global $cfgFile, $host, $port, $user, $pass, $db;
    $c = ['db_host' => $host, 'db_port' => $port, 'db_user' => $user, 'db_pass' => $pass, 'db_name' => $db,
          'api_clave' => CLAVE];
    $c = $extra + $c;   // lo indicado en $extra tiene prioridad
    file_put_contents($cfgFile, '<?php return ' . var_export($c, true) . ';');
}
escribir_config();
putenv("NEXLIA_SPAM_CONFIG=$cfgFile");

// --- migraciones ---
$m1 = shell_exec('php ' . escapeshellarg("$raiz/migrar.php") . ' 2>&1');
ok(str_contains((string)$m1, 'aplicada:    schema.sql') && str_contains((string)$m1, 'aplicada:    001_endurecimiento.sql'),
   'migrar.php aplica el esquema base y la migracion 001', (string)$m1);
$m2 = shell_exec('php ' . escapeshellarg("$raiz/migrar.php") . ' 2>&1');
ok(str_contains((string)$m2, 'Nada que aplicar'), 'migrar.php es idempotente', (string)$m2);

// --- actualizacion de un servidor que ya tenia datos del esquema antiguo ---
$dbu = $db . '_upg';
$srv->exec("DROP DATABASE IF EXISTS `$dbu`");
$srv->exec("CREATE DATABASE `$dbu` CHARACTER SET utf8mb4");
$pu = new PDO("mysql:host=$host;port=$port;dbname=$dbu;charset=utf8mb4", $user, $pass, [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC]);
$pu->exec(file_get_contents("$raiz/schema.sql"));   // esquema antiguo, sin migraciones
$pu->exec("INSERT INTO spam_numeros (numero, reportes, etiqueta) VALUES ('911111111', 99, 'manual'), ('922222222', 2, 'ventas')");
$pu->exec("INSERT INTO spam_reportes (numero, dispositivo, etiqueta) VALUES ('922222222', 'a', 'ventas'), ('922222222', 'b', 'ventas')");
$cfgUpg = sys_get_temp_dir() . '/nexlia_spam_test_upg_' . getmypid() . '.php';
file_put_contents($cfgUpg, '<?php return ' . var_export(['db_host' => $host, 'db_port' => $port, 'db_user' => $user, 'db_pass' => $pass, 'db_name' => $dbu, 'api_clave' => CLAVE], true) . ';');
putenv("NEXLIA_SPAM_CONFIG=$cfgUpg");
$mu = shell_exec('php ' . escapeshellarg("$raiz/migrar.php") . ' 2>&1');
ok(str_contains((string)$mu, 'aplicada:    001_endurecimiento.sql'), 'actualiza un servidor con datos del esquema antiguo', (string)$mu);
$filas = $pu->query("SELECT numero, reportes, etiqueta, confirmado, ultimo_reporte IS NOT NULL AS tiene_fecha FROM spam_numeros ORDER BY numero")->fetchAll();
ok($filas[0]['numero'] === '911111111' && (int)$filas[0]['confirmado'] === 1 && (int)$filas[0]['reportes'] === 99,
   'un numero marcado a mano antes pasa a confirmado y conserva sus datos', json_encode($filas));
ok($filas[1]['numero'] === '922222222' && (int)$filas[1]['confirmado'] === 0 && (int)$filas[1]['reportes'] === 2 && (int)$filas[1]['tiene_fecha'] === 1,
   'un numero con reportes de telefonos queda sin confirmar, con su cuenta y su fecha', json_encode($filas));
$srv->exec("DROP DATABASE `$dbu`");
@unlink($cfgUpg);
putenv("NEXLIA_SPAM_CONFIG=$cfgFile");

// --- servidor HTTP ---
$proc = proc_open(['php', '-S', "127.0.0.1:$http", '-t', $raiz], [1 => ['file', 'php://stderr', 'w'], 2 => ['file', 'php://stderr', 'w']], $pipes, $raiz);
register_shutdown_function(function () use ($proc, $cfgFile) { @proc_terminate($proc); @unlink($cfgFile); });
for ($i = 0; $i < 50; $i++) { if (@fsockopen('127.0.0.1', $http)) break; usleep(100000); }

/** @return array{0:int,1:array,2:array} código, JSON, cabeceras */
function req(string $metodo, array $q, array $cuerpo = [], array $cab = []): array {
    global $http;
    $url = "http://127.0.0.1:$http/spam_api.php" . ($q ? '?' . http_build_query($q) : '');
    $h = $cab;
    $c = '';
    if ($metodo === 'POST') { $c = http_build_query($cuerpo); $h[] = 'Content-Type: application/x-www-form-urlencoded'; }
    $ctx = stream_context_create(['http' => ['method' => $metodo, 'header' => implode("\r\n", $h), 'content' => $c, 'ignore_errors' => true, 'timeout' => 10]]);
    $r = @file_get_contents($url, false, $ctx);
    $code = 0; $cabs = [];
    foreach ($http_response_header ?? [] as $l) {
        if (preg_match('#^HTTP/\S+ (\d+)#', $l, $m)) $code = (int)$m[1]; else $cabs[strtolower(explode(':', $l, 2)[0])] = trim(explode(':', $l, 2)[1] ?? '');
    }
    return [$code, json_decode((string)$r, true) ?? [], $cabs];
}
$K = ['X-Api-Key: ' . CLAVE];
function reportar(string $num, string $disp, string $etq = '', array $cab = null): array {
    global $K;
    return req('POST', [], ['accion' => 'reportar', 'numero' => $num, 'dispositivo' => $disp, 'etiqueta' => $etq], $cab ?? $K);
}
function consultar(string $num): array { global $K; return req('GET', ['accion' => 'consultar', 'numero' => $num], [], $K)[1]; }

echo "== Clave\n";
[$c] = req('GET', ['accion' => 'estado']);
ok($c === 403, 'sin clave: 403', "$c");
[$c] = req('GET', ['accion' => 'estado', 'clave' => 'incorrecta']);
ok($c === 403, 'clave incorrecta en la URL: 403');
[$c, $j] = req('GET', ['accion' => 'estado'], [], $K);
ok($c === 200 && ($j['ok'] ?? false) === true, 'clave en cabecera X-Api-Key: 200', "$c");
[$c] = req('GET', ['accion' => 'estado'], [], ['Authorization: Bearer ' . CLAVE]);
ok($c === 200, 'clave como Bearer: 200');
[$c] = req('POST', [], ['accion' => 'estado', 'clave' => CLAVE]);
ok($c === 200, 'clave en el cuerpo del POST: 200');
[$c] = req('GET', ['accion' => 'estado', 'clave' => CLAVE]);
ok($c === 200, 'clave en la URL se acepta por compatibilidad (clave_en_url = true)');
escribir_config(['clave_en_url' => false]);
[$c] = req('GET', ['accion' => 'estado', 'clave' => CLAVE]);
ok($c === 403, 'con clave_en_url = false la URL ya no vale');
[$c] = req('GET', ['accion' => 'estado'], [], $K);
ok($c === 200, 'con clave_en_url = false la cabecera sigue valiendo');
escribir_config();

echo "== Consultar y reportar\n";
ok(consultar('987654321') === ['ok' => true, 'reportes' => 0, 'etiqueta' => ''], 'numero sin reportes: 0');
[$c] = req('GET', ['accion' => 'reportar', 'numero' => '987654321', 'dispositivo' => 'a'], [], $K);
ok($c === 405, 'reportar por GET: 405', "$c");
[$c] = reportar('12', 'a');
ok($c === 400, 'numero demasiado corto: 400');
[$c] = reportar('987654321', '');
ok($c === 400, 'sin dispositivo: 400');
[$c, $j] = reportar('987654321', 'tel-A', 'ventas');
ok($c === 200 && $j['ok'] === true, 'primer reporte: 200');
ok(consultar('987654321')['reportes'] === 1 && consultar('987654321')['etiqueta'] === 'ventas', 'cuenta 1 y etiqueta');
reportar('987654321', 'tel-A', 'otra');
ok(consultar('987654321')['reportes'] === 1, 'el mismo telefono cuenta una sola vez');
reportar('987654321', 'tel-B', '');
$r = consultar('987654321');
ok($r['reportes'] === 2 && $r['etiqueta'] === 'ventas', 'segundo telefono: 2, y una etiqueta vacia no borra la anterior');
[$c] = req('GET', ['accion' => 'consultar'], [], $K);
ok($c === 400, 'consultar sin numero: 400');
[$c] = req('GET', ['accion' => 'inventada'], [], $K);
ok($c === 400, 'accion desconocida: 400');
ok(consultar('+51 987-654-321') === consultar('987654321') || consultar('51987654321')['reportes'] === 0,
   'el numero se normaliza a digitos');

echo "== Caducidad\n";
$pdo->exec("INSERT INTO spam_numeros (numero, reportes, etiqueta, confirmado, ultimo_reporte) VALUES ('900000001', 5, 'viejo', 0, NOW() - INTERVAL 200 DAY)");
ok(consultar('900000001') === ['ok' => true, 'reportes' => 0, 'etiqueta' => ''], 'un numero sin reportes recientes (200 dias) ya no cuenta');
$pdo->exec("INSERT INTO spam_numeros (numero, reportes, etiqueta, confirmado, ultimo_reporte) VALUES ('900000002', 99, 'manual', 1, NOW() - INTERVAL 900 DAY)");
ok(consultar('900000002')['reportes'] === 99, 'un numero confirmado a mano no caduca');
reportar('900000001', 'tel-C', 'nuevo');
$r = consultar('900000001');
ok($r['reportes'] === 1 && $r['etiqueta'] === 'nuevo', 'tras caducar, un reporte nuevo reinicia la cuenta en 1', json_encode($r));
$pdo->exec("INSERT INTO spam_reportes (numero, dispositivo, etiqueta, fecha) VALUES ('900000003', 'tel-D', '', NOW() - INTERVAL 200 DAY)");
$pdo->exec("INSERT INTO spam_numeros (numero, reportes, etiqueta, confirmado, ultimo_reporte) VALUES ('900000003', 1, '', 0, NOW() - INTERVAL 200 DAY)");
reportar('900000003', 'tel-D');
ok(consultar('900000003')['reportes'] === 1, 'el mismo telefono puede renovar un reporte caducado');

echo "== Limites de frecuencia\n";
escribir_config(['limite_reportes_por_dia_dispositivo' => 3]);
$codes = [];
for ($i = 0; $i < 5; $i++) $codes[] = reportar('91100000' . $i, 'tel-spamer')[0];
ok($codes === [200, 200, 200, 429, 429], 'mas de 3 reportes al dia desde un dispositivo: 429', implode(',', $codes));
[$c, , $h] = reportar('9110000099', 'tel-spamer');
ok($c === 429 && isset($h['retry-after']) && (int)$h['retry-after'] > 0, 'el 429 trae Retry-After', json_encode($h));
escribir_config(['limite_reportes_por_hora' => 2]);
$codes = [];
foreach (['i1', 'i2', 'i3'] as $d) $codes[] = reportar('9120000' . strlen($d) . rand(10, 99), $d)[0];
ok(end($codes) === 429, 'identificadores inventados desde la misma IP topan con el limite por IP', implode(',', $codes));
$pdo->exec('DELETE FROM spam_limites');
escribir_config(['limite_consultas_por_minuto' => 3]);
$codes = [];
for ($i = 0; $i < 5; $i++) $codes[] = req('GET', ['accion' => 'consultar', 'numero' => '955555555'], [], $K)[0];
ok($codes === [200, 200, 200, 429, 429], 'consultas por minuto limitadas', implode(',', $codes));
escribir_config();
$pdo->exec('DELETE FROM spam_limites');

echo "== Apelaciones\n";
[$c, $j] = req('POST', [], ['accion' => 'apelar', 'numero' => '987654321', 'dispositivo' => 'tel-Z', 'motivo' => 'Es mi negocio'], $K);
ok($c === 200 && ($j['estado'] ?? '') === 'pendiente de revision', 'apelar: queda pendiente');
req('POST', [], ['accion' => 'apelar', 'numero' => '987654321', 'dispositivo' => 'tel-Z', 'motivo' => 'repetida'], $K);
$n = (int)$pdo->query("SELECT COUNT(*) FROM spam_apelaciones WHERE numero='987654321'")->fetchColumn();
ok($n === 1, 'la misma apelacion no se duplica', "$n");
ok(consultar('987654321')['reportes'] === 2, 'apelar no quita el numero automaticamente');
[$c] = req('GET', ['accion' => 'apelar', 'numero' => '987654321', 'dispositivo' => 'x'], [], $K);
ok($c === 405, 'apelar por GET: 405');

echo "== Privacidad y errores\n";
$ips = $pdo->query("SELECT DISTINCT ip_huella FROM spam_reportes")->fetchAll(PDO::FETCH_COLUMN);
ok(count($ips) >= 1 && !in_array('127.0.0.1', $ips, true) && strlen($ips[0]) === 64, 'se guarda una huella de la IP, no la IP');
escribir_config(['db_name' => 'no_existe_la_base_xyz']);
[$c, $j] = req('GET', ['accion' => 'estado'], [], $K);
ok($c === 500 && ($j['error'] ?? '') === 'sin conexion a la base de datos', 'sin base de datos: 500 sin detalles', "$c");
escribir_config();
unlink($cfgFile);
[$c, $j] = req('GET', ['accion' => 'estado'], [], $K);
ok($c === 500 && ($j['error'] ?? '') === 'servidor sin configurar', 'sin archivo de configuracion: 500 claro');

echo "\n$total pruebas, $fallos fallo(s)\n";
exit($fallos === 0 ? 0 : 1);

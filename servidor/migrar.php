<?php
// Aplica schema.sql (esquema base, idempotente) y despues servidor/migraciones/*.sql que aun no
// se hayan ejecutado.
// Uso (en la linea de comandos del servidor):  php migrar.php
// Sin acceso a consola: ejecuta schema.sql y luego los .sql de migraciones/ en orden desde phpMyAdmin.
declare(strict_types=1);

if (PHP_SAPI !== 'cli') { http_response_code(404); exit; }

function leer_config(): array {
    $c = [];
    $env = getenv('NEXLIA_SPAM_CONFIG');
    if (is_string($env) && $env !== '') $c[] = $env;
    $c[] = dirname(__DIR__) . '/nexlia_spam_config.php';
    $c[] = __DIR__ . '/config.php';
    foreach ($c as $ruta) if (is_file($ruta)) { $r = require $ruta; if (is_array($r)) return $r; }
    fwrite(STDERR, "Sin configuracion: crea config.php desde config.example.php\n");
    exit(2);
}

$cfg = leer_config();
$pdo = new PDO(
    'mysql:host=' . ($cfg['db_host'] ?? 'localhost') . (!empty($cfg['db_port']) ? ';port=' . (int)$cfg['db_port'] : '') . ';dbname=' . $cfg['db_name'] . ';charset=utf8mb4',
    (string)$cfg['db_user'], (string)$cfg['db_pass'],
    [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
);
$pdo->exec('CREATE TABLE IF NOT EXISTS spam_migraciones (
  nombre VARCHAR(100) NOT NULL PRIMARY KEY,
  aplicada TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4');
$hechas = $pdo->query('SELECT nombre FROM spam_migraciones')->fetchAll(PDO::FETCH_COLUMN);

$archivos = glob(__DIR__ . '/migraciones/*.sql');
sort($archivos);
array_unshift($archivos, __DIR__ . '/schema.sql');   // base: solo CREATE ... IF NOT EXISTS
$aplicadas = 0;
foreach ($archivos as $f) {
    $nombre = basename($f);
    if (in_array($nombre, $hechas, true)) { echo "ya aplicada: $nombre\n"; continue; }
    // Quita comentarios de linea y separa por ';' al final de linea.
    $sql = preg_replace('/^\s*--.*$/m', '', (string)file_get_contents($f));
    foreach (preg_split('/;\s*(\r?\n|$)/', $sql) as $s) {
        if (trim($s) !== '') $pdo->exec($s);   // DDL de MySQL confirma solo: no hay transaccion
    }
    $pdo->prepare('INSERT INTO spam_migraciones (nombre) VALUES (?)')->execute([$nombre]);
    echo "aplicada:    $nombre\n";
    $aplicadas++;
}
echo $aplicadas === 0 ? "Nada que aplicar.\n" : "Listo: $aplicadas migracion(es).\n";

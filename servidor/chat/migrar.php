<?php
// Aplica las migraciones pendientes del chat. Solo por consola: php servidor/chat/migrar.php
declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(404);
    exit;
}
require __DIR__ . '/src/base.php';

$pdo = conectar(cargar_config());
$pdo->exec('CREATE TABLE IF NOT EXISTS chat_migraciones (
    nombre VARCHAR(80) NOT NULL PRIMARY KEY, aplicada TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP)');

$aplicadas = 0;
foreach (glob(__DIR__ . '/migraciones/*.up.sql') as $archivo) {
    $nombre = basename($archivo);
    if (sql($pdo, 'SELECT 1 FROM chat_migraciones WHERE nombre = ?', [$nombre])->fetchColumn()) {
        continue;
    }
    $texto = (string)preg_replace('/^\s*--.*$/m', '', (string)file_get_contents($archivo));
    foreach (preg_split('/;\s*$/m', $texto) as $sentencia) {
        if (trim($sentencia) !== '') {
            $pdo->exec($sentencia);
        }
    }
    sql($pdo, 'INSERT INTO chat_migraciones (nombre) VALUES (?)', [$nombre]);
    echo "aplicada: $nombre\n";
    $aplicadas++;
}
echo $aplicadas ? "Listo.\n" : "Nada que aplicar.\n";

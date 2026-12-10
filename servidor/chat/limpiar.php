<?php
// Borra datos caducados. Programar a diario: php servidor/chat/limpiar.php
declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(404);
    exit;
}
require __DIR__ . '/src/base.php';

$pdo = conectar(cargar_config());
$pdo->exec('DELETE FROM chat_otp_challenges WHERE expires_at < CURRENT_TIMESTAMP(3) - INTERVAL 1 DAY');
$pdo->exec('DELETE FROM chat_rate_limits WHERE window_start < CURRENT_TIMESTAMP - INTERVAL 2 DAY');
$pdo->exec('DELETE FROM chat_refresh_used WHERE used_at < CURRENT_TIMESTAMP(3) - INTERVAL 60 DAY');
$pdo->exec('DELETE FROM chat_events WHERE created_at < CURRENT_TIMESTAMP(3) - INTERVAL 31 DAY');
echo "Limpieza hecha.\n";

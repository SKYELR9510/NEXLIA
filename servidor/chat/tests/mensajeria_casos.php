<?php
// Casos de mensajería. Los incluye api_test.php (usa su servidor, su base y sus funciones).
declare(strict_types=1);

function enviar(string $conv, string $clientId, string $texto, string $token, ?string $clave = null): array
{
    return api('POST', "/v1/conversations/$conv/messages", ['clientId' => $clientId, 'text' => $texto], $token,
        'Idempotency-Key: ' . ($clave ?? $clientId));
}

sin_limites();
[, $ana] = entrar('+51911000001', 'Ana');
[, $beto] = entrar('+51911000002', 'Beto');
[, $caro] = entrar('+51911000003', 'Caro');
$a = $ana['accessToken'];
$b = $beto['accessToken'];
$c = $caro['accessToken'];
sin_limites();

[, $s0] = api('GET', '/v1/sync', null, $b);
$cursorB = $s0['cursor'] ?? '';
ok($cursorB !== '' && $s0['messages'] === [], 'sync sin cursor devuelve el punto de partida', $s0);

// --- abrir conversación ---
[$s] = api('POST', '/v1/conversations', ['peerPhone' => '+51911000001'], $a);
ok($s === 400, 'no se puede abrir una conversación con uno mismo', $s);
[$s] = api('POST', '/v1/conversations', ['peerPhone' => '+51900999999'], $a);
ok($s === 404, 'un número sin cuenta da 404', $s);
[$s, $conv] = api('POST', '/v1/conversations', ['peerPhone' => '+51911000002'], $a);
ok($s === 201 && $conv['peer']['id'] === $beto['user']['id'] && $conv['unreadCount'] === 0, 'abre la conversación: 201', [$s, $conv]);
$id = $conv['id'];
[$s, $otra] = api('POST', '/v1/conversations', ['peerPhone' => '+51911000001'], $b);
ok($s === 200 && $otra['id'] === $id, 'desde el otro lado devuelve la misma conversación', [$s, $otra]);

// --- enviar ---
[$s, $r] = enviar($id, 'cliente-0001', "  Hola Beto\r\n¿qué tal? 👋  ", $a);
ok($s === 201 && $r['message']['text'] === "Hola Beto\n¿qué tal? 👋" && $r['message']['status'] === 'sent'
    && $r['message']['senderId'] === $ana['user']['id'], 'envía un mensaje', [$s, $r]);
$m1 = $r['message']['id'];
[$s, $r] = enviar($id, 'cliente-0001', 'Hola otra vez', $a);
ok($s === 200 && $r['message']['id'] === $m1 && (int)$pdo->query('SELECT COUNT(*) FROM chat_messages')->fetchColumn() === 1,
    'repetir el clientId no duplica el mensaje', [$s, $r]);
[$s1] = enviar($id, 'cliente-0002', 'x', $a, 'otra-clave-000');
[$s2] = enviar($id, 'corto', 'x', $a);
[$s3] = enviar($id, 'cliente-0003', '   ', $a);
[$s4] = enviar($id, 'cliente-0004', str_repeat('ñ', 4001), $a);
[$s5] = enviar($id, 'cliente-0005', "a\x07b", $a);
ok([$s1, $s2, $s3, $s4, $s5] === [422, 422, 422, 422, 422], 'valida clientId y texto', [$s1, $s2, $s3, $s4, $s5]);
[$s] = enviar($id, 'cliente-0006', str_repeat('ñ', 4000), $a);
ok($s === 201, 'admite 4000 caracteres', $s);

// --- autorización ---
[$s1] = api('GET', "/v1/conversations/$id/messages", null, $c);
[$s2] = enviar($id, 'intruso-0001', 'hola', $c);
[$s3] = api('POST', "/v1/conversations/$id/receipts", ['upToMessageId' => $m1, 'kind' => 'read'], $c);
[, $r4] = api('GET', '/v1/conversations', null, $c);
ok([$s1, $s2, $s3] === [404, 404, 404] && $r4['conversations'] === [], 'quien no es miembro no ve ni escribe nada', [$s1, $s2, $s3, $r4]);
[$s] = api('GET', "/v1/conversations/$id/messages");
ok($s === 401, 'sin sesión no se leen mensajes', $s);

// --- recibir, sincronizar y confirmar ---
[$s, $sb] = api('GET', "/v1/sync?since=$cursorB", null, $b);
ok($s === 200 && count($sb['messages']) === 2 && $sb['messages'][0]['id'] === $m1 && $sb['conversations'][0]['unreadCount'] === 2,
    'sync entrega los mensajes nuevos y los no leídos', [$s, count($sb['messages'] ?? [])]);
$m2 = $sb['messages'][1]['id'];
$cursorB = $sb['cursor'];
[, $sb] = api('GET', "/v1/sync?since=$cursorB", null, $b);
ok($sb['messages'] === [] && $sb['receipts'] === [], 'con el cursor nuevo no se repiten', $sb);
$antes = microtime(true);
[$s] = api('GET', "/v1/sync?since=$cursorB&wait=2", null, $b);
ok($s === 200 && microtime(true) - $antes >= 1.5, 'sin cambios, sync espera lo pedido', microtime(true) - $antes);

[, $sa0] = api('GET', '/v1/sync', null, $a);
[$s] = api('POST', "/v1/conversations/$id/receipts", ['upToMessageId' => $m1, 'kind' => 'read'], $b);
[, $r] = api('GET', "/v1/conversations/$id/messages", null, $a);
$estados = array_column($r['messages'], 'status', 'id');
ok($s === 204 && $estados[$m1] === 'read' && $estados[$m2] === 'sent', 'leído hasta un mensaje', [$s, $estados]);
api('POST', "/v1/conversations/$id/receipts", ['upToMessageId' => $m2, 'kind' => 'delivered'], $b);
[, $sa] = api('GET', "/v1/sync?since={$sa0['cursor']}", null, $a);
ok(array_column($sa['receipts'], 'kind') === ['read', 'delivered'] && $sa['receipts'][0]['userId'] === $beto['user']['id'],
    'el remitente recibe las confirmaciones', $sa['receipts']);
api('POST', "/v1/conversations/$id/receipts", ['upToMessageId' => $m2, 'kind' => 'read'], $b);
api('POST', "/v1/conversations/$id/receipts", ['upToMessageId' => $m1, 'kind' => 'read'], $b);
[, $r] = api('GET', '/v1/conversations', null, $b);
ok($r['conversations'][0]['unreadCount'] === 0, 'la lectura nunca retrocede', $r);

// --- historial ---
enviar($id, 'respuesta-001', 'Bien, ¿y tú?', $b);
[, $todos] = api('GET', "/v1/conversations/$id/messages", null, $a);
$ids = array_column($todos['messages'], 'id');
ok(count($ids) === 3 && $ids[2] === $m1, 'el historial va de más reciente a más antiguo', $ids);
[, $r1] = api('GET', "/v1/conversations/$id/messages?before=$m2&limit=10", null, $a);
[, $r2] = api('GET', "/v1/conversations/$id/messages?after=$m1&limit=1", null, $a);
ok(array_column($r1['messages'], 'id') === [$m1] && array_column($r2['messages'], 'id') === [$m2], 'pagina con before y after', [$r1, $r2]);

// --- paginación de conversaciones ---
sin_limites();
[, $conv2] = api('POST', '/v1/conversations', ['peerPhone' => '+51911000003'], $a);
enviar($conv2['id'], 'a-caro-00001', 'Hola Caro', $a);
[, $p1] = api('GET', '/v1/conversations?limit=1', null, $a);
[, $p2] = api('GET', '/v1/conversations?limit=1&cursor=' . urlencode((string)$p1['nextCursor']), null, $a);
ok($p1['conversations'][0]['id'] === $conv2['id'] && $p2['conversations'][0]['id'] === $id && $p2['nextCursor'] === null,
    'lista las conversaciones por actividad, en páginas', [$p1, $p2]);

// --- bloqueos ---
[$s] = api('PUT', "/v1/blocks/{$ana['user']['id']}", null, $a);
ok($s === 400, 'no se puede bloquear a uno mismo', $s);
[$s] = api('PUT', "/v1/blocks/{$beto['user']['id']}", null, $a);
[$s1] = enviar($id, 'bloqueado-001', 'hola', $b);
[$s2] = enviar($id, 'bloqueador-01', 'hola', $a);
[$s3] = api('POST', '/v1/conversations', ['peerPhone' => '+51911000001'], $b);
ok($s === 204 && [$s1, $s2, $s3] === [403, 403, 404], 'bloquear corta los mensajes en los dos sentidos', [$s, $s1, $s2, $s3]);
[$s] = api('DELETE', "/v1/blocks/{$beto['user']['id']}", null, $a);
[$s1] = enviar($id, 'desbloqueado1', 'hola', $b);
ok($s === 204 && $s1 === 201, 'al desbloquear vuelve a poder escribir', [$s, $s1]);

// --- límites y cursores ---
sin_limites();
if ((int)date('s') > 40) {
    sleep(61 - (int)date('s')); // que la ráfaga no cruce de minuto
}
$estados = [];
for ($i = 0; $i < 31; $i++) {
    [$estados[]] = enviar($id, sprintf('rafaga-%05d', $i), 'x', $a);
}
ok($estados[29] === 201 && $estados[30] === 429, 'máximo 30 mensajes por minuto', $estados);
sin_limites();
[$s1] = api('GET', '/v1/sync?since=basura', null, $a);
[$s2] = api('GET', '/v1/sync?since=1.' . (time() - 40 * 86400), null, $a);
ok($s1 === 400 && $s2 === 410, 'cursor inválido 400; cursor demasiado antiguo 410', [$s1, $s2]);

// --- cuenta borrada ---
api('DELETE', '/v1/me', null, $c);
[$s] = enviar($conv2['id'], 'a-caro-00002', '¿Sigues ahí?', $a);
ok($s === 403, 'no se puede escribir a una cuenta borrada', $s);
sin_limites();

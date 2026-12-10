<?php
// Conversaciones directas, mensajes, entregado/leído, sincronización y bloqueos.
// Autorización: "no existe" y "no eres miembro" se responden igual (404).
declare(strict_types=1);

const EVENTOS_DIAS = 30;

function fecha_iso(string $f): string
{
    return str_replace(' ', 'T', $f) . 'Z';
}

/** Bloquea las filas de los usuarios (en orden) para que sus eventos se confirmen en orden de id. */
function bloquear_usuarios(PDO $pdo, int ...$ids): void
{
    sort($ids);
    foreach ($ids as $id) {
        sql($pdo, 'SELECT id FROM chat_users WHERE id = ? FOR UPDATE', [$id])->fetchAll();
    }
}

function anotar(PDO $pdo, int $usuario, int $conversacion, string $tipo, int $autor, ?int $mensaje = null): void
{
    sql($pdo, 'INSERT INTO chat_events (user_id, conversation_id, kind, message_id, actor_id) VALUES (?, ?, ?, ?, ?)',
        [$usuario, $conversacion, $tipo, $mensaje, $autor]);
}

/** La conversación, si el usuario es miembro; incluye los datos del otro miembro. */
function conversacion_propia(PDO $pdo, int $yo, string $idPublico): array
{
    $f = sql($pdo, 'SELECT c.id, c.public_id, o.user_id AS peer_id, u.status AS peer_status
        FROM chat_conversations c
        JOIN chat_conversation_members m ON m.conversation_id = c.id AND m.user_id = ?
        JOIN chat_conversation_members o ON o.conversation_id = c.id AND o.user_id <> m.user_id
        JOIN chat_users u ON u.id = o.user_id
        WHERE c.public_id = ?', [$yo, $idPublico])->fetch();
    if (!$f) {
        throw new ErrorApi(404, 'not_found');
    }
    return $f;
}

function bloqueado(PDO $pdo, int $quien, int $aQuien): bool
{
    return (bool)sql($pdo, 'SELECT 1 FROM chat_blocks WHERE blocker_id = ? AND blocked_id = ?', [$quien, $aQuien])->fetchColumn();
}

const SELECT_CONVERSACION = 'SELECT c.id, c.public_id, c.updated_at, u.public_id AS peer_public_id, u.display_name,
    (SELECT COUNT(*) FROM chat_messages x WHERE x.conversation_id = c.id AND x.sender_id <> m.user_id
        AND x.deleted_at IS NULL AND x.id > COALESCE(m.last_read_message_id, 0)) AS sin_leer
  FROM chat_conversation_members m
  JOIN chat_conversations c ON c.id = m.conversation_id
  JOIN chat_conversation_members o ON o.conversation_id = c.id AND o.user_id <> m.user_id
  JOIN chat_users u ON u.id = o.user_id
  WHERE m.user_id = ?';

function conversacion_json(array $f): array
{
    return [
        'id' => $f['public_id'],
        'peer' => ['id' => $f['peer_public_id'], 'displayName' => $f['display_name']],
        'updatedAt' => fecha_iso($f['updated_at']),
        'unreadCount' => (int)$f['sin_leer'],
    ];
}

// El estado de un mensaje se calcula con los cursores del miembro que lo recibe.
const SELECT_MENSAJE = 'SELECT x.id, x.public_id, x.client_id, x.body, x.created_at, c.public_id AS conv_public_id,
    s.public_id AS sender_public_id, r.last_delivered_message_id AS entregado, r.last_read_message_id AS leido
  FROM chat_messages x
  JOIN chat_conversations c ON c.id = x.conversation_id
  JOIN chat_users s ON s.id = x.sender_id
  JOIN chat_conversation_members r ON r.conversation_id = x.conversation_id AND r.user_id <> x.sender_id
  WHERE x.deleted_at IS NULL';

function mensaje_json(array $f): array
{
    $id = (int)$f['id'];
    return [
        'id' => $f['public_id'],
        'clientId' => $f['client_id'],
        'conversationId' => $f['conv_public_id'],
        'senderId' => $f['sender_public_id'],
        'text' => $f['body'],
        'createdAt' => fecha_iso($f['created_at']),
        'status' => $id <= (int)$f['leido'] ? 'read' : ($id <= (int)$f['entregado'] ? 'delivered' : 'sent'),
    ];
}

function limite_pedido(): int
{
    return max(1, min(100, (int)($_GET['limit'] ?? 50)));
}

/** GET /v1/conversations */
function listar_conversaciones(PDO $pdo): void
{
    $yo = autenticar($pdo);
    $limite = limite_pedido();
    $consulta = SELECT_CONVERSACION;
    $params = [$yo['id']];
    if (isset($_GET['cursor'])) {
        $c = base64_decode(is_string($_GET['cursor']) ? $_GET['cursor'] : '', true);
        if ($c === false || preg_match('/^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3})\|(\d{1,18})$/D', $c, $m) !== 1) {
            throw new ErrorApi(400, 'invalid_cursor');
        }
        $consulta .= ' AND (c.updated_at < ? OR (c.updated_at = ? AND c.id < ?))';
        array_push($params, $m[1], $m[1], $m[2]);
    }
    $filas = sql($pdo, $consulta . ' ORDER BY c.updated_at DESC, c.id DESC LIMIT ' . ($limite + 1), $params)->fetchAll();
    $hayMas = count($filas) > $limite;
    $filas = array_slice($filas, 0, $limite);
    $siguiente = null;
    if ($hayMas) {
        $ultima = $filas[count($filas) - 1];
        $siguiente = base64_encode("{$ultima['updated_at']}|{$ultima['id']}");
    }
    responder(200, ['conversations' => array_map('conversacion_json', $filas), 'nextCursor' => $siguiente]);
}

/** POST /v1/conversations: abre (o devuelve) la conversación directa con el dueño de un número. */
function abrir_conversacion(PDO $pdo): void
{
    $yo = autenticar($pdo);
    $miId = (int)$yo['id'];
    $telefono = exigir(cuerpo_json()['peerPhone'] ?? null, PATRON_TELEFONO, 'invalid_phone');
    if ($telefono === $yo['phone_e164']) {
        throw new ErrorApi(400, 'invalid_phone');
    }
    // Frena a quien pruebe números en serie para averiguar quién usa NEXLIA.
    limitar($pdo, "lookup:user:$miId", 30, 3600);
    $otro = sql($pdo, "SELECT id FROM chat_users WHERE phone_e164 = ? AND status = 'active'", [$telefono])->fetchColumn();
    if ($otro === false || bloqueado($pdo, (int)$otro, $miId)) {
        throw new ErrorApi(404, 'not_found');
    }
    $otro = (int)$otro;
    $clave = hash('sha256', min($miId, $otro) . ':' . max($miId, $otro), true);
    $buscar = fn() => sql($pdo, 'SELECT id FROM chat_conversations WHERE direct_key = ?', [$clave])->fetchColumn();

    $id = $buscar();
    $creada = false;
    if ($id === false) {
        $cuentaNueva = (int)sql($pdo, 'SELECT created_at > CURRENT_TIMESTAMP(3) - INTERVAL 1 DAY FROM chat_users WHERE id = ?',
            [$miId])->fetchColumn();
        limitar($pdo, "newconv:user:$miId", $cuentaNueva ? 5 : 20, 86400);
        try {
            $id = transaccion($pdo, function () use ($pdo, $clave, $miId, $otro): int {
                bloquear_usuarios($pdo, $miId, $otro);
                sql($pdo, 'INSERT INTO chat_conversations (public_id, direct_key) VALUES (?, ?)', [ulid(), $clave]);
                $id = (int)$pdo->lastInsertId();
                sql($pdo, 'INSERT INTO chat_conversation_members (conversation_id, user_id) VALUES (?, ?), (?, ?)',
                    [$id, $miId, $id, $otro]);
                anotar($pdo, $miId, $id, 'conversation', $miId);
                return $id;
            });
            $creada = true;
        } catch (PDOException $e) {
            // La otra persona la creó al mismo tiempo.
            if ($e->getCode() !== '23000' || ($id = $buscar()) === false) {
                throw $e;
            }
        }
    }
    $f = sql($pdo, SELECT_CONVERSACION . ' AND c.id = ?', [$miId, $id])->fetch();
    responder($creada ? 201 : 200, conversacion_json($f));
}

/** Id interno de un mensaje de la conversación, o 404. */
function mensaje_de(PDO $pdo, int $conversacion, mixed $idPublico): int
{
    $idPublico = exigir($idPublico, PATRON_ID, 'invalid_id');
    $id = sql($pdo, 'SELECT id FROM chat_messages WHERE public_id = ? AND conversation_id = ?', [$idPublico, $conversacion])
        ->fetchColumn();
    if ($id === false) {
        throw new ErrorApi(404, 'not_found');
    }
    return (int)$id;
}

/** GET /v1/conversations/{id}/messages: más recientes primero; con after, los posteriores en orden. */
function listar_mensajes(PDO $pdo, string $idConv): void
{
    $yo = autenticar($pdo);
    $conv = conversacion_propia($pdo, (int)$yo['id'], $idConv);
    $consulta = SELECT_MENSAJE . ' AND x.conversation_id = ?';
    $params = [$conv['id']];
    $orden = 'DESC';
    if (isset($_GET['after'])) {
        $consulta .= ' AND x.id > ?';
        $params[] = mensaje_de($pdo, (int)$conv['id'], $_GET['after']);
        $orden = 'ASC';
    } elseif (isset($_GET['before'])) {
        $consulta .= ' AND x.id < ?';
        $params[] = mensaje_de($pdo, (int)$conv['id'], $_GET['before']);
    }
    $filas = sql($pdo, "$consulta ORDER BY x.id $orden LIMIT " . limite_pedido(), $params)->fetchAll();
    responder(200, ['messages' => array_map('mensaje_json', $filas)]);
}

function responder_mensaje(PDO $pdo, int $estado, int $id): void
{
    responder($estado, ['message' => mensaje_json(sql($pdo, SELECT_MENSAJE . ' AND x.id = ?', [$id])->fetch())]);
}

/** POST /v1/conversations/{id}/messages: idempotente por clientId. */
function enviar_mensaje(PDO $pdo, string $idConv): void
{
    $yo = autenticar($pdo);
    $miId = (int)$yo['id'];
    $conv = conversacion_propia($pdo, $miId, $idConv);
    $d = cuerpo_json();
    $clientId = $d['clientId'] ?? null;
    if (!is_string($clientId) || preg_match('/^[A-Za-z0-9_-]{8,64}$/D', $clientId) !== 1
        || ($_SERVER['HTTP_IDEMPOTENCY_KEY'] ?? '') !== $clientId) {
        throw new ErrorApi(422, 'invalid_client_id');
    }
    $texto = is_string($d['text'] ?? null) ? trim(str_replace("\r\n", "\n", $d['text'])) : '';
    // De 1 a 4000 caracteres, sin caracteres de control salvo el salto de línea.
    $largo = mb_strlen($texto, 'UTF-8');
    if ($largo < 1 || $largo > 4000 || preg_match('/[^\P{Cc}\n]/u', $texto) !== 0) {
        throw new ErrorApi(422, 'invalid_text');
    }

    $guardado = fn() => sql($pdo, 'SELECT id, conversation_id FROM chat_messages WHERE sender_id = ? AND client_id = ?',
        [$miId, $clientId])->fetch();
    $repetido = function (array $m) use ($pdo, $conv): void {
        if ((int)$m['conversation_id'] !== (int)$conv['id']) {
            throw new ErrorApi(422, 'invalid_client_id');
        }
        responder_mensaje($pdo, 200, (int)$m['id']);
    };
    if ($m = $guardado()) {
        $repetido($m);
        return;
    }
    $otro = (int)$conv['peer_id'];
    if ($conv['peer_status'] !== 'active' || bloqueado($pdo, $otro, $miId) || bloqueado($pdo, $miId, $otro)) {
        throw new ErrorApi(403, 'forbidden');
    }
    limitar($pdo, "msg:min:$miId", 30, 60);
    limitar($pdo, "msg:day:$miId", 1000, 86400);

    try {
        $id = transaccion($pdo, function () use ($pdo, $conv, $miId, $otro, $clientId, $texto): int {
            bloquear_usuarios($pdo, $miId, $otro);
            sql($pdo, 'INSERT INTO chat_messages (public_id, conversation_id, sender_id, client_id, body) VALUES (?, ?, ?, ?, ?)',
                [ulid(), $conv['id'], $miId, $clientId, $texto]);
            $id = (int)$pdo->lastInsertId();
            sql($pdo, 'UPDATE chat_conversations SET updated_at = CURRENT_TIMESTAMP(3) WHERE id = ?', [$conv['id']]);
            anotar($pdo, $miId, (int)$conv['id'], 'message', $miId, $id);
            anotar($pdo, $otro, (int)$conv['id'], 'message', $miId, $id);
            return $id;
        });
    } catch (PDOException $e) {
        // Dos envíos simultáneos del mismo mensaje.
        if ($e->getCode() !== '23000' || !($m = $guardado())) {
            throw $e;
        }
        $repetido($m);
        return;
    }
    responder_mensaje($pdo, 201, $id);
}

/** POST /v1/conversations/{id}/receipts: los cursores solo avanzan. */
function marcar_recibo(PDO $pdo, string $idConv): void
{
    $yo = autenticar($pdo);
    $miId = (int)$yo['id'];
    $conv = conversacion_propia($pdo, $miId, $idConv);
    $d = cuerpo_json();
    $tipo = exigir($d['kind'] ?? null, '/^(delivered|read)$/D', 'invalid_kind');
    $hasta = mensaje_de($pdo, (int)$conv['id'], $d['upToMessageId'] ?? null);
    $otro = (int)$conv['peer_id'];

    transaccion($pdo, function () use ($pdo, $conv, $miId, $otro, $tipo, $hasta): void {
        bloquear_usuarios($pdo, $miId, $otro);
        $avanzar = fn(string $columna): bool => sql($pdo, "UPDATE chat_conversation_members SET $columna = ?
            WHERE conversation_id = ? AND user_id = ? AND COALESCE($columna, 0) < ?",
            [$hasta, $conv['id'], $miId, $hasta])->rowCount() === 1;
        $avanzo = $avanzar($tipo === 'read' ? 'last_read_message_id' : 'last_delivered_message_id');
        if ($tipo === 'read') {
            $avanzar('last_delivered_message_id'); // lo leído está entregado
        }
        if ($avanzo) {
            anotar($pdo, $miId, (int)$conv['id'], $tipo, $miId, $hasta);
            // Con un bloqueo de por medio no se avisa a la otra persona de lo que leo.
            if (!bloqueado($pdo, $miId, $otro) && !bloqueado($pdo, $otro, $miId)) {
                anotar($pdo, $otro, (int)$conv['id'], $tipo, $miId, $hasta);
            }
        }
    });
    responder(204);
}

/** GET /v1/sync?since=&wait=: cambios desde el cursor; sin cursor, devuelve el punto de partida. */
function sincronizar(PDO $pdo): void
{
    $yo = autenticar($pdo);
    $miId = (int)$yo['id'];
    $espera = max(0, min(25, (int)($_GET['wait'] ?? 0)));

    if (!isset($_GET['since'])) {
        $ultimo = (int)sql($pdo, 'SELECT COALESCE(MAX(id), 0) FROM chat_events WHERE user_id = ?', [$miId])->fetchColumn();
        responder(200, ['cursor' => "$ultimo." . time(), 'messages' => [], 'receipts' => [], 'conversations' => []]);
        return;
    }
    if (!is_string($_GET['since']) || preg_match('/^(\d{1,18})\.(\d{1,12})$/D', $_GET['since'], $m) !== 1) {
        throw new ErrorApi(400, 'invalid_cursor');
    }
    $desde = (int)$m[1];
    // Los eventos se borran pasado este plazo: un cursor más viejo podría haber perdido cambios.
    if ((int)$m[2] < time() - EVENTOS_DIAS * 86400) {
        throw new ErrorApi(410, 'cursor_expired');
    }

    $fin = microtime(true) + $espera;
    while (true) {
        $eventos = sql($pdo, 'SELECT e.id, e.conversation_id, e.kind, e.message_id, c.public_id AS conv_public_id,
                u.public_id AS actor_public_id, x.public_id AS msg_public_id
            FROM chat_events e
            JOIN chat_conversations c ON c.id = e.conversation_id
            JOIN chat_users u ON u.id = e.actor_id
            LEFT JOIN chat_messages x ON x.id = e.message_id
            WHERE e.user_id = ? AND e.id > ? ORDER BY e.id LIMIT 200', [$miId, $desde])->fetchAll();
        if ($eventos || microtime(true) >= $fin) {
            break;
        }
        sleep(1);
    }

    $mensajes = [];
    $recibos = [];
    $conversaciones = [];
    foreach ($eventos as $e) {
        $desde = (int)$e['id'];
        $conversaciones[(int)$e['conversation_id']] = true;
        if ($e['kind'] === 'message') {
            $mensajes[] = (int)$e['message_id'];
        } elseif ($e['kind'] !== 'conversation' && $e['msg_public_id'] !== null) {
            $recibos[] = ['conversationId' => $e['conv_public_id'], 'userId' => $e['actor_public_id'],
                'kind' => $e['kind'], 'upToMessageId' => $e['msg_public_id']];
        }
    }
    $marcas = fn(array $v): string => implode(',', array_fill(0, count($v), '?'));
    $filasMensajes = $mensajes
        ? sql($pdo, SELECT_MENSAJE . ' AND x.id IN (' . $marcas($mensajes) . ') ORDER BY x.id', $mensajes)->fetchAll()
        : [];
    $ids = array_keys($conversaciones);
    $filasConv = $ids
        ? sql($pdo, SELECT_CONVERSACION . ' AND c.id IN (' . $marcas($ids) . ')', array_merge([$miId], $ids))->fetchAll()
        : [];
    responder(200, [
        'cursor' => "$desde." . time(),
        'messages' => array_map('mensaje_json', $filasMensajes),
        'receipts' => $recibos,
        'conversations' => array_map('conversacion_json', $filasConv),
    ]);
}

/** PUT y DELETE /v1/blocks/{userId} */
function cambiar_bloqueo(PDO $pdo, string $idUsuario, bool $bloquear): void
{
    $yo = autenticar($pdo);
    if ($idUsuario === $yo['public_id']) {
        throw new ErrorApi(400, 'invalid_user');
    }
    $otro = sql($pdo, 'SELECT id FROM chat_users WHERE public_id = ?', [$idUsuario])->fetchColumn();
    if ($otro === false) {
        throw new ErrorApi(404, 'not_found');
    }
    sql($pdo, $bloquear
        ? 'INSERT IGNORE INTO chat_blocks (blocker_id, blocked_id) VALUES (?, ?)'
        : 'DELETE FROM chat_blocks WHERE blocker_id = ? AND blocked_id = ?', [$yo['id'], $otro]);
    responder(204);
}

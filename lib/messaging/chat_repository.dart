import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'chat_api.dart';
import 'models.dart';
import 'store.dart';

export 'store.dart';

String _randomId() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

/// Conversaciones y mensajes de NEXLIA Chat: local primero, con cola de pendientes.
class ChatRepository extends ChangeNotifier {
  ChatRepository({required this.store, required ChatApi api, DateTime Function()? now, String Function()? newId})
    : _api = api,
      _now = now ?? (() => DateTime.now().toUtc()),
      _newId = newId ?? _randomId,
      connection = api.isConfigured ? ChatConnection.offline : ChatConnection.notConfigured;

  static const storeKey = 'chat.store.v1';

  final KeyValueStore store;
  final ChatApi _api;
  final DateTime Function() _now;
  final String Function() _newId;

  final List<ChatConversation> _conversations = [];
  final Map<String, List<ChatMessage>> _messages = {};
  ChatConnection connection;
  bool loaded = false;
  bool _flushing = false;
  Future<void> _pendingWrite = Future<void>.value();
  final Map<String, String> _pendingReceipts = {};
  bool _flushingReceipts = false;
  int _revision = 0;
  String? _cursor;
  int _account = 0; // cambia al cerrar sesión: lo que llegue de antes se descarta

  int get pendingReceiptCount => _pendingReceipts.length;

  bool get isConfigured => _api.isConfigured;

  List<ChatConversation> get conversations =>
      List.of(_conversations)..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  bool get hasDemo => _conversations.any((c) => c.isDemo);

  ChatConversation? conversation(String id) {
    for (final c in _conversations) {
      if (c.id == id) return c;
    }
    return null;
  }

  List<ChatMessage> messagesOf(String conversationId) =>
      List.of(_messages[conversationId] ?? const <ChatMessage>[])..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  ChatMessage? lastMessage(String conversationId) {
    final list = messagesOf(conversationId);
    return list.isEmpty ? null : list.last;
  }

  int pendingCount(String conversationId) => (_messages[conversationId] ?? const <ChatMessage>[])
      .where((m) => m.fromMe && m.status == ChatMessageStatus.pending)
      .length;

  /// Lee una instantánea completa antes de sustituir el estado en memoria.
  /// Un fallo de lectura o JSON inválido no destruye los mensajes ya cargados.
  Future<void> load() async {
    final startRevision = _revision;
    try {
      await _pendingWrite;
    } catch (_) {
      // Una escritura fallida no autoriza a recargar una versión obsoleta.
      loaded = true;
      notifyListeners();
      return;
    }
    final raw = await store.read(storeKey);
    // Nunca sustituir cambios locales realizados mientras se esperaba al disco.
    if (startRevision != _revision) return;
    final nextConversations = <ChatConversation>[];
    final nextMessages = <String, List<ChatMessage>>{};
    final nextReceipts = <String, String>{};
    String? nextCursor;
    if (raw != null && raw.isNotEmpty) {
      try {
        final data = jsonDecode(raw) as Map;
        nextCursor = data['cursor'] as String?;
        for (final c in (data['conversations'] as List? ?? const [])) {
          if (c is Map) nextConversations.add(ChatConversation.fromJson(c));
        }
        final receipts = (data['pendingReceipts'] as Map?) ?? const {};
        receipts.forEach((k, v) {
          if (v is String && v.isNotEmpty) nextReceipts[k.toString()] = v;
        });
        final msgs = (data['messages'] as Map?) ?? const {};
        msgs.forEach((k, v) {
          nextMessages[k.toString()] = (v as List? ?? const []).whereType<Map>().map(ChatMessage.fromJson).toList();
        });
      } catch (_) {
        // Mantener la instantánea anterior; no reemplazarla por datos parciales.
        loaded = true;
        notifyListeners();
        return;
      }
    }
    _conversations
      ..clear()
      ..addAll(nextConversations);
    _messages
      ..clear()
      ..addAll(nextMessages);
    _pendingReceipts
      ..clear()
      ..addAll(nextReceipts);
    _cursor = nextCursor;
    loaded = true;
    notifyListeners();
  }

  /// Serializa instantáneas: una escritura lenta nunca sobrescribe otra posterior.
  Future<void> _save() {
    _revision++;
    final snapshot = jsonEncode({
      'version': 1,
      'conversations': _conversations.map((c) => c.toJson()).toList(),
      'messages': _messages.map((k, v) => MapEntry(k, v.map((m) => m.toJson()).toList())),
      'pendingReceipts': Map<String, String>.of(_pendingReceipts),
      'cursor': _cursor,
    });
    final write = _pendingWrite.catchError((Object _) {}).then((_) => store.write(storeKey, snapshot));
    _pendingWrite = write;
    return write;
  }

  /// Guarda el mensaje como pendiente y luego intenta enviar la cola.
  /// Solo se llama por acción del usuario: no hay envíos automáticos de texto.
  Future<ChatMessage?> send(String conversationId, String text) async {
    final body = text.trim();
    final conv = conversation(conversationId);
    if (body.isEmpty || conv == null) return null;
    // Las conversaciones de prueba no admiten mensajes nuevos: quedarían pendientes para siempre.
    if (conv.isDemo) return null;
    final m = ChatMessage(
      clientId: _newId(),
      conversationId: conversationId,
      fromMe: true,
      text: body,
      createdAt: _now(),
      isDemo: conv.isDemo,
    );
    _messages.putIfAbsent(conversationId, () => []).add(m);
    conv.updatedAt = m.createdAt;
    await _save();
    notifyListeners();
    await flushOutbox();
    return m;
  }

  /// Envía los pendientes en orden. Se detiene ante un error temporal para no
  /// adelantar mensajes; un rechazo definitivo marca solo ese mensaje como fallido.
  Future<void> flushOutbox() async {
    if (_flushing) return;
    if (!_api.isConfigured) {
      connection = ChatConnection.notConfigured;
      notifyListeners();
      return;
    }
    _flushing = true;
    try {
      final pending =
          _messages.values
              .expand((l) => l)
              .where((m) => m.fromMe && !m.isDemo && m.status == ChatMessageStatus.pending)
              .toList()
            ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      for (final m in pending) {
        try {
          final sent = await _api.sendMessage(m.conversationId, m.clientId, m.text);
          m.serverId = sent.serverId;
          m.status = sent.status == ChatMessageStatus.pending ? ChatMessageStatus.sent : sent.status;
          m.lastError = null;
          connection = ChatConnection.online;
        } on ChatRejectedError catch (e) {
          m.status = ChatMessageStatus.failed;
          m.attempts++;
          m.lastError = e.message;
          connection = ChatConnection.online;
        } on ChatNetworkError catch (e) {
          m.attempts++;
          m.lastError = e.message;
          connection = ChatConnection.offline;
          break;
        } on ChatServerError catch (e) {
          m.attempts++;
          m.lastError = e.message;
          break;
        } on ChatAuthError catch (e) {
          m.lastError = e.message;
          break;
        } on ChatNotConfiguredError {
          connection = ChatConnection.notConfigured;
          break;
        }
      }
      await _save();
    } finally {
      _flushing = false;
      notifyListeners();
    }
    // La cola de recibos se procesa independientemente de la cola de mensajes.
    await flushReceipts();
  }

  /// "Reintentar" en un mensaje fallido.
  Future<void> retry(String clientId) async {
    for (final m in _messages.values.expand((l) => l)) {
      if (m.clientId == clientId && m.status == ChatMessageStatus.failed) {
        m.status = ChatMessageStatus.pending;
        m.lastError = null;
      }
    }
    await _save();
    notifyListeners();
    await flushOutbox();
  }

  /// Reintenta recibos de lectura persistidos sin afectar a los mensajes.
  Future<void> flushReceipts() async {
    if (_flushingReceipts || !_api.isConfigured || _pendingReceipts.isEmpty) return;
    _flushingReceipts = true;
    try {
      for (final entry in Map<String, String>.of(_pendingReceipts).entries) {
        try {
          await _api.sendReceipt(entry.key, entry.value, 'read');
          if (_pendingReceipts[entry.key] == entry.value) {
            _pendingReceipts.remove(entry.key);
            await _save();
          }
        } on ChatError {
          break;
        }
      }
    } finally {
      _flushingReceipts = false;
      notifyListeners();
    }
  }

  /// Al abrir la conversación: guardar el recibo antes de intentar enviarlo.
  Future<void> markRead(String conversationId) async {
    final conv = conversation(conversationId);
    if (conv == null || conv.unreadCount == 0) return;
    conv.unreadCount = 0;
    if (!conv.isDemo && _api.isConfigured) {
      for (final m in messagesOf(conversationId).reversed) {
        if (!m.fromMe && m.serverId != null) {
          _pendingReceipts[conversationId] = m.serverId!;
          break;
        }
      }
    }
    await _save();
    notifyListeners();
    await flushReceipts();
  }

  /// Abre (o recupera) el chat con el dueño de un número. Lanza [ChatError].
  Future<ChatConversation> startChat(String peerPhone) async {
    final api = _api;
    if (api is! ChatSyncApi) throw const ChatNotConfiguredError();
    if (!loaded) await load();
    final account = _account;
    final opened = await api.openConversation(peerPhone);
    if (account != _account) throw const ChatAuthError('La sesión se cerró');
    final conv = _upsert(opened);
    await _save();
    notifyListeners();
    return conv;
  }

  /// Trae los cambios del servidor. La primera vez carga las conversaciones y su historial.
  /// Devuelve false si no se pudo (sin servidor, sin sesión o sin red).
  Future<bool> refresh({int wait = 0}) async {
    final api = _api;
    if (api is! ChatSyncApi) return false;
    if (!loaded) await load();
    final account = _account;
    final incoming = <ChatMessage>[];
    try {
      final since = _cursor;
      if (since == null) {
        // El punto de partida se pide antes de cargar, para no perder lo que llegue mientras tanto.
        final start = await api.sync();
        final conversations = await api.listConversations();
        final history = <ChatMessage>[];
        for (final c in conversations) {
          history.addAll(await api.fetchMessages(c.id));
        }
        if (account != _account) return false;
        conversations.forEach(_upsert);
        incoming.addAll(history.where(_merge));
        _cursor = start.cursor;
      } else {
        final changes = await api.sync(since: since, wait: wait);
        if (account != _account) return false;
        changes.conversations.forEach(_upsert);
        incoming.addAll(changes.messages.where(_merge));
        for (final r in changes.receipts) {
          if (r.userId != api.ownUserId) _applyReceipt(r.conversationId, r.upToMessageId, r.kind);
        }
        _cursor = changes.cursor;
      }
    } on ChatRejectedError catch (e) {
      // 410: el cursor es demasiado antiguo; la próxima vez se recarga todo.
      if (e.status == 410 && account == _account) _cursor = null;
      return false;
    } on ChatNetworkError {
      connection = ChatConnection.offline;
      notifyListeners();
      return false;
    } on ChatError {
      return false;
    }
    connection = ChatConnection.online;
    await _save();
    notifyListeners();
    await _confirmDelivery(api, incoming);
    await flushOutbox();
    return true;
  }

  ChatConversation _upsert(ChatConversation c) {
    // Si hay una lectura sin confirmar, el servidor aún cuenta como no leído lo que ya se vio.
    if (_pendingReceipts.containsKey(c.id)) c.unreadCount = 0;
    final i = _conversations.indexWhere((x) => x.id == c.id);
    if (i < 0) {
      _conversations.add(c);
    } else {
      _conversations[i] = c;
    }
    return c;
  }

  /// Añade o actualiza un mensaje del servidor. Devuelve true si es uno recibido que no estaba.
  bool _merge(ChatMessage m) {
    final list = _messages.putIfAbsent(m.conversationId, () => []);
    for (final x in list) {
      // Los propios se reconocen por clientId (pueden estar aún pendientes); los ajenos, por id.
      if (x.fromMe == m.fromMe && (m.fromMe ? x.clientId == m.clientId : x.serverId == m.serverId)) {
        x.serverId = m.serverId;
        // Si el servidor lo tiene, ya no está pendiente ni fallido. El estado nunca retrocede.
        final unsent = x.status == ChatMessageStatus.pending || x.status == ChatMessageStatus.failed;
        if (unsent || m.status.index > x.status.index) {
          x.status = m.status;
          x.lastError = null;
        }
        return false;
      }
    }
    list.add(m);
    return !m.fromMe;
  }

  /// "Entregado" o "leído" por la otra persona: vale para ese mensaje y los anteriores.
  void _applyReceipt(String conversationId, String upToMessageId, String kind) {
    final status = kind == 'read' ? ChatMessageStatus.read : ChatMessageStatus.delivered;
    final list = messagesOf(conversationId);
    final end = list.indexWhere((m) => m.serverId == upToMessageId);
    for (final m in list.take(end + 1)) {
      final sent = m.status == ChatMessageStatus.sent || m.status == ChatMessageStatus.delivered;
      if (m.fromMe && sent && status.index > m.status.index) m.status = status;
    }
  }

  Future<void> _confirmDelivery(ChatSyncApi api, List<ChatMessage> incoming) async {
    final newest = <String, ChatMessage>{};
    for (final m in incoming) {
      final other = newest[m.conversationId];
      if (other == null || m.createdAt.isAfter(other.createdAt)) newest[m.conversationId] = m;
    }
    for (final m in newest.values) {
      try {
        await api.sendReceipt(m.conversationId, m.serverId!, 'delivered');
      } on ChatError {
        return; // Se confirmará igualmente al leerlo.
      }
    }
  }

  /// Borra los chats de la cuenta en este teléfono (las conversaciones de prueba se quedan).
  Future<void> forgetAccount() async {
    await load();
    _account++;
    _cursor = null;
    final real = {
      for (final c in _conversations)
        if (!c.isDemo) c.id,
    };
    _conversations.removeWhere((c) => real.contains(c.id));
    _messages.removeWhere((k, _) => real.contains(k));
    _pendingReceipts.clear();
    await _save();
    notifyListeners();
  }

  /// Datos de prueba, claramente marcados. Nunca se envían al servidor.
  Future<void> setDemo(bool on) async {
    final demoIds = {
      for (final c in _conversations)
        if (c.isDemo) c.id,
    };
    _conversations.removeWhere((c) => c.isDemo);
    _messages.removeWhere((k, _) => demoIds.contains(k));
    if (on) {
      final now = _now();
      for (final c in demoConversations(now)) {
        _conversations.add(c.$1);
        _messages[c.$1.id] = c.$2;
      }
    }
    await _save();
    notifyListeners();
  }
}

/// Conversaciones de demostración. Todo va marcado con isDemo = true.
List<(ChatConversation, List<ChatMessage>)> demoConversations(DateTime now) {
  ChatMessage msg(String conv, int i, bool me, String text, Duration ago, ChatMessageStatus s) => ChatMessage(
    clientId: 'demo-$conv-$i',
    conversationId: conv,
    fromMe: me,
    text: text,
    createdAt: now.subtract(ago),
    status: me ? s : ChatMessageStatus.read,
    isDemo: true,
  );
  return [
    (
      ChatConversation(
        id: 'demo-ana',
        peer: const ChatUser('demo-u1', 'Ana (prueba)'),
        updatedAt: now.subtract(const Duration(minutes: 4)),
        unreadCount: 2,
        isDemo: true,
      ),
      [
        msg(
          'demo-ana',
          1,
          true,
          'Hola Ana, ¿confirmamos el pedido de mañana?',
          const Duration(minutes: 40),
          ChatMessageStatus.read,
        ),
        msg('demo-ana', 2, false, 'Sí, 20 cajas de mandarina.', const Duration(minutes: 9), ChatMessageStatus.read),
        msg(
          'demo-ana',
          3,
          false,
          '¿Me envías la guía cuando salga?',
          const Duration(minutes: 4),
          ChatMessageStatus.read,
        ),
      ],
    ),
    (
      ChatConversation(
        id: 'demo-equipo',
        peer: const ChatUser('demo-u2', 'Equipo NEXLIA (prueba)'),
        updatedAt: now.subtract(const Duration(hours: 3)),
        isDemo: true,
      ),
      [
        msg(
          'demo-equipo',
          1,
          false,
          'Esta es una conversación de prueba de NEXLIA Chat.',
          const Duration(hours: 5),
          ChatMessageStatus.read,
        ),
        msg(
          'demo-equipo',
          2,
          true,
          'Te paso el resumen de la reunión.',
          const Duration(hours: 4),
          ChatMessageStatus.delivered,
        ),
        msg(
          'demo-equipo',
          3,
          true,
          '¿Revisaste la propuesta?',
          const Duration(hours: 3, minutes: 30),
          ChatMessageStatus.sent,
        ),
        msg(
          'demo-equipo',
          4,
          true,
          'Este mensaje de prueba muestra un fallo.',
          const Duration(hours: 3, minutes: 10),
          ChatMessageStatus.failed,
        ),
        msg('demo-equipo', 5, true, 'Y este, uno pendiente.', const Duration(hours: 3), ChatMessageStatus.pending),
      ],
    ),
  ];
}

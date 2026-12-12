import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

/// Errores de NEXLIA Chat, traducidos desde la red o el servidor.
sealed class ChatError implements Exception {
  const ChatError(this.message);
  final String message;
  @override
  String toString() => '$runtimeType: $message';
}

/// No hay servidor configurado (Fase 1: no existe backend de Chat).
class ChatNotConfiguredError extends ChatError {
  const ChatNotConfiguredError() : super('NEXLIA Chat no tiene servidor configurado');
}

/// Sin red, tiempo agotado o conexión rechazada: se reintenta.
class ChatNetworkError extends ChatError {
  const ChatNetworkError(super.message);
}

/// Sin sesión o sesión no válida (401): requiere iniciar sesión.
class ChatAuthError extends ChatError {
  const ChatAuthError(super.message);
}

/// El servidor rechazó la petición de forma definitiva (400, 403, 404, 422).
class ChatRejectedError extends ChatError {
  const ChatRejectedError(this.status, String message) : super(message);
  final int status;
}

/// Error temporal del servidor (429, 5xx) o respuesta inválida: se reintenta.
class ChatServerError extends ChatError {
  const ChatServerError(this.status, String message) : super(message);
  final int status;
}

/// Contrato de API de NEXLIA Chat v1 (ver docs/FASE1_MENSAJERIA.md §5).
abstract class ChatApi {
  bool get isConfigured;
  Future<List<ChatConversation>> listConversations();
  Future<List<ChatMessage>> fetchMessages(String conversationId, {String? before, int limit = 50});
  Future<ChatMessage> sendMessage(String conversationId, String clientId, String text);
  Future<void> sendReceipt(String conversationId, String upToMessageId, String kind);
}

/// Cambios devueltos por `/v1/sync`.
class ChatChanges {
  const ChatChanges({
    required this.cursor,
    this.conversations = const [],
    this.messages = const [],
    this.receipts = const [],
  });
  final String cursor;
  final List<ChatConversation> conversations;
  final List<ChatMessage> messages;
  final List<({String conversationId, String userId, String kind, String upToMessageId})> receipts;
}

/// Operaciones que necesitan un servidor real: abrir un chat por número y recibir cambios.
abstract class ChatSyncApi implements ChatApi {
  Future<ChatConversation> openConversation(String peerPhone);

  /// Sin [since] devuelve solo el punto de partida. [wait]: segundos que el servidor puede esperar.
  Future<ChatChanges> sync({String? since, int wait = 0});

  /// Id de la cuenta propia (para distinguir quién envió un recibo).
  String get ownUserId;
}

/// Sin servidor: cada operación lo dice. No simula respuestas.
class UnconfiguredChatApi implements ChatApi {
  const UnconfiguredChatApi();
  @override
  bool get isConfigured => false;
  @override
  Future<List<ChatConversation>> listConversations() async => throw const ChatNotConfiguredError();
  @override
  Future<List<ChatMessage>> fetchMessages(String conversationId, {String? before, int limit = 50}) async =>
      throw const ChatNotConfiguredError();
  @override
  Future<ChatMessage> sendMessage(String conversationId, String clientId, String text) async =>
      throw const ChatNotConfiguredError();
  @override
  Future<void> sendReceipt(String conversationId, String upToMessageId, String kind) async =>
      throw const ChatNotConfiguredError();
}

/// Token de acceso de la sesión abierta, o null si no hay sesión.
typedef TokenProvider = Future<String?> Function();

/// Cliente HTTP del contrato v1 con `dart:io` (sin dependencias nuevas).
class HttpChatApi implements ChatSyncApi {
  HttpChatApi({
    required this.baseUrl,
    required this.token,
    this.myUserId = '',
    this.currentUserId,
    this.timeout = const Duration(seconds: 10),
    bool allowInsecureHttp = false,
    HttpClient? client,
  }) : _client = client ?? HttpClient() {
    final loopback = baseUrl.host == '127.0.0.1' || baseUrl.host == '::1' || baseUrl.host == 'localhost';
    if (baseUrl.scheme != 'https' && !(allowInsecureHttp && baseUrl.scheme == 'http' && loopback)) {
      throw ArgumentError('NEXLIA Chat exige HTTPS; HTTP solo se permite en loopback para pruebas');
    }
  }

  final Uri baseUrl;
  final TokenProvider token;
  final String myUserId;

  /// Id de la sesión abierta; si se indica, sustituye a [myUserId].
  final String Function()? currentUserId;
  final Duration timeout;
  final HttpClient _client;
  static const int maxResponseBytes = 1024 * 1024;

  @override
  bool get isConfigured => true;

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = baseUrl.path.endsWith('/') ? baseUrl : baseUrl.replace(path: '${baseUrl.path}/');
    final u = base.resolve(path);
    return query == null || query.isEmpty ? u : u.replace(queryParameters: query);
  }

  Future<Object?> _request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Map<String, String> headers = const {},
    Duration extraWait = Duration.zero,
  }) async {
    final t = await token();
    if (t == null || t.isEmpty) throw const ChatAuthError('Sin sesión de NEXLIA Chat');
    late HttpClientResponse res;
    late String text;
    try {
      final req = await _client.openUrl(method, _uri(path, query)).timeout(timeout);
      // No reenviar el token a destinos indicados por redirecciones HTTP.
      req.followRedirects = false;
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $t');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      headers.forEach(req.headers.set);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      res = await req.close().timeout(timeout + extraWait);
      final bytes = <int>[];
      // Un único plazo para toda la respuesta, incluso si llegan fragmentos lentos.
      await res
          .fold<List<int>>(bytes, (buffer, chunk) {
            if (buffer.length + chunk.length > maxResponseBytes) {
              throw const ChatServerError(0, 'Respuesta del servidor demasiado grande');
            }
            buffer.addAll(chunk);
            return buffer;
          })
          .timeout(timeout);
      try {
        text = utf8.decode(bytes);
      } on FormatException {
        throw const ChatServerError(0, 'Codificación UTF-8 inválida');
      }
    } on TimeoutException {
      throw const ChatNetworkError('Tiempo de espera agotado');
    } on SocketException catch (e) {
      throw ChatNetworkError('Sin conexión: ${e.message}');
    } on HandshakeException catch (e) {
      throw ChatNetworkError('Error TLS: ${e.message}');
    } on HttpException catch (e) {
      throw ChatNetworkError('Error HTTP: ${e.message}');
    }

    final s = res.statusCode;
    if (s >= 300 && s < 400) throw ChatRejectedError(s, 'Redirección HTTP no permitida');
    if (s == 401) throw const ChatAuthError('Sesión no válida');
    if (s == 429 || s >= 500) throw ChatServerError(s, 'Error temporal del servidor ($s)');
    if (s >= 400) throw ChatRejectedError(s, 'Petición rechazada ($s)');
    if (text.trim().isEmpty) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      throw ChatServerError(s, 'Respuesta no válida del servidor');
    }
  }

  ChatMessage _message(Map m, String conversationId) {
    final status = ChatMessageStatus.values.firstWhere(
      (x) => x.name == m['status'],
      orElse: () => ChatMessageStatus.sent,
    );
    return ChatMessage(
      clientId: (m['clientId'] ?? m['id'] ?? '').toString(),
      serverId: m['id']?.toString(),
      conversationId: conversationId,
      fromMe: m['senderId']?.toString() == ownUserId,
      text: (m['text'] ?? '').toString(),
      createdAt: DateTime.tryParse((m['createdAt'] ?? '').toString())?.toUtc() ?? DateTime.now().toUtc(),
      status: status == ChatMessageStatus.pending ? ChatMessageStatus.sent : status,
    );
  }

  Map _object(Object? data) {
    if (data is Map) return data;
    throw const ChatServerError(200, 'Respuesta no válida del servidor');
  }

  @override
  String get ownUserId => currentUserId?.call() ?? myUserId;

  @override
  Future<ChatConversation> openConversation(String peerPhone) async {
    final data = _object(await _request('POST', 'v1/conversations', body: {'peerPhone': peerPhone}));
    return ChatConversation.fromJson(data);
  }

  @override
  Future<ChatChanges> sync({String? since, int wait = 0}) async {
    final data = _object(
      await _request(
        'GET',
        'v1/sync',
        query: {'since': ?since, if (wait > 0) 'wait': '$wait'},
        extraWait: Duration(seconds: wait),
      ),
    );
    final cursor = data['cursor'];
    if (cursor is! String) throw const ChatServerError(200, 'Respuesta no válida del servidor');
    List<Map> list(String key) => ((data[key] as List?) ?? const []).whereType<Map>().toList();
    return ChatChanges(
      cursor: cursor,
      conversations: list('conversations').map(ChatConversation.fromJson).toList(),
      messages: list('messages').map((m) => _message(m, (m['conversationId'] ?? '').toString())).toList(),
      receipts: [
        for (final r in list('receipts'))
          (
            conversationId: (r['conversationId'] ?? '').toString(),
            userId: (r['userId'] ?? '').toString(),
            kind: (r['kind'] ?? '').toString(),
            upToMessageId: (r['upToMessageId'] ?? '').toString(),
          ),
      ],
    );
  }

  @override
  Future<List<ChatConversation>> listConversations() async {
    final data = _object(await _request('GET', 'v1/conversations'));
    final list = (data['conversations'] as List?) ?? const [];
    return list.whereType<Map>().map(ChatConversation.fromJson).toList();
  }

  @override
  Future<List<ChatMessage>> fetchMessages(String conversationId, {String? before, int limit = 50}) async {
    final data = _object(
      await _request(
        'GET',
        'v1/conversations/${Uri.encodeComponent(conversationId)}/messages',
        query: {'limit': '$limit', 'before': ?before},
      ),
    );
    final list = (data['messages'] as List?) ?? const [];
    return list.whereType<Map>().map((m) => _message(m, conversationId)).toList();
  }

  @override
  Future<ChatMessage> sendMessage(String conversationId, String clientId, String text) async {
    final data = _object(
      await _request(
        'POST',
        'v1/conversations/${Uri.encodeComponent(conversationId)}/messages',
        headers: {'Idempotency-Key': clientId},
        body: {'clientId': clientId, 'text': text},
      ),
    );
    return _message(_object(data['message']), conversationId);
  }

  @override
  Future<void> sendReceipt(String conversationId, String upToMessageId, String kind) async {
    await _request(
      'POST',
      'v1/conversations/${Uri.encodeComponent(conversationId)}/receipts',
      body: {'upToMessageId': upToMessageId, 'kind': kind},
    );
  }
}

/// Configuración de NEXLIA Chat. La URL se fija al compilar
/// (`--dart-define=NEXLIA_CHAT_URL=https://...`); las versiones publicadas no la llevan.
class ChatConfig {
  static const serverUrl = String.fromEnvironment('NEXLIA_CHAT_URL');

  static ChatApi api({TokenProvider? token, String Function()? userId}) {
    if (serverUrl.isEmpty) return const UnconfiguredChatApi();
    return HttpChatApi(baseUrl: Uri.parse(serverUrl), token: token ?? () async => null, currentUserId: userId);
  }
}

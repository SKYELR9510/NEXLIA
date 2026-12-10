import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'chat_api.dart';
import 'store.dart';

/// Respuesta del servidor: estado HTTP y cuerpo JSON (vacío si no lo hay).
typedef ChatResponse = ({int status, Map<String, Object?> body});

/// Envía un POST a `v1/...`. Lanza [ChatNetworkError] si no hay conexión.
typedef ChatTransport = Future<ChatResponse> Function(String path, Map<String, Object?> body, String? token);

/// Fallo al iniciar sesión, con un texto que se puede mostrar a la persona.
class SignInError implements Exception {
  const SignInError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Sesión de NEXLIA Chat: inicio por código, tokens y renovación.
///
/// Los tokens se guardan en [store], que en Android va cifrado con el Keystore.
class ChatSession extends ChangeNotifier {
  ChatSession({required this.store, required this._transport, this.onAccountCleared, DateTime Function()? now})
    : _now = now ?? (() => DateTime.now().toUtc());

  static const storeKey = 'chat.session.v1';

  final KeyValueStore store;
  final ChatTransport? _transport;

  /// Borra los chats locales: al cerrar sesión o al entrar con otra cuenta.
  final Future<void> Function()? onAccountCleared;
  final DateTime Function() _now;

  String? _access;
  String? _refresh;
  DateTime? _expiresAt;
  String userId = '';
  String phone = '';

  Future<void>? _loading;
  Future<String?>? _refreshing;

  /// Hay un servidor al que conectarse.
  bool get isAvailable => _transport != null;
  bool get isSignedIn => _refresh != null;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final raw = await store.read(storeKey);
      if (raw == null || raw.isEmpty) return;
      final d = jsonDecode(raw) as Map;
      userId = (d['userId'] ?? '').toString();
      phone = (d['phone'] ?? '').toString();
      _access = d['access'] as String?;
      _refresh = d['refresh'] as String?;
      _expiresAt = DateTime.tryParse((d['expiresAt'] ?? '').toString());
      notifyListeners();
    } catch (_) {
      // Sesión ilegible: hay que volver a entrar.
    }
  }

  Future<void> _save() => store.write(
    storeKey,
    jsonEncode({
      'userId': userId,
      'phone': phone,
      'access': _access,
      'refresh': _refresh,
      'expiresAt': _expiresAt?.toIso8601String(),
    }),
  );

  Future<ChatResponse> _post(String path, Map<String, Object?> body, [String? token]) {
    final t = _transport;
    if (t == null) throw const ChatNotConfiguredError();
    return t(path, body, token);
  }

  /// Pide el código por SMS. Devuelve el identificador del reto.
  Future<String> requestCode(String phoneNumber) async {
    final r = await _signInPost('v1/auth/otp/request', {'phone': phoneNumber, 'purpose': 'login'});
    final id = r.body['challengeId'];
    if (r.status != 202 || id is! String) throw SignInError(_explain(r));
    return id;
  }

  /// Comprueba el código y abre la sesión.
  Future<void> signIn(String challengeId, String code, {String deviceLabel = 'Android'}) async {
    await load();
    final r = await _signInPost('v1/auth/otp/verify', {
      'challengeId': challengeId,
      'code': code,
      'device': {'label': deviceLabel, 'platform': 'android', 'appVersion': ''},
    });
    if (r.status != 200) throw SignInError(_explain(r));
    final previous = userId;
    if (!_apply(r.body)) throw const SignInError('El servidor envió una respuesta no válida.');
    if (previous.isNotEmpty && previous != userId) await onAccountCleared?.call();
    await _save();
    notifyListeners();
  }

  Future<ChatResponse> _signInPost(String path, Map<String, Object?> body) async {
    try {
      return await _post(path, body);
    } on ChatNetworkError {
      throw const SignInError('Sin conexión. Revisa tu internet e inténtalo de nuevo.');
    } on ChatNotConfiguredError {
      throw const SignInError('NEXLIA Chat todavía no tiene servidor.');
    }
  }

  static String _explain(ChatResponse r) => switch ((r.status, r.body['error'])) {
    (_, 'invalid_phone') => 'Revisa el número: incluye el código del país, por ejemplo +51.',
    (_, 'invalid_code') || (_, 'invalid_code_format') => 'Código incorrecto o caducado.',
    (429, _) => 'Demasiados intentos. Espera unos minutos.',
    (503, _) => 'El servidor todavía no puede enviar códigos por SMS.',
    (403, 'account_disabled') => 'Esta cuenta está desactivada.',
    _ => 'No se pudo completar. Inténtalo de nuevo.',
  };

  bool _apply(Map<String, Object?> body) {
    final access = body['accessToken'];
    final refresh = body['refreshToken'];
    final user = body['user'];
    if (access is! String || refresh is! String || user is! Map) return false;
    _access = access;
    _refresh = refresh;
    _expiresAt = _now().add(Duration(seconds: (body['expiresIn'] as num?)?.toInt() ?? 3600));
    userId = (user['id'] ?? '').toString();
    phone = (user['phone'] ?? '').toString();
    return true;
  }

  /// Token de acceso vigente, renovándolo si hace falta. Null si no hay sesión.
  Future<String?> token() async {
    await load();
    if (_refresh == null) return null;
    final expires = _expiresAt;
    if (_access != null && expires != null && expires.isAfter(_now().add(const Duration(minutes: 1)))) return _access;
    // Una sola renovación a la vez: el servidor trata un token repetido como robado y cierra la sesión.
    return _refreshing ??= _renew().whenComplete(() => _refreshing = null);
  }

  Future<String?> _renew() async {
    final used = _refresh;
    final r = await _post('v1/auth/refresh', {'refreshToken': used});
    if (_refresh != used) return _access; // se cerró la sesión mientras tanto
    if (r.status == 401) {
      // Se conserva quién era, para no borrar sus chats si vuelve a entrar.
      _access = _refresh = null;
      await _save();
      notifyListeners();
      return null;
    }
    if (r.status != 200 || !_apply(r.body)) {
      throw ChatServerError(r.status, 'No se pudo renovar la sesión');
    }
    await _save();
    return _access;
  }

  /// Cierra la sesión y borra los chats de este teléfono, aunque no haya conexión.
  Future<void> signOut() async {
    await load();
    final access = _access;
    _access = _refresh = null;
    _expiresAt = null;
    userId = phone = '';
    await _save();
    await onAccountCleared?.call();
    notifyListeners();
    if (access == null) return;
    try {
      await _post('v1/auth/logout', const {}, access);
    } on ChatError {
      // La sesión del servidor caducará sola.
    }
  }
}

/// Transporte real con `dart:io`: solo HTTPS (HTTP en loopback para pruebas) y sin redirecciones.
ChatTransport httpTransport(
  Uri baseUrl, {
  Duration timeout = const Duration(seconds: 10),
  bool allowInsecureHttp = false,
}) {
  final loopback = baseUrl.host == '127.0.0.1' || baseUrl.host == '::1' || baseUrl.host == 'localhost';
  if (baseUrl.scheme != 'https' && !(allowInsecureHttp && baseUrl.scheme == 'http' && loopback)) {
    throw ArgumentError('NEXLIA Chat exige HTTPS; HTTP solo se permite en loopback para pruebas');
  }
  final base = baseUrl.path.endsWith('/') ? baseUrl : baseUrl.replace(path: '${baseUrl.path}/');
  final client = HttpClient();
  return (path, body, token) async {
    try {
      final req = await client.postUrl(base.resolve(path)).timeout(timeout);
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      req.write(jsonEncode(body));
      final res = await req.close().timeout(timeout);
      final bytes = <int>[];
      await res
          .forEach((chunk) {
            if (bytes.length + chunk.length > 64 * 1024) throw const ChatNetworkError('Respuesta demasiado grande');
            bytes.addAll(chunk);
          })
          .timeout(timeout);
      Object? data;
      try {
        data = jsonDecode(utf8.decode(bytes));
      } on FormatException {
        data = null;
      }
      return (status: res.statusCode, body: data is Map ? data.cast<String, Object?>() : <String, Object?>{});
    } on TimeoutException {
      throw const ChatNetworkError('Tiempo de espera agotado');
    } on IOException catch (e) {
      throw ChatNetworkError('Sin conexión: $e');
    }
  };
}

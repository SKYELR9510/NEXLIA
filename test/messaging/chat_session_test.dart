import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone/messaging/chat_api.dart';
import 'package:phone/messaging/chat_repository.dart';
import 'package:phone/messaging/chat_session.dart';
import 'package:phone/messaging/messaging_settings_page.dart';
import 'package:phone/messaging/sign_in_page.dart';
import 'package:phone/messaging/sms_repository.dart';

/// Servidor falso: responde como `servidor/chat` y apunta lo que recibe.
class FakeServer {
  final calls = <(String, Map<String, Object?>, String?)>[];
  var userId = 'U1';
  var refreshStatus = 200;
  var offline = false;
  var issued = 0;
  Completer<void>? gate;

  Future<ChatResponse> call(String path, Map<String, Object?> body, String? token) async {
    calls.add((path, body, token));
    await gate?.future;
    if (offline) throw const ChatNetworkError('sin red');
    switch (path) {
      case 'v1/auth/otp/request':
        return (status: 202, body: <String, Object?>{'challengeId': 'RETO'});
      case 'v1/auth/otp/verify':
        if (body['code'] != '123456') return (status: 401, body: <String, Object?>{'error': 'invalid_code'});
        return (status: 200, body: _session());
      case 'v1/auth/refresh':
        return (status: refreshStatus, body: refreshStatus == 200 ? _session() : <String, Object?>{});
      default:
        return (status: 204, body: <String, Object?>{});
    }
  }

  Map<String, Object?> _session() {
    issued++;
    return {
      'accessToken': 'acceso$issued',
      'refreshToken': 'renovar$issued',
      'expiresIn': 3600,
      'user': {'id': userId, 'phone': '+51987654321'},
    };
  }

  int count(String path) => calls.where((c) => c.$1 == path).length;
}

void main() {
  late FakeServer server;
  late MemoryStore store;
  late DateTime now;
  late int cleared;

  ChatSession session() =>
      ChatSession(store: store, transport: server.call, now: () => now, onAccountCleared: () async => cleared++);

  setUp(() {
    server = FakeServer();
    store = MemoryStore();
    now = DateTime.utc(2026, 12, 1);
    cleared = 0;
  });

  test('un celular peruano recibe +51; un número internacional se respeta', () {
    expect(normalizePhone('987 654 321'), '+51987654321');
    expect(normalizePhone('+51 987-654-321'), '+51987654321');
    expect(normalizePhone('+1 (202) 555-0100'), '+12025550100');
  });

  test('entra con el código, y la sesión sigue tras reiniciar la app', () async {
    final s = session();
    expect(await s.token(), isNull);
    expect(await s.requestCode('+51987654321'), 'RETO');
    await s.signIn('RETO', '123456');
    expect(s.isSignedIn, isTrue);
    expect(s.userId, 'U1');
    expect(await s.token(), 'acceso1');

    final again = session();
    expect(await again.token(), 'acceso1');
    expect(again.phone, '+51987654321');
    expect(server.count('v1/auth/refresh'), 0);
  });

  test('un código incorrecto explica el motivo y no abre sesión', () async {
    final s = session();
    await expectLater(
      s.signIn('RETO', '000000'),
      throwsA(isA<SignInError>().having((e) => e.message, 'mensaje', contains('Código incorrecto'))),
    );
    expect(s.isSignedIn, isFalse);
  });

  test('sin conexión, el inicio de sesión lo dice', () async {
    server.offline = true;
    await expectLater(
      session().requestCode('+51987654321'),
      throwsA(isA<SignInError>().having((e) => e.message, 'mensaje', contains('Sin conexión'))),
    );
  });

  test('al caducar renueva una sola vez aunque pidan el token a la vez', () async {
    final s = session();
    await s.signIn('RETO', '123456');
    now = now.add(const Duration(hours: 2));
    server.gate = Completer<void>();
    final both = Future.wait([s.token(), s.token(), s.token()]);
    await Future<void>.delayed(Duration.zero);
    server.gate!.complete();
    expect(await both, ['acceso2', 'acceso2', 'acceso2']);
    expect(server.count('v1/auth/refresh'), 1);
    expect(store.data[ChatSession.storeKey], contains('renovar2'));
  });

  test('si el servidor rechaza la renovación, pide entrar otra vez sin borrar chats', () async {
    final s = session();
    await s.signIn('RETO', '123456');
    now = now.add(const Duration(hours: 2));
    server.refreshStatus = 401;
    expect(await s.token(), isNull);
    expect(s.isSignedIn, isFalse);
    await s.signIn('RETO', '123456');
    expect(cleared, 0);
  });

  test('sin red al renovar conserva la sesión', () async {
    final s = session();
    await s.signIn('RETO', '123456');
    now = now.add(const Duration(hours: 2));
    server.offline = true;
    await expectLater(s.token(), throwsA(isA<ChatNetworkError>()));
    expect(s.isSignedIn, isTrue);
    server.offline = false;
    expect(await s.token(), 'acceso2');
  });

  test('cerrar sesión borra los chats y avisa al servidor, incluso sin red', () async {
    final s = session();
    await s.signIn('RETO', '123456');
    await s.signOut();
    expect(s.isSignedIn, isFalse);
    expect(cleared, 1);
    expect(server.calls.last.$1, 'v1/auth/logout');
    expect(server.calls.last.$3, 'acceso1');
    expect(store.data[ChatSession.storeKey], isNot(contains('acceso1')));

    await s.signIn('RETO', '123456');
    server.offline = true;
    await s.signOut();
    expect(s.isSignedIn, isFalse);
    expect(cleared, 2);
  });

  test('entrar con otra cuenta borra los chats de la anterior', () async {
    final s = session();
    await s.signIn('RETO', '123456');
    server.refreshStatus = 401;
    now = now.add(const Duration(hours: 2));
    await s.token();
    server.userId = 'U2';
    await s.signIn('RETO', '123456');
    expect(cleared, 1);
  });

  test('olvidar la cuenta quita sus chats y deja los de prueba', () async {
    final repo = ChatRepository(store: store, api: const UnconfiguredChatApi());
    await repo.setDemo(true);
    final demo = repo.conversations.length;
    await repo.forgetAccount();
    expect(repo.conversations.length, demo);
  });

  testWidgets('pantalla: número, código incorrecto, código correcto', (t) async {
    final s = session();
    await t.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (context) => CupertinoButton(
            onPressed: () =>
                Navigator.of(context).push(CupertinoPageRoute<void>(builder: (_) => SignInPage(session: s))),
            child: const Text('abrir'),
          ),
        ),
      ),
    );
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(CupertinoTextField), '987654321');
    await t.tap(find.text('Enviar código'));
    await t.pumpAndSettle();
    expect(server.calls.single.$2['phone'], '+51987654321');
    expect(find.text('Escribe el código'), findsOneWidget);

    await t.enterText(find.byType(CupertinoTextField), '000000');
    await t.tap(find.text('Entrar'));
    await t.pumpAndSettle();
    expect(find.text('Código incorrecto o caducado.'), findsOneWidget);

    await t.enterText(find.byType(CupertinoTextField), '123456');
    await t.tap(find.text('Entrar'));
    await t.pumpAndSettle();
    expect(s.isSignedIn, isTrue);
    expect(find.byType(SignInPage), findsNothing);
  });

  testWidgets('ajustes: ofrece iniciar sesión solo si hay servidor', (t) async {
    final chat = ChatRepository(store: store, api: const UnconfiguredChatApi());
    final sms = SmsRepository(const NativeSmsSource(), store: store);
    Future<void> show(ChatSession? s) => t.pumpWidget(
      CupertinoApp(
        home: MessagingSettingsPage(chat: chat, sms: sms, session: s),
      ),
    );
    await show(ChatSession(store: store, transport: null));
    expect(find.text('Iniciar sesión'), findsNothing);

    final s = session();
    await show(s);
    expect(find.text('Iniciar sesión'), findsOneWidget);
    await s.signIn('RETO', '123456');
    await t.pump();
    expect(find.text('+51987654321'), findsOneWidget);
    expect(find.text('Cerrar sesión'), findsOneWidget);
  });
}

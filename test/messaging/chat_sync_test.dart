import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone/messaging/chat_api.dart';
import 'package:phone/messaging/chat_repository.dart';
import 'package:phone/messaging/chat_session.dart';
import 'package:phone/messaging/chat_syncer.dart';
import 'package:phone/messaging/models.dart';
import 'package:phone/messaging/new_chat_page.dart';

final t0 = DateTime.utc(2026, 12, 1);

ChatConversation conv({int unread = 0}) =>
    ChatConversation(id: 'C1', peer: const ChatUser('OTRO', 'Beto'), updatedAt: t0, unreadCount: unread);

ChatMessage msg(String id, {bool mine = false, int minute = 0, ChatMessageStatus status = ChatMessageStatus.sent}) =>
    ChatMessage(
      clientId: 'cli-$id',
      serverId: id,
      conversationId: 'C1',
      fromMe: mine,
      text: 'texto $id',
      createdAt: t0.add(Duration(minutes: minute)),
      status: status,
    );

class FakeApi implements ChatSyncApi {
  final sinces = <String?>[];
  final receipts = <(String, String)>[];
  List<ChatConversation> conversations = [];
  List<ChatMessage> history = [];
  ChatChanges Function()? next;
  ChatError? failure;
  Completer<void>? gate;

  @override
  bool get isConfigured => true;
  @override
  String get ownUserId => 'YO';

  @override
  Future<ChatChanges> sync({String? since, int wait = 0}) async {
    sinces.add(since);
    await gate?.future;
    if (failure != null) throw failure!;
    if (since == null) return const ChatChanges(cursor: 'c0');
    return next?.call() ?? ChatChanges(cursor: since);
  }

  @override
  Future<List<ChatConversation>> listConversations() async => conversations;
  @override
  Future<List<ChatMessage>> fetchMessages(String conversationId, {String? before, int limit = 50}) async => history;
  @override
  Future<ChatMessage> sendMessage(String conversationId, String clientId, String text) async => ChatMessage(
    clientId: clientId,
    serverId: 'S-$clientId',
    conversationId: conversationId,
    fromMe: true,
    text: text,
    createdAt: t0,
    status: ChatMessageStatus.sent,
  );
  @override
  Future<void> sendReceipt(String conversationId, String upToMessageId, String kind) async =>
      receipts.add((upToMessageId, kind));
  @override
  Future<ChatConversation> openConversation(String peerPhone) async {
    if (failure != null) throw failure!;
    return conv();
  }
}

void main() {
  late FakeApi api;
  late MemoryStore store;
  late ChatRepository repo;

  setUp(() {
    api = FakeApi();
    store = MemoryStore();
    repo = ChatRepository(store: store, api: api);
  });

  test('la primera vez carga conversaciones e historial y confirma la entrega', () async {
    api.conversations = [conv(unread: 1)];
    api.history = [msg('M1'), msg('M2', minute: 1)];
    expect(await repo.refresh(), isTrue);
    expect(repo.conversations.single.peer.displayName, 'Beto');
    expect(repo.messagesOf('C1').map((m) => m.serverId), ['M1', 'M2']);
    expect(api.receipts, [('M2', 'delivered')]);
    expect(repo.connection, ChatConnection.online);
  });

  test('después pide solo los cambios, sin duplicar, y guarda el cursor', () async {
    await repo.refresh();
    api.next = () => ChatChanges(cursor: 'c1', conversations: [conv(unread: 1)], messages: [msg('M1')]);
    await repo.refresh();
    await repo.refresh();
    expect(repo.messagesOf('C1'), hasLength(1));

    final again = ChatRepository(store: store, api: api);
    api.next = null;
    await again.refresh();
    expect(api.sinces.last, 'c1');
    expect(again.messagesOf('C1'), hasLength(1));
  });

  test('un mensaje enviado desde aquí no se duplica al volver del servidor', () async {
    api.conversations = [conv()];
    await repo.refresh();
    final sent = (await repo.send('C1', 'hola'))!;
    api.next = () => ChatChanges(
      cursor: 'c1',
      messages: [
        ChatMessage(
          clientId: sent.clientId,
          serverId: sent.serverId,
          conversationId: 'C1',
          fromMe: true,
          text: 'hola',
          createdAt: t0,
          status: ChatMessageStatus.delivered,
        ),
      ],
    );
    await repo.refresh();
    expect(repo.messagesOf('C1').single.status, ChatMessageStatus.delivered);
  });

  test('un mensaje ajeno con el mismo clientId no pisa el propio', () async {
    api.conversations = [conv()];
    api.history = [msg('M1', mine: true)];
    await repo.refresh();
    api.next = () => ChatChanges(
      cursor: 'c1',
      messages: [
        ChatMessage(
          clientId: 'cli-M1',
          serverId: 'M9',
          conversationId: 'C1',
          fromMe: false,
          text: 'otro',
          createdAt: t0,
          status: ChatMessageStatus.sent,
        ),
      ],
    );
    await repo.refresh();
    expect(repo.messagesOf('C1'), hasLength(2));
  });

  test('"leído" marca ese mensaje y los anteriores, y nunca retrocede', () async {
    api.conversations = [conv()];
    api.history = [msg('M1', mine: true), msg('M2', mine: true, minute: 1), msg('M3', mine: true, minute: 2)];
    await repo.refresh();
    ChatChanges receipt(String kind, String upTo, [String who = 'OTRO']) =>
        ChatChanges(cursor: 'c1', receipts: [(conversationId: 'C1', userId: who, kind: kind, upToMessageId: upTo)]);
    api.next = () => receipt('read', 'M2');
    await repo.refresh();
    api.next = () => receipt('delivered', 'M3');
    await repo.refresh();
    api.next = () => receipt('read', 'M3', 'YO'); // mi propia lectura no cambia mis mensajes
    await repo.refresh();
    expect(repo.messagesOf('C1').map((m) => m.status), [
      ChatMessageStatus.read,
      ChatMessageStatus.read,
      ChatMessageStatus.delivered,
    ]);
  });

  test('sin red queda sin conexión; con cursor caducado recarga todo', () async {
    await repo.refresh();
    api.failure = const ChatNetworkError('x');
    expect(await repo.refresh(), isFalse);
    expect(repo.connection, ChatConnection.offline);
    api.failure = const ChatRejectedError(410, 'caducado');
    expect(await repo.refresh(), isFalse);
    api.failure = null;
    await repo.refresh();
    expect(api.sinces.last, isNull);
  });

  test('lo que llega después de cerrar sesión se descarta', () async {
    await repo.refresh();
    api.next = () => ChatChanges(cursor: 'c1', conversations: [conv()], messages: [msg('M1')]);
    api.gate = Completer<void>();
    final pending = repo.refresh();
    await Future<void>.delayed(Duration.zero);
    await repo.forgetAccount();
    api.gate!.complete();
    expect(await pending, isFalse);
    expect(repo.conversations, isEmpty);
  });

  test('el sincronizador solo funciona con sesión y con la app a la vista', () async {
    final session = ChatSession(
      store: MemoryStore(),
      transport: (path, body, token) async => (
        status: path == 'v1/auth/otp/verify' ? 200 : 204,
        body: <String, Object?>{
          'accessToken': 'a',
          'refreshToken': 'r',
          'user': {'id': 'YO', 'phone': '+51987654321'},
        },
      ),
    );
    var calls = 0;
    final syncer = ChatSyncer(
      session: session,
      refresh: () async {
        calls++;
        return true;
      },
      pause: const Duration(milliseconds: 5),
    );
    syncer.start();
    expect(syncer.isRunning, isFalse);
    await session.signIn('reto', '123456');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(calls, greaterThan(1));
    syncer.stop();
    final stopped = calls;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(calls, stopped);
    syncer.start();
    await session.signOut();
    expect(syncer.isRunning, isFalse);
  });

  testWidgets('nuevo chat: avisa si el número no usa NEXLIA y abre la conversación si sí', (t) async {
    // Creado aquí: uno hecho en setUp quedaría fuera del reloj simulado.
    final repo = ChatRepository(store: MemoryStore(), api: api);
    await t.pumpWidget(CupertinoApp(home: NewChatPage(chat: repo)));
    await t.pumpAndSettle();
    api.failure = const ChatRejectedError(404, 'no');
    await t.enterText(find.byType(CupertinoTextField), '987654321');
    await t.tap(find.text('Empezar chat'));
    await t.pumpAndSettle();
    expect(find.text('Ese número todavía no usa NEXLIA Chat.'), findsOneWidget);

    api.failure = null;
    await t.tap(find.text('Empezar chat'));
    await t.pumpAndSettle();
    expect(find.text('Beto'), findsWidgets);
    expect(find.byType(NewChatPage), findsNothing);
  });
}

// Conversaciones de prueba: no se puede escribir en ellas; las reales conservan el campo de envío.
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone/common.dart';
import 'package:phone/messaging/chat_api.dart';
import 'package:phone/messaging/chat_repository.dart';
import 'package:phone/messaging/conversation_page.dart';


Widget app(Widget home) => CupertinoApp(
      theme: CupertinoThemeData(brightness: Brightness.light, primaryColor: AppTheme.accents[0]),
      home: CupertinoPageScaffold(child: home),
    );

String conv(String id, {required bool demo}) =>
    '{"id":"$id","peer":{"id":"u-$id","displayName":"Persona $id"},'
    '"updatedAt":"2026-01-01T00:00:00.000Z","unreadCount":0,"isDemo":$demo}';

Future<ChatRepository> repo() async {
  final store = MemoryStore()
    ..data[ChatRepository.storeKey] =
        '{"version":1,"conversations":[${conv('demo', demo: true)},${conv('real', demo: false)}],"messages":{}}';
  final r = ChatRepository(store: store, api: const UnconfiguredChatApi());
  await r.load();
  return r;
}

void main() {
  testWidgets('conversación de prueba: sin campo de escribir y con el motivo a la vista', (t) async {
    final chat = await repo();
    await t.pumpWidget(app(ChatConversationPage(chat: chat, conversationId: 'demo')));
    await t.pumpAndSettle();
    expect(find.byType(CupertinoTextField), findsNothing);
    expect(find.text('Conversación de demostración: no se pueden enviar mensajes.'), findsOneWidget);
    expect(find.bySemanticsLabel('Enviar mensaje'), findsNothing);
  });

  testWidgets('conversación real: conserva el campo de escribir y envía (queda pendiente sin servidor)', (t) async {
    final chat = await repo();
    await t.pumpWidget(app(ChatConversationPage(chat: chat, conversationId: 'real')));
    await t.pumpAndSettle();
    expect(find.byType(CupertinoTextField), findsOneWidget);
    expect(find.text('Conversación de demostración: no se pueden enviar mensajes.'), findsNothing);
    await t.enterText(find.byType(CupertinoTextField), 'hola');
    await t.tap(find.bySemanticsLabel('Enviar mensaje'));
    await t.pumpAndSettle();
    expect(chat.pendingCount('real'), 1);
  });
}

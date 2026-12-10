import 'chat_api.dart';
import 'chat_repository.dart';
import 'chat_session.dart';
import 'chat_syncer.dart';
import 'sms_repository.dart';

/// Instancias únicas de los dos canales. Cada uno con su propio repositorio.
class Messaging {
  Messaging._();

  static final ChatSession session = ChatSession(
    store: const NativePrefsStore(),
    transport: ChatConfig.serverUrl.isEmpty ? null : httpTransport(Uri.parse(ChatConfig.serverUrl)),
    onAccountCleared: () => chat.forgetAccount(),
  )..load();
  static final ChatRepository chat = ChatRepository(
    store: const NativePrefsStore(),
    api: ChatConfig.api(token: () => session.token(), userId: () => session.userId),
  );
  static final ChatSyncer syncer = ChatSyncer(refresh: () => chat.refresh(wait: 25), session: session);
  static final SmsRepository sms = SmsRepository(const NativeSmsSource(), store: const NativePrefsStore());
}

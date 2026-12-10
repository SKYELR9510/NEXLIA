import 'package:cupertino_ui/cupertino_ui.dart';

import '../common.dart';
import 'a11y.dart';
import 'chat_api.dart';
import 'chat_repository.dart';
import 'conversation_page.dart';
import 'palette.dart';
import 'sign_in_page.dart';

/// Empieza un chat escribiendo el número de la otra persona. No se sube la agenda.
class NewChatPage extends StatefulWidget {
  const NewChatPage({super.key, required this.chat});
  final ChatRepository chat;

  @override
  State<NewChatPage> createState() => _NewChatPageState();
}

class _NewChatPageState extends State<NewChatPage> {
  final _phone = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final conv = await widget.chat.startChat(normalizePhone(_phone.text));
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        CupertinoPageRoute<void>(
          builder: (_) => ChatConversationPage(chat: widget.chat, conversationId: conv.id),
        ),
      );
    } on ChatError catch (e) {
      if (mounted) setState(() => _error = _explain(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _explain(ChatError e) => switch (e) {
    ChatRejectedError(status: 404) => 'Ese número todavía no usa NEXLIA Chat.',
    ChatRejectedError(status: 400) => 'Revisa el número. No puede ser el tuyo.',
    ChatServerError(status: 429) => 'Demasiados intentos. Prueba más tarde.',
    ChatNetworkError() => 'Sin conexión. Revisa tu internet.',
    ChatAuthError() => 'Tu sesión caducó. Vuelve a iniciar sesión.',
    _ => 'No se pudo abrir el chat. Inténtalo de nuevo.',
  };

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: groupedBg(context),
      navigationBar: CupertinoNavigationBar(
        middle: Text('Nuevo chat', style: TextStyle(color: labelColor(context))),
        previousPageTitle: 'Mensajes',
        backgroundColor: groupedBg(context),
        border: null,
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          children: [
            Text(
              'Escribe el número de la persona. Tiene que usar NEXLIA Chat.',
              style: TextStyle(fontSize: 15, height: 1.3, color: secondaryColor(context)),
            ),
            const SizedBox(height: 16),
            Semantics(
              label: 'Número de celular',
              textField: true,
              child: CupertinoTextField(
                controller: _phone,
                placeholder: 'Número de celular',
                keyboardType: TextInputType.phone,
                maxLength: 20,
                autofocus: true,
                onSubmitted: (_) => _start(),
                style: TextStyle(fontSize: 20, color: labelColor(context)),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(color: cardColor(context), borderRadius: BorderRadius.circular(14)),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Semantics(
                  liveRegion: true,
                  child: Text(_error!, style: TextStyle(fontSize: 14, color: failedInk(context))),
                ),
              ),
            const SizedBox(height: 16),
            ActionButton(
              text: _busy ? 'Un momento…' : 'Empezar chat',
              color: chatSolid(context),
              onPressed: _busy ? null : _start,
            ),
          ],
        ),
      ),
    );
  }
}

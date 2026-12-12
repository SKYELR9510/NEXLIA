import 'package:cupertino_ui/cupertino_ui.dart';

import '../common.dart';
import 'a11y.dart';
import 'chat_session.dart';
import 'palette.dart';

/// Convierte lo escrito en formato internacional. Un celular peruano de 9 cifras recibe +51.
String normalizePhone(String input) {
  final s = input.replaceAll(RegExp(r'[^0-9+]'), '');
  if (RegExp(r'^9[0-9]{8}$').hasMatch(s)) return '+51$s';
  return s;
}

/// Inicio de sesión en dos pasos: número y código recibido por SMS.
class SignInPage extends StatefulWidget {
  const SignInPage({super.key, required this.session});
  final ChatSession session;

  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  String? _challenge;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on SignInError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _askCode() => _run(() async {
    final id = await widget.session.requestCode(normalizePhone(_phone.text));
    if (mounted) setState(() => _challenge = id);
  });

  Future<void> _enter() => _run(() async {
    await widget.session.signIn(_challenge!, _code.text.trim());
    if (mounted) Navigator.of(context).pop();
  });

  @override
  Widget build(BuildContext context) {
    final asking = _challenge == null;
    return CupertinoPageScaffold(
      backgroundColor: groupedBg(context),
      navigationBar: CupertinoNavigationBar(
        middle: Text('Iniciar sesión', style: TextStyle(color: labelColor(context))),
        previousPageTitle: 'Mensajes',
        backgroundColor: groupedBg(context),
        border: null,
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          children: [
            Text(
              asking ? 'Tu número de celular' : 'Escribe el código',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: labelColor(context)),
            ),
            const SizedBox(height: 8),
            Text(
              asking
                  ? 'Después te pediremos un código de 6 cifras para comprobar que es tuyo.'
                  : 'Código de 6 cifras para ${normalizePhone(_phone.text)}. Caduca en 5 minutos.',
              style: TextStyle(fontSize: 15, height: 1.3, color: secondaryColor(context)),
            ),
            const SizedBox(height: 16),
            if (asking)
              _field(context, _phone, 'Número de celular', TextInputType.phone, 20, _askCode)
            else
              _field(context, _code, 'Código de 6 cifras', TextInputType.number, 6, _enter),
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
              text: _busy ? 'Un momento…' : (asking ? 'Enviar código' : 'Entrar'),
              color: chatSolid(context),
              onPressed: _busy ? null : (asking ? _askCode : _enter),
            ),
            if (!asking)
              ActionButton(
                text: 'Cambiar número',
                color: chatInk(context),
                filled: false,
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _challenge = null;
                        _error = null;
                        _code.clear();
                      }),
              ),
          ],
        ),
      ),
    );
  }

  Widget _field(
    BuildContext context,
    TextEditingController controller,
    String label,
    TextInputType keyboard,
    int maxLength,
    VoidCallback onSubmit,
  ) {
    return Semantics(
      label: label,
      textField: true,
      child: CupertinoTextField(
        key: ValueKey(label),
        controller: controller,
        placeholder: label,
        keyboardType: keyboard,
        maxLength: maxLength,
        autocorrect: false,
        onSubmitted: (_) => onSubmit(),
        style: TextStyle(fontSize: 20, color: labelColor(context)),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(color: cardColor(context), borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
}

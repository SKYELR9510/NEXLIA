import 'package:cupertino_ui/cupertino_ui.dart';

import 'native.dart';
import 'sim_choice.dart';

export 'core/design/components.dart';
export 'core/design/theme.dart';
export 'core/navigation.dart';

/// Número que se está escribiendo en el teclado (compartido entre pantallas).
final ValueNotifier<String> dialText = ValueNotifier<String>('');

/// Pestaña activa: 0 Teléfono, 1 Contactos, 2 Recientes, 3 Mensajes, 4 Más.
/// (El Buzón de voz está en Más desde la Fase 1.)
final ValueNotifier<int> homeTab = ValueNotifier<int>(0);

/// Personalización de la pantalla de llamada.
class CallStyle {
  /// Imagen de fondo de la pantalla de llamada ('' = fondo azul de NEXLIA).
  static final ValueNotifier<String> background = ValueNotifier<String>('');

  /// Video que se reproduce cuando entra una llamada ('' = ninguno).
  static final ValueNotifier<String> ringVideo = ValueNotifier<String>('');

  /// Archivo de audio propio como tono de llamada ('' = tono del teléfono).
  static final ValueNotifier<String> ringTone = ValueNotifier<String>('');

  /// Si el video suena en lugar del tono de llamada.
  static final ValueNotifier<bool> ringSound = ValueNotifier<bool>(true);

  static Future<void> load() async {
    background.value = await Native.getPref('call_bg') ?? '';
    ringVideo.value = await Native.getPref('ring_video') ?? '';
    ringTone.value = await Native.getPref('ring_tone') ?? '';
    ringSound.value = (await Native.getPref('ring_video_sound') ?? '1') == '1';
  }

  static void setBackground(String path) {
    background.value = path;
    Native.setPref('call_bg', path);
  }

  static void setRingVideo(String path) {
    ringVideo.value = path;
    Native.setPref('ring_video', path);
  }

  static void setRingTone(String path) {
    ringTone.value = path;
    Native.setPref('ring_tone', path);
  }

  static void setRingSound(bool on) {
    ringSound.value = on;
    Native.setPref('ring_video_sound', on ? '1' : '0');
  }
}

/// Espacio que ocupa la barra inferior, incluida la barra de navegación del sistema.
double barSpace(BuildContext c) => 68 + MediaQuery.of(c).padding.bottom;

String _two(int n) => n.toString().padLeft(2, '0');

String formatWhen(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return '${_two(d.hour)}:${_two(d.minute)}';
  if (diff == 1) return 'Ayer';
  if (diff < 7) {
    const names = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
    return names[d.weekday - 1];
  }
  return '${_two(d.day)}/${_two(d.month)}/${d.year % 100}';
}

String formatWhenLong(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(DateTime(d.year, d.month, d.day)).inDays;
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final t = '$h:${_two(d.minute)} ${d.hour < 12 ? 'a. m.' : 'p. m.'}';
  if (diff == 0) return 'Hoy, $t';
  if (diff == 1) return 'Ayer, $t';
  if (diff < 7) {
    const names = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
    return '${names[d.weekday - 1]}, $t';
  }
  return '${_two(d.day)}/${_two(d.month)}/${d.year % 100}';
}

String formatTime(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$h:${_two(d.minute)} ${d.hour < 12 ? 'a. m.' : 'p. m.'}';
}

String formatDay(DateTime d) {
  final now = DateTime.now();
  final diff = DateTime(now.year, now.month, now.day).difference(DateTime(d.year, d.month, d.day)).inDays;
  if (diff == 0) return 'Hoy';
  if (diff == 1) return 'Ayer';
  const days = ['Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'];
  const months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
  return '${days[d.weekday - 1]} ${d.day} de ${months[d.month - 1]}';
}

String formatDuration(int seconds) {
  final m = seconds ~/ 60, s = seconds % 60;
  if (m >= 60) return '${m ~/ 60}:${_two(m % 60)}:${_two(s)}';
  return '${_two(m)}:${_two(s)}';
}

Future<void> showMessage(BuildContext context, String title, [String? body]) {
  return showCupertinoDialog<void>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title),
      content: body == null ? null : Text(body),
      actions: [
        CupertinoDialogAction(isDefaultAction: true, onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, String title, String action) async {
  final r = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title),
      actions: [
        CupertinoDialogAction(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// Pide uno o dos textos. Devuelve null si se cancela.
Future<List<String>?> askText(
  BuildContext context,
  String title, {
  required List<String> hints,
  List<String>? initial,
  List<TextInputType>? types,
}) async {
  final ctrls = [
    for (var i = 0; i < hints.length; i++)
      TextEditingController(text: initial != null && i < initial.length ? initial[i] : ''),
  ];
  final ok = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < hints.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: CupertinoTextField(
                controller: ctrls[i],
                placeholder: hints[i],
                autofocus: i == 0,
                keyboardType: types != null && i < types.length ? types[i] : TextInputType.text,
              ),
            ),
        ],
      ),
      actions: [
        CupertinoDialogAction(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Guardar'),
        ),
      ],
    ),
  );
  if (ok != true) return null;
  return ctrls.map((c) => c.text.trim()).toList();
}

/// Resultado de [saveContact].
enum ContactSaveResult { saved, openedEditor, failed }

/// Guarda un contacto nuevo y nunca falla en silencio:
/// 1. lo guarda directamente (en la cuenta de contactos que use el teléfono);
/// 2. si falta el permiso, lo pide una vez y vuelve a intentarlo;
/// 3. si el teléfono no deja guardarlo, abre el editor de contactos del sistema
///    con el nombre y el número ya escritos, y lo explica.
Future<ContactSaveResult> saveContact(
  BuildContext context,
  String name,
  String number, {
  Future<String> Function(String, String)? add,
  Future<bool> Function()? askPermission,
  Future<bool> Function(String, String)? openEditor,
  Future<void> Function()? reload,
}) async {
  add ??= Native.addContact;
  reload ??= AppData.i.reload;
  askPermission ??= Native.requestPermissions;
  openEditor ??= Native.openContactEditor;
  final n = name.trim(), p = number.trim();
  if (n.isEmpty || p.isEmpty) return ContactSaveResult.failed;
  var r = await add(n, p);
  if (r == 'permission') {
    await askPermission();
    r = await add(n, p);
  }
  if (r == 'ok') {
    await reload();
    return ContactSaveResult.saved;
  }
  if (await openEditor(n, p)) {
    if (context.mounted) {
      await showMessage(
        context,
        'Termina de guardar el contacto',
        r == 'permission'
            ? 'NEXLIA no tiene permiso para guardar contactos. Se abrió el editor de contactos del teléfono con los datos ya escritos.'
            : 'El teléfono no dejó guardar el contacto desde NEXLIA. Se abrió su editor de contactos con los datos ya escritos.',
      );
    }
    return ContactSaveResult.openedEditor;
  }
  if (context.mounted) {
    await showMessage(
      context,
      'No se pudo guardar el contacto',
      'Revisa en Ajustes que NEXLIA tenga permiso de Contactos e inténtalo de nuevo.',
    );
  }
  return ContactSaveResult.failed;
}

/// Punto único para iniciar llamadas desde NEXLIA.
/// Con dos o más SIM, elige la cuenta ANTES de placeCall (selector previo o SIM
/// guardada), aunque Android tenga una SIM predeterminada. Con una SIM, igual que antes.
Future<void> callNumber(BuildContext context, String number) async {
  number = number.trim();
  if (number.isEmpty) return;

  var sims = await Native.getSimAccounts();
  AppData.i.sims = sims;
  final pref = await SimPreference.get();
  final decision = decideSim(sims, pref);

  var account = '';
  if (decision.kind == SimDecisionKind.useSaved) {
    account = decision.account;
  } else if (decision.kind == SimDecisionKind.ask) {
    // La SIM guardada ya no existe: se olvida para no volver a intentarla.
    if (decision.staleSaved) await SimPreference.set(simAsk);
    if (!context.mounted) return;
    final pick = await showSimPicker(context, sims, number: number, stale: decision.staleSaved);
    if (pick == null) return;
    account = pick.key;
    if (pick.remember) await SimPreference.set(pick.key);
  }

  var status = await Native.placeCall(number, account: account);

  if (status == 'sim_unavailable') {
    // La SIM desapareció entre la elección y la llamada: se vuelve a preguntar una vez.
    if (account == await SimPreference.get()) await SimPreference.set(simAsk);
    sims = await Native.getSimAccounts();
    AppData.i.sims = sims;
    if (sims.length < 2) {
      status = await Native.placeCall(number);
    } else {
      if (!context.mounted) return;
      final pick = await showSimPicker(context, sims, number: number, stale: true);
      if (pick == null) return;
      if (pick.remember) await SimPreference.set(pick.key);
      status = await Native.placeCall(number, account: pick.key);
    }
  }

  final ok = status == 'ok';
  if (!ok && context.mounted) {
    await showMessage(
      context,
      'No se pudo llamar',
      'Revisa que la app tenga permiso de Teléfono y que sea la app de llamadas predeterminada.',
    );
  }
}

/// Acciones comunes sobre un número: bloquear y reportar.
Future<void> blockFlow(BuildContext context, String number) async {
  await Native.blockNumber(number);
  if (context.mounted) await showMessage(context, 'Número bloqueado', number);
}

Future<void> reportFlow(BuildContext context, String number) async {
  final r = await askText(context, 'Reportar como spam', hints: ['Etiqueta (ej. ventas, cobranza, estafa)']);
  if (r == null) return;
  await Native.blockNumber(number);
  final sent = await Native.reportSpam(number, r[0]);
  if (context.mounted) {
    await showMessage(
      context,
      'Número bloqueado',
      sent
          ? 'También se envió el reporte a la base en línea.'
          : 'No se envió a la base en línea (sin servidor configurado o sin conexión).',
    );
  }
}

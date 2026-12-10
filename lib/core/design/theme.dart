/// Tema de la app: apariencia elegida por el usuario y colores según claro u oscuro.
library;

import 'package:cupertino_ui/cupertino_ui.dart';

import '../../native.dart';
import 'tokens.dart';

/// Apariencia elegida por el usuario.
class AppTheme {
  /// 0 automático (sigue al teléfono), 1 claro, 2 oscuro.
  static final ValueNotifier<int> mode = ValueNotifier<int>(0);
  static final ValueNotifier<int> accent = ValueNotifier<int>(0);
  static const List<Color> accents = [Brand.electric, Brand.blue700, Brand.slate700, Brand.slate400];

  static Future<void> load() async {
    mode.value = int.tryParse(await Native.getPref('theme_mode') ?? '') ?? 0;
    final a = int.tryParse(await Native.getPref('theme_accent') ?? '') ?? 0;
    accent.value = a >= 0 && a < accents.length ? a : 0;
  }

  static void setMode(int m) {
    mode.value = m;
    Native.setPref('theme_mode', '$m');
  }

  static void setAccent(int a) {
    accent.value = a;
    Native.setPref('theme_accent', '$a');
  }
}

/// Degradado de marca: del celeste del icono al color de tema elegido.
LinearGradient brandGradient(BuildContext c) {
  final a = accentColor(c);
  return LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color.lerp(a, Brand.cyan, 0.65)!, a],
  );
}

String callKind(CallEntry e) {
  switch (e.type) {
    case 1:
      return 'Entrante';
    case 2:
      return 'Saliente';
    case 3:
      return 'Perdida';
    case 5:
      return 'Rechazada';
    case 6:
      return 'Bloqueada';
    default:
      return 'Llamada';
  }
}

IconData callIcon(CallEntry e) =>
    e.missed ? CupertinoIcons.xmark : (e.type == 2 ? CupertinoIcons.arrow_up_right : CupertinoIcons.arrow_down_left);

Color callColor(BuildContext c, CallEntry e) =>
    e.missed ? Brand.danger : (e.type == 2 ? secondaryColor(c) : Brand.success);

/// Encabezado y pie pequeños para las secciones agrupadas.
bool isDark(BuildContext c) => CupertinoTheme.brightnessOf(c) == Brightness.dark;
Color accentColor(BuildContext c) => CupertinoTheme.of(c).primaryColor;
Color bgColor(BuildContext c) => isDark(c) ? Brand.navy950 : Brand.white;
Color groupedBg(BuildContext c) => isDark(c) ? Brand.navy950 : Brand.lightGrouped;
Color cardColor(BuildContext c) => isDark(c) ? Brand.darkCard : Brand.white;
Color fillColor(BuildContext c) => isDark(c) ? Brand.darkFill : Brand.lightFill;
Color labelColor(BuildContext c) => isDark(c) ? Brand.white : Brand.inkLight;
Color secondaryColor(BuildContext c) => isDark(c) ? Brand.mutedDark : Brand.mutedLight;
Color separatorColor(BuildContext c) => isDark(c) ? Brand.separatorDark : Brand.separatorLight;

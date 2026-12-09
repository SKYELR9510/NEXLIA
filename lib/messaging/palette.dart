import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/design/tokens.dart';

import '../common.dart';

// Colores de mensajería con contraste comprobado (WCAG 2.1 AA: 4,5:1 para texto normal).
// El acento lo elige el usuario (Más > Apariencia), así que los fondos sólidos se
// oscurecen si con ese acento el texto blanco no llega a 4,5:1.

double _lin(double c) => c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double luminance(Color c) => 0.2126 * _lin(c.r) + 0.7152 * _lin(c.g) + 0.0722 * _lin(c.b);

/// Relación de contraste WCAG entre dos colores opacos.
double contrastRatio(Color a, Color b) {
  final x = luminance(a), y = luminance(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// Mezcla [fg] con opacidad [alpha] sobre [bg] (para fondos tintados).
Color over(Color fg, double alpha, Color bg) => Color.lerp(bg, fg.withValues(alpha: 1), alpha)!;

/// Oscurece [bg] hasta que [fg] alcance [min] de contraste.
Color solidFor(Color bg, {Color fg = Brand.white, double min = 4.5}) {
  var c = bg.withValues(alpha: 1);
  for (var i = 0; i < 20 && contrastRatio(fg, c) < min; i++) {
    c = Color.lerp(c, Brand.black, 0.08)!;
  }
  return c;
}

const _white = Brand.white;

/// Fondo sólido de NEXLIA Chat (burbuja propia, botón Enviar, contador) con texto blanco legible.
Color chatSolid(BuildContext c) => solidFor(accentColor(c));

/// Texto y etiquetas de NEXLIA Chat sobre fondo de pantalla o tinte.
Color chatInk(BuildContext c) => isDark(c) ? Brand.chatInkDark : Brand.chatInkLight;

/// Verde de SMS: sólido (fondos con texto blanco) y tinta (texto sobre tinte).
const smsSolid = Brand.smsSolid;
Color smsInk(BuildContext c) => isDark(c) ? Brand.smsInkDark : Brand.smsInkLight;

/// Etiqueta PRUEBA.
Color demoInk(BuildContext c) => isDark(c) ? Brand.demoInkDark : Brand.demoInkLight;
const demoTint = Brand.demoTint;

/// Mensaje no enviado: fondo con texto blanco y color de icono de aviso.
const failedSolid = Brand.failedSolid;
Color failedInk(BuildContext c) => isDark(c) ? Brand.failedInkDark : Brand.failedInkLight;

/// Opacidad del tinte de los avisos: con 0,08 el texto secundario supera 4,5:1 con todos los acentos.
const bannerTint = 0.08;

/// Texto sobre fondos sólidos.
const onSolid = _white;

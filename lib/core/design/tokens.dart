import 'package:flutter/painting.dart';

/// Tokens de color de NEXLIA, tomados del icono: azul marino como superficie,
/// azul eléctrico para acciones, cian para señal y neutros para legibilidad.
///
/// Prohibido introducir morado o rosado como color de marca
/// (docs/ARQUITECTURA_NEXLIA.md §2). Ninguna pantalla debe escribir `Color(0x…)`:
/// se añade aquí un token con nombre y se usa desde la pantalla.
abstract final class Brand {
  // --- Marca ---
  static const Color electric = Color(0xFF1466FF);
  static const Color blue700 = Color(0xFF0B3FA8);
  static const Color cyan = Color(0xFF19E3FF);
  static const Color cyanDeep = Color(0xFF00B8D9);
  static const Color blueSystem = Color(0xFF0A84FF);
  static const Color slate700 = Color(0xFF34436B);
  static const Color slate400 = Color(0xFF7C8DB5);

  // --- Azul marino (superficies y fondos de pantalla de llamada) ---
  static const Color navy800 = Color(0xFF0A2A6E);
  static const Color navy700 = Color(0xFF0B2F7A);
  static const Color navy950 = Color(0xFF050A16);
  static const Color navy980 = Color(0xFF030814);
  static const Color navy990 = Color(0xFF040A18);

  // --- Superficies y texto, tema claro ---
  static const Color lightGrouped = Color(0xFFF4F7FC);
  static const Color lightFill = Color(0xFFEAF0FA);
  static const Color inkLight = Color(0xFF0B1B3A);
  static const Color mutedLight = Color(0xFF5E6B85);
  static const Color separatorLight = Color(0x16000000);

  // --- Superficies y texto, tema oscuro ---
  static const Color darkCard = Color(0xFF101A2E);
  static const Color darkFill = Color(0xFF16213A);
  static const Color mutedDark = Color(0xFF93A0BC);
  static const Color separatorDark = Color(0x22FFFFFF);

  // --- Neutros y transparencias ---
  static const Color white = Color(0xFFFFFFFF);
  static const Color black = Color(0xFF000000);
  static const Color transparent = Color(0x00000000);
  static const Color white18 = Color(0x2EFFFFFF);
  static const Color white20 = Color(0x33FFFFFF);
  static const Color white60 = Color(0x99FFFFFF);
  static const Color white70 = Color(0xB3FFFFFF);
  static const Color white80 = Color(0xCCFFFFFF);
  static const Color white90 = Color(0xE6FFFFFF);
  static const Color black20 = Color(0x33000000);
  static const Color black60 = Color(0x99000000);
  static const Color black70 = Color(0xB3000000);

  // --- Estados ---
  static const Color danger = Color(0xFFFF3B30);
  static const Color dangerSoft = Color(0xFFFF6961);
  static const Color dangerTint = Color(0x22FF3B30);
  static const Color dangerOverlay = Color(0x33FF453A);
  static const Color success = Color(0xFF12B83C);
  static const Color successBright = Color(0xFF1FC24A);
  static const Color successLight = Color(0xFF3EE06A);
  static const Color successGlow = Color(0x5512B83C);
  static const Color teal = Color(0xFF12B886);
  static const Color warning = Color(0xFFFF9F0A);
  static const Color favorite = Color(0xFFFFB300);

  /// Verde de marca de terceros (acceso a WhatsApp); no es color de NEXLIA.
  static const Color whatsapp = Color(0xFF25D366);
  // Mensajería (tonos ajustados para contraste AA)
  static const Color chatInkLight = Color(0xFF0B4FD1);
  static const Color chatInkDark = Color(0xFF6FA0FF);
  static const Color smsSolid = Color(0xFF0A7C5C);
  static const Color smsInkLight = Color(0xFF07694D);
  static const Color smsInkDark = Color(0xFF4ADBA8);
  static const Color demoInkLight = Color(0xFF9A4A00);
  static const Color demoInkDark = Color(0xFFFFB35C);
  static const Color demoTint = Color(0xFFFF9500);
  static const Color failedSolid = Color(0xFFC62828);
  static const Color failedInkLight = Color(0xFFD70015);
  static const Color failedInkDark = Color(0xFFFF6B60);

}

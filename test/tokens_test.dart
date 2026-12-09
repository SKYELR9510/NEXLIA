import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// Todos los colores de `Brand`, leídos de su código fuente para no mantener una lista aparte.
List<MapEntry<String, Color>> brandColors() {
  final src = File('lib/core/design/tokens.dart').readAsStringSync();
  final re = RegExp(r'static const Color (\w+) = Color\(0x([0-9A-Fa-f]{8})\)');
  return [
    for (final m in re.allMatches(src)) MapEntry(m.group(1)!, Color(int.parse(m.group(2)!, radix: 16))),
  ];
}

void main() {
  test('los tokens se leen del código y son los esperados', () {
    final c = brandColors();
    expect(c.length, greaterThan(40));
    expect(c.any((e) => e.key == 'electric'), isTrue);
  });

  test('ningún token de marca es morado ni rosado (docs/ARQUITECTURA §2)', () {
    for (final e in brandColors()) {
      final hsv = HSVColor.fromColor(e.value);
      // Sin color apreciable (grises, transparencias, blanco/negro): no tiene tono.
      if (hsv.saturation < 0.2 || hsv.value < 0.15 || e.value.a < 0.1) continue;
      final h = hsv.hue;
      // Morado y rosado: de violeta (255°) a magenta/rosa (345°).
      expect(h >= 255 && h <= 345, isFalse, reason: '${e.key} tiene tono $h°: es morado o rosado');
    }
  });

  test('las pantallas no escriben colores literales: usan Brand', () {
    final bad = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final p = f.path.split(Platform.pathSeparator).join('/');
      if (!p.endsWith('.dart') || p.endsWith('core/design/tokens.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (RegExp(r'Color\(\s*0x').hasMatch(lines[i])) bad.add('$p:${i + 1}');
      }
    }
    expect(bad, isEmpty, reason: 'Usa un token de lib/core/design/tokens.dart:\n${bad.join('\n')}');
  });
}

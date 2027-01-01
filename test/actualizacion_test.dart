// Aviso de actualización: comparación de versiones, lectura de GitHub y cuándo avisar.
import 'package:flutter_test/flutter_test.dart';
import 'package:phone/update_checker.dart';

void main() {
  group('comparar versiones', () {
    test('numérica, no alfabética', () {
      expect(compareVersions('1.0.29', '1.0.28'), greaterThan(0));
      expect(compareVersions('1.0.100', '1.0.99'), greaterThan(0));
      expect(compareVersions('1.0.28', '1.0.28'), 0);
      expect(compareVersions('1.0.27', '1.0.28'), lessThan(0));
    });
    test('ignora la v, el número de compilación y las partes que faltan', () {
      expect(compareVersions('v1.0.28', '1.0.28'), 0);
      expect(compareVersions('1.0.28+28', '1.0.28'), 0);
      expect(compareVersions('1.1', '1.0.99'), greaterThan(0));
      expect(versionParts('v2.0.x'), [2, 0, 0]);
    });
  });

  group('leer la respuesta de GitHub', () {
    final ok = {
      'tag_name': 'v1.0.29',
      'html_url': 'https://github.com/SKYELR9510/NEXLIA/releases/tag/v1.0.29',
      'assets': [
        {'name': 'notas.txt', 'browser_download_url': 'https://github.com/x/notas.txt'},
        {
          'name': 'NEXLIA.apk',
          'browser_download_url': 'https://github.com/SKYELR9510/NEXLIA/releases/download/v1.0.29/NEXLIA.apk',
        },
      ],
    };

    test('toma la versión y el enlace del APK', () {
      final r = parseRelease(ok)!;
      expect(r.version, '1.0.29');
      expect(r.downloadUrl, endsWith('/v1.0.29/NEXLIA.apk'));
      expect(r.pageUrl, endsWith('/tag/v1.0.29'));
    });

    test('sin APK: abre la página de la versión', () {
      final r = parseRelease({...ok, 'assets': []})!;
      expect(r.downloadUrl, r.pageUrl);
    });

    test('solo acepta descargas de github.com', () {
      final r = parseRelease({
        ...ok,
        'html_url': 'https://otro.example.invalid/x',
        'assets': [
          {'name': 'NEXLIA.apk', 'browser_download_url': 'https://otro.example.invalid/NEXLIA.apk'},
        ],
      })!;
      expect(r.downloadUrl, releasesPage);
      expect(r.pageUrl, releasesPage);
    });

    test('borradores, prerreleases y respuestas inválidas no cuentan', () {
      expect(parseRelease({...ok, 'draft': true}), isNull);
      expect(parseRelease({...ok, 'prerelease': true}), isNull);
      expect(parseRelease({'message': 'Not Found'}), isNull);
      expect(parseRelease('texto'), isNull);
    });
  });

  group('cuándo avisar', () {
    final now = DateTime(2027, 1, 1, 12);
    const r29 = ReleaseInfo(
      version: '1.0.29',
      downloadUrl: 'https://github.com/a.apk',
      pageUrl: 'https://github.com/p',
    );

    UpdateDecision d({
      String installed = '1.0.28',
      ReleaseInfo? latest = r29,
      bool manual = false,
      String dv = '',
      DateTime? da,
    }) => decideUpdate(
      installed: installed,
      latest: latest,
      manual: manual,
      dismissedVersion: dv,
      dismissedAt: da,
      now: now,
    );

    test('hay versión nueva: avisa', () => expect(d(), UpdateDecision.showUpdate));
    test('misma versión o más antigua publicada: al día', () {
      expect(d(installed: '1.0.29'), UpdateDecision.upToDate);
      expect(d(installed: '1.0.30'), UpdateDecision.upToDate);
    });
    test('sin conexión o sin versión instalada: error (la automática no muestra nada)', () {
      expect(d(latest: null), UpdateDecision.error);
      expect(d(installed: ''), UpdateDecision.error);
    });
    test('"Más tarde" calla esa versión 24 h en la comprobación automática', () {
      expect(d(dv: '1.0.29', da: now.subtract(const Duration(hours: 2))), UpdateDecision.skip);
      expect(d(dv: '1.0.29', da: now.subtract(const Duration(hours: 25))), UpdateDecision.showUpdate);
    });
    test('una versión más nueva que la pospuesta sí avisa', () {
      expect(d(dv: '1.0.28', da: now), UpdateDecision.showUpdate);
    });
    test('"Buscar actualizaciones" avisa aunque se haya pospuesto', () {
      expect(d(manual: true, dv: '1.0.29', da: now), UpdateDecision.showUpdate);
    });
  });
}

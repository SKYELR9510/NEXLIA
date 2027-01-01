import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';

import 'native.dart';

/// Aviso de actualización: compara la versión instalada con la última publicada
/// en GitHub Releases y, si hay una más nueva, ofrece descargar el APK.
/// No instala nada por su cuenta: la descarga se abre en el navegador.

const releasesApi = 'https://api.github.com/repos/SKYELR9510/NEXLIA/releases/latest';
const releasesPage = 'https://github.com/SKYELR9510/NEXLIA/releases/latest';

/// Última versión publicada.
class ReleaseInfo {
  const ReleaseInfo({required this.version, required this.downloadUrl, required this.pageUrl});
  final String version; // p. ej. "1.0.29"
  final String downloadUrl; // APK, o la página de la versión si no hay APK
  final String pageUrl;
}

/// "v1.0.29" o "1.0.29+29" → [1, 0, 29]. Lo que no sea número cuenta como 0.
List<int> versionParts(String v) {
  final clean = v.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first.split('-').first;
  return clean.split('.').map((p) => int.tryParse(p) ?? 0).toList();
}

/// Negativo si [a] es anterior a [b], 0 si son iguales, positivo si es posterior.
int compareVersions(String a, String b) {
  final x = versionParts(a), y = versionParts(b);
  for (var i = 0; i < (x.length > y.length ? x.length : y.length); i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// Lee la respuesta de GitHub. Solo acepta descargas de github.com.
ReleaseInfo? parseRelease(Object? json) {
  if (json is! Map) return null;
  final tag = (json['tag_name'] ?? '').toString();
  if (tag.isEmpty || json['draft'] == true || json['prerelease'] == true) return null;
  final page = (json['html_url'] ?? releasesPage).toString();
  var apk = '';
  for (final a in (json['assets'] as List?) ?? const []) {
    if (a is! Map) continue;
    final name = (a['name'] ?? '').toString().toLowerCase();
    final url = (a['browser_download_url'] ?? '').toString();
    if (name.endsWith('.apk') && url.startsWith('https://github.com/')) {
      apk = url;
      break;
    }
  }
  final safePage = page.startsWith('https://github.com/') ? page : releasesPage;
  return ReleaseInfo(
    version: tag.replaceFirst(RegExp(r'^[vV]'), ''),
    downloadUrl: apk.isNotEmpty ? apk : safePage,
    pageUrl: safePage,
  );
}

/// Consulta la última versión publicada. null si no hay conexión o GitHub no responde.
Future<ReleaseInfo?> fetchLatestRelease({Duration timeout = const Duration(seconds: 8)}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final req = await client.getUrl(Uri.parse(releasesApi)).timeout(timeout);
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    req.headers.set(HttpHeaders.userAgentHeader, 'NEXLIA-app');
    final res = await req.close().timeout(timeout);
    if (res.statusCode != 200) return null;
    final body = await res.transform(utf8.decoder).join().timeout(timeout);
    return parseRelease(jsonDecode(body));
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Qué hacer con el resultado de una comprobación.
enum UpdateDecision { showUpdate, upToDate, skip, error }

/// Regla del aviso:
/// - sin versión instalada o sin respuesta → error (en la comprobación automática no se muestra nada);
/// - la publicada no es más nueva → al día;
/// - en la comprobación automática, si el usuario pulsó "Más tarde" para esa misma versión
///   hace menos de [snooze], no se repite el aviso.
UpdateDecision decideUpdate({
  required String installed,
  required ReleaseInfo? latest,
  required bool manual,
  String dismissedVersion = '',
  DateTime? dismissedAt,
  required DateTime now,
  Duration snooze = const Duration(hours: 24),
}) {
  if (installed.isEmpty || latest == null) return UpdateDecision.error;
  if (compareVersions(latest.version, installed) <= 0) return UpdateDecision.upToDate;
  if (!manual && dismissedVersion == latest.version && dismissedAt != null && now.difference(dismissedAt) < snooze) {
    return UpdateDecision.skip;
  }
  return UpdateDecision.showUpdate;
}

const _kDismissedVersion = 'update.dismissedVersion';
const _kDismissedAt = 'update.dismissedAt';
const _kLastCheck = 'update.lastCheck';

bool _checking = false;

/// Comprueba si hay actualización y lo avisa.
/// [manual]: desde Más > Buscar actualizaciones; informa también "estás al día" o errores.
/// Automática: como mucho una vez cada 3 horas y solo avisa si hay versión nueva.
Future<void> checkForUpdate(BuildContext context, {bool manual = false}) async {
  if (_checking) return;
  _checking = true;
  try {
    final now = DateTime.now();
    if (!manual) {
      final last = DateTime.tryParse(await Native.getPref(_kLastCheck) ?? '');
      if (last != null && now.difference(last) < const Duration(hours: 3)) return;
    }
    final installed = await Native.getVersion();
    final latest = await fetchLatestRelease();
    if (latest != null) await Native.setPref(_kLastCheck, now.toIso8601String());
    final decision = decideUpdate(
      installed: installed,
      latest: latest,
      manual: manual,
      dismissedVersion: await Native.getPref(_kDismissedVersion) ?? '',
      dismissedAt: DateTime.tryParse(await Native.getPref(_kDismissedAt) ?? ''),
      now: now,
    );
    if (!context.mounted) return;
    switch (decision) {
      case UpdateDecision.showUpdate:
        await _showUpdate(context, installed, latest!);
      case UpdateDecision.upToDate:
        if (manual) await _info(context, 'NEXLIA está al día', 'Tienes la última versión (v$installed).');
      case UpdateDecision.error:
        if (manual) {
          await _info(
            context,
            'No se pudo comprobar',
            'Revisa tu conexión a Internet e inténtalo de nuevo. También puedes ver las versiones en GitHub.',
          );
        }
      case UpdateDecision.skip:
        break;
    }
  } finally {
    _checking = false;
  }
}

Future<void> _info(BuildContext context, String title, String body) => showCupertinoDialog<void>(
  context: context,
  builder: (ctx) => CupertinoAlertDialog(
    title: Text(title),
    content: Text(body),
    actions: [
      CupertinoDialogAction(isDefaultAction: true, onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
    ],
  ),
);

Future<void> _showUpdate(BuildContext context, String installed, ReleaseInfo latest) async {
  final download = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: const Text('Hay una actualización'),
      content: Text(
        'NEXLIA v${latest.version} está disponible. Tienes la v$installed.\n\n'
        'Se descargará el APK en el navegador; al abrirlo se instala encima, sin perder tus datos.',
      ),
      actions: [
        CupertinoDialogAction(onPressed: () => Navigator.pop(ctx, false), child: const Text('Más tarde')),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Descargar'),
        ),
      ],
    ),
  );
  if (download == true) {
    if (!await Native.openUrl(latest.downloadUrl)) await Native.openUrl(latest.pageUrl);
  } else {
    await Native.setPref(_kDismissedVersion, latest.version);
    await Native.setPref(_kDismissedAt, DateTime.now().toIso8601String());
  }
}

import 'chat_session.dart';

/// Mientras la app está a la vista y hay sesión, pide cambios al servidor una y otra vez
/// (cada petición espera en el servidor hasta que haya algo nuevo).
class ChatSyncer {
  ChatSyncer({
    required this.refresh,
    required this.session,
    this.pause = const Duration(seconds: 1),
    this.retry = const Duration(seconds: 10),
  }) {
    session.addListener(_onSession);
  }

  final Future<bool> Function() refresh;
  final ChatSession session;

  /// Entre una petición correcta y la siguiente, y tras un fallo.
  final Duration pause;
  final Duration retry;

  bool _wanted = false;
  int _loop = 0; // cada arranque invalida el bucle anterior
  bool _running = false;

  bool get isRunning => _running;

  void start() {
    _wanted = true;
    _onSession();
  }

  void stop() {
    _wanted = false;
    _loop++;
    _running = false;
  }

  void _onSession() {
    if (!_wanted || !session.isSignedIn) {
      _loop++;
      _running = false;
    } else if (!_running) {
      _running = true;
      _run(++_loop);
    }
  }

  Future<void> _run(int loop) async {
    while (loop == _loop) {
      var ok = false;
      try {
        ok = await refresh();
      } catch (_) {
        // Por ejemplo, un fallo al guardar en el teléfono: se reintenta.
      }
      if (loop != _loop) return;
      await Future<void>.delayed(ok ? pause : retry);
    }
  }
}

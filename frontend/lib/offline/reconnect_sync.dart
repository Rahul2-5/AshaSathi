import 'dart:async';

/// Coalesces noisy connectivity events and gives the backend a short window to
/// become reachable. A real conflict is not a retryable transport failure.
class ReconnectSync {
  ReconnectSync(
    this._attempt, {
    this.delays = const [
      Duration(milliseconds: 500),
      Duration(seconds: 2),
      Duration(seconds: 6),
    ],
  }) : assert(delays.isNotEmpty);

  final Future<bool> Function() _attempt;
  final List<Duration> delays;
  Timer? _timer;
  int _generation = 0;
  bool _disposed = false;

  void request() {
    if (_disposed) return;
    cancel();
    _schedule(_generation, 0);
  }

  void cancel() {
    _generation++;
    _timer?.cancel();
  }

  void _schedule(int generation, int index) {
    _timer = Timer(delays[index], () async {
      final completed = await _attempt();
      if (_disposed || generation != _generation || completed) return;
      if (index + 1 < delays.length) _schedule(generation, index + 1);
    });
  }

  void dispose() {
    _disposed = true;
    cancel();
  }
}

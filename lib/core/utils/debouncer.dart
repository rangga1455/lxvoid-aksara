import 'dart:async';

/// Lightweight trailing-edge debouncer for search inputs so rapid typing on
/// mobile keyboards never triggers expensive list rebuilds on every keystroke.
class Debouncer {
  Debouncer({this.delay = const Duration(milliseconds: 180)});

  final Duration delay;
  Timer? _timer;

  void run(void Function() action) {
    _timer?.cancel();
    _timer = Timer(delay, action);
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    cancel();
  }
}

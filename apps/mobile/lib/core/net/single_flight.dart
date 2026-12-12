/// One background refresh at a time. On a slow network a refresh can take longer than the time between two timer
/// ticks: a tick that comes while the previous refresh is still waiting does not send a second request behind it (and
/// answers can no longer arrive out of order); the refresh runs again as soon as the previous one ends instead, so the
/// pace is the longer of the two, the answer's time or the timer's. What the person does (a tap, a send) never goes
/// through this.
class SingleFlight {
  bool _running = false;
  Future<void> Function()? _again;

  /// Whether a refresh started here has not ended yet.
  bool get running => _running;

  /// Starts [action] unless the previous one is still running, in which case [action] runs once right after it;
  /// returns its future, or null when it has to wait.
  Future<void>? run(Future<void> Function() action) {
    if (_running) {
      _again = action;
      return null;
    }
    _running = true;
    return Future.sync(action).whenComplete(() {
      _running = false;
      final again = _again;
      _again = null;
      if (again != null) run(again);
    });
  }

  /// Forgets a refresh waiting for the current one to end (the timers stop, the page closes).
  void cancel() => _again = null;
}

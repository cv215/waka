import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'stay_online_base.dart';

/// The website: no browser reads the GPS of a locked phone or of a page behind Waze, so the screen is kept lit while the
/// driver is online and Ouimoon is in front. The browser drops it whenever the page is hidden; the next position sent
/// asks for it again. A browser without it changes nothing.
class PhoneStayOnline implements StayOnline {
  const PhoneStayOnline();

  @override
  bool get reachableHidden => false;

  static web.WakeLockSentinel? _lit;
  static bool _wanted = false, _asking = false;

  @override
  Future<void> start() async {
    _wanted = true;
    if (_asking || (_lit != null && !_lit!.released) || web.document.visibilityState != 'visible') return;
    _asking = true;
    try {
      final lit = await web.window.navigator.wakeLock.request('screen').toDart;
      if (_wanted) {
        _lit = lit;
      } else {
        await lit.release().toDart;
      }
    } on Object {
      // Not offered by this browser, or refused (battery saver): the screen goes off as usual.
    } finally {
      _asking = false;
    }
  }

  @override
  Future<void> stop() async {
    _wanted = false;
    final lit = _lit;
    _lit = null;
    try { await lit?.release().toDart; } on Object { /* already released */ }
  }

  /// The page itself rings (alert_web.dart); a hidden page is reached by the website's own notification,
  /// sent by the server once he allowed it (ringForRides).
  @override
  void newRide(String title, String text, Duration left, {bool call = false}) {}
  @override
  void rideGone() {}
  @override
  void callGone() {}
}

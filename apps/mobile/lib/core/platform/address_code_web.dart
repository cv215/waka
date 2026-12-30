import 'package:web/web.dart' as web;

final _code = RegExp(r'^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$');

/// Read once, then taken off the address bar. Anything but a code is ignored.
String? takeCodeFromAddress() {
  try {
    final code = Uri.base.queryParameters['c'];
    if (code == null) return null;
    final location = web.window.location;
    // The state is the engine's own: without it, the back button no longer works and the page leaves.
    web.window.history.replaceState(web.window.history.state, '', '${location.pathname}${location.hash}');
    return _code.hasMatch(code) ? code : null;
  } catch (_) {
    return null;
  }
}

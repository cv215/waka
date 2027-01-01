import 'package:web/web.dart' as web;

import 'address_code.dart' show isSignUpPath, signUpPath;

/// Six characters: a commercial's code. Eight: a sponsor's.
final _code = RegExp(r'^(?:[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}|[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{8})$');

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

/// Whether the page was opened by the direct link to the sign-up. The address stays, so that a page the phone closed and
/// opens again comes back to the sign-up; only its final slash goes, from which the files of the map would not be found.
bool signUpAskedByAddress() {
  try {
    final location = web.window.location;
    if (!isSignUpPath(location.pathname)) return false;
    if (location.pathname != signUpPath) {
      web.window.history.replaceState(web.window.history.state, '', '$signUpPath${location.search}${location.hash}');
    }
    return true;
  } catch (_) {
    return false;
  }
}

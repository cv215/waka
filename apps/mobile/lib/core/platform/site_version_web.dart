import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// The mark the web server gives to the program of the site: another one at each delivery. Only the headers are asked for,
/// from our own server, without anything about the person. Null when there is no clear answer (no network, server restarting).
Future<String?> siteMark() async {
  try {
    final answer = await web.window.fetch('main.dart.js'.toJS,
        web.RequestInit(method: 'HEAD', cache: 'no-store', credentials: 'omit')).toDart.timeout(const Duration(seconds: 10));
    final mark = answer.ok ? answer.headers.get('ETag') : null;
    return mark == null || mark.isEmpty || mark.length > 200 ? null : mark;
  } on Object {
    return null;
  }
}

void reloadSite() => web.window.location.reload();

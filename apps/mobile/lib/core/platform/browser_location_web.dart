import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'browser_location_base.dart';

// Founder, 16 December 2026: on his iPhone, Ouimoon opened from the home screen stayed on « Autorise la position dans les
// réglages ». There the browser may say « denied » about the permission while the position itself can be read
// (developer.apple.com/forums/thread/804381), so only a real reading decides. The plugin is not used here either: its
// time limit is a thousand times too long in a browser, and it takes a lost signal for a refusal.

/// Reads the position; the browser asks its question when it may. Not [precise]: a point of the last minute is enough.
/// [within]: a place known to more metres than that is not found.
Future<(BrowserFix, double, double)> readBrowserPosition({Duration timeout = const Duration(seconds: 10), bool precise = true, double? within}) {
  final answer = Completer<(BrowserFix, double, double)>();
  // Some browsers never answer: nobody waits for ever. Long enough to read the browser's question.
  final late = Timer(timeout + const Duration(seconds: 50), () {
    if (!answer.isCompleted) answer.complete((BrowserFix.notFound, 0.0, 0.0));
  });
  void done(BrowserFix fix, [double latitude = 0, double longitude = 0]) {
    late.cancel();
    if (!answer.isCompleted) answer.complete((fix, latitude, longitude));
  }
  try {
    web.window.navigator.geolocation.getCurrentPosition(
      ((web.GeolocationPosition p) => within != null && p.coords.accuracy > within ? done(BrowserFix.notFound)
          : done(BrowserFix.found, p.coords.latitude, p.coords.longitude)).toJS,
      ((web.GeolocationPositionError e) => done(e.code == 1 ? BrowserFix.refused : BrowserFix.notFound)).toJS,
      web.PositionOptions(enableHighAccuracy: precise, timeout: timeout.inMilliseconds, maximumAge: precise ? 0 : 60000),
    );
  } catch (_) {
    done(BrowserFix.notFound);
  }
  return answer.future;
}

/// « granted », « prompt » or « denied » as the browser tells it, without asking anything; null when it does not say.
Future<String?> browserLocationState() async {
  try {
    final query = {'name': 'geolocation'}.jsify()! as JSObject;
    return (await web.window.navigator.permissions.query(query).toDart).state;
  } catch (_) {
    return null;
  }
}

BrowserDevice get browserDevice {
  final navigator = web.window.navigator, agent = navigator.userAgent;
  final app = web.window.matchMedia('(display-mode: standalone)').matches || (navigator as JSObject)['standalone'].dartify() == true;
  // An iPad may present itself as a Mac with a touch screen.
  if (RegExp('iPhone|iPad|iPod').hasMatch(agent) || (agent.contains('Macintosh') && navigator.maxTouchPoints > 1)) {
    return app ? BrowserDevice.iphoneApp : BrowserDevice.iphoneBrowser;
  }
  if (agent.contains('Android')) return app ? BrowserDevice.androidApp : BrowserDevice.androidBrowser;
  return BrowserDevice.computer;
}

WebBrowser get webBrowser => webBrowserFrom(web.window.navigator.userAgent);

void reloadPage() => web.window.location.reload();

/// Whether the browser has its own QR code reader (Chrome on Android does, Safari on iPhone does not).
bool get browserReadsQr => globalContext.has('BarcodeDetector');

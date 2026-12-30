import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

// The website's notifications (founder, 13 December 2026): standard Web Push, with the server's own public key. The
// browser keeps the subscription; the server receives it as one token (wp1.<address>.<key>.<secret>, base64url) through
// the same route as the Android app's token, and encrypts every notification for this browser only.

const _worker = '/push-sw.js';
final _id = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');

/// Android Chrome, desktop browsers; an iPhone only once Ouimoon is added to its home screen (Apple's rule).
bool get webPushSupported {
  try {
    return web.window.isSecureContext && web.window.navigator.has('serviceWorker') && globalContext.has('PushManager')
        && globalContext.has('Notification') && !_appleTab;
  } catch (_) {
    return false;
  }
}

/// Founder, 14 December 2026: on an iPhone or an iPad, never in a Safari tab, only in Ouimoon opened from the home
/// screen (an iPad may present itself as a Mac with a touch screen).
bool get _appleTab {
  final navigator = web.window.navigator;
  final agent = navigator.userAgent;
  final apple = RegExp(r'iPhone|iPad|iPod').hasMatch(agent) || (agent.contains('Macintosh') && navigator.maxTouchPoints > 1);
  if (!apple) return false;
  final homeScreen = web.window.matchMedia('(display-mode: standalone)').matches
      || (navigator as JSObject)['standalone'].dartify() == true;
  return !homeScreen;
}

bool get webPushAllowed {
  try {
    return webPushSupported && web.Notification.permission == 'granted';
  } catch (_) {
    return false;
  }
}

/// The browser's question comes first (it needs the person's touch), then the worker and the subscription.
Future<String?> webPushToken(String publicKey, {required bool ask}) async {
  if (!webPushSupported) return null;
  try {
    final key = _decode(publicKey);
    if (key == null || key.length != 65 || key[0] != 4) return null;
    if (web.Notification.permission != 'granted') {
      if (!ask || web.Notification.permission == 'denied') return null;
      final answer = (await web.Notification.requestPermission().toDart).toDart;
      if (answer != 'granted') return null;
    }
    final container = web.window.navigator.serviceWorker;
    await container.register(_worker.toJS, web.RegistrationOptions(scope: '/')).toDart;
    final registration = await container.ready.toDart;
    var subscription = await registration.pushManager.getSubscription().toDart;
    if (subscription != null && !_sameKey(subscription, key)) {
      // Made with another key (a new server key): replaced, the old one would never receive anything.
      await subscription.unsubscribe().toDart;
      subscription = null;
    }
    subscription ??= await registration.pushManager
        .subscribe(web.PushSubscriptionOptionsInit(userVisibleOnly: true, applicationServerKey: key.toJS)).toDart;
    final p256dh = subscription.getKey('p256dh'), auth = subscription.getKey('auth');
    if (p256dh == null || auth == null) return null;
    final token = 'wp1.${_encode(utf8.encode(subscription.endpoint))}.${_encode(p256dh.toDart.asUint8List())}'
        '.${_encode(auth.toDart.asUint8List())}';
    return token.length <= 4096 ? token : null;
  } catch (_) {
    return null;
  }
}

/// Signing out on a shared computer (security review of 13 December 2026): the browser's subscription ends here even when
/// the server could not be told, so nothing more reaches it; the server forgets it at its next try (410).
Future<void> webPushUnsubscribe() async {
  if (!webPushSupported) return;
  try {
    final registration = await web.window.navigator.serviceWorker.getRegistration('/').toDart;
    final subscription = registration == null ? null : await registration.pushManager.getSubscription().toDart;
    if (subscription != null) await subscription.unsubscribe().toDart;
  } catch (_) {}
}

/// The address the worker opens carries the notification's id (?n=…): read once, then taken off the address bar.
String? takeOpenedFromAddress() {
  try {
    final id = Uri.base.queryParameters['n'];
    if (id == null) return null;
    final location = web.window.location;
    web.window.history.replaceState(null, '', '${location.pathname}${location.hash}');
    return _id.hasMatch(id) ? id : null;
  } catch (_) {
    return null;
  }
}

void Function(String id)? _opened;
bool _listening = false;

/// Ouimoon already open when a notification is touched: the worker tells the page which one.
void listenOpenedNotifications(void Function(String id) opened) {
  _opened = opened;
  if (_listening || !webPushSupported) return;
  _listening = true;
  try {
    web.window.navigator.serviceWorker.addEventListener('message', ((web.MessageEvent event) {
      final data = event.data;
      if (data == null || !data.isA<JSObject>()) return;
      final id = (data as JSObject)['ouimoonOpened'];
      if (id != null && id.isA<JSString>() && _id.hasMatch((id as JSString).toDart)) _opened?.call(id.toDart);
    }).toJS);
  } catch (_) {}
}

bool _sameKey(web.PushSubscription subscription, Uint8List key) {
  final current = subscription.options.applicationServerKey;
  if (current == null) return false;
  final bytes = current.toDart.asUint8List();
  if (bytes.length != key.length) return false;
  for (var i = 0; i < bytes.length; i++) {
    if (bytes[i] != key[i]) return false;
  }
  return true;
}

String _encode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

Uint8List? _decode(String text) {
  try {
    return base64Url.decode(text.padRight((text.length + 3) ~/ 4 * 4, '='));
  } on FormatException {
    return null;
  }
}

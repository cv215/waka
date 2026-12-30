import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'staff_push.dart';

// The administration's notifications (founder, 16 December 2026): standard Web Push with the server's own public key, as
// on the website (apps/mobile/lib/features/notifications/data/web_push_web.dart). The administration has its own address,
// so its own worker and its own question from the browser.

StaffPush staffPush() => _BrowserPush.instance;

class _BrowserPush extends StaffPush {
  _BrowserPush._() { _listen(); }
  static final instance = _BrowserPush._();

  static const _worker = '/push-sw.js';
  static const _ownerKey = 'ouimoon_admin_notices_account', _deviceKey = 'ouimoon_admin_notices_device', _stoppedKey = 'ouimoon_admin_notices_stopped';
  static final _section = RegExp(r'^[A-Za-z]{3,24}$');
  static const _patience = Duration(seconds: 20);

  bool get _apple {
    final navigator = web.window.navigator, agent = navigator.userAgent;
    // An iPad may present itself as a Mac with a touch screen.
    return RegExp(r'iPhone|iPad|iPod').hasMatch(agent) || (agent.contains('Macintosh') && navigator.maxTouchPoints > 1);
  }

  bool get _homeScreen => web.window.matchMedia('(display-mode: standalone)').matches ||
      (web.window.navigator as JSObject)['standalone'].dartify() == true;

  bool get _able => web.window.isSecureContext && web.window.navigator.has('serviceWorker') &&
      globalContext.has('PushManager') && globalContext.has('Notification');

  @override
  PushReach get reach {
    try {
      if (_apple && !_homeScreen) return PushReach.homeScreen;
      if (!_able) return PushReach.none;
      return web.Notification.permission == 'denied' ? PushReach.blocked : PushReach.ready;
    } catch (_) {
      return PushReach.none;
    }
  }

  @override
  bool get apple {
    try {
      return _apple;
    } catch (_) {
      return false;
    }
  }

  @override
  bool get phone {
    try {
      return _apple || web.window.navigator.userAgent.contains('Android');
    } catch (_) {
      return false;
    }
  }

  Future<web.PushSubscription?> _subscription() async {
    final registration = await web.window.navigator.serviceWorker.getRegistration('/').toDart;
    return registration == null ? null : await registration.pushManager.getSubscription().toDart;
  }

  @override
  Future<bool> subscribed() async {
    if (reach != PushReach.ready) return false;
    try {
      return web.Notification.permission == 'granted' && await _subscription().timeout(_patience) != null;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String?> token(String publicKey, {required bool ask}) async {
    if (reach != PushReach.ready) return null;
    final Uint8List? key;
    try {
      key = _decode(publicKey);
      if (key == null || key.length != 65 || key[0] != 4) return null;
      // The browser's question comes first: it needs the person's touch.
      if (web.Notification.permission != 'granted') {
        if (!ask) return null;
        final answer = (await web.Notification.requestPermission().toDart).toDart;
        if (answer != 'granted') return null;
      }
    } catch (_) {
      return null;
    }
    String? made;
    try {
      made = await _subscribe(key).timeout(_patience);
    } catch (_) {
      // Said below.
    }
    return made ?? (throw const PushUnreachable());
  }

  Future<String?> _subscribe(Uint8List key) async {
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
  }

  @override
  Future<void> unsubscribe() async {
    try {
      if (!_able) return;
      final subscription = await _subscription().timeout(_patience);
      if (subscription != null) await subscription.unsubscribe().toDart.timeout(_patience);
    } catch (_) {
      // Already gone, or the browser refused: the server still forgets this phone on its side.
    }
  }

  static String? _read(String key) {
    try {
      return web.window.localStorage.getItem(key);
    } on Object {
      return null;
    }
  }

  @override
  String? get owner => _read(_ownerKey);
  @override
  String? get device => _read(_deviceKey);

  @override
  void remember(String? account, String? device) => _write([(_ownerKey, account), (_deviceKey, device), if (account != null) (_stoppedKey, null)]);

  @override
  String? get stopped => _read(_stoppedKey);
  @override
  set stopped(String? account) => _write([(_stoppedKey, account)]);

  static void _write(List<(String, String?)> values) {
    try {
      for (final (key, value) in values) {
        value == null ? web.window.localStorage.removeItem(key) : web.window.localStorage.setItem(key, value);
      }
    } on Object {
      // Storage blocked (private window): the next visit simply offers to turn them on again.
    }
  }

  @override
  String? takeOpening() {
    final touched = _touched;
    _touched = null;
    if (touched != null) return touched;
    try {
      final section = Uri.base.queryParameters['avis'];
      if (section == null) return null;
      final location = web.window.location;
      web.window.history.replaceState(null, '', '${location.pathname}${location.hash}');
      return _section.hasMatch(section) ? section : null;
    } catch (_) {
      return null;
    }
  }

  void Function(String section)? _opened;
  void Function()? _arrived;
  /// A notification touched while nobody was signed in on the open page: its work opens after the sign-in.
  String? _touched;

  @override
  void listen({void Function(String section)? opened, void Function()? arrived}) {
    _opened = opened;
    _arrived = arrived;
  }

  void _listen() {
    try {
      if (!_able) return;
      web.window.navigator.serviceWorker.addEventListener('message', ((web.MessageEvent event) {
        final data = event.data;
        if (data == null || !data.isA<JSObject>()) return;
        final what = (data as JSObject)['ouimoonAdmin'].dartify(), section = data['section'].dartify();
        if (what == 'arrived') _arrived?.call();
        if (what != 'open') return;
        final wanted = section is String && _section.hasMatch(section) ? section : 'notices', opened = _opened;
        opened == null ? _touched = wanted : opened(wanted);
      }).toJS);
    } catch (_) {}
  }

  static bool _sameKey(web.PushSubscription subscription, Uint8List key) {
    final current = subscription.options.applicationServerKey;
    if (current == null) return false;
    final bytes = current.toDart.asUint8List();
    if (bytes.length != key.length) return false;
    for (var i = 0; i < bytes.length; i++) {
      if (bytes[i] != key[i]) return false;
    }
    return true;
  }

  static String _encode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

  static Uint8List? _decode(String text) {
    try {
      return base64Url.decode(text.padRight((text.length + 3) ~/ 4 * 4, '='));
    } on FormatException {
      return null;
    }
  }
}

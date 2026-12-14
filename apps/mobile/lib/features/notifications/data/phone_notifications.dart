import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../../../core/app_variant.dart';
import '../../../core/presentation/preference_store.dart';
import 'notification_models.dart';
import 'web_push.dart';

/// Notifications on this phone (K45), through Firebase Cloud Messaging in the Android app, once the Firebase project of
/// Ouimoon is given at build time (--dart-define FIREBASE_API_KEY, FIREBASE_APP_ID, FIREBASE_SENDER_ID,
/// FIREBASE_PROJECT_ID: public identifiers, not secrets). On the website (founder, 13 December 2026), standard Web Push.
abstract interface class PhoneNotifications {
  /// Whether this phone can receive Ouimoon's notifications at all.
  bool get available;
  /// Asks the phone's permission when needed; the token, or null when the person refused or it failed.
  Future<String?> enable();
  /// The token when the permission is already given, without asking anything.
  Future<String?> currentToken();
}

const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
const _appId = String.fromEnvironment('FIREBASE_APP_ID');
const _senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');

class FirebasePhoneNotifications implements PhoneNotifications {
  const FirebasePhoneNotifications();

  @override
  bool get available => !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      && _apiKey.isNotEmpty && _appId.isNotEmpty && _senderId.isNotEmpty && _projectId.isNotEmpty;

  static Future<void>? _started;
  static Future<void> _start() => _started ??= Firebase.initializeApp(
      options: const FirebaseOptions(apiKey: _apiKey, appId: _appId, messagingSenderId: _senderId, projectId: _projectId));

  @override
  Future<String?> enable() async {
    if (!available) return null;
    try {
      await _start();
      final settings = await FirebaseMessaging.instance.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) return null;
      // The registration token of FCM's HTTP v1 « message.token » (the server's contract). The newer installation-id
      // registration (register, onRegistered) is not used until the server's send path is moved to it.
      // ignore: deprecated_member_use
      return _checked(await FirebaseMessaging.instance.getToken());
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> currentToken() async {
    if (!available) return null;
    try {
      await _start();
      final settings = await FirebaseMessaging.instance.getNotificationSettings();
      if (settings.authorizationStatus != AuthorizationStatus.authorized) return null;
      // The registration token of FCM's HTTP v1 « message.token » (the server's contract). The newer installation-id
      // registration (register, onRegistered) is not used until the server's send path is moved to it.
      // ignore: deprecated_member_use
      return _checked(await FirebaseMessaging.instance.getToken());
    } catch (_) {
      return null;
    }
  }

  static String? _checked(String? token) => token != null && pushTokenPattern.hasMatch(token) ? token : null;
}

/// The phone or browser the app runs in: Firebase in the Android app, standard Web Push on the website.
class DevicePhoneNotifications implements PhoneNotifications {
  const DevicePhoneNotifications();
  PhoneNotifications get _actual => kIsWeb ? const WebPhoneNotifications() : const FirebasePhoneNotifications();
  @override
  bool get available => _actual.available;
  @override
  Future<String?> enable() => _actual.enable();
  @override
  Future<String?> currentToken() => _actual.currentToken();
}

/// The website, on the client side only (never chauffeur.*), once the server's public key is read ([publicKey]).
class WebPhoneNotifications implements PhoneNotifications {
  const WebPhoneNotifications();
  /// The server's public Web Push key, read once after sign-in, so that the browser's question comes right at the touch.
  static String? publicKey;
  @override
  bool get available => kIsWeb && appVariant.rides && publicKey != null && webPushSupported;
  @override
  Future<String?> enable() async {
    final key = publicKey;
    return key == null || !available ? null : webPushToken(key, ask: true);
  }
  @override
  Future<String?> currentToken() async {
    final key = publicKey;
    return key == null || !available || !webPushAllowed ? null : webPushToken(key, ask: false);
  }
}

final _notificationId = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');

/// The id of a touched notification, from what Firebase hands over: only a well-formed id, whatever else the
/// notification carries (a kind this version does not know, nothing at all, odd values): never an error.
String? notificationIdFrom(Map<String, dynamic>? data) {
  final id = data?['id'];
  return id is String && _notificationId.hasMatch(id) ? id : null;
}
bool _androidListening = false;

/// The activity notification the app was opened from, and those touched while it runs (their id only): in the
/// Android app from Firebase, on the website from the address and from the worker.
Future<void> listenNotificationOpenings(void Function(String id) opened) async {
  if (kIsWeb) {
    final first = takeOpenedFromAddress();
    if (first != null) opened(first);
    listenOpenedNotifications(opened);
    return;
  }
  if (!const FirebasePhoneNotifications().available || _androidListening) return;
  _androidListening = true;
  void take(RemoteMessage? message) {
    final id = notificationIdFrom(message?.data);
    if (id != null) opened(id);
  }
  try {
    await FirebasePhoneNotifications._start();
    take(await FirebaseMessaging.instance.getInitialMessage());
    FirebaseMessaging.onMessageOpenedApp.listen(take);
  } catch (_) {}
}

/// Founder, 13 December 2026: the question about notifications comes after a first useful action (a price shown, a
/// route looked for), never when the app opens. Each such action counts here; the home screen listens.
final ValueNotifier<int> usefulActions = ValueNotifier(0);
void markUsefulAction() => usefulActions.value++;

/// A new key since 13 December 2026: the question is now « Recevoir les bons plans de Ouimoon ? », several a day, so the
/// phones that answered the old one (« Un rappel de temps en temps ? ») are asked once more.
const _askedKey = 'waka_activity_notifications_asked';

/// The question « Recevoir les bons plans de Ouimoon ? » is asked once on this phone, never again after an answer.
Future<bool> notificationsAsked() async => await readPreference(_askedKey) == '1';
Future<void> rememberNotificationsAsked() => writePreference(_askedKey, '1');
Future<void> forgetNotificationsAsked() => writePreference(_askedKey, '');

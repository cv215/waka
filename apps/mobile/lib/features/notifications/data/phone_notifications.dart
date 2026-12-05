import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../../../core/presentation/preference_store.dart';
import 'notification_models.dart';

/// Notifications on this phone (K45), through Firebase Cloud Messaging. Only in the Android app, and only once the
/// Firebase project of Ouimoon is given at build time (--dart-define FIREBASE_API_KEY, FIREBASE_APP_ID,
/// FIREBASE_SENDER_ID, FIREBASE_PROJECT_ID: public identifiers, not secrets). On the web, e-mail reminders only.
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
  Future<void> _start() => _started ??= Firebase.initializeApp(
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

const _askedKey = 'waka_notifications_asked';

/// The gentle question « Recevoir un rappel » is asked once on this phone, never again after an answer.
Future<bool> notificationsAsked() async => await readPreference(_askedKey) == '1';
Future<void> rememberNotificationsAsked() => writePreference(_askedKey, '1');

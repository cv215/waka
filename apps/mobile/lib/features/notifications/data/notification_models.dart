import '../../identity/data/vehicle_photo_models.dart';

/// The account's reminder switches (K45), as the server keeps them.
class NotificationPreferences {
  const NotificationPreferences(this.pushReminders, this.emailReminders, this.emailVerified);
  final bool pushReminders, emailReminders;
  /// Reminder e-mails only go to a verified address.
  final bool emailVerified;

  static NotificationPreferences parse(Object? value) {
    if (value is! Map || value.length != 3) throw const PhotoProblem(PhotoFailure.invalidResponse);
    final push = value['pushReminders'], email = value['emailReminders'], verified = value['emailVerified'];
    if (push is! bool || email is! bool || verified is! bool) throw const PhotoProblem(PhotoFailure.invalidResponse);
    return NotificationPreferences(push, email, verified);
  }
}

/// A Firebase token, or a browser's Web Push subscription, as the server accepts it.
final pushTokenPattern = RegExp(r'^[A-Za-z0-9_:.\-]{20,4096}$');

/// How a browser's Web Push subscription starts (founder, 13 December 2026); the server checks the rest.
const webPushTokenPrefix = 'wp1.';

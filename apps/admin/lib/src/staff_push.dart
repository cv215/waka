/// What this browser can do to tell somebody about their work while the administration is closed.
enum PushReach {
  /// No notification in this browser (too old, or a page that is not secure).
  none,
  /// An iPhone or an iPad: only once the administration is on the home screen and opened from there (Apple's rule).
  homeScreen,
  /// The person, or the phone's settings, refused the notifications of this site.
  blocked,
  /// Ready: turned on already, or at the touch of a button.
  ready,
}

/// Allowed by the person, but the browser's own notification service gave no address: slow or missing network, or a
/// browser without such a service.
class PushUnreachable implements Exception {
  const PushUnreachable();
}

/// The browser's side of the team's notifications (K61); the tests play their own.
abstract class StaffPush {
  const StaffPush();

  PushReach get reach;
  /// « ce téléphone », or « cet ordinateur ».
  bool get phone;
  /// An iPhone or an iPad: its notifications are allowed in the phone's own settings.
  bool get apple;

  /// This browser holds a subscription (whoever turned it on).
  Future<bool> subscribed();

  /// The subscription as the server reads it (`wp1.<address>.<key>.<secret>`); null when the person or the browser refused,
  /// [PushUnreachable] when it was allowed and could not be made. With [ask], the browser may ask its question: only after
  /// the person's touch.
  Future<String?> token(String publicKey, {required bool ask});
  Future<void> unsubscribe();

  /// The account that turned this browser on and the server's reference for it: not a secret, never a token.
  String? get owner;
  String? get device;
  void remember(String? account, String? device);

  /// The account whose notifications ended here without a word, because it signed out: told once when it comes back.
  String? get stopped;
  set stopped(String? account);

  /// The page a touched notification asked for (?avis=…), read once, then taken off the address bar.
  String? takeOpening();

  /// The administration already open: a notification touched ([opened]), or one that just arrived ([arrived]).
  void listen({void Function(String section)? opened, void Function()? arrived});
}

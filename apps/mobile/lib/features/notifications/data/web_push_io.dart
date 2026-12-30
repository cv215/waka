// Outside the browser there is no Web Push: the Android app uses Firebase (phone_notifications.dart).

/// Whether this browser can receive Ouimoon's notifications (never outside the browser).
bool get webPushSupported => false;

/// Whether the person already allowed notifications for the site.
bool get webPushAllowed => false;

/// The subscription of this browser as a token for the server, asking the permission only when [ask] is true.
Future<String?> webPushToken(String publicKey, {required bool ask}) async => null;

/// The notification the site was opened from (its id), once.
String? takeOpenedFromAddress() => null;

/// Nothing to end outside the browser.
Future<void> webPushUnsubscribe() async {}

/// Called with the id of a notification touched while the site was already open.
void listenOpenedNotifications(void Function(String id) opened) {}

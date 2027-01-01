import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show appFlavor;

/// Which app this build is (founder, 6 December 2026): the client app « Ouimoon » (com.ouimoon.app) and the driver app
/// « Ouimoon Chauffeur » (com.ouimoon.driver), built from the same code and opened with the same account. A later
/// « Ouimoon Deliver » is one more value here, one more Android flavor and one more line in tools/build-release.ps1.
/// Without a flavor (the browser, the tests, a plain debug run) both sides stay in one app, as before.
enum AppVariant {
  combined('Ouimoon'),
  client('Ouimoon'),
  driver('Ouimoon Chauffeur');

  const AppVariant(this.title);
  final String title;

  /// The title of the browser tab, and the one a search engine keeps: the app writes it over index.html's own.
  String get pageTitle => switch (this) {
    driver => 'Ouimoon Chauffeur\u00a0: courses en ville et voyages au Cameroun',
    _ => 'Ouimoon\u00a0: courses en ville et voyages au Cameroun',
  };

  /// The client side: ordering a ride, booking a seat, offers.
  bool get rides => this != driver;
  /// The driver side: driving, publishing trips, the driver's file.
  bool get drives => this != client;

  static AppVariant fromFlavor(String? flavor) => switch (flavor) {
    'client' => client,
    'driver' => driver,
    _ => combined,
  };

  /// The browser (founder, 7 December 2026, « la partie chauffeur dissociée de la partie client [...] comme la partie
  /// admin »): in production, `chauffeur.<domain>` is the driver side and every other address the client side, with
  /// nothing of the driver side. Elsewhere (local preview, tests) both sides stay together. Only the display
  /// changes: what a driver may do is decided by the server.
  static AppVariant fromWebHost(String host, {required bool production}) {
    if (!production) return combined;
    return host.toLowerCase().startsWith('chauffeur.') ? driver : client;
  }
}

/// Read once from the Android flavor the app was built with; tests set it and put it back.
AppVariant appVariant = kIsWeb
    ? AppVariant.fromWebHost(Uri.base.host, production: const String.fromEnvironment('WAKA_ENV') == 'prod')
    : AppVariant.fromFlavor(appFlavor);

/// The client side of the phone invites drivers to Ouimoon Chauffeur; ouimoon.com never does. Tests set it and put it back.
bool inviteDrivers = !kIsWeb;

/// The passengers' app on the Play Store.
const clientAppStoreLink = 'https://play.google.com/store/apps/details?id=com.ouimoon.app';

/// The driver app's Play Store page, opened from the client app.
const driverAppStoreLink = 'https://play.google.com/store/apps/details?id=com.ouimoon.driver';

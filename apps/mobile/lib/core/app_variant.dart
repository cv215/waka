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

  /// The client side: ordering a ride, booking a seat, offers.
  bool get rides => this != driver;
  /// The driver side: driving, publishing trips, the driver's file.
  bool get drives => this != client;

  static AppVariant fromFlavor(String? flavor) => switch (flavor) {
    'client' => client,
    'driver' => driver,
    _ => combined,
  };
}

/// Read once from the Android flavor the app was built with; tests set it and put it back.
AppVariant appVariant = AppVariant.fromFlavor(appFlavor);

/// The driver app's Play Store page, opened from the client app.
const driverAppStoreLink = 'https://play.google.com/store/apps/details?id=com.ouimoon.driver';

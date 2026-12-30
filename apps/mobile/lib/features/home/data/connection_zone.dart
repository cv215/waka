import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/platform/browser_location.dart';

/// Connections by town (founder, 7 December 2026): « juste la localisation (la ville) ». The phone sends the town it
/// is in, never its point nor a square; the server keeps the person's latest town 30 days at most and drops it when the
/// account closes. The same towns as the server's (CameroonCities.java: code, centre in degrees, radius in km);
/// CameroonCitiesTest on the server compares the two lists.
const connectionCities = <(String, double, double, int)>[
  ('YAOUNDE', 3.848, 11.502, 20),
  ('DOUALA', 4.051, 9.768, 20),
  ('BAFOUSSAM', 5.478, 10.418, 12),
  ('BAMENDA', 5.960, 10.146, 12),
  ('GAROUA', 9.301, 13.397, 12),
  ('MAROUA', 10.591, 14.316, 12),
  ('NGAOUNDERE', 7.327, 13.584, 12),
  ('BERTOUA', 4.578, 13.684, 12),
  ('EBOLOWA', 2.900, 11.150, 10),
  ('KRIBI', 2.940, 9.910, 10),
  ('LIMBE', 4.023, 9.207, 8),
  ('BUEA', 4.155, 9.241, 8),
  ('KUMBA', 4.636, 9.446, 10),
  ('EDEA', 3.800, 10.133, 10),
  ('NKONGSAMBA', 4.955, 9.940, 10),
  ('DSCHANG', 5.444, 10.053, 10),
  ('FOUMBAN', 5.727, 10.900, 10),
  ('MBALMAYO', 3.517, 11.500, 10),
  ('SANGMELIMA', 2.933, 11.983, 10),
  ('KOUSSERI', 12.077, 15.031, 10),
  ('LOUM', 4.718, 9.735, 8),
  ('OBALA', 4.167, 11.533, 8),
  ('BAFANG', 5.157, 10.183, 8),
  ('MBOUDA', 5.627, 10.254, 8),
  ('BATOURI', 4.433, 14.364, 8),
  ('MEIGANGA', 6.517, 14.300, 8),
  ('KUMBO', 6.200, 10.667, 8),
];

/// Elsewhere in Cameroon, in none of the towns.
const otherCity = 'AUTRE';

/// The known town a text names (« Yaoundé, Mvan », « gare de Douala », « yde »), or null: the same reading as the
/// server's (CameroonCities.code). Founder, 13 December 2026: only these codes leave the phone, never the typed text.
String? townCode(String text) {
  const accents = {'à': 'a', 'â': 'a', 'ä': 'a', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'î': 'i', 'ï': 'i', 'ô': 'o', 'ö': 'o',
    'ù': 'u', 'û': 'u', 'ü': 'u', 'ç': 'c'};
  final plain = text.toLowerCase().split('').map((c) => accents[c] ?? c).join().replaceAll(RegExp('[^a-z]+'), ' ').trim();
  if (plain.isEmpty) return null;
  const aliases = {'yde': 'YAOUNDE', 'dla': 'DOUALA'};
  for (final word in plain.split(' ')) {
    final alias = aliases[word];
    if (alias != null) return alias;
    for (final (code, _, _, _) in connectionCities) {
      if (code.toLowerCase() == word) return code;
    }
  }
  return null;
}

/// The name of a town of the list, as people write it.
String townLabel(String code) => const {'YAOUNDE': 'Yaoundé', 'NGAOUNDERE': 'Ngaoundéré', 'LIMBE': 'Limbé', 'EDEA': 'Édéa',
  'SANGMELIMA': 'Sangmélima'}[code] ?? '${code[0]}${code.substring(1).toLowerCase()}';

double _kilometres(double lat, double lng, double cLat, double cLng) {
  final dy = (lat - cLat) * 110.57, dx = (lng - cLng) * 111.32 * math.cos((lat + cLat) / 2 * math.pi / 180);
  return math.sqrt(dx * dx + dy * dy);
}

/// How far, in a straight line, the nearest town may be from a village or a point on a road.
const nearTownKm = 40;

/// The town of a ride's point: the one it is in ([inside]), else the nearest within [nearTownKm]; null when there is
/// none that near, or outside Cameroon. Nothing leaves the phone.
({String code, bool inside})? rideTown(double lat, double lng) {
  final city = connectionCity(lat, lng);
  if (city == null) return null;
  if (city != otherCity) return (code: city, inside: true);
  String? best;
  var bestKm = nearTownKm.toDouble();
  for (final (code, cLat, cLng, _) in connectionCities) {
    final km = _kilometres(lat, lng, cLat, cLng);
    if (km <= bestKm) {
      best = code;
      bestKm = km;
    }
  }
  return best == null ? null : (code: best, inside: false);
}

/// The town a point is in: the nearest centre within its radius, else [otherCity]; null outside Cameroon (nothing is
/// sent). The same computation as the server's (CameroonCities.nearest).
String? connectionCity(double lat, double lng) {
  if (!lat.isFinite || !lng.isFinite || lat < 1.5 || lat > 13.2 || lng < 8.3 || lng > 16.3) return null;
  String? best;
  var bestKm = double.infinity;
  for (final (code, cLat, cLng, radius) in connectionCities) {
    final km = _kilometres(lat, lng, cLat, cLng);
    if (km <= radius && km < bestKm) {
      best = code;
      bestKm = km;
    }
  }
  return best ?? otherCity;
}

/// Whether this phone may give its position. Founder, 7 December 2026: « le partage de position des chauffeurs est
/// obligatoire ».
enum LocationAccess { granted, denied, deniedForever, serviceOff }

/// [ask] shows the system's question when it may still be asked.
typedef CheckLocation = Future<LocationAccess> Function({bool ask});

Future<LocationAccess> deviceLocationAccess({bool ask = false}) async {
  if (kIsWeb) return browserLocationAccess(ask: ask);
  try {
    if (!await Geolocator.isLocationServiceEnabled()) return LocationAccess.serviceOff;
    var permission = await Geolocator.checkPermission();
    if (ask && (permission == LocationPermission.denied || permission == LocationPermission.unableToDetermine)) {
      permission = await Geolocator.requestPermission();
    }
    return switch (permission) {
      LocationPermission.always || LocationPermission.whileInUse => LocationAccess.granted,
      LocationPermission.deniedForever => LocationAccess.deniedForever,
      _ => LocationAccess.denied,
    };
  } on Exception {
    return LocationAccess.denied;
  }
}

/// In a browser, only a real reading tells a refusal (browser_location_web.dart); without [ask], what the browser says is
/// taken as it is, so that no question appears by itself. No fix in time is not a refusal: the driving screen says so.
Future<LocationAccess> browserLocationAccess({bool ask = false, Future<String?> Function() state = browserLocationState,
    Future<(BrowserFix, double, double)> Function()? read}) async {
  final said = await state();
  if (said == 'granted') return LocationAccess.granted;
  if (!ask) return said == 'denied' ? LocationAccess.deniedForever : LocationAccess.denied;
  final (fix, _, _) = await (read?.call() ?? readBrowserPosition(precise: false));
  return fix == BrowserFix.refused ? LocationAccess.deniedForever : LocationAccess.granted;
}

/// Opens the phone's location settings (the service is off) or the app's own settings (the permission was refused for
/// good). Returns false where there are none to open (a browser).
typedef OpenLocationSettings = Future<bool> Function(LocationAccess state);

Future<bool> openDeviceLocationSettings(LocationAccess state) async {
  if (kIsWeb) return false;
  try {
    return state == LocationAccess.serviceOff ? await Geolocator.openLocationSettings() : await Geolocator.openAppSettings();
  } on Exception {
    return false;
  }
}

/// What the app uses; tests replace them (test/flutter_test_config.dart) and put them back.
CheckLocation locationAccess = deviceLocationAccess;
OpenLocationSettings openLocationSettings = openDeviceLocationSettings;
/// The browser this page runs in, null in a phone app; and how to start the page again.
BrowserDevice? locationBrowser = kIsWeb ? browserDevice : null;
/// Which browser, for the steps that allow the position again (founder, 18 December 2026).
WebBrowser locationWebBrowser = kIsWeb ? webBrowser : WebBrowser.other;

/// Founder, 18 December 2026 (« tu arrives à reconnaître les téléphones sur lesquels chacun ouvre l'app ? », « Oui, le
/// type seulement »): the kind of device sent when the app opens, one word of the server's list (AccountDevices.KINDS),
/// never the model, the number nor the point. [browser] null: a phone app, the Play Store's on Android; null when there is
/// none to send (a phone app elsewhere).
String? deviceKindOf(BrowserDevice? browser, {required bool android}) => switch (browser) {
  BrowserDevice.iphoneApp => 'iphone_home',
  BrowserDevice.iphoneBrowser => 'iphone_browser',
  BrowserDevice.androidApp => 'android_home',
  BrowserDevice.androidBrowser => 'android_browser',
  BrowserDevice.computer => 'computer',
  null => android ? 'android_store' : null,
};

/// The kind of this device; tests replace it.
String? Function() openingDeviceKind = () => deviceKindOf(locationBrowser, android: !kIsWeb && defaultTargetPlatform == TargetPlatform.android);
void Function() restartPage = reloadPage;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'core/presentation/language_choice.dart';
import 'core/presentation/theme_choice.dart';
import 'core/config/local_api_configuration.dart';
import 'features/home/application/new_version.dart';
import 'features/identity/data/login_client.dart';
import 'features/rides/application/maps_setting.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await loadThemeChoice();
  await loadLanguageChoice();
  // Founder, 20 December 2026: the map of this app's public, asked once at the opening (the last one known meanwhile).
  mapsSetting = MapsSetting(LoginClient(LocalApiConfiguration.fromDefines()));
  runApp(const WakaApp());
  unawaited(mapsSetting.refresh());
  // The website only, once the opening has had the network to itself.
  if (kIsWeb) unawaited(Future<void>.delayed(const Duration(seconds: 3), newVersion.start));
}

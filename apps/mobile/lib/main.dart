import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'core/app_build.dart';
import 'core/app_variant.dart';
import 'core/presentation/app_lock.dart';
import 'core/presentation/language_choice.dart';
import 'core/presentation/theme_choice.dart';
import 'core/config/local_api_configuration.dart';
import 'features/home/application/app_controls.dart';
import 'features/home/application/new_version.dart';
import 'features/identity/data/login_client.dart';
import 'features/rides/application/maps_setting.dart';
import 'features/rides/presentation/navigation_links.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await loadThemeChoice();
  await loadLanguageChoice();
  // Known before the first screen: a locked app never shows an account, even for an instant.
  if (!kIsWeb) await appLock.load();
  // Founder, 20 December 2026: the map of this app's public, asked once at the opening (the last one known meanwhile).
  mapsSetting = MapsSetting(LoginClient(LocalApiConfiguration.fromDefines()));
  appControls = AppControls(LoginClient(LocalApiConfiguration.fromDefines()));
  if (!kIsWeb) {
    newVersion = androidVersion(open: () =>
        unawaited(openExternally(Uri.parse(appVariant == AppVariant.driver ? driverAppStoreLink : clientAppStoreLink))));
  }
  runApp(const WakaApp());
  unawaited(mapsSetting.refresh());
  appControls.start();
  if (kIsWeb) {
    // Once the opening has had the network to itself.
    unawaited(Future<void>.delayed(const Duration(seconds: 3), newVersion.start));
  } else {
    // The app knows its own build; the first comparison comes with the first answer.
    unawaited(newVersion.start(opened: '$appBuild').then((_) => newVersion.check()));
  }
}

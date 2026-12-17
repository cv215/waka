import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'core/presentation/language_choice.dart';
import 'core/presentation/theme_choice.dart';
import 'features/home/application/new_version.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await loadThemeChoice();
  await loadLanguageChoice();
  runApp(const WakaApp());
  // The website only, once the opening has had the network to itself.
  if (kIsWeb) unawaited(Future<void>.delayed(const Duration(seconds: 3), newVersion.start));
}

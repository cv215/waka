import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/app_variant.dart';
import 'core/presentation/language_choice.dart';
import 'core/presentation/theme_choice.dart';
import 'core/presentation/waka_theme.dart';
import 'features/identity/application/login_flow.dart';
import 'features/identity/presentation/welcome_page.dart';

class WakaApp extends StatelessWidget {
  const WakaApp({super.key, this.flow});
  /// Tests give their own sign-in flow; the app builds the real one.
  final LoginFlow? flow;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<WakaThemeChoice>(
    valueListenable: wakaThemeChoice,
    // French or English, chosen on the first screen and in Compte > Langue (founder, 7 December 2026).
    builder: (context, choice, _) => ValueListenableBuilder<AppLanguage>(
      valueListenable: appLanguage,
      builder: (context, language, _) => MaterialApp(
        title: appVariant.title,
        debugShowCheckedModeBanner: false,
        locale: language.locale,
        supportedLocales: [for (final l in AppLanguage.values) l.locale],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildWakaTheme(choice),
        home: WelcomePage(flow: flow, animateLaunch: true),
      ),
    ),
  );
}

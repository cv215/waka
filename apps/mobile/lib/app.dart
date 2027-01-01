import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'core/app_variant.dart';
import 'core/l10n/framework_localizations.dart';
import 'core/presentation/app_lock.dart';
import 'core/presentation/language_choice.dart';
import 'core/presentation/theme_choice.dart';
import 'core/presentation/waka_theme.dart';
import 'features/home/application/new_version.dart';
import 'features/home/presentation/update_required_page.dart';
import 'features/identity/application/login_flow.dart';
import 'features/identity/presentation/examiner_strip.dart';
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
        title: kIsWeb ? appVariant.pageTitle : appVariant.title,
        debugShowCheckedModeBanner: false,
        locale: language.locale,
        supportedLocales: [for (final l in AppLanguage.values) l.locale],
        localizationsDelegates: frameworkLocalizations,
        theme: buildWakaTheme(choice),
        // Over every screen: the Android app older than the build the administration asks for.
        // Under it, the lock the person may have switched on in Compte.
        builder: (context, child) => UpdateGate(child: AppLockGate(quiet: () => newVersion.quiet, child: ExaminerStrip(child: child!))),
        home: WelcomePage(flow: flow, animateLaunch: true),
      ),
    ),
  );
}

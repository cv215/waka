import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/core/presentation/language_step.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_guide_page.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/presentation/identity_video_page.dart';
import 'package:waka_mobile/features/identity/presentation/welcome_page.dart';

import 'app_variant_test.dart' show home, variant;
import 'driver_ride_test.dart' show DriverFixture;
import 'formats_test.dart' show formats, scaled, use;
import 'identity_video_test.dart' show FakeCamera, settle, signedIn, status;
import 'login_flow_test.dart' show MemoryStore;
import 'navigation_test.dart' show SignUpGateway;

/// English sentences are often longer than the French ones: the same screens, in English, on the 14 formats.
void main() {
  setUp(() => appLanguage.value = AppLanguage.en);
  tearDown(() {
    appLanguage.value = AppLanguage.fr;
    languageChosen = true;
  });

  for (final size in formats) {
    final name = '${size.width.toInt()}×${size.height.toInt()}';

    testWidgets('$name : en anglais, choix de la langue, accueil et inscription sans débordement', (tester) async {
      use(tester, size);
      languageChosen = false;
      final flow = LoginFlow(SignUpGateway(), MemoryStore());
      addTearDown(flow.dispose);
      await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: WelcomePage(flow: flow)));
      await tester.pumpAndSettle();
      expect(find.byType(LanguageStep), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'language step');
      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();
      expect(find.text('Welcome to Ouimoon'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'welcome');
      await tester.ensureVisible(find.text('Create an account'));
      await tester.tap(find.text('Create an account'));
      await tester.pumpAndSettle();
      expect(find.text('Create your account'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'sign-up');
    });

    testWidgets('$name : en anglais, app chauffeur et app client, onglets et compte sans débordement', (tester) async {
      use(tester, size);
      variant(AppVariant.driver);
      await home(tester, DriverFixture.new, size: size);
      expect(tester.takeException(), isNull);
      for (final tab in ['Trips', 'Activity', 'Account']) {
        await tester.tap(find.descendant(of: find.byType(FloatingTabs), matching: find.text(tab)));
        await settle(tester);
        expect(tester.takeException(), isNull, reason: 'driver $tab');
      }
      await tester.scrollUntilVisible(find.text('Language'), 200, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text('Language'));
      await settle(tester);
      expect(find.text('Français'), findsWidgets);
      expect(tester.takeException(), isNull, reason: 'language sheet');
      await tester.pumpWidget(const SizedBox());
      appVariant = AppVariant.client;
      await home(tester, DriverFixture.new, size: size);
      await tester.tap(find.descendant(of: find.byType(FloatingTabs), matching: find.text('Account')));
      await settle(tester);
      await tester.scrollUntilVisible(find.text('Drive with Ouimoon'), 200, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text('Drive with Ouimoon'));
      await settle(tester);
      expect(find.text('Install Ouimoon Chauffeur'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'driver app sheet');
    });

    testWidgets('$name : en anglais, vidéo d’identité jusqu’à la vidéo prête sans débordement', (tester) async {
      use(tester, size);
      final (login, _) = await signedIn(tester, status('none'));
      final camera = FakeCamera();
      await tester.pumpWidget(MaterialApp(home: IdentityVideoPage(login: login, camera: () => camera, forDriver: true)));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'intro');
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      final open = find.widgetWithText(FilledButton, 'Open the camera');
      await tester.ensureVisible(open);
      await tester.tap(open);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'camera');
      await tester.tap(find.bySemanticsLabel('Start recording'));
      await settle(tester);
      await tester.pump(const Duration(seconds: 5));
      await tester.tap(find.bySemanticsLabel('Stop recording'));
      await settle(tester);
      expect(find.text('Your video is ready'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'recorded');
    });
  }

  testWidgets('en anglais, le guide du chauffeur s’ouvre en entier sur 280 px, texte agrandi', (tester) async {
    use(tester, const Size(280, 653));
    for (final category in ['taxi', 'private']) {
      await tester.pumpWidget(MaterialApp(home: scaled(DriverGuidePage(key: ValueKey(category), category: category), 1.3)));
      await tester.pumpAndSettle();
      expect(find.text('Driver’s guide'), findsOneWidget);
      for (final chapter in driverGuideFor(category)) {
        for (final step in chapter.steps) {
          final title = find.text(step.title);
          await tester.scrollUntilVisible(title, 200, scrollable: find.byType(Scrollable).first);
          await tester.ensureVisible(title);
          await tester.pumpAndSettle();
          await tester.tap(title);
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(find.text(step.lines.last), 200, scrollable: find.byType(Scrollable).first);
        }
      }
    }
    expect(driverGuide.first.title, 'Your sign-up');
    expect(driverGuide[1].title, 'Getting started');
    expect(tester.takeException(), isNull);
  });
}

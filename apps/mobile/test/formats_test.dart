import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/presentation/identity_video_page.dart';

import 'app_variant_test.dart' show home, variant;
import 'driver_ride_test.dart' show DriverFixture;
import 'identity_video_test.dart' show FakeCamera, settle, signedIn, status;

/// The 14 phone formats of the « mobiles partout » check (width × height in logical pixels).
const formats = [
  Size(280, 653), Size(320, 568), Size(320, 640), Size(360, 640), Size(360, 740), Size(360, 800), Size(375, 667),
  Size(375, 812), Size(390, 844), Size(393, 851), Size(412, 915), Size(430, 932), Size(844, 390), Size(800, 360),
];

void use(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// Larger system text on the smallest common Android: nothing may overflow either.
Widget scaled(Widget child, double scale) => Builder(builder: (context) =>
    MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child));

void main() {
  for (final size in formats) {
    final name = '${size.width.toInt()}×${size.height.toInt()}';

    testWidgets('$name : vidéo d’identité, de l’accueil à la vidéo prête, sans débordement', (tester) async {
      use(tester, size);
      final (login, _) = await signedIn(tester, status('refused', left: 3, reasonCode: 'CARD_UNREADABLE',
          reason: 'Ta carte d’identité n’est pas lisible : approche-la de la caméra, dans un endroit bien éclairé.'));
      final camera = FakeCamera();
      await tester.pumpWidget(MaterialApp(home: IdentityVideoPage(login: login, camera: () => camera, forDriver: true)));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'intro');
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      final open = find.widgetWithText(FilledButton, 'Refaire la vidéo');
      await tester.ensureVisible(open);
      await tester.tap(open);
      await settle(tester);
      expect(find.text('Ta carte d’identité'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'camera');
      await tester.tap(find.bySemanticsLabel('Commencer l’enregistrement'));
      await settle(tester);
      await tester.pump(const Duration(seconds: 5));
      expect(tester.takeException(), isNull, reason: 'recording');
      await tester.tap(find.bySemanticsLabel('Arrêter l’enregistrement'));
      await settle(tester);
      expect(find.text('Ta vidéo est prête'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'recorded');
    });

    testWidgets('$name : app chauffeur et app client, onglets et compte, sans débordement', (tester) async {
      use(tester, size);
      variant(AppVariant.driver);
      await home(tester, DriverFixture.new, size: size);
      expect(tester.takeException(), isNull);
      await tester.tap(find.descendant(of: find.byType(FloatingTabs), matching: find.text('Compte')));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'driver account');
      await tester.pumpWidget(const SizedBox());
      appVariant = AppVariant.client;
      await home(tester, DriverFixture.new, size: size);
      await tester.tap(find.descendant(of: find.byType(FloatingTabs), matching: find.text('Compte')));
      await settle(tester);
      await tester.tap(find.text('Conduire avec Ouimoon'));
      await settle(tester);
      expect(find.text('Installer Ouimoon Chauffeur'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'driver app sheet');
    });
  }

  testWidgets('texte du téléphone agrandi à 130 % sur 360×640 : la vidéo d’identité reste lisible', (tester) async {
    use(tester, const Size(360, 640));
    final (login, _) = await signedIn(tester, status('none'));
    final camera = FakeCamera();
    await tester.pumpWidget(MaterialApp(home: scaled(IdentityVideoPage(login: login, camera: () => camera), 1.3)));
    await settle(tester);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    final open = find.widgetWithText(FilledButton, 'Ouvrir la caméra');
    await tester.ensureVisible(open);
    await tester.tap(open);
    await settle(tester);
    expect(tester.takeException(), isNull, reason: 'camera at 130 %');
  });
}

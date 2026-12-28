import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';

import 'city_ride_test.dart' show RideFixture;
import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show DriverFixture;
import 'voyages_page_test.dart' show settle, show;

/// Each phone app shows one side; the test puts the browser's combined app back afterwards.
void variant(AppVariant value) {
  final before = appVariant;
  appVariant = value;
  addTearDown(() => appVariant = before);
}

Future<void> home(WidgetTester tester, RideFixture Function(LoginSession) gateway, {Size size = const Size(900, 2000)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final login = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final login = LoginFlow(gateway(session), store);
    await login.initialize();
    return login;
  }))!;
  await tester.pumpWidget(MaterialApp(home: HomeShell(login: login, course: const Text('carte client'),
      voyages: const Text('voyages'), driver: const Text('écran chauffeur'), hub: const Text('dossier chauffeur'))));
  await settle(tester);
}

Finder tab(String label) => find.descendant(of: find.byType(FloatingTabs), matching: find.text(label));

void main() {
  test('la saveur Android choisit l’application ; sans saveur, les deux côtés restent ensemble', () {
    expect(AppVariant.fromFlavor('client'), AppVariant.client);
    expect(AppVariant.fromFlavor('driver'), AppVariant.driver);
    expect(AppVariant.fromFlavor(null), AppVariant.combined);
    expect(AppVariant.fromFlavor('deliver'), AppVariant.combined, reason: 'an unknown flavor never opens the driver side');
    expect(AppVariant.driver.title, 'Ouimoon Chauffeur');
    expect(AppVariant.client.rides && !AppVariant.client.drives, isTrue);
    expect(AppVariant.driver.drives && !AppVariant.driver.rides, isTrue);
    expect(AppVariant.combined.rides && AppVariant.combined.drives, isTrue);
  });

  testWidgets('app client : jamais le côté chauffeur, même pour un chauffeur actif ; « Conduire avec Ouimoon » mène à l’autre app',
      (tester) async {
    variant(AppVariant.client);
    await home(tester, DriverFixture.new);
    expect(find.text('carte client'), findsOneWidget);
    expect(find.text('Chauffeur'), findsNothing, reason: 'no Client | Chauffeur switch in the client app');
    expect(tab('Course'), findsOneWidget);
    await tester.tap(tab('Compte'));
    await settle(tester);
    expect(find.text('Mon profil chauffeur'), findsNothing);
    expect(find.text('Devenir chauffeur'), findsNothing);
    expect(find.text('Guide du chauffeur'), findsNothing, reason: 'the driver guide lives in Ouimoon Chauffeur');
    await tester.tap(find.text('Conduire avec Ouimoon'));
    await settle(tester);
    expect(find.text('Installer Ouimoon Chauffeur'), findsOneWidget);
    expect(find.textContaining('avec ce même compte'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('le web : chauffeur.ouimoon.com est le côté chauffeur, ouimoon.com le côté client, ailleurs les deux', () {
    expect(AppVariant.fromWebHost('chauffeur.ouimoon.com', production: true), AppVariant.driver);
    expect(AppVariant.fromWebHost('CHAUFFEUR.ouimoon.com', production: true), AppVariant.driver);
    expect(AppVariant.fromWebHost('ouimoon.com', production: true), AppVariant.client);
    expect(AppVariant.fromWebHost('www.ouimoon.com', production: true), AppVariant.client);
    expect(AppVariant.fromWebHost('ouimoon.com.chauffeur.example', production: true), AppVariant.client,
        reason: 'only an address that starts with chauffeur. opens the driver side');
    expect(AppVariant.fromWebHost('127.0.0.1', production: false), AppVariant.combined);
    expect(AppVariant.fromWebHost('chauffeur.ouimoon.com', production: false), AppVariant.combined);
  });

  testWidgets('ouimoon.com (client du navigateur) : plus rien du côté chauffeur, même pas l’invitation', (tester) async {
    variant(AppVariant.client);
    final before = inviteDrivers;
    inviteDrivers = false;
    addTearDown(() => inviteDrivers = before);
    await home(tester, DriverFixture.new);
    await tester.tap(tab('Compte'));
    await settle(tester);
    for (final text in ['Conduire avec Ouimoon', 'Devenir chauffeur', 'Mon profil chauffeur', 'Guide du chauffeur']) {
      expect(find.text(text), findsNothing, reason: text);
    }
    expect(find.text('Chauffeur'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la fiche ouvre la page Play Store de Ouimoon Chauffeur', (tester) async {
    final opened = <Uri>[];
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => TextButton(
      onPressed: () => showDriverAppSheet(context, open: (link) async { opened.add(link); return true; }),
      child: const Text('ouvrir'),
    ))));
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Installer Ouimoon Chauffeur'));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://play.google.com/store/apps/details?id=com.ouimoon.driver')]);
    expect(find.text('Installer Ouimoon Chauffeur'), findsNothing, reason: 'the sheet closes');
  });

  testWidgets('app chauffeur : « Conduire » d’abord, l’écran de conduite pour un chauffeur actif, sans bascule', (tester) async {
    variant(AppVariant.driver);
    await home(tester, DriverFixture.new);
    expect(find.text('écran chauffeur'), findsOneWidget);
    expect(find.text('carte client'), findsNothing);
    expect(find.text('Client'), findsNothing, reason: 'no switch: this app has one side');
    expect(tab('Conduire'), findsOneWidget);
    expect(tab('Course'), findsNothing);
    await tester.tap(tab('Compte'));
    await settle(tester);
    expect(find.text('Mon profil chauffeur'), findsOneWidget);
    expect(find.text('Conduire avec Ouimoon'), findsNothing);
    expect(find.text('Offres et codes promo'), findsNothing, reason: 'offers are for the client app');
    await tester.tap(find.text('Guide du chauffeur'));
    await settle(tester);
    expect(find.text('Crée ton compte'), findsOneWidget, reason: 'Compte opens the guide, offline');
  });

  testWidgets('app chauffeur sans dossier accepté : le dossier, jamais la carte du client', (tester) async {
    variant(AppVariant.driver);
    await home(tester, (session) => RideFixture(session)..access = 'none');
    expect(find.text('dossier chauffeur'), findsOneWidget);
    expect(find.text('carte client'), findsNothing);
    expect(find.text('écran chauffeur'), findsNothing);
  });

  testWidgets('Voyages : réserver dans l’app client, publier dans l’app chauffeur', (tester) async {
    variant(AppVariant.client);
    await show(tester, access: 'active');
    expect(find.text('Trouver'), findsOneWidget);
    expect(find.text('Mes réservations'), findsOneWidget);
    expect(find.text('Mes voyages'), findsNothing, reason: 'an active driver publishes from the driver app');
    await tester.pumpWidget(const SizedBox());

    appVariant = AppVariant.driver;
    await show(tester, access: 'active');
    expect(find.text('Mes voyages'), findsOneWidget);
    expect(find.text('Mes signalements'), findsOneWidget);
    expect(find.text('Trouver'), findsNothing);
    expect(find.text('Mes réservations'), findsNothing);
    await tester.pumpWidget(const SizedBox());

    await show(tester, access: 'none');
    expect(find.text('Mes voyages'), findsOneWidget);
    expect(find.textContaining('dès que ton dossier chauffeur sera accepté'), findsOneWidget);
    expect(find.text('Publier un voyage'), findsOneWidget, reason: 'the heading only: no button before the file is accepted');
    expect(find.byType(FilledButton), findsNothing);
  });
}

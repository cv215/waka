import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/profile_models.dart';
import 'package:waka_mobile/features/identity/presentation/welcome_page.dart';

import 'app_variant_test.dart' show variant;
import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show DriverFixture;
import 'voyages_page_test.dart' show settle;

// Founder, 22 December 2026 (« fais en sorte que tout marche en fait. Qu'il n'y ait pas de fonctionnalité inutile sur
// l'application, que tout ce qui est sur l'application ait de vrais rôles »): what an application shows must be true and
// must work. One group per subject of that day's list.

/// A whole server whose profile alone may stay unread (a cut in the network).
class _Profile extends DriverFixture implements ProfileGateway {
  _Profile(super.session);
  bool cut = false;
  String? name = 'Paul Etoa';
  int reads = 0;
  @override
  Future<ProfileSnapshot> profile(LoginSession s, String c) async {
    reads++;
    if (cut) throw const ProfileProblem(ProfileFailure.unavailable);
    return ProfileSnapshot(accountId: s.accountId, version: 2, displayName: name, updatedAt: null, serverTime: DateTime.now().toUtc(),
        replay: false);
  }
  @override
  Future<ProfileSnapshot> updateProfile(LoginSession s, String c, ProfileCommand command) => throw UnimplementedError();
}

/// The page opened by a phone already signed in, on a phone-sized screen.
Future<T> signedIn<T extends fixture.Gateway>(WidgetTester tester, T Function(LoginSession) create, Widget Function(LoginFlow) page,
    {Size size = const Size(390, 844), void Function(T)? before, bool ready = true}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final (login, server) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final server = create(session);
    before?.call(server);
    final login = LoginFlow(server, store);
    if (ready) await login.initialize();
    return (login, server);
  }))!;
  await tester.pumpWidget(MaterialApp(home: page(login)));
  await settle(tester);
  return server;
}

void main() {
  group('profil non lu', () {
    for (final (app, own, other) in const [
      (AppVariant.client, ['Course en ville'], ['Mode chauffeur', 'Ma candidature chauffeur', 'Mon accès chauffeur']),
      (AppVariant.driver, ['Mode chauffeur', 'Ma candidature chauffeur'], ['Course en ville']),
    ]) {
      testWidgets('app ${app.name} : le vrai motif, « Réessayer » le relit, et aucune rangée de l’autre application', (tester) async {
        variant(app);
        final server = await signedIn(tester, _Profile.new, (login) => WelcomePage(flow: login, animateLaunch: false,
            home: (_, f) => Text('accueil de ${f.profile!.displayName}')), before: (s) => s.cut = true);
        expect(find.text('Ton profil n’a pas pu être lu. Vérifie ta connexion, puis réessaie.'), findsOneWidget);
        expect(find.textContaining('réservations ne sont pas encore ouvertes'), findsNothing);
        for (final row in own) { expect(find.text(row), findsOneWidget, reason: row); }
        for (final row in other) { expect(find.text(row), findsNothing, reason: row); }

        final before = server.reads;
        await tester.tap(find.text('Réessayer'));
        await settle(tester);
        expect(server.reads, before + 1);
        expect(find.text('Réessayer'), findsOneWidget, reason: 'still cut: the button stays');
        server.cut = false;
        await tester.tap(find.text('Réessayer'));
        await settle(tester);
        expect(find.text('accueil de Paul Etoa'), findsOneWidget);
      });
    }

    for (final (app, words) in const [(AppVariant.client, 'Dernière étape : ton chauffeur verra ce nom.'),
        (AppVariant.driver, 'Dernière étape : tes clients verront ton prénom.')]) {
      testWidgets('app ${app.name} : le nom demandé dit qui le verra vraiment', (tester) async {
        variant(app);
        await signedIn(tester, _Profile.new, (login) => WelcomePage(flow: login, animateLaunch: false), before: (s) => s.name = null);
        expect(find.text(words), findsOneWidget);
      });
    }
  });
}

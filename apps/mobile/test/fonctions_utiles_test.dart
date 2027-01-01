import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/outcome_line.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/core/presentation/waka_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_access_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_application_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_guide_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_hub_page.dart';
import 'package:waka_mobile/features/home/presentation/activity_detail_page.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/driver_application_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/privacy_models.dart' hide ActivityItem;
import 'package:waka_mobile/features/identity/data/profile_models.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_models.dart';
import 'package:waka_mobile/features/identity/presentation/welcome_page.dart';
import 'package:waka_mobile/features/privacy/presentation/my_data_page.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';
import 'package:waka_mobile/features/voyages/data/voyage_route.dart';
import 'package:waka_mobile/features/voyages/presentation/voyages_page.dart';

import 'app_variant_test.dart' show tab, variant;
import 'city_ride_test.dart' show RideFixture, fakeRideMap;
import 'driver_document_test.dart' as fixture;
import 'driver_hub_test.dart' show HubFixture;
import 'driver_ride_test.dart' show DriverFixture;
import 'identity_video_test.dart' show VideoFixture, status;
import 'my_data_test.dart' show PrivacyFixture;
import 'voyages_page_test.dart' show VoyageFixture, departure, iso, reservationJson, settle;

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

class _Requests extends PrivacyFixture {
  _Requests(super.session);
  List<Map<String, Object?>> listed = const [];
  @override
  Future<ActivityPage> activity(LoginSession s, String client, String? cursor) async =>
      ActivityPage.parse({'items': listed, 'nextCursor': null});
}

class _NoSwitch extends HubFixture {
  _NoSwitch(super.session);
  int asked = 0;
  @override
  Future<DriverApplicationSnapshot> sendApplication(LoginSession s, String client, ApplicationCommand c) async {
    asked++;
    throw const ApplicationProblem(ApplicationFailure.unavailable);
  }
}

/// A driver's own history (K84), as the server sends it.
class _Drove extends DriverFixture implements DrivenRidesGateway {
  _Drove(super.session);
  List<Map<String, Object?>> driven = [];
  int clientReads = 0;
  @override
  Future<List<DrivenRideView>> drivenRides(LoginSession s, String c) async => DrivenRideView.parseList(driven);
  @override
  Future<List<PastRideView>> pastRides(LoginSession s, String c) { clientReads++; return super.pastRides(s, c); }
}

Map<String, Object?> drove(String state, {int share = 0, String? who = 'Marie', bool paid = true, bool held = false, Duration ago = const Duration(hours: 5)}) => {
  'reservationId': randomLoginId(), 'mode': 'shared', 'seats': 1, 'driverXaf': share, 'state': state,
  'createdAt': iso(DateTime.now().subtract(ago)), 'endedAt': iso(DateTime.now().subtract(ago - const Duration(minutes: 20))),
  'clientFirstName': who, 'paid': paid, 'shareHeld': held};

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
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  group('profil non lu', () {
    for (final (app, own, other) in const [
      (AppVariant.client, ['Course en ville'], ['Conduire', 'Mon dossier chauffeur', 'Mon accès chauffeur']),
      (AppVariant.driver, ['Conduire', 'Mon dossier chauffeur'], ['Course en ville']),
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

    for (final (app, words) in const [(AppVariant.client, 'Ton chauffeur verra seulement ton prénom ou ton surnom.'),
        (AppVariant.driver, 'Tes clients verront ton prénom.')]) {
      testWidgets('app ${app.name} : le nom demandé dit qui le verra vraiment', (tester) async {
        variant(app);
        await signedIn(tester, _Profile.new, (login) => WelcomePage(flow: login, animateLaunch: false), before: (s) => s.name = null);
        expect(find.text(words), findsOneWidget);
      });
    }
  });

  group('« Conduire » : un seul écran de conduite', () {
    for (final (row, step) in const [('Mon profil chauffeur', null), ('Guide du chauffeur', 'Passe en ligne')]) {
      testWidgets('$row mène à l’onglet déjà ouvert, sans second écran par-dessus', (tester) async {
        variant(AppVariant.driver);
        await signedIn(tester, DriverFixture.new, size: const Size(390, 2400), (login) => HomeShell(login: login,
            voyages: const Text('voyages'), driver: const Text('écran chauffeur'), hub: const Text('dossier chauffeur')));
        await tester.tap(tab('Compte'));
        await settle(tester);
        await tester.tap(find.text(row));
        await settle(tester);
        if (step != null) {
          await tester.tap(find.text(step));
          await settle(tester);
        }
        expect(find.text('écran chauffeur'), findsNothing);
        await tester.ensureVisible(find.widgetWithText(FilledButton, 'Conduire'));
        await settle(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Conduire'));
        await settle(tester);
        expect(find.text('écran chauffeur').hitTestable(), findsOneWidget);
        expect(find.byType(DriverRidePage), findsNothing, reason: 'no second driving screen');
        expect(find.byType(DriverHubPage), findsNothing);
        expect(find.byType(DriverGuidePage), findsNothing);
      });
    }

    testWidgets('sans droit de conduire, aucun bouton qui ne mènerait nulle part', (tester) async {
      variant(AppVariant.driver);
      await signedIn(tester, HubFixture.new, (login) => DriverHubPage(login: login),
          before: (s) { s.fileCategory = 'private'; s.fileState = 'approved'; s.access = 'subscription_required'; s.accessCategory = 'private'; });
      expect(find.text('Mon accès chauffeur'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Conduire'), findsNothing);
    });
  });

  group('accueil du client', () {
    for (final size in const [Size(360, 640), Size(390, 844)]) {
      testWidgets('rien ne promet une course pour plus tard, et les voyages n’y ont qu’une entrée : $size', (tester) async {
        variant(AppVariant.client);
        final voyages = <VoyageRoute?>[];
        await signedIn(tester, RideFixture.new, size: size, (login) => Scaffold(body: CityRidePage(login: login, mapBuilder: fakeRideMap,
            readPosition: () async => const RidePoint(3.8601, 11.5202), onOpenVoyages: ([route]) => voyages.add(route), onOpenOffers: () {})));
        expect(find.text('Maintenant'), findsNothing);
        for (final tile in ['Partagé', 'VIP', 'Offres']) { expect(find.text(tile), findsOneWidget, reason: tile); }
        expect(find.text('Voyages'), findsNothing, reason: 'the tab and the photo card already lead there');
        expect(tester.takeException(), isNull);
        final card = find.text('Voyager entre les villes');
        await tester.ensureVisible(card);
        await settle(tester);
        await tester.tap(card);
        expect(voyages, [null]);

        await tester.ensureVisible(find.text('Où vas-tu\u00a0?'));
        await settle(tester);
        await tester.tap(find.text('Où vas-tu\u00a0?'));
        await settle(tester);
        expect(find.text('Ton trajet'), findsOneWidget);
        expect(find.text('Maintenant'), findsNothing);
        expect(find.text('Pour moi'), findsOneWidget);
      });
    }
  });

  testWidgets('« Mes données » : un titre exact, et chaque état en mots, jamais le mot du serveur', (tester) async {
    const states = {'driver_application': ['draft', 'submitted', 'correction_requested', 'refused', 'approved', 'replaced', 'withdrawn'],
        'privacy_request': ['received', 'closed'], 'quote': ['valid', 'expired', 'brand_new_state']};
    await signedIn(tester, _Requests.new, (login) => MyDataPage(login: login), size: const Size(390, 2600), before: (s) => s.listed = [
      for (final e in states.entries) for (final state in e.value)
        {'objectType': e.key, 'objectId': randomLoginId(), 'state': state, 'at': fixture.now()},
    ]);
    expect(find.text('Tes demandes'), findsOneWidget);
    expect(find.text('Ce que Ouimoon a enregistré'), findsNothing);
    expect(find.text('Candidature chauffeur'), findsNWidgets(7));
    for (final word in ['traitée', 'remplacée par une plus récente', 'autorisation retirée', 'brouillon', 'reçue']) {
      expect(find.textContaining(word), findsOneWidget, reason: word);
    }
    for (final raw in states.values.expand((s) => s)) { expect(find.textContaining(raw), findsNothing, reason: raw); }
  });

  group('textes vrais', () {
    testWidgets('le guide : rien de plus que ce que l’application fait', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const MaterialApp(home: DriverGuidePage(category: 'taxi')));
      await tester.pumpAndSettle();
      Future<void> step(String title, List<String> said, List<String> unsaid) async {
        // The steps opened before push it down: it may not be built yet.
        await tester.scrollUntilVisible(find.text(title), 200, scrollable: find.byType(Scrollable).first);
        await tester.ensureVisible(find.text(title));
        await tester.pumpAndSettle();
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        for (final words in said) { expect(find.textContaining(words), findsOneWidget, reason: words); }
        for (final words in unsaid) { expect(find.textContaining(words), findsNothing, reason: words); }
      }
      await step('Accepte une course', ['les places, ta part'], ['le prix, ta part']);
      await step('Termine la course', ['ta part est versée dès que ton client confirme son arrivée', '1 h après au plus sinon'], ['ta part arrive tout de suite']);
      await step('Publie un voyage', ['Ouimoon calcule l’heure d’arrivée à chaque arrêt'], ['la date et l’heure de chaque arrêt']);
    });

    testWidgets('dossier refusé : une phrase, et la suite', (tester) async {
      await signedIn(tester, (s) => HubFixture(s)..fileCategory = 'taxi'..fileState = 'refused', (login) => DriverApplicationPage(flow: login));
      expect(find.text('Dossier refusé'), findsOneWidget);
      expect(find.text('Ton dossier n’a pas été accepté. Tu peux en commencer un nouveau dans Compte, «\u00a0Devenir chauffeur\u00a0».'), findsOneWidget);
    });

    testWidgets('« Mon accès chauffeur » sans connexion confirmée : le motif et « Réessayer », jamais une attente sans fin', (tester) async {
      final server = await signedIn(tester, HubFixture.new, (login) => DriverAccessPage(login: login), before: (s) {
        s.accountFailure = LoginFailure.unavailable; s.access = 'active'; s.accessCategory = 'taxi'; });
      expect(find.byType(WakaLoading), findsNothing);
      expect(find.text('Ta connexion n’a pas pu être confirmée. Vérifie ton réseau, puis réessaie.'), findsOneWidget);
      await tester.tap(find.text('Réessayer'));
      await settle(tester);
      expect(find.text('Réessayer'), findsOneWidget, reason: 'still no network');
      server.accountFailure = null;
      await tester.tap(find.text('Réessayer'));
      await settle(tester);
      expect(find.text('Accès actif'), findsOneWidget);
    });

    for (final (app, said, unsaid) in const [(AppVariant.client, 'Facultatif pour voyager', 'Obligatoire'),
        (AppVariant.driver, 'Demandée pour ton dossier chauffeur, avant ou après son envoi', 'Facultatif')]) {
      testWidgets('« Vérifier mon identité », app ${app.name} : $said', (tester) async {
        variant(app);
        await signedIn(tester, (s) => VideoFixture(s, status('none')), size: const Size(390, 2400), (login) => AccountTab(login: login));
        await tester.tap(find.text('Vérifier mon identité'));
        await settle(tester);
        expect(find.textContaining(said), findsOneWidget);
        expect(find.textContaining(unsaid), findsNothing);
      });
    }
  });

  group('« Signaler » seulement pour ce qui a été payé', () {
    test('un trajet non payé, ou annulé avant le paiement, n’a rien à signaler', () {
      for (final (state, refund, reportable) in const [('awaiting_payment', null, false), ('expired', null, false),
          ('cancelled_by_client', null, false), ('cancelled_by_driver', null, false), ('cancelled_by_client', 10200, true),
          ('cancelled_by_driver', 12000, true), ('confirmed', null, true), ('boarded', null, true), ('no_show', 8400, true)]) {
        final seat = ReservationView.parse(reservationJson(randomLoginId(), state: state, refund: refund, fee: refund == null ? null : 15));
        expect(ActivityItem.voyage(seat, '').reportFrom != null, reportable, reason: 'voyage $state $refund');
      }
      for (final (state, refund, reportable) in const [('expired', null, false), ('cancelled_by_client', null, false),
          ('cancelled_by_driver', null, false), ('cancelled_by_driver', 370, true), ('client_absent', 370, true), ('finished', null, true)]) {
        final ride = PastRideView.parseList([{'reservationId': randomLoginId(), 'mode': 'shared', 'seats': 1, 'priceXaf': 370,
          'refundXaf': refund, 'state': state, 'createdAt': iso(departure), 'dropoff': null}]).single;
        expect(ActivityItem.ride(ride, '', '').reportFrom != null, reportable, reason: 'course $state $refund');
      }
    });

    testWidgets('« Mes réservations » : pas de bouton que le serveur refuse toujours', (tester) async {
      variant(AppVariant.client);
      await signedIn(tester, VoyageFixture.new, (login) => VoyagesPage(login: login), before: (s) {
        s.reservations.add(reservationJson(s.voyageId));
      });
      await tester.tap(find.text('Mes réservations'));
      await tester.pumpAndSettle();
      expect(find.textContaining(' · à payer'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Annuler'), findsOneWidget);
      expect(find.text('Signaler'), findsNothing);
    });
  });

  group('Activité : les voyages à venir', () {
    Map<String, Object?> seat(String state, Duration leaves, {String? from, String? to, int? refund}) => {
      ...reservationJson(randomLoginId(), state: state, refund: refund, fee: refund == null ? null : 0),
      'boardingAt': iso(DateTime.now().add(leaves)), 'fromPlace': ?from, 'toPlace': ?to};

    test('les villes sont facultatives, jamais à moitié ni vides', () {
      expect(ReservationView.parse(seat('confirmed', const Duration(days: 1))).fromPlace, isNull);
      expect(ReservationView.parse(seat('confirmed', const Duration(days: 1), from: 'Yaoundé', to: 'Douala')).toPlace, 'Douala');
      for (final (from, to) in const [('Yaoundé', null), (null, 'Douala'), ('', 'Douala'), ('Yaoundé', ' ')]) {
        expect(() => ReservationView.parse(seat('confirmed', const Duration(days: 1), from: from, to: to)), throwsA(isA<PhotoProblem>()));
      }
    });

    testWidgets('à payer ou payé : « À venir » avec ses villes, et un toucher mène à « Mes réservations »', (tester) async {
      variant(AppVariant.client);
      await signedIn(tester, VoyageFixture.new, (login) => HomeShell(login: login, course: const Text('carte')), size: const Size(390, 844),
          before: (s) => s.reservations.addAll([
            seat('confirmed', const Duration(days: 3), from: 'Yaoundé', to: 'Douala'),
            seat('awaiting_payment', const Duration(days: 1), from: 'Bafoussam', to: 'Yaoundé'),
            seat('boarded', const Duration(days: -4), from: 'Kribi', to: 'Douala'),
            seat('confirmed', const Duration(hours: -3), from: 'Edéa', to: 'Kribi'),
          ]));
      await tester.tap(tab('Activité'));
      await settle(tester);
      double y(String words) => tester.getTopLeft(find.text(words)).dy;
      expect(y('À venir') < y('Bafoussam – Yaoundé'), isTrue);
      expect(y('Bafoussam – Yaoundé') < y('Yaoundé – Douala'), isTrue, reason: 'the next one first');
      expect(y('Yaoundé – Douala') < y('Historique'), isTrue);
      expect(y('Historique') < y('Edéa – Kribi'), isTrue, reason: 'its departure is over');
      expect(y('Edéa – Kribi') < y('Kribi – Douala'), isTrue);
      expect(find.textContaining('À payer'), findsOneWidget);
      expect(find.text('Voyage entre villes'), findsNothing);

      await tester.tap(find.text('Yaoundé – Douala'));
      await settle(tester);
      expect(tester.widget<FloatingTabs>(find.byType(FloatingTabs)).selected, 1);
      expect(find.widgetWithText(TextButton, 'Annuler'), findsWidgets, reason: 'the bookings, not the search');
    });

    testWidgets('rien à venir : pas de titre vide', (tester) async {
      variant(AppVariant.client);
      await signedIn(tester, VoyageFixture.new, (login) => ActivityTab(login: login, openRide: () {}),
          before: (s) => s.reservations.add(seat('cancelled_by_driver', const Duration(days: 2), refund: 12000)));
      expect(find.text('À venir'), findsNothing);
      expect(find.text('Historique'), findsOneWidget);
      expect(find.text('Voyage entre villes'), findsOneWidget, reason: 'a server that did not name the places');
    });
  });

  group('Activité du chauffeur : les courses qu’il a conduites', () {
    test('lecture stricte : aucun montant du client, aucun gain sans course terminée', () {
      expect(DrivenRideView.parseList([drove('finished', share: 279)]).single.driverXaf, 279);
      for (final bad in [{...drove('finished', share: 279), 'priceXaf': 320}, drove('cancelled_by_client', share: 279), drove('client_absent', held: true),
          drove('expired'), drove('boarded'), drove('finished', share: -1), {...drove('finished'), 'paid': null}]) {
        expect(() => DrivenRideView.parseList([bad]), throwsA(isA<PhotoProblem>()), reason: '$bad');
      }
      expect(() => DrivenRideView.parseList([for (var i = 0; i < 31; i++) drove('finished')]), throwsA(isA<PhotoProblem>()));
    });

    testWidgets('sa part et le prénom du client, puis « Signaler un problème » après la course', (tester) async {
      variant(AppVariant.driver);
      final server = await signedIn(tester, _Drove.new, (login) => HomeShell(login: login, driver: const Text('conduite'), hub: const Text('dossier'),
          voyages: const Text('voyages')), before: (s) {
        s.driven = [
          drove('finished', share: 279, ago: const Duration(minutes: 45)),
          drove('finished', share: 512, who: 'Awa', held: true, ago: const Duration(minutes: 51)),
          drove('client_absent', who: null, ago: const Duration(hours: 6)),
          drove('cancelled_by_driver', who: 'Mina', paid: false, ago: const Duration(minutes: 30)),
          drove('finished', who: 'Rose', ago: const Duration(hours: 9)),
        ];
        // The rides he took himself as a client belong to the other application.
        s.past = [{'reservationId': randomLoginId(), 'mode': 'shared', 'seats': 1, 'priceXaf': 370, 'refundXaf': null, 'state': 'finished',
          'createdAt': iso(departure), 'dropoff': null}];
      });
      await tester.tap(tab('Activité'));
      await settle(tester);
      expect(server.clientReads, 0);
      expect(find.textContaining('370'), findsNothing);
      expect(find.textContaining('ta part 279\u00a0F · Terminée'), findsOneWidget);
      expect(find.textContaining('ta part 512\u00a0F · Terminée, part en attente'), findsOneWidget);
      expect(find.textContaining('aucun gain · Client absent'), findsOneWidget);
      Outcome sign(String words) => tester.widget<OutcomeLine>(find.ancestor(of: find.textContaining(words), matching: find.byType(OutcomeLine))).outcome;
      expect([sign('ta part 279\u00a0F · Terminée'), sign('Terminée, part en attente'), sign('aucun gain · Client absent')],
          [Outcome.good, Outcome.waiting, Outcome.bad], reason: 'told before it is read');
      expect(sign('aucun gain · Part reprise'), Outcome.bad, reason: 'the assistance gave the client his money back');
      expect(find.text('Course avec Marie'), findsOneWidget, reason: 'over for 25 minutes: the two may still reach each other');
      expect(find.text('Course en ville'), findsNWidgets(4), reason: 'thirty minutes later, or when nobody travelled, no name is kept (founder, 31 December 2026)');

      await tester.tap(find.text('Course avec Marie'));
      await settle(tester);
      expect(find.text('Ta part'), findsOneWidget);
      expect(find.text('Course avec Marie'), findsNothing, reason: 'this page may stay open long after the thirty minutes');
      expect(find.text('279\u00a0F'), findsOneWidget);
      expect(find.text('Prix'), findsNothing);
      expect(find.text('Contester le paiement'), findsNothing);
      await tester.tap(find.text('Signaler un problème'));
      await settle(tester);
      await tester.tap(find.text('Comportement'));
      await tester.enterText(find.widgetWithText(TextField, 'Ce qui s’est passé'), 'Le client a sali le siège.');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
      await settle(tester);
      expect(server.reports.single, (server.driven.first['reservationId'], 'behaviour', 'Le client a sali le siège.', 'ride', false));
      await tester.pageBack();
      await settle(tester);

      await tester.tap(find.textContaining('Terminée, part en attente'));
      await settle(tester);
      expect(find.textContaining('Ta part attend la réponse de ton client'), findsOneWidget);
      await tester.pageBack();
      await settle(tester);
      await tester.tap(find.textContaining('Annulée').first);
      await settle(tester);
      expect(find.text('Signaler un problème'), findsNothing, reason: 'never paid: the server refuses it');
    });

    testWidgets('rien conduit encore : la phrase du chauffeur', (tester) async {
      variant(AppVariant.driver);
      await signedIn(tester, _Drove.new, (login) => ActivityTab(login: login, openRide: () {}));
      expect(find.text('Les courses que tu as conduites apparaîtront ici. Tes voyages sont dans l’onglet Voyages.'), findsOneWidget);
    });

    testWidgets('app des clients : rien de ce qu’il a conduit', (tester) async {
      variant(AppVariant.client);
      await signedIn(tester, _Drove.new, (login) => ActivityTab(login: login, openRide: () {}), before: (s) => s.driven = [drove('finished', share: 279)]);
      expect(find.textContaining('279'), findsNothing);
      expect(find.text('Tes courses et tes voyages apparaîtront ici.'), findsOneWidget);
    });
  });

  testWidgets('changement de type refusé : le motif s’affiche au lieu de rien', (tester) async {
    final server = await signedIn(tester, _NoSwitch.new, (login) => DriverHubPage(login: login),
        before: (s) { s.fileCategory = 'taxi'; s.fileState = 'draft'; });
    await tester.tap(find.text('Particulier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Devenir particulier'));
    await settle(tester);
    expect(server.asked, 1);
    expect(find.text(applicationMessage(ApplicationFailure.unavailable)!), findsOneWidget);
  });
}

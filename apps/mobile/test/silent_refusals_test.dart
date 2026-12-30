import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/boarding_qr.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_application_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_hub_page.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/driver_application_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/payment_models.dart';
import 'package:waka_mobile/features/identity/data/profile_models.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_request_models.dart';
import 'package:waka_mobile/features/payments/presentation/pay_dialog.dart' show operatorLabels;
import 'package:waka_mobile/features/payments/presentation/wallet_page.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/ride_chat_page.dart';
import 'package:waka_mobile/features/voyages/presentation/voyages_page.dart';

import 'city_ride_test.dart' show RideFixture, fakeRideMap;
import 'driver_alerts_test.dart' show AskingFixture;
import 'driver_document_test.dart' as fixture;
import 'driver_hub_test.dart' show HubFixture;
import 'driver_ride_test.dart' show DriverFixture, typeBoardingCode;
import 'payments_test.dart' show PayFixture;
import 'profile_flow_test.dart' show profileJson;
import 'ride_chat_test.dart' show ChatFixture;
import 'voyages_page_test.dart' show settle;

/// Founder, 16 December 2026: « je n'arrive pas à publier de façon effective un trajet et ça ne met même pas d'erreur […]
/// fallait vérifier si tous les trucs comme ça marchent dans l'app réelle ». Each test is an action that was refused, or
/// lost, without a word on the screen.
Future<(LoginFlow, T)> _login<T extends fixture.Gateway>(WidgetTester tester, T Function(LoginSession) make,
    {Size size = const Size(900, 2400)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  return (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = make(session);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
}

class _PoorWallet extends PayFixture {
  _PoorWallet(super.session);
  bool refuse = true;
  final withdrawn = <(String, int, String, String)>[];
  @override
  Future<WithdrawalView> withdraw(LoginSession s, String c, String key, String pocket, int total, String method, String phone, {int? feeXaf}) {
    withdrawn.add((pocket, total, method, phone));
    if (refuse) throw const PhotoProblem(PhotoFailure.unavailable);
    return super.withdraw(s, c, key, pocket, total, method, phone, feeXaf: feeXaf);
  }
}

class _Named extends RideFixture implements ProfileGateway {
  _Named(super.session);
  String name = 'Paul Etoa';
  int profileVersion = 2;
  final sent = <String?>[];
  /// The next change is applied, then its answer is lost.
  bool lose = false;
  bool refuse = false;

  @override
  Future<ProfileSnapshot> profile(LoginSession s, String c) async => ProfileSnapshot.parse(profileJson(s, version: profileVersion, name: name), s);
  @override
  Future<ProfileSnapshot> updateProfile(LoginSession s, String c, ProfileCommand command) async {
    sent.add(command.displayName);
    if (refuse) throw const ProfileProblem(ProfileFailure.unavailable);
    name = command.displayName!;
    profileVersion = command.expectedVersion + 1;
    if (lose) { lose = false; throw const ProfileProblem(ProfileFailure.uncertain); }
    return ProfileSnapshot.parse(profileJson(s, version: profileVersion, name: name), s, expectedVersion: command.expectedVersion);
  }
}

class _LosingChat extends ChatFixture {
  _LosingChat(super.session);
  final photoKeys = <String>[];
  bool lose = true;
  @override
  Future<RideMessageView> sendRidePhoto(LoginSession s, String c, String rideId, String key, List<int> bytes, String contentType) {
    photoKeys.add(key);
    if (lose) throw const PhotoProblem(PhotoFailure.uncertain);
    return super.sendRidePhoto(s, c, rideId, key, bytes, contentType);
  }
}

class _FullRequests extends AskingFixture {
  _FullRequests(super.session);
  bool full = true;
  @override
  Future<VoyageRequestView> requestVoyage(LoginSession s, String c, String key, String from, String to, DateTime day, int seats) {
    if (full) throw const PhotoProblem(PhotoFailure.tooManyAttempts);
    return super.requestVoyage(s, c, key, from, to, day, seats);
  }
}

class _ClosedHub extends HubFixture {
  _ClosedHub(super.session);
  @override
  Future<DriverApplicationSnapshot> sendApplication(LoginSession s, String client, ApplicationCommand c) =>
      throw const ApplicationProblem(ApplicationFailure.unavailable);
}

/// The insurance asked before the sending (K94): the only pieces that still ask for a date are the papers of the car.
class _InsuranceFirst extends fixture.Gateway implements DriverFileStepsGateway {
  _InsuranceFirst(super.session, super.category, super.usageRight);
  @override
  Future<List<String>> beforeSending(LoginSession s, String client) async => const ['IDENTITY', 'DRIVING_LICENCE', 'INSURANCE'];
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  testWidgets('passager : la position qui tarde ne bloque plus la page ; elle remplit le départ quand elle arrive', (tester) async {
    final (login, server) = await _login(tester, RideFixture.new);
    final gps = Completer<RidePoint?>();
    await tester.pumpWidget(MaterialApp(home: CityRidePage(login: login, mapBuilder: fakeRideMap, pollEvery: null,
        readPosition: () => gps.future, typingDelay: Duration.zero)));
    await settle(tester);
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    expect(find.text('Choisir sur la carte'), findsOneWidget, reason: 'the page answers while the phone looks for itself');
    await tester.enterText(find.byKey(const ValueKey('champ-arrivee')), 'Bastos');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    expect(server.rideCalls.where((c) => c.startsWith('quote:')), isEmpty, reason: 'no pickup yet');
    gps.complete(const RidePoint(3.8667, 11.5167));
    await settle(tester);
    expect(server.rideCalls.where((c) => c.startsWith('quote:')), hasLength(2), reason: 'both prices, as soon as the pickup is known');
    expect(find.text('Commander · 370\u00a0F'), findsOneWidget);
  });

  testWidgets('passager : après un changement de personnes, revenir redemande les prix au lieu de laisser « … »', (tester) async {
    final (login, server) = await _login(tester, RideFixture.new);
    await tester.pumpWidget(MaterialApp(home: CityRidePage(login: login, mapBuilder: fakeRideMap, pollEvery: null,
        readPosition: () async => const RidePoint(3.8667, 11.5167), typingDelay: Duration.zero)));
    await settle(tester);
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    await tester.tap(find.text('Choisir sur la carte'));
    await settle(tester);
    await tester.tap(find.text('Confirmer la destination'));
    await settle(tester);
    expect(find.text('Commander · 370\u00a0F'), findsOneWidget);
    // Back to the search (the trip above the map), three people, then the arrow back.
    await tester.tap(find.bySemanticsLabel(RegExp('Changer le trajet')));
    await settle(tester);
    await tester.tap(find.text('Pour moi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3 personnes'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Retour'));
    await settle(tester);
    expect(find.text('Commander · 1 110\u00a0F'), findsOneWidget);
    expect(server.rideCalls.where((c) => c.startsWith('quote:shared:3')), hasLength(1));
  });

  testWidgets('chauffeur : un mauvais code se lit là où il est tapé, visible même sur un petit téléphone', (tester) async {
    final (login, server) = await _login(tester, DriverFixture.new, size: const Size(360, 640));
    server.accepted.add('11111111-2222-4333-8444-555555555555');
    server.rideState = 'driver_arrived';
    server.offers = 0;
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: fakeRideMap,
        readPosition: () async => const RidePoint(3.8601, 11.5202), rideAlerts: (_) async => true, newRideAlert: () => true, voice: (_) => true,
        pollEvery: null, presenceEvery: null)));
    await settle(tester);
    await tester.tap(find.text('Code'));
    await settle(tester);
    await typeBoardingCode(tester, '111111');
    final refusal = find.textContaining('Ce code ne correspond pas');
    expect(refusal.hitTestable(), findsOneWidget);
  });

  testWidgets('chauffeur : une direction réécrite à la main n’envoie plus l’ancien lieu ; il est prévenu', (tester) async {
    final (login, server) = await _login(tester, DriverFixture.new);
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: fakeRideMap,
        readPosition: () async => const RidePoint(3.8601, 11.5202), rideAlerts: (_) async => true, newRideAlert: () => true, voice: (_) => true,
        pollEvery: null, presenceEvery: null)));
    await settle(tester);
    final field = find.widgetWithText(TextField, 'Où vas-tu\u00a0? (facultatif)');
    await tester.enterText(field, 'Bast');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    await tester.enterText(field, 'Mvan');
    await tester.pump(const Duration(milliseconds: 450));
    await settle(tester);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(server.driverCalls.where((c) => c.startsWith('presence')), isEmpty);
    expect(find.text('Choisis ta direction dans la liste qui s’affiche, ou efface-la.'), findsOneWidget);
    await tester.enterText(field, '');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(server.driverCalls.single, 'presence:true:{latitude: 3.8601, longitude: 11.5202}');
  });

  testWidgets('sans lecteur de QR code (iPhone), le chauffeur va droit au code à 6 chiffres', (tester) async {
    canScanQr = false;
    addTearDown(() => canScanQr = true);
    final (login, server) = await _login(tester, DriverFixture.new);
    server.accepted.add('11111111-2222-4333-8444-555555555555');
    server.rideState = 'driver_arrived';
    server.offers = 0;
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: fakeRideMap,
        readPosition: () async => const RidePoint(3.8601, 11.5202), rideAlerts: (_) async => true, newRideAlert: () => true, voice: (_) => true,
        pollEvery: null, presenceEvery: null)));
    await settle(tester);
    expect(find.textContaining('Scanner'), findsNothing);
    await tester.tap(find.text('Écrire le code du client'));
    await settle(tester);
    expect(find.textContaining('Scanner'), findsNothing);
    await typeBoardingCode(tester, '048213');
    expect(server.driverCalls, contains('action:board:048213'));
  });

  testWidgets('pièce : quitter le calendrier demande avant d’envoyer ; un refus se lit sur la pièce concernée', (tester) async {
    tester.view.physicalSize = const Size(900, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, gateway, documents) =
        await tester.runAsync(() => fixture.ready('taxi', 'holder', make: _InsuranceFirst.new)) as (LoginFlow, fixture.Gateway, dynamic);
    documents.dispose();
    await tester.pumpWidget(MaterialApp(home: DriverApplicationPage(flow: login, initialStep: 2,
        pickPhoto: ({required bool camera}) async => fixture.jpeg, pickDate: (_) async => null)));
    await settle(tester);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Pas maintenant'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Je l’enverrai plus tard'));
      await settle(tester);
    }
    final insurance = find.ancestor(of: find.text('Document INSURANCE'), matching: find.byType(Card));
    final choose = find.descendant(of: insurance, matching: find.text('Galerie'));
    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(find.text('Envoyer sans date de validité ?'), findsOneWidget);
    await tester.tap(find.text('Ne pas envoyer'));
    await settle(tester);
    expect(gateway.uploads, isEmpty);
    gateway.answers.add(const PhotoProblem(PhotoFailure.tooLarge));
    await tester.tap(choose);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Envoyer sans date'));
    await settle(tester);
    expect(gateway.uploads, hasLength(1));
    expect(find.descendant(of: insurance, matching: find.textContaining('10 Mo')), findsOneWidget);
    expect(find.textContaining('10 Mo'), findsOneWidget, reason: 'said once, on the document itself');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('profil chauffeur : un dossier que le serveur refuse d’ouvrir le dit', (tester) async {
    final (login, _) = await _login(tester, _ClosedHub.new);
    final opened = <String>[];
    await tester.pumpWidget(MaterialApp(home: DriverHubPage(login: login, openApplication: (_) => opened.add('x'))));
    await settle(tester);
    await tester.tap(find.text('Taxi'));
    await settle(tester);
    expect(opened, isEmpty);
    expect(find.text('Le dossier chauffeur est momentanément indisponible. Réessaie plus tard.'), findsWidgets);
  });

  testWidgets('demande de voyage refusée : le formulaire reste rempli et dit pourquoi, puis le second essai passe', (tester) async {
    final (login, server) = await _login(tester, _FullRequests.new);
    await tester.pumpWidget(MaterialApp(home: VoyagesPage(login: login, pickDateTime: (_, {initial, earliest}) async => null)));
    await settle(tester);
    await tester.enterText(find.byType(TextField).at(0), 'Kribi');
    await tester.enterText(find.byType(TextField).at(1), 'Douala');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publier une demande'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publier ma demande'));
    await settle(tester);
    expect(find.textContaining('trop de demandes en cours (5 au plus)'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Kribi'), findsOneWidget);
    server.full = false;
    await tester.tap(find.text('Publier ma demande'));
    await settle(tester);
    expect(server.asked, hasLength(1));
    expect(find.textContaining('Demande publiée'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('nom : un mot seul, un refus ou une réponse perdue se lisent dans la fenêtre, qui reste ouverte', (tester) async {
    final (login, server) = await _login(tester, _Named.new);
    await tester.pumpWidget(MaterialApp(home: HomeShell(login: login, course: const Text('carte'), voyages: const Text('voyages'))));
    await settle(tester);
    await tester.tap(find.text('Compte'));
    await settle(tester);
    await tester.tap(find.byTooltip('Changer mon nom'));
    await settle(tester);
    Future<void> save(String name) async {
      await tester.enterText(find.byType(TextField).last, name);
      await tester.tap(find.text('Enregistrer'));
      await settle(tester);
    }
    await save('Paul');
    expect(find.text('Ton prénom et ton nom.'), findsOneWidget);
    expect(server.sent, isEmpty);
    server.refuse = true;
    await save('Paul Etoa Mbarga');
    expect(find.text('Le nom n’a pas été enregistré. Réessaie.'), findsOneWidget);
    server.refuse = false;
    server.lose = true;
    await save('Paul Mbarga');
    expect(find.byType(AlertDialog), findsOneWidget);
    await save('Paul Mbarga');
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing, reason: 'the lost answer is fetched again, then the window closes');
    expect(login.profile?.displayName, 'Paul Mbarga');
  });

  testWidgets('retrait refusé : la somme, le numéro et l’opérateur sont gardés pour le second essai', (tester) async {
    final (login, server) = await _login(tester, _PoorWallet.new);
    server.earnings = 5000;
    await tester.pumpWidget(MaterialApp(home: WalletPage(login: login, pollEvery: null)));
    await settle(tester);
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(operatorLabels['cm.orange']!));
    await tester.enterText(find.widgetWithText(TextField, 'De 2 000 à 200 000\u00a0F, frais compris.'), '2500');
    await tester.enterText(find.widgetWithText(TextField, 'Mon numéro de retrait'), '690000031');
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await settle(tester);
    expect(server.withdrawn, hasLength(1));
    server.refuse = false;
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await settle(tester);
    expect(server.withdrawn, hasLength(2));
    expect(server.withdrawn.last, server.withdrawn.first);
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '2500'), findsNothing, reason: 'once gone, the next withdrawal starts empty');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('messages : après une réponse perdue, une autre photo a sa propre clé, la même garde la sienne', (tester) async {
    final (login, server) = await _login(tester, (s) => _LosingChat(s)..inProgress = true..rideState = 'confirmed');
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
    var picked = png.toList();
    await tester.pumpWidget(MaterialApp(home: RideChatPage(login: login, ride: CityRideView.parse(server.rideJson()), pollEvery: null,
        pickPhoto: ({required camera}) async => List.of(picked))));
    await settle(tester);
    Future<void> send() async {
      await tester.tap(find.byTooltip('Envoyer une photo'));
      await settle(tester);
      await tester.tap(find.text('Choisir une photo'));
      await settle(tester);
    }
    await send();
    await send();
    expect(server.photoKeys[1], server.photoKeys[0], reason: 'the same photo: never twice in the conversation');
    picked = [...png, 0];
    server.lose = false;
    await send();
    expect(server.photoKeys[2], isNot(server.photoKeys[0]));
  });
}

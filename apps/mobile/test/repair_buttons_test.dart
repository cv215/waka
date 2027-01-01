import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/platform/browser_location.dart';
import 'package:waka_mobile/features/drivers/presentation/authorization_withdrawn.dart';
import 'package:waka_mobile/features/drivers/presentation/car_seats_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_access_page.dart';
import 'package:waka_mobile/features/drivers/presentation/vehicle_condition_page.dart';
import 'package:waka_mobile/features/home/data/connection_zone.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/driver_access_models.dart';
import 'package:waka_mobile/features/identity/data/driver_application_models.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/incidents/presentation/incident_forms.dart';
import 'package:waka_mobile/features/notifications/presentation/notifications_page.dart';
import 'package:waka_mobile/features/payments/presentation/pay_dialog.dart';
import 'package:waka_mobile/features/payments/presentation/wallet_page.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/price_preview_page.dart';

import 'city_ride_test.dart' show RideFixture, fakeRideMap;
import 'driver_document_test.dart' as fixture;
import 'driver_hub_test.dart' show HubFixture;
import 'driver_ride_test.dart' show DriverFixture;
import 'notifications_page_test.dart' show NotificationFixture, PhoneFixture, phoneToken;
import 'payments_test.dart' show PayFixture;
import 'price_preview_test.dart' show PreviewFixture;
import 'vehicle_condition_test.dart' show ConditionHubFixture;
import 'voyages_page_test.dart' show settle;

/// Founder, 16 December 2026: « c'est bien beau de dire ce qui bloque mais faut permettre à la personne de le réparer ».
/// Each message that stops someone comes with the way out, and that way out really works.
Future<(LoginFlow, T)> _login<T extends fixture.Gateway>(WidgetTester tester, T Function(LoginSession) make,
    {Size size = const Size(390, 1600)}) async {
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

class _NoPlace extends RideFixture {
  _NoPlace(super.session);
  @override
  Future<List<PlaceSuggestion>> placeSuggestions(LoginSession s, String c, String q, String t, {RidePoint? near}) async => const [];
}

/// The search does not answer the first [lost] times.
class _LostSearch extends RideFixture {
  _LostSearch(super.session);
  int lost = 1, searches = 0;
  PhotoFailure failure = PhotoFailure.unavailable;
  @override
  Future<List<PlaceSuggestion>> placeSuggestions(LoginSession s, String c, String q, String t, {RidePoint? near}) async {
    if (searches++ < lost) throw PhotoProblem(failure);
    return super.placeSuggestions(s, c, q, t, near: near);
  }
}

class _LostPreview extends PreviewFixture {
  int searches = 0;
  @override
  Future<List<PlaceSuggestion>> previewSuggestions(String query, String sessionToken, {RidePoint? near}) async {
    if (searches++ == 0) throw const PhotoProblem(PhotoFailure.uncertain);
    return super.previewSuggestions(query, sessionToken, near: near);
  }
}

class _NoPlaceDriver extends DriverFixture {
  _NoPlaceDriver(super.session);
  @override
  Future<List<PlaceSuggestion>> placeSuggestions(LoginSession s, String c, String q, String t, {RidePoint? near}) async => const [];
}

class _NoPlacePreview extends PreviewFixture {
  @override
  Future<List<PlaceSuggestion>> previewSuggestions(String query, String sessionToken, {RidePoint? near}) async => const [];
}

/// An approved driver whose car has no number of seats: the same file as the hub's.
class _SeatlessDriver extends DriverFixture {
  _SeatlessDriver(super.session) : _hub = _approved(session);
  final HubFixture _hub;
  List<VehicleData> get saved => _hub.saved;
  @override
  Future<DriverApplicationSnapshot?> currentApplication(LoginSession s, String client) => _hub.currentApplication(s, client);
  @override
  Future<DriverApplicationSnapshot> sendApplication(LoginSession s, String client, ApplicationCommand c) =>
      _hub.sendApplication(s, client, c);
}

HubFixture _approved(LoginSession session) => HubFixture(session)
  ..fileCategory = 'private'
  ..fileState = 'approved'
  ..access = 'active'
  ..accessCategory = 'private';

const _nowhere = 'Aucun lieu trouvé. Vérifie l’écriture, ou essaie un quartier ou un lieu connu.';

Future<void> _search(WidgetTester tester, Finder field, String text) async {
  await tester.enterText(field, text);
  await tester.pump(const Duration(milliseconds: 450));
  await settle(tester);
}

void main() {
  DriverRidePage driving(LoginFlow login, {Future<bool> Function(LoginFlow)? alerts, ReadPosition? position}) => DriverRidePage(
      login: login, mapBuilder: fakeRideMap, readPosition: position ?? () async => const RidePoint(3.8601, 11.5202),
      rideAlerts: alerts ?? (_) async => true, newRideAlert: () => true, voice: (_) => true, pollEvery: null, presenceEvery: null);

  testWidgets('places manquantes : le chauffeur le lit avant de se mettre en ligne, et le bouton mène aux deux nombres', (tester) async {
    final (login, server) = await _login(tester, _SeatlessDriver.new);
    await tester.pumpWidget(MaterialApp(home: driving(login)));
    await settle(tester);
    expect(find.textContaining('aucune demande ne peut t’arriver'), findsOneWidget);
    await tester.tap(find.text('Ajouter mes places'));
    await settle(tester);
    expect(find.byType(CarSeatsPage), findsOneWidget);
    await tester.enterText(find.byKey(const Key('car-total')), '5');
    await tester.pump();
    expect(find.widgetWithText(TextField, '4'), findsOneWidget, reason: 'the usual answer is written for him');
    await tester.tap(find.byKey(const Key('save-seats')));
    await settle(tester);
    expect(server.saved.single.authorizedTotalCapacity, 5);
    expect(server.saved.single.offeredPassengerSeats, 4);
    expect(server.saved.single.registration, 'AB 12', reason: 'what was declared stays');
    expect(find.byType(CarSeatsPage), findsNothing, reason: 'back where he was');
    expect(find.textContaining('aucune demande ne peut t’arriver'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('places : des nombres impossibles sont dits sous leur champ, rien ne part', (tester) async {
    final (login, server) = await _login(tester, _approved);
    await tester.runAsync(login.refreshApplication);
    await tester.pumpWidget(MaterialApp(home: CarSeatsPage(login: login)));
    final total = find.byKey(const Key('car-total')), seats = find.byKey(const Key('car-seats')), save = find.byKey(const Key('save-seats'));
    for (final (t, s, words) in [('', '', 'Écris un nombre entre 2 et 99 (souvent 5).'), ('1', '1', 'Écris un nombre entre 2 et 99 (souvent 5).'),
        ('5', '0', 'Écris un nombre entre 1 et 5.'), ('9', '6', 'Écris un nombre entre 1 et 5.'),
        ('5', '5', 'Au plus 4\u00a0: la capacité de 5 compte déjà le chauffeur.')]) {
      await tester.enterText(total, t);
      await tester.enterText(seats, s);
      await tester.tap(save);
      await settle(tester);
      expect(find.text(words), findsOneWidget, reason: '$t / $s');
    }
    expect(server.saved, isEmpty);
    // Four seats: what they are for in town is told before they are written for good.
    for (final (s, told) in [('3', 0), ('4', 1)]) {
      await tester.enterText(seats, s);
      await tester.pump();
      expect(find.text('En ville, le partagé prend 3 passagers au plus, et un VIP un groupe de 4.'), findsNWidgets(told), reason: s);
    }
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('notifications bloquées : le chauffeur est en ligne, il le sait, et les autorise par la page des étapes', (tester) async {
    locationBrowser = BrowserDevice.iphoneApp;
    addTearDown(() => locationBrowser = null);
    var allowed = false, asked = 0;
    final (login, server) = await _login(tester, DriverFixture.new);
    server.offers = 0;
    await tester.pumpWidget(MaterialApp(home: driving(login, alerts: (_) async { asked++; return allowed; })));
    await settle(tester);
    expect(find.byKey(const Key('notifications-bloquees')), findsNothing, reason: 'nothing before he goes online');
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(server.driverCalls.single, startsWith('presence:true'));
    expect(find.textContaining('une course peut passer sans sonner'), findsOneWidget);
    await tester.tap(find.text('Les autoriser'));
    await settle(tester);
    expect(find.textContaining('app Réglages de ton iPhone'), findsOneWidget);
    await tester.tap(find.text('J’ai autorisé'));
    await settle(tester);
    expect(find.textContaining('encore bloquées'), findsOneWidget);
    expect(find.text('Relancer Ouimoon'), findsOneWidget);
    allowed = true;
    await tester.tap(find.text('J’ai autorisé'));
    await settle(tester);
    expect(asked, 3, reason: 'each touch really asks the phone');
    expect(find.byKey(const Key('notifications-bloquees')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('refus du serveur en passant en ligne : « Voir ce qui bloque » ouvre l’accès chauffeur', (tester) async {
    final (login, server) = await _login(tester, DriverFixture.new);
    server.allowed = false;
    await tester.pumpWidget(MaterialApp(home: driving(login)));
    await settle(tester);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(find.textContaining('Seul un chauffeur approuvé'), findsOneWidget);
    await tester.tap(find.text('Voir ce qui bloque'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(DriverAccessPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('Notifications : bloquées, puis autorisées par les étapes, le choix est terminé pour lui', (tester) async {
    final (login, gateway) = await _login(tester, NotificationFixture.new);
    final phone = _Phone();
    await tester.pumpWidget(MaterialApp(home: NotificationsPage(login: login, phone: phone)));
    await settle(tester);
    await tester.tap(find.widgetWithText(SwitchListTile, 'Activité et bons plans'));
    await settle(tester);
    expect(gateway.push, isFalse);
    await tester.tap(find.text('Voir comment les autoriser'));
    await settle(tester);
    expect(find.text('Ouvrir les réglages'), findsOneWidget, reason: 'the Android app opens them itself');
    phone.open = true;
    await tester.tap(find.text('J’ai autorisé'));
    await settle(tester);
    expect(gateway.push, isTrue);
    expect(gateway.registered, contains(phoneToken));
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  test('chauffeur : ringForRides dit quand le téléphone a refusé, jamais quand il ne peut pas sonner', () async {
    final session = fixture.grant(), store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final login = LoginFlow(NotificationFixture(session), store);
    await login.initialize();
    expect(await ringForRides(login, phone: PhoneFixture()), isFalse);
    expect(await ringForRides(login, phone: PhoneFixture(answer: phoneToken)), isTrue);
    expect(await ringForRides(login, phone: PhoneFixture(available: false)), isTrue);
    login.dispose();
  });

  testWidgets('lieu introuvable : c’est dit au client, et « Choisir sur la carte » reste là ; réécrire efface le message', (tester) async {
    final (login, _) = await _login(tester, _NoPlace.new);
    await tester.pumpWidget(MaterialApp(home: CityRidePage(login: login, mapBuilder: fakeRideMap, pollEvery: null,
        readPosition: () async => const RidePoint(3.8667, 11.5167), typingDelay: Duration.zero)));
    await settle(tester);
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    final field = find.byKey(const ValueKey('champ-arrivee'));
    await _search(tester, field, 'Zzqqx');
    expect(find.text(_nowhere), findsOneWidget);
    expect(find.text('Choisir sur la carte'), findsOneWidget);
    await tester.enterText(field, 'Zz');
    await tester.pump();
    expect(find.text(_nowhere), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('recherche sans réponse : dit sur la feuille de recherche, « Réessayer » relance la même recherche', (tester) async {
    for (final (failure, words) in [(PhotoFailure.unavailable, 'momentanément indisponible'), (PhotoFailure.uncertain, 'n’est pas arrivée')]) {
      final (login, server) = await _login(tester, (s) => _LostSearch(s)..failure = failure, size: const Size(320, 568));
      await tester.pumpWidget(MaterialApp(home: CityRidePage(login: login, mapBuilder: fakeRideMap, pollEvery: null,
          readPosition: () async => const RidePoint(3.8667, 11.5167), typingDelay: Duration.zero)));
      await settle(tester);
      await tester.tap(find.textContaining('Où vas-t'));
      await settle(tester);
      await _search(tester, find.byKey(const ValueKey('champ-arrivee')), 'Bastos');
      expect(find.textContaining(words).hitTestable(), findsOneWidget, reason: 'in view, not behind the sheet');
      expect(find.text('Réessayer'), findsOneWidget);
      await tester.tap(find.text('Réessayer'));
      await tester.pump(const Duration(milliseconds: 450));
      await settle(tester);
      expect(server.searches, 2);
      expect(find.textContaining(words), findsNothing);
      expect(find.byType(ListTile), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      login.dispose();
    }
    final gateway = _LostPreview();
    await tester.pumpWidget(MaterialApp(home: PricePreviewPage(gateway: gateway, onAccount: ({required signUp}) {},
        readPosition: () async => null, typingDelay: Duration.zero)));
    await settle(tester);
    await _search(tester, find.widgetWithText(TextField, 'Départ'), 'Bastos');
    await tester.ensureVisible(find.text('Réessayer'));
    await tester.tap(find.text('Réessayer'));
    await tester.pump(const Duration(milliseconds: 450));
    await settle(tester);
    expect(gateway.searches, 2);
    expect(find.widgetWithText(ListTile, 'Bastos'), findsOneWidget);
  });

  testWidgets('lieu introuvable : dit aussi au chauffeur et sur le prix sans compte', (tester) async {
    final (login, _) = await _login(tester, _NoPlaceDriver.new);
    await tester.pumpWidget(MaterialApp(home: driving(login)));
    await settle(tester);
    await _search(tester, find.widgetWithText(TextField, 'Où vas-tu\u00a0? (facultatif)'), 'Zzqqx');
    expect(find.textContaining('touche l’endroit sur la carte'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
    await tester.pumpWidget(MaterialApp(home: PricePreviewPage(gateway: _NoPlacePreview(), onAccount: ({required signUp}) {},
        readPosition: () async => null, typingDelay: Duration.zero)));
    await settle(tester);
    await _search(tester, find.widgetWithText(TextField, 'Départ'), 'Zzqqx');
    expect(find.text(_nowhere), findsOneWidget);
    await tester.tap(find.text('Utiliser ma position'));
    await settle(tester);
    expect(find.textContaining('Ta position n’est pas disponible'), findsOneWidget);
    expect(find.text('Autoriser ma position'), findsOneWidget);
  });

  testWidgets('position refusée au client : les étapes de son téléphone, puis le départ se remplit seul', (tester) async {
    final before = locationAccess;
    locationBrowser = BrowserDevice.androidBrowser;
    // Founder, 18 December 2026: the steps of this very browser, here Chrome on Android.
    locationWebBrowser = WebBrowser.chrome;
    var allowed = false;
    locationAccess = ({bool ask = false}) async => allowed ? LocationAccess.granted : LocationAccess.deniedForever;
    addTearDown(() { locationAccess = before; locationBrowser = null; locationWebBrowser = WebBrowser.other; });
    final (login, _) = await _login(tester, RideFixture.new);
    await tester.pumpWidget(MaterialApp(home: CityRidePage(login: login, mapBuilder: fakeRideMap, pollEvery: null,
        readPosition: () async => allowed ? const RidePoint(3.8667, 11.5167) : null, typingDelay: Duration.zero)));
    await settle(tester);
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('champ-depart')));
    await settle(tester);
    await tester.tap(find.text('Ma position'));
    await settle(tester);
    expect(find.textContaining('Position introuvable'), findsOneWidget);
    await tester.tap(find.text('Autoriser ma position'));
    await settle(tester);
    expect(find.textContaining('autorise «\u00a0Position\u00a0»'), findsOneWidget);
    expect(find.textContaining('Pour conduire'), findsNothing, reason: 'a client does not drive');
    allowed = true;
    await tester.tap(find.text('J’ai autorisé'));
    await settle(tester);
    expect(find.textContaining('Position introuvable'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('page de paiement bloquée en silence par le navigateur : le bouton qui l’ouvre est expliqué', (tester) async {
    final (login, gateway) = await _login(tester, PayFixture.new);
    var opened = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PayDialog(login: login, purpose: 'topup', amountXaf: 5000, pollEvery: null,
        browser: true, openPage: (_) async { opened++; return true; }))));
    await settle(tester);
    gateway.nextPage = 'https://checkout.saspay.me/pay/abc';
    await tester.enterText(find.byType(TextField), '690000000');
    await tester.tap(find.text('Payer 5 000\u00a0F'));
    await settle(tester);
    expect(find.textContaining('Le navigateur l’a peut-être bloquée'), findsOneWidget);
    await tester.tap(find.text('Ouvrir la page de paiement'));
    await settle(tester);
    expect(opened, 2);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('« Retirer » grisé : la raison est écrite ; elle disparaît dès qu’il y a de l’argent', (tester) async {
    for (final (credit, shown) in [(0, true), (2500, false)]) {
      final (login, _) = await _login(tester, (s) => PayFixture(s)..credit = credit..earnings = 0);
      await tester.pumpWidget(MaterialApp(home: WalletPage(login: login)));
      await settle(tester);
      expect(find.textContaining('Rien à retirer pour l’instant'), shown ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox());
      login.dispose();
    }
  });

  testWidgets('état de la voiture : le bouton grisé dit quoi choisir', (tester) async {
    final (login, _) = await _login(tester, ConditionHubFixture.new);
    await tester.pumpWidget(MaterialApp(home: VehicleConditionPage(login: login)));
    await settle(tester);
    expect(find.text('Choisis d’abord un niveau.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('vehicle-condition-3')));
    await tester.pump();
    expect(find.text('Choisis d’abord un niveau.'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('signalement : « Envoyer » dit ce qui manque et y mène, rien ne part avant', (tester) async {
    var sent = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) => TextButton(
        onPressed: () => showQuickReport(context, categories: const ['lost_item', 'other'],
            send: (_, _, _) async { sent++; throw StateError('unused'); }), child: const Text('ouvrir'))))));
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
    await tester.pumpAndSettle();
    expect(find.text('Choisis d’abord le problème, en haut.'), findsOneWidget);
    await tester.tap(find.byType(ChoiceChip).first);
    await tester.pumpAndSettle();
    expect(find.text('Choisis d’abord le problème, en haut.'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
    await tester.pumpAndSettle();
    expect(find.text('Choisis d’abord le type d’objet, en haut.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('objet-keys')));
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
    await tester.pumpAndSettle();
    expect(find.text('Écris ce qui s’est passé pour pouvoir envoyer.'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus, isTrue);
    expect(sent, 0);
  });

  testWidgets('pas d’application d’e-mail : l’adresse est dite et se copie d’un geste', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final withdrawal = DriverAccessView.parse({'access': 'none', 'basis': null, 'applicationId': null, 'category': null,
      'admissionState': null, 'reasons': ['AUTHORIZATION_WITHDRAWN'], 'documentsToRenew': <String>[], 'trial': null,
      'serverTime': fixture.now(), 'withdrawal': {'reasonCode': 'PLAINTES_REPETEES', 'category': 'taxi', 'withdrawnAt': '2026-12-13T09:30:00Z'}})
        .withdrawal!;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
        child: AuthorizationWithdrawn(withdrawal, openLink: (_) async => false)))));
    await tester.tap(find.text('Écrire'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Aucune application d’e-mail ne s’est ouverte'), findsOneWidget);
    await tester.tap(find.text('Copier l’adresse'));
    await tester.pumpAndSettle();
    expect(copied, contains('@'));
  });
}

/// Refuses until [open].
class _Phone extends PhoneFixture {
  _Phone();
  bool open = false;
  @override
  Future<String?> enable() async {
    asked++;
    allowed = open;
    return open ? phoneToken : null;
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/core/presentation/preference_store.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/notifications/data/notification_models.dart';
import 'package:waka_mobile/features/notifications/data/phone_notifications.dart';
import 'package:waka_mobile/features/notifications/presentation/notifications_page.dart';
import 'package:waka_mobile/features/rides/presentation/arrival_question.dart';

import 'driver_document_test.dart' as fixture;

const phoneToken = 'eJ2kP9xQ_RtY:APA91bH-telephone-de-paul-0001';

/// K45 as the server answers: two switches, the address verified or not, phones registered.
class NotificationFixture extends fixture.Gateway implements NotificationGateway {
  NotificationFixture(LoginSession session, {this.verified = true}) : super(session, 'taxi', 'holder');
  final bool verified;
  /// « Activité et bons plans » starts off on the server since 13 December 2026 (only after the person's yes).
  bool push = false, email = true;
  /// The server cannot be reached for the change (a lost network).
  bool unreachable = false;
  final registered = <String>[], forgotten = <String>[], trials = <String>[];
  /// What the server answers to « M’envoyer une notification maintenant » (null: sent).
  PhotoFailure? trialFailure;

  @override
  Future<NotificationPreferences> notificationPreferences(LoginSession s, String client) async =>
      NotificationPreferences(push, email, verified);

  @override
  Future<NotificationPreferences> changeNotifications(LoginSession s, String client, {bool? push, bool? email}) async {
    if (unreachable) throw const PhotoProblem(PhotoFailure.uncertain);
    if (push != null) this.push = push;
    if (email != null) this.email = email;
    return NotificationPreferences(this.push, this.email, verified);
  }

  @override
  Future<void> registerPushDevice(LoginSession s, String client, String token) async => registered.add(token);

  @override
  Future<void> forgetPushDevice(LoginSession s, String client, String token) async => forgotten.add(token);

  @override
  Future<void> sendTrialNotification(LoginSession s, String client, String token) async {
    final failure = trialFailure;
    if (failure != null) throw PhotoProblem(failure);
    trials.add(token);
  }
}

/// A phone: allowed or not, and what the permission question answers.
/// A ride of this client ended far from its arrival: « Es-tu bien arrivé ? » is asked at the opening.
class _ArrivalAsked extends NotificationFixture implements ArrivalGateway {
  _ArrivalAsked(super.session);
  @override
  Future<List<ArrivalQuestionView>> arrivals(LoginSession s, String c) async => [ArrivalQuestionView(
      '11111111-2222-4333-8444-555555555555', DateTime.now(), 'client', 'asked', DateTime.now().add(const Duration(hours: 4)), 1154, 0, null)];
  @override
  Future<ArrivalQuestionView> answerArrival(LoginSession s, String c, String rideId, bool arrived) => throw UnimplementedError();
  @override
  Future<void> arrivalPosition(LoginSession s, String c, String rideId, RidePoint here) async {}
}

class PhoneFixture implements PhoneNotifications {
  PhoneFixture({this.available = true, this.allowed = false, this.answer});
  @override
  final bool available;
  bool allowed;
  final String? answer;
  int asked = 0;

  @override
  Future<String?> enable() async {
    asked++;
    if (answer != null) allowed = true;
    return answer;
  }

  @override
  Future<String?> currentToken() async => allowed ? phoneToken : null;
}

Future<(LoginFlow, NotificationFixture)> signedIn(WidgetTester tester, {bool verified = true}) async => (await tester.runAsync(() async {
  final session = fixture.grant();
  final store = fixture.MemoryStore();
  await store.write(LoginSnapshot(randomLoginId(), session: session));
  final gateway = NotificationFixture(session, verified: verified);
  final login = LoginFlow(gateway, store);
  await login.initialize();
  return (login, gateway);
}))!;

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

void main() {
  // The phone's own store, played in memory: the real one of the computer answers in its own time (34 ms measured, more when
  // other programs run), and the sheets below are looked for after 100 ms.
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('lecture stricte : champ en trop ou valeur qui n’est pas oui ou non refusés', () {
    expect(NotificationPreferences.parse({'pushReminders': true, 'emailReminders': false, 'emailVerified': true}).emailReminders, isFalse);
    expect(() => NotificationPreferences.parse({'pushReminders': 'true', 'emailReminders': false, 'emailVerified': true}),
        throwsA(isA<PhotoProblem>()));
    expect(() => NotificationPreferences.parse({'pushReminders': true, 'emailReminders': false, 'emailVerified': true, 'x': 1}),
        throwsA(isA<PhotoProblem>()));
    expect(pushTokenPattern.hasMatch(phoneToken), isTrue);
    expect(pushTokenPattern.hasMatch('court'), isFalse);
    expect(pushTokenPattern.hasMatch('$phoneToken<script>'), isFalse);
  });

  // Founder, 15 December 2026 (« que ça fonctionne téléphone éteint »): the driver's website, locked or behind Waze.
  testWidgets('chauffeur en ligne sur le site : le téléphone est inscrit pour sonner aux courses, sans activer les bons plans', (tester) async {
    final (login, gateway) = await signedIn(tester);
    gateway.push = false;
    await ringForRides(login, phone: PhoneFixture(answer: phoneToken));
    expect(gateway.registered, [phoneToken]);
    expect(gateway.push, isFalse, reason: 'the activity notifications keep their own yes');
    // Refused, or a browser without notifications: nothing is registered, nothing fails.
    await ringForRides(login, phone: PhoneFixture());
    await ringForRides(login, phone: PhoneFixture(available: false, answer: phoneToken));
    expect(gateway.registered, hasLength(1));
  });

  testWidgets('chez le chauffeur, la page parle de ses courses, pas de « chauffeurs près de toi »', (tester) async {
    final before = appVariant;
    addTearDown(() => appVariant = before);
    appVariant = AppVariant.driver;
    final (login, _) = await signedIn(tester);
    await tester.pumpWidget(MaterialApp(home: NotificationsPage(login: login, phone: PhoneFixture())));
    await settle(tester);
    expect(find.textContaining('Nouvelles courses, messages et demandes de voyage'), findsOneWidget);
    expect(find.textContaining('chauffeurs près de toi'), findsNothing);
  });

  testWidgets('« Activité et bons plans » : la permission est demandée au moment d’activer, puis le téléphone est inscrit (fondateur, '
      '13 décembre 2026)', (tester) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, gateway) = await signedIn(tester);
    final phone = PhoneFixture(answer: phoneToken);
    await tester.pumpWidget(MaterialApp(home: NotificationsPage(login: login, phone: phone)));
    await settle(tester);
    expect(phone.asked, 0, reason: 'nothing is asked by opening the page');
    final phoneSwitch = find.widgetWithText(SwitchListTile, 'Activité et bons plans');
    expect(find.text('Sur ce téléphone, comme un message.'), findsOneWidget);
    expect(find.textContaining('jamais la nuit'), findsOneWidget, reason: 'ce que la personne reçoit, dit avant de choisir');
    expect(tester.widget<SwitchListTile>(phoneSwitch).value, isFalse, reason: 'not allowed on this phone yet');

    await tester.tap(phoneSwitch);
    await settle(tester);
    expect(phone.asked, 1);
    expect(gateway.registered, [phoneToken]);
    expect(tester.widget<SwitchListTile>(phoneSwitch).value, isTrue);

    expect(find.byType(SwitchListTile), findsOneWidget, reason: 'aucun rappel ne part par e-mail : aucun interrupteur pour cela');
    expect(find.textContaining('Les alertes de tes courses et de tes voyages arrivent toujours'), findsOneWidget,
        reason: 'les alertes des courses restent à part de ces choix');
    expect(tester.takeException(), isNull);
  });

  testWidgets('« M’envoyer une notification maintenant » : seulement une fois activé, vers ce téléphone, et chaque refus '
      'expliqué (fondateur, 14 décembre 2026)', (tester) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, gateway) = await signedIn(tester);
    final phone = PhoneFixture(answer: phoneToken);
    await tester.pumpWidget(MaterialApp(home: NotificationsPage(login: login, phone: phone)));
    await settle(tester);
    final trial = find.text('M’envoyer une notification maintenant');
    expect(trial, findsNothing, reason: 'nothing to try before the yes');

    await tester.tap(find.widgetWithText(SwitchListTile, 'Activité et bons plans'));
    await settle(tester);
    expect(trial, findsOneWidget);
    await tester.tap(trial);
    await settle(tester);
    expect(gateway.trials, [phoneToken], reason: 'this phone only');
    expect(find.text('Envoyée\u00a0: elle arrive dans quelques secondes sur ce téléphone.'), findsOneWidget);

    gateway.trialFailure = PhotoFailure.tooManyAttempts;
    await tester.tap(trial);
    await settle(tester);
    expect(find.text('Trois essais par heure au plus. Réessaie un peu plus tard.'), findsOneWidget);

    gateway.trialFailure = PhotoFailure.unavailable;
    await tester.tap(trial);
    await settle(tester);
    expect(find.text('L’envoi n’a pas abouti. Réessaie dans un instant.'), findsOneWidget);

    gateway.trialFailure = PhotoFailure.notFound;
    await tester.tap(trial);
    await settle(tester);
    expect(find.text('Ce téléphone n’est plus inscrit. Réactive «\u00a0Activité et bons plans\u00a0», puis réessaie.'), findsOneWidget);
    expect(trial, findsNothing, reason: 'turned on again first');
    expect(tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Activité et bons plans')).value, isFalse);
    expect(gateway.trials, [phoneToken]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('permission refusée : on explique où l’autoriser', (tester) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, gateway) = await signedIn(tester, verified: false);
    await tester.pumpWidget(MaterialApp(home: NotificationsPage(login: login, phone: PhoneFixture())));
    await settle(tester);
    await tester.tap(find.widgetWithText(SwitchListTile, 'Activité et bons plans'));
    await settle(tester);
    expect(find.textContaining('Applications, Ouimoon, Notifications'), findsOneWidget);
    expect(gateway.registered, isEmpty);
  });

  testWidgets('sur le web : un appareil qui ne peut rien recevoir le dit, sans interrupteur', (tester) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, _) = await signedIn(tester);
    await tester.pumpWidget(MaterialApp(home: NotificationsPage(login: login, phone: PhoneFixture(available: false))));
    await settle(tester);
    expect(find.text('Activité et bons plans'), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.textContaining('Cet appareil ne peut pas recevoir de notifications.'), findsOneWidget);
    expect(find.textContaining('arrivent toujours'), findsNothing, reason: 'jamais promis à qui ne les recevra pas');
  });

  testWidgets('une seule fois : « Activer les notifications » inscrit le téléphone ; la déconnexion le retire', (tester) async {
    final (login, gateway) = await signedIn(tester);
    final phone = PhoneFixture(answer: phoneToken);
    late BuildContext host;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) { host = context; return const Scaffold(); })));
    late Future<void> asking;
    await tester.runAsync(() async {
      asking = offerPhoneNotifications(host, login, phone: phone);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.text('Recevoir les bons plans de Ouimoon\u00a0?'), findsOneWidget);
    expect(find.text('Plus tard'), findsOneWidget);
    await tester.tap(find.text('Activer les notifications'));
    await settle(tester);
    await tester.runAsync(() => asking);
    expect(gateway.registered, [phoneToken]);
    expect(gateway.push, isTrue, reason: '« Activer » is the yes the server waits for');

    await tester.runAsync(() => forgetThisPhone(login, phone: phone));
    expect(gateway.forgotten, [phoneToken]);
  });

  // Seen in the browser, 16 December 2026: four seconds after the opening, this sheet covered the question about a ride.
  testWidgets('jamais par-dessus « Es-tu bien arrivé ? », et sans compter comme « Plus tard »', (tester) async {
    await tester.runAsync(() => writePreference('waka_activity_notifications_offer', ''));
    final login = (await tester.runAsync(() async {
      final session = fixture.grant();
      final store = fixture.MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: session));
      final login = LoginFlow(_ArrivalAsked(session), store);
      await login.initialize();
      return login;
    }))!;
    late BuildContext host;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) { host = context; return const Scaffold(); })));
    Future<void> offer() async {
      await tester.runAsync(() async {
        unawaited(offerPhoneNotifications(host, login, phone: PhoneFixture(allowed: true), atOpening: true));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
    }
    await tester.runAsync(() async {
      unawaited(askArrival(host, login));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.text('Oui, je suis arrivé'), findsOneWidget);
    await offer();
    expect(find.text('Recevoir les bons plans de Ouimoon\u00a0?'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Oui, je suis arrivé'), findsNothing);
    await offer();
    expect(find.text('Recevoir les bons plans de Ouimoon\u00a0?'), findsOneWidget, reason: 'asked at the next opening');
    await tester.tap(find.text('Plus tard'));
    await settle(tester);
  });

  testWidgets('téléphone déjà autorisé (Android 12) : relié pour les alertes des courses, mais les bons plans attendent « Activer » '
      '(relecture de sécurité du 13 décembre 2026)', (tester) async {
    Future<(NotificationFixture, PhoneFixture)> offer(String answer) async {
      await tester.runAsync(() => writePreference('waka_activity_notifications_offer', ''));
      final (login, gateway) = await signedIn(tester);
      final phone = PhoneFixture(allowed: true);
      late BuildContext host;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) { host = context; return const Scaffold(); })));
      late Future<void> asking;
      await tester.runAsync(() async {
        asking = offerPhoneNotifications(host, login, phone: phone);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(find.text('Recevoir les bons plans de Ouimoon\u00a0?'), findsOneWidget, reason: 'asked even though Android never asked');
      expect(gateway.registered, [phoneToken], reason: 'tied to the account for the ride alerts');
      expect(gateway.push, isFalse, reason: 'nothing before the answer');
      await tester.tap(find.text(answer));
      await settle(tester);
      await tester.runAsync(() => asking);
      return (gateway, phone);
    }
    final (later, laterPhone) = await offer('Plus tard');
    expect(later.push, isFalse, reason: '« Plus tard » sends nothing');
    expect(laterPhone.asked, 0);
    final (yes, yesPhone) = await offer('Activer les notifications');
    expect(yes.push, isTrue);
    expect(yesPhone.asked, 0, reason: 'the phone already allows them: no second question');
    expect(yes.registered, [phoneToken], reason: 'registered once');
  });

  testWidgets('dès l’ouverture ; après « Plus tard », une seule fois encore au premier prix, puis plus jamais ; rien après un '
      'oui déjà donné\u00a0; un oui perdu en route est redemandé (fondateur, 14 décembre 2026)', (tester) async {
    FlutterSecureStorage.setMockInitialValues({}); // the phone's own store, played here, so that an answer is remembered
    Future<(NotificationFixture, bool)> offer({bool push = false, bool unreachable = false, String? answer, bool reset = true,
        bool atOpening = false}) async {
      if (reset) await tester.runAsync(() => writePreference('waka_activity_notifications_offer', ''));
      final (login, gateway) = await signedIn(tester);
      gateway.push = push;
      gateway.unreachable = unreachable;
      late BuildContext host;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) { host = context; return const Scaffold(); })));
      late Future<void> asking;
      await tester.runAsync(() async {
        asking = offerPhoneNotifications(host, login, phone: PhoneFixture(allowed: true), atOpening: atOpening);
        // The same moment twice (the opening and a price): one sheet only.
        unawaited(offerPhoneNotifications(host, login, phone: PhoneFixture(allowed: true), atOpening: atOpening));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(find.text('Recevoir les bons plans de Ouimoon\u00a0?').evaluate().length, lessThan(2), reason: 'never two sheets');
      final shown = find.text('Recevoir les bons plans de Ouimoon\u00a0?').evaluate().isNotEmpty;
      if (shown) {
        await tester.tap(find.text(answer ?? 'Plus tard')); // never left open: the expectations below say what went wrong
        await settle(tester);
      }
      await tester.runAsync(() => asking);
      return (gateway, shown);
    }
    expect((await offer(answer: 'Plus tard', atOpening: true)).$2, isTrue, reason: 'at the opening, before anything else');
    expect((await offer(reset: false, atOpening: true)).$2, isFalse, reason: 'after « Plus tard », the opening asks nothing more');
    expect((await offer(reset: false, answer: 'Plus tard')).$2, isTrue, reason: 'once more at the first price');
    expect((await offer(reset: false)).$2, isFalse, reason: 'twice « Plus tard »: never again on this phone');
    expect((await offer(reset: false, atOpening: true)).$2, isFalse);
    final (already, shownAgain) = await offer(push: true);
    expect(shownAgain, isFalse, reason: 'already said yes (Compte, another phone): nothing to ask');
    expect(already.push, isTrue);
    expect((await offer(reset: false)).$2, isFalse, reason: 'and remembered');
    final (lost, shownLost) = await offer(unreachable: true, answer: 'Activer les notifications');
    expect(shownLost, isTrue);
    expect(lost.push, isFalse, reason: 'the yes did not reach Ouimoon');
    expect((await offer(reset: false, answer: 'Activer les notifications')).$2, isTrue, reason: 'asked again, the yes is never lost');
  });
}

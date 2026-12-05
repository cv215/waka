import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/notifications/data/notification_models.dart';
import 'package:waka_mobile/features/notifications/data/phone_notifications.dart';
import 'package:waka_mobile/features/notifications/presentation/notifications_page.dart';

import 'driver_document_test.dart' as fixture;

const phoneToken = 'eJ2kP9xQ_RtY:APA91bH-telephone-de-paul-0001';

/// K45 as the server answers: two switches, the address verified or not, phones registered.
class NotificationFixture extends fixture.Gateway implements NotificationGateway {
  NotificationFixture(LoginSession session, {this.verified = true}) : super(session, 'taxi', 'holder');
  final bool verified;
  bool push = true, email = true;
  final registered = <String>[], forgotten = <String>[];

  @override
  Future<NotificationPreferences> notificationPreferences(LoginSession s, String client) async =>
      NotificationPreferences(push, email, verified);

  @override
  Future<NotificationPreferences> changeNotifications(LoginSession s, String client, {bool? push, bool? email}) async {
    if (push != null) this.push = push;
    if (email != null) this.email = email;
    return NotificationPreferences(this.push, this.email, verified);
  }

  @override
  Future<void> registerPushDevice(LoginSession s, String client, String token) async => registered.add(token);

  @override
  Future<void> forgetPushDevice(LoginSession s, String client, String token) async => forgotten.add(token);
}

/// A phone: allowed or not, and what the permission question answers.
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

  testWidgets('rappels sur ce téléphone : la permission est demandée au moment d’activer, puis le téléphone est inscrit', (tester) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, gateway) = await signedIn(tester);
    final phone = PhoneFixture(answer: phoneToken);
    await tester.pumpWidget(MaterialApp(home: NotificationsPage(login: login, phone: phone)));
    await settle(tester);
    expect(phone.asked, 0, reason: 'nothing is asked by opening the page');
    final phoneSwitch = find.widgetWithText(SwitchListTile, 'Rappels sur ce téléphone');
    expect(tester.widget<SwitchListTile>(phoneSwitch).value, isFalse, reason: 'not allowed on this phone yet');

    await tester.tap(phoneSwitch);
    await settle(tester);
    expect(phone.asked, 1);
    expect(gateway.registered, [phoneToken]);
    expect(tester.widget<SwitchListTile>(phoneSwitch).value, isTrue);

    await tester.tap(find.widgetWithText(SwitchListTile, 'Rappels par e-mail'));
    await settle(tester);
    expect(gateway.email, isFalse);
    expect(find.textContaining('Les e-mails importants'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('permission refusée : on explique où l’autoriser ; adresse non vérifiée : on le dit', (tester) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, gateway) = await signedIn(tester, verified: false);
    await tester.pumpWidget(MaterialApp(home: NotificationsPage(login: login, phone: PhoneFixture())));
    await settle(tester);
    expect(find.textContaining('pas encore vérifiée'), findsOneWidget);
    await tester.tap(find.widgetWithText(SwitchListTile, 'Rappels sur ce téléphone'));
    await settle(tester);
    expect(find.textContaining('Applications, Ouimoon, Notifications'), findsOneWidget);
    expect(gateway.registered, isEmpty);
  });

  testWidgets('sur le web : pas d’interrupteur pour le téléphone, seulement l’e-mail', (tester) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, _) = await signedIn(tester);
    await tester.pumpWidget(MaterialApp(home: NotificationsPage(login: login, phone: PhoneFixture(available: false))));
    await settle(tester);
    expect(find.text('Rappels sur ce téléphone'), findsNothing);
    expect(find.text('Rappels par e-mail'), findsOneWidget);
  });

  testWidgets('une seule fois : « Activer les rappels » inscrit le téléphone ; la déconnexion le retire', (tester) async {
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
    expect(find.text('Un rappel de temps en temps ?'), findsOneWidget);
    await tester.tap(find.text('Activer les rappels'));
    await settle(tester);
    await tester.runAsync(() => asking);
    expect(gateway.registered, [phoneToken]);

    await tester.runAsync(() => forgetThisPhone(login, phone: phone));
    expect(gateway.forgotten, [phoneToken]);
  });
}

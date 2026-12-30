import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_access_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_guide_page.dart';
import 'package:waka_mobile/features/drivers/presentation/subscription_words.dart';
import 'package:waka_mobile/features/home/application/app_controls.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/driver_access_models.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/payment_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/payments/presentation/pay_dialog.dart' show paymentMessage;
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart' show rideMessage;
import 'package:waka_mobile/features/voyages/presentation/voyages_page.dart' show voyageMessage;

import 'app_controls_test.dart' show controls;
import 'driver_document_test.dart' as fixture;
import 'payments_test.dart' show PayFixture;
import 'voyages_page_test.dart' show departure, iso, settle;

// Founder, 21 December 2026: he alone turns the subscription of the private drivers on, at his price and from his day, and
// puts a service on hold from the administration. The app says what he decided, never another price.

class _Answer implements ControlsGateway {
  _Answer(this.body);
  Object? body;
  @override
  Future<Object?> publicControls() async => body;
}

final _server = _Answer(null);

/// What the server says now; asked at once.
Future<void> _decide({bool? active, DateTime? starts, DateTime? until, int price = 3000, int days = 7, List<Object> paused = const []}) async {
  _server.body = active == null ? null : controls(paused: paused, subscription: {'active': active, 'startsAt': starts?.toUtc().toIso8601String(),
    'trialUntil': until?.toUtc().toIso8601String(), 'priceXaf': price, 'trialDays': days});
  await appControls.refresh(force: true);
}

/// A private driver whose trial is over, before a server that sells the subscription or refuses to.
class _Driver extends PayFixture {
  _Driver(super.session, this.trial);
  final String trial;
  PhotoFailure? refusal;
  int bought = 0;
  @override
  Future<DriverAccessView> driverAccess(LoginSession s, String client) async => DriverAccessView.parse({
    'access': trial == 'ended' ? 'subscription_required' : 'active', 'basis': trial == 'ended' ? null : 'trial',
    'applicationId': randomLoginId(), 'category': 'private', 'admissionState': 'approved',
    'reasons': trial == 'ended' ? ['SUBSCRIPTION_REQUIRED'] : <String>[], 'documentsToRenew': <String>[], 'trial': trial,
    'serverTime': iso(departure), 'withdrawal': null,
  });
  @override
  Future<SubscriptionPeriodView> buySubscription(LoginSession s, String c, String key) async {
    bought++;
    throw PhotoProblem(refusal!);
  }
}

Future<_Driver> _open(WidgetTester tester, String trial) async {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = _Driver(session, trial);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  addTearDown(login.dispose);
  await tester.pumpWidget(MaterialApp(home: DriverAccessPage(login: login)));
  await settle(tester);
  return gateway;
}

String _guide() => [for (final chapter in driverGuideFor('private')) for (final step in chapter.steps) ...step.lines].join('\n');

void main() {
  setUp(() {
    _server.body = null;
    appControls = AppControls(_server, read: (_) async => null, write: (_, _) async {});
  });
  tearDown(() => appLanguage.value = AppLanguage.fr);

  test('le serveur n’a pas répondu : aucun prix n’est écrit', () async {
    await _decide();
    expect(privateDriverText, 'Essai gratuit, puis abonnement de 30 jours');
    expect(subscriptionAsked, isTrue);
    for (final text in [privateDriverText, privateDriverGuideLine, ...privateDriverGuide, trialText, beforeFirstRideText,
      subscriptionRequiredText, subscriptionLabel, buySubscriptionLabel]) {
      expect(text, isNot(matches(RegExp(r'\d\s?F\b|3.000'))), reason: text);
    }
  });

  test('éteint : rien n’est demandé, rien n’est à vendre, le guide le dit', () async {
    await _decide(active: false);
    expect(privateDriverText, 'Gratuit pour le moment');
    expect((subscriptionAsked, subscriptionOnSale(DateTime.now())), (false, false));
    expect(_guide(), contains('Particulier\u00a0: gratuit pour le moment.'));
    expect(_guide(), contains('Aucun abonnement n’est demandé pour le moment. Si cela change, tu es prévenu'));
    expect(_guide(), isNot(contains('3\u00a0000')));
  });

  test('allumé : le prix, l’essai et le jour choisis, en français et en anglais', () async {
    final now = DateTime.now().toUtc();
    // The trial given to everyone still runs.
    await _decide(active: true, starts: now.subtract(const Duration(days: 1)), until: DateTime.utc(now.year + 1, 3, 1, 12), price: 4500, days: 10);
    expect(privateDriverText, 'Gratuit jusqu’au 1er mars, puis 4\u00a0500\u00a0F pour 30 jours');
    expect(subscriptionOnSale(DateTime.now()), isTrue);
    expect(trialText, 'Tu conduis gratuitement au moins jusqu’au 1er mars.');
    // Over: a new driver still has the trial after the first ride.
    await _decide(active: true, starts: now.subtract(const Duration(days: 30)), until: now.subtract(const Duration(days: 20)), price: 12500, days: 10);
    expect(privateDriverText, 'Essai de 10 jours, puis 12\u00a0500\u00a0F pour 30 jours');
    expect(_guide(), contains('lance ton essai gratuit\u00a0: 10 jours.'));
    expect(_guide(), contains('Ensuite, 12\u00a0500\u00a0F pour 30 jours'));
    expect(subscriptionLabel, 'Abonnement de 30 jours (12\u00a0500\u00a0F)');
    appLanguage.value = AppLanguage.en;
    expect(privateDriverText, 'Trial of 10 days, then 12,500\u00a0F for 30 days');
    expect(buySubscriptionLabel, 'Take 30 days of subscription (12,500\u00a0F)');
  });

  test('le jour de la fin de l’essai est celui du Cameroun', () async {
    final year = DateTime.now().year + 1;
    await _decide(active: true, starts: DateTime.now().subtract(const Duration(days: 1)), until: DateTime.utc(year, 2, 9, 23, 30));
    expect(privateDriverText, startsWith('Gratuit jusqu’au 10 février'), reason: '23:30 UTC is 0:30 the next day in Douala');
  });

  testWidgets('chauffeur, abonnement éteint : ni étape d’abonnement, ni bouton pour payer', (tester) async {
    await tester.runAsync(() => _decide(active: false));
    await _open(tester, 'running');
    expect(find.text('Accès actif'), findsOneWidget);
    expect(find.text('Aucun abonnement n’est demandé pour le moment.'), findsOneWidget);
    expect(find.textContaining('Abonnement de 30 jours'), findsNothing);
    expect(find.textContaining('Prendre 30 jours'), findsNothing);
    expect(find.text('Essai gratuit'), findsNothing);
  });

  testWidgets('chauffeur, abonnement prévu pour plus tard : le jour est dit, rien n’est encore à payer', (tester) async {
    final starts = DateTime.now().add(const Duration(days: 5));
    await tester.runAsync(() => _decide(active: true, starts: starts, until: starts.add(const Duration(days: 7))));
    await _open(tester, 'running');
    expect(find.textContaining('Tu conduis gratuitement au moins jusqu’au'), findsOneWidget);
    expect(find.textContaining('Prendre 30 jours'), findsNothing);
  });

  testWidgets('chauffeur, essai fini : le bouton porte le prix choisi ; éteint entre-temps, l’écran le dit et le bouton part', (tester) async {
    final now = DateTime.now();
    await tester.runAsync(() => _decide(active: true, starts: now.subtract(const Duration(days: 20)), until: now.subtract(const Duration(days: 13)), price: 5000));
    final driver = await _open(tester, 'ended');
    expect(find.text('Abonnement nécessaire'), findsOneWidget);
    expect(find.textContaining('un abonnement de 5\u00a0000\u00a0F pour 30 jours est nécessaire'), findsOneWidget);
    // He turns it off while this screen is open: the server refuses the purchase, and the screen follows.
    driver.refusal = PhotoFailure.notOnSale;
    _server.body = controls();
    await tester.tap(find.text('Prendre 30 jours d’abonnement (5\u00a0000\u00a0F)'));
    await settle(tester);
    expect(driver.bought, 1);
    expect(find.text('Aucun abonnement n’est demandé pour le moment\u00a0: il n’y a rien à payer.'), findsOneWidget);
    expect(find.textContaining('Prendre 30 jours'), findsNothing);
  });

  test('un service en pause : chaque écran dit lequel, sans parler d’erreur', () async {
    await _decide(active: false, paused: ['rides', 'vip']);
    expect(rideMessage(PhotoFailure.servicePaused), 'Les courses en ville sont en pause pour le moment. Réessaie plus tard.');
    await _decide(active: false, paused: ['vip']);
    expect(rideMessage(PhotoFailure.servicePaused), 'Le VIP est en pause pour le moment. Le partagé reste ouvert, pour 3 personnes au plus.');
    expect(voyageMessage(PhotoFailure.servicePaused), startsWith('Les voyages sont en pause pour le moment. Les places déjà réservées restent valables.'));
    expect(paymentMessage(PhotoFailure.servicePaused), startsWith('C’est en pause pour le moment. Ton argent reste sur ton compte'));
    // Too many Mobile Money requests: the wait the server gives.
    expect(paymentMessage(PhotoFailure.tooManyAttempts, const Duration(minutes: 10)), contains('10'));
    expect(paymentMessage(PhotoFailure.tooManyAttempts), 'Trop de demandes. Réessaie plus tard.');
  });
}

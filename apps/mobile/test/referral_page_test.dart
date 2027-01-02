import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/referral_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/referrals/presentation/referral_page.dart';

import 'driver_document_test.dart' as fixture;

String now() => DateTime.now().toUtc().toIso8601String();

/// Mirrors K22: own code, never oneself, one permanent referrer.
class ReferralFixture extends fixture.Gateway implements ReferralGateway {
  ReferralFixture(LoginSession session) : super(session, 'taxi', 'holder');
  static const own = 'WAKA2345', known = 'BCDFGH78';
  String? attached;
  String? attachedAt;
  /// The bonus totals the server adds (R05/R03); empty like an older server.
  Map<String, Object?> bonuses = const {};
  final attempts = <String>[];

  @override
  Future<ReferralView> referral(LoginSession s, String client) async =>
      ReferralView.parse({'referralCode': own, 'referrerAttached': attached != null, 'attachedAt': attachedAt, ...bonuses});

  @override
  Future<LinkageView> attachReferrer(LoginSession s, String client, String code) async {
    attempts.add(code);
    if (code == own) throw const PhotoProblem(PhotoFailure.selfReferral);
    if (code != known) throw const PhotoProblem(PhotoFailure.codeNotRecognized);
    final created = attached == null;
    attached = code;
    attachedAt ??= now();
    return LinkageView.parse({'attachedAt': attachedAt, 'created': created});
  }
}

void main() {
  test('lecture stricte : code ambigu ou état incohérent refusé', () {
    expect(() => ReferralView.parse({'referralCode': 'ABCDEF01', 'referrerAttached': false, 'attachedAt': null}),
        throwsA(isA<PhotoProblem>()));
    expect(() => ReferralView.parse({'referralCode': 'ABCDEFGH', 'referrerAttached': true, 'attachedAt': null}),
        throwsA(isA<PhotoProblem>()));
  });

  test('bonus de parrainage : deux totaux entiers, 0 ou plus, absents d’un serveur plus ancien', () {
    const base = {'referralCode': 'ABCDEFGH', 'referrerAttached': false, 'attachedAt': null};
    final older = ReferralView.parse(base);
    expect((older.bonusesXaf, older.bonusCount), (0, 0), reason: 'an older server sends neither');
    final paid = ReferralView.parse({...base, 'bonusesXaf': 1250, 'bonusCount': 9});
    expect((paid.bonusesXaf, paid.bonusCount), (1250, 9));
    final none = ReferralView.parse({...base, 'bonusesXaf': 0, 'bonusCount': 0});
    expect((none.bonusesXaf, none.bonusCount), (0, 0));
    for (final bad in <Object?>[-1, 12.5, '1250', null, true, 100000001]) {
      expect(() => ReferralView.parse({...base, 'bonusesXaf': bad, 'bonusCount': 9}), throwsA(isA<PhotoProblem>()), reason: '$bad');
      expect(() => ReferralView.parse({...base, 'bonusesXaf': 1250, 'bonusCount': bad}), throwsA(isA<PhotoProblem>()),
          reason: '$bad');
    }
    expect(() => ReferralView.parse({...base, 'bonusesXaf': 1250, 'bonusCount': 9, 'referees': ['Paul Etoa']}),
        throwsA(isA<PhotoProblem>()), reason: 'any other field is still refused');
  });

  test('bonus de parrainage : une ligne courte, rien avant le premier bonus', () {
    ReferralView view(int xaf, int count) => ReferralView('ABCDEFGH', false, null, bonusesXaf: xaf, bonusCount: count);
    expect(referralBonusText(view(1250, 9)), 'Tu as reçu 1\u202f250\u00a0F de bonus sur 9 courses.');
    expect(referralBonusText(view(100, 1)), 'Tu as reçu 100\u00a0F de bonus sur une course.');
    expect(referralBonusText(view(1234567, 1250)), 'Tu as reçu 1\u202f234\u202f567\u00a0F de bonus sur 1\u202f250 courses.');
    expect(referralBonusText(view(0, 0)), isNull);
    expect(referralBonusText(view(0, 3)), isNull);
    expect(referralBonusText(view(50, 0)), isNull);
  });

  for (final (bonuses, line) in [
    (const <String, Object?>{'bonusesXaf': 1250, 'bonusCount': 9}, 'Tu as reçu 1\u202f250\u00a0F de bonus sur 9 courses.'),
    (const <String, Object?>{'bonusesXaf': 0, 'bonusCount': 0}, null),
    (const <String, Object?>{}, null),
  ]) {
    testWidgets('écran Parrainage : bonus ${bonuses['bonusesXaf'] ?? 'absent'} montré en une ligne, sans rien sur les filleuls',
        (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final login = (await tester.runAsync(() async {
        final session = fixture.grant();
        final store = fixture.MemoryStore();
        await store.write(LoginSnapshot(randomLoginId(), session: session));
        final login = LoginFlow(ReferralFixture(session)..bonuses = bonuses, store);
        await login.initialize();
        return login;
      }))!;
      await tester.pumpWidget(MaterialApp(home: ReferralPage(login: login, openLink: (_) async => true)));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(find.text(ReferralFixture.own), findsOneWidget);
      if (line == null) {
        expect(find.byKey(const Key('bonus-parrainage')), findsNothing);
        expect(find.textContaining('Tu as reçu'), findsNothing);
      } else {
        expect(find.text(line), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
      login.dispose();
    });
  }

  for (final (size, former) in [(const Size(800, 2000), true), (const Size(320, 2000), false)]) {
    testWidgets('un prospecteur ne partage plus son code de parrainage (${size.width.toInt()} px) ; ses anciens bonus restent', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final login = (await tester.runAsync(() async {
        final session = fixture.grant();
        final store = fixture.MemoryStore();
        await store.write(LoginSnapshot(randomLoginId(), session: session));
        final login = LoginFlow(ReferralFixture(session)..bonuses = {'replaced': true, 'bonusesXaf': former ? 1250 : 0, 'bonusCount': former ? 9 : 0}, store);
        await login.initialize();
        return login;
      }))!;
      await tester.pumpWidget(MaterialApp(home: ReferralPage(login: login, openLink: (_) async => true)));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Ton code de prospecteur remplace ton code de parrainage'), findsOneWidget);
      expect(find.textContaining('Pendant une pause, cette page est fermée'), findsOneWidget);
      for (final gone in ['Partager sur WhatsApp', 'Copier mon code', 'Copier mon lien d’inscription', ReferralFixture.own]) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
      expect(find.text('Tes anciens filleuls restent, avec leurs bonus.'), former ? findsOneWidget : findsNothing);
      expect(find.text('Si tu avais déjà des filleuls, ils restent, avec leurs bonus.'), former ? findsNothing : findsOneWidget);
      expect(find.byKey(const Key('bonus-parrainage')), former ? findsOneWidget : findsNothing);
      // Without any bonus, its rules would say the contrary of the notice.
      expect(find.byKey(const Key('regle-bonus')), former ? findsOneWidget : findsNothing);
      expect(find.textContaining('te donne un bonus'), former ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox());
      login.dispose();
    });
  }

  testWidgets('son propre code est refusé, un code valable est enregistré une fois', (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, gateway) = (await tester.runAsync(() async {
      final session = fixture.grant();
      final store = fixture.MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: session));
      final gateway = ReferralFixture(session);
      final login = LoginFlow(gateway, store);
      await login.initialize();
      return (login, gateway);
    }))!;
    final opened = <Uri>[];
    await tester.pumpWidget(MaterialApp(home: ReferralPage(login: login, openLink: (link) async { opened.add(link); return true; })));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text(ReferralFixture.own), findsOneWidget);
    await tester.tap(find.text('Partager sur WhatsApp'));
    await tester.pump();
    expect(opened.single.host, 'wa.me');
    expect(opened.single.queryParameters['text'], 'Rejoins Ouimoon avec mon code de parrainage\u00a0: ${ReferralFixture.own}. '
        'Mets-le avant ta première course ou ton premier voyage, après ce n’est plus possible. https://ouimoon.com/inscription?c=${ReferralFixture.own}');
    // The same link alone, for somewhere else than WhatsApp.
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.tap(find.text('Copier mon lien d’inscription'));
    await tester.pumpAndSettle();
    expect(copied, 'https://ouimoon.com/inscription?c=${ReferralFixture.own}');
    expect(find.text('Lien copié.'), findsOneWidget);
    // The message leaves before the next one may come.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('avant leur première course ou leur premier voyage'), findsOneWidget);
    expect(find.byType(TextField), findsNothing, reason: 'the code has a page of its own');
    await tester.tap(find.text('Mettre le code de mon parrain'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextField, 'Code qu’on t’a donné');
    await tester.enterText(field, 'waka 2345');
    await tester.tap(find.text('Enregistrer ce code'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.textContaining('ton propre code'), findsOneWidget);
    expect(gateway.attempts, ['WAKA2345'], reason: 'espaces retirés, majuscules');
    await tester.enterText(field, 'BCDFGH78');
    await tester.tap(find.text('Enregistrer ce code'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Parrain enregistré.'), findsOneWidget);
    expect(find.textContaining('Il ne peut pas être changé librement'), findsOneWidget);
    expect(find.text('Mettre le code de mon parrain'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // Founder, 6 December 2026 (« Tout le jour versé à 4 h »): a bonus is acquired some hours after the ride without a claim;
  // a day's bonuses show pending together from midnight, then are all paid together the next day at 04:00 Douala. The
  // bonuses waiting are shown as one total, from rides of earlier days only.
  test('bonus en attente : total, prochain versement et délai facultatifs (serveur plus ancien), lus strictement', () {
    const base = {'referralCode': 'ABCDEFGH', 'referrerAttached': false, 'attachedAt': null};
    final older = ReferralView.parse(base);
    expect((older.pendingXaf, older.nextPayoutAt, older.validationHours), (0, null, 4), reason: 'an older server sends none');
    final full = ReferralView.parse({...base, 'bonusesXaf': 100, 'bonusCount': 1, 'pendingXaf': 1250,
      'nextPayoutAt': '2026-12-08T03:00:00Z', 'validationHours': 2});
    expect((full.bonusesXaf, full.pendingXaf, full.nextPayoutAt, full.validationHours), (100, 1250, DateTime.utc(2026, 12, 8, 3), 2));
    expect(ReferralView.parse({...base, 'pendingXaf': 0}).pendingXaf, 0, reason: 'each one alone');
    expect(ReferralView.parse({...base, 'nextPayoutAt': '2026-12-08T03:00:00Z'}).nextPayoutAt, DateTime.utc(2026, 12, 8, 3));
    expect(ReferralView.parse({...base, 'validationHours': 1}).validationHours, 1);
    for (final bad in <Object?>[-1, 12.5, '1250', null, true, 100000001]) {
      expect(() => ReferralView.parse({...base, 'pendingXaf': bad}), throwsA(isA<PhotoProblem>()), reason: 'pendingXaf $bad');
    }
    for (final bad in <Object?>['2026-12-08T03:00:00', '2026-12-08T04:00:00+01:00', '', '4 h', null, 1765162800, true]) {
      expect(() => ReferralView.parse({...base, 'nextPayoutAt': bad}), throwsA(isA<PhotoProblem>()), reason: 'nextPayoutAt $bad');
    }
    for (final bad in <Object?>[0, 5, 48, -1, 2.5, '4', null, true]) {
      expect(() => ReferralView.parse({...base, 'validationHours': bad}), throwsA(isA<PhotoProblem>()), reason: 'validationHours $bad');
    }
    expect(() => ReferralView.parse({...base, 'pendingXaf': 1250, 'pendingRides': [{'amountXaf': 100, 'endedAt': '2026-12-07T09:00:00Z'}]}),
        throwsA(isA<PhotoProblem>()), reason: 'never one line per ride: any other field is still refused');
  });

  test('compte à rebours vers le versement de 4 h : arrondi à la minute supérieure, rien une fois passé ; la règle avec le délai '
      'du serveur', () {
    // 04:00 Douala is 03:00 UTC.
    final payout = DateTime.utc(2026, 12, 8, 3);
    String? left(Duration before) => payoutCountdownText(payout, payout.subtract(before));
    expect(left(const Duration(hours: 3, minutes: 20)), 'dans 3\u202fh\u202f20');
    expect(left(const Duration(hours: 3, minutes: 19, seconds: 1)), 'dans 3\u202fh\u202f20', reason: 'rounded up');
    expect(left(const Duration(hours: 3)), 'dans 3\u202fh');
    expect(left(const Duration(hours: 1, minutes: 5)), 'dans 1\u202fh\u202f05');
    expect(left(const Duration(minutes: 45)), 'dans 45\u202fmin');
    expect(left(const Duration(seconds: 1)), 'dans 1\u202fmin', reason: 'never « 0 min »');
    expect(left(Duration.zero), isNull);
    expect(left(const Duration(minutes: -5)), isNull);
    ReferralView view(int pending, {DateTime? at, int hours = 4}) =>
        ReferralView('ABCDEFGH', false, null, pendingXaf: pending, nextPayoutAt: at, validationHours: hours);
    final now = payout.subtract(const Duration(hours: 3, minutes: 20));
    expect(referralPendingText(view(1250, at: payout), now),
        'En attente\u00a0: 1\u202f250\u00a0F – versé à 4\u202fh (dans 3\u202fh\u202f20) si tout est en ordre.');
    expect(referralPendingText(view(1250), now), 'En attente\u00a0: 1\u202f250\u00a0F – versé à 4\u202fh si tout est en ordre.',
        reason: 'a server that does not send the payout time');
    expect(referralPendingText(view(1250, at: payout), payout), 'En attente\u00a0: 1\u202f250\u00a0F – versé à 4\u202fh si tout est en ordre.',
        reason: 'payout time reached: no countdown');
    expect(referralPendingText(view(0, at: payout), now), isNull);
    expect(referralRuleText(view(0, hours: 2)), 'Les bonus d’une journée sont validés 2\u202fh après chaque course s’il n’y a pas '
        'de réclamation, puis versés tous ensemble le lendemain à 4\u202fh (heure de Douala). Après une réclamation suite à un '
        'incident, un bonus peut être annulé.');
    expect(referralRuleText(ReferralView.parse({'referralCode': 'ABCDEFGH', 'referrerAttached': false, 'attachedAt': null})),
        startsWith('Les bonus d’une journée sont validés 4\u202fh après chaque course'), reason: 'an older server: 4 h');
    for (final text in [referralRuleText(view(1250, at: payout)), referralPendingText(view(1250, at: payout), now)!]) {
      expect(text, isNot(contains('minuit')), reason: 'paid at 4 h, no longer at midnight');
    }
  });

  /// The page with [extra] fields in the server's answer, on [clock].
  Future<LoginFlow> openReferral(WidgetTester tester, Map<String, Object?> extra, {DateTime Function()? clock}) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final login = (await tester.runAsync(() async {
      final session = fixture.grant();
      final store = fixture.MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: session));
      final login = LoginFlow(ReferralFixture(session)..bonuses = extra, store);
      await login.initialize();
      return login;
    }))!;
    await tester.pumpWidget(MaterialApp(home: ReferralPage(login: login, openLink: (_) async => true,
        clock: clock ?? DateTime.now)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    return login;
  }

  testWidgets('écran Parrainage : en attente avec un compte à rebours mis à jour chaque minute, arrêté à 4 h ; règle sous les '
      'totaux', (tester) async {
    // 00:40 in Douala, the next payout at 04:00 (03:00 UTC).
    var now = DateTime.utc(2026, 12, 7, 23, 40);
    final login = await openReferral(tester, {'bonusesXaf': 100, 'bonusCount': 1, 'pendingXaf': 1250,
      'nextPayoutAt': '2026-12-08T03:00:00Z', 'validationHours': 2}, clock: () => now);
    String? pending() => tester.widget<Text>(find.byKey(const Key('bonus-en-attente'))).data;
    expect(pending(), 'En attente\u00a0: 1\u202f250\u00a0F – versé à 4\u202fh (dans 3\u202fh\u202f20) si tout est en ordre.');
    expect(find.text('Tu as reçu 100\u00a0F de bonus sur une course.'), findsOneWidget);
    final rule = find.byKey(const Key('regle-bonus'));
    expect(tester.widget<Text>(rule).data, startsWith('Les bonus d’une journée sont validés 2\u202fh après chaque course'));
    expect(tester.widget<Text>(rule).data, contains('versés tous ensemble le lendemain à 4\u202fh (heure de Douala)'));
    expect(tester.getTopLeft(rule).dy, greaterThan(tester.getTopLeft(find.byKey(const Key('bonus-en-attente'))).dy),
        reason: 'under the totals');
    expect(tester.getTopLeft(find.byKey(const Key('bonus-en-attente'))).dy,
        greaterThan(tester.getTopLeft(find.byKey(const Key('bonus-parrainage'))).dy));
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(pending(), contains('(dans 3\u202fh\u202f19)'), reason: 'one minute later');
    now = DateTime.utc(2026, 12, 8, 2, 59);
    await tester.pump(const Duration(minutes: 1));
    expect(pending(), contains('(dans 1\u202fmin)'));
    now = DateTime.utc(2026, 12, 8, 3);
    await tester.pump(const Duration(minutes: 1));
    expect(pending(), 'En attente\u00a0: 1\u202f250\u00a0F – versé à 4\u202fh si tout est en ordre.', reason: 'payout time reached');
    // No timer is left once the payout time passed: the test binding would report one still pending after the page is gone.
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('écran Parrainage : le compte à rebours s’arrête quand on quitte la page', (tester) async {
    final login = await openReferral(tester, {'pendingXaf': 300, 'nextPayoutAt': '2026-12-08T03:00:00Z', 'validationHours': 3},
        clock: () => DateTime.utc(2026, 12, 7, 16, 30, 15));
    expect(tester.widget<Text>(find.byKey(const Key('bonus-en-attente'))).data,
        'En attente\u00a0: 300\u00a0F – versé à 4\u202fh (dans 10\u202fh\u202f30) si tout est en ordre.');
    // The countdown is armed here; leaving the page must cancel it (the test binding fails on a timer still pending).
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  for (final (extra, label) in [
    (const <String, Object?>{}, 'serveur plus ancien'),
    (const <String, Object?>{'pendingXaf': 0, 'nextPayoutAt': '2026-12-08T03:00:00Z', 'validationHours': 1}, 'rien en attente'),
  ]) {
    testWidgets('écran Parrainage ($label) : pas de ligne en attente, la règle toujours là', (tester) async {
      final login = await openReferral(tester, extra);
      expect(find.byKey(const Key('bonus-en-attente')), findsNothing);
      expect(find.textContaining('En attente'), findsNothing);
      expect(tester.widget<Text>(find.byKey(const Key('regle-bonus'))).data,
          startsWith('Les bonus d’une journée sont validés ${extra['validationHours'] ?? 4}\u202fh après chaque course'));
      await tester.pumpWidget(const SizedBox());
      login.dispose();
    });
  }
}

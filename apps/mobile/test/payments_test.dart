import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/payment_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/payments/presentation/pay_dialog.dart';
import 'package:waka_mobile/features/payments/presentation/wallet_page.dart';
import 'package:waka_mobile/features/voyages/presentation/voyages_page.dart';

import 'driver_document_test.dart' as fixture;
import 'voyages_page_test.dart' show VoyageFixture, iso, departure, reservationJson, settle;

/// A stand-in server that keeps the two pockets and answers like K33.
class PayFixture extends VoyageFixture implements PaymentGateway {
  PayFixture(super.session);
  int credit = 2000, earnings = 1200;
  /// The price the server charges for a ride or a trip: the phone never sends it.
  int rideAmount = 12000;
  final calls = <String>[];
  final keys = <String>[];
  final payments = <String, Map<String, Object?>>{};
  String nextState = 'pending';
  String? nextPage;

  Map<String, Object?> paymentJson(String id, String purpose, String? target, String method, int amount, String state, bool applied) => {
    'paymentId': id, 'purpose': purpose, 'targetId': target, 'method': method, 'chargedXaf': amount, 'creditedXaf': amount,
    'feeXaf': 0, 'state': state, 'applied': applied, 'createdAt': iso(departure), 'settledAt': state == 'pending' ? null : iso(departure),
    'idempotentReplay': false, 'checkoutUrl': state == 'pending' && !(method == 'credit' || method == 'earnings') ? nextPage : null,
  };

  /// The payment each request gave up with « Payer autrement » (K73), null when none.
  final replaced = <String?>[];
  /// The server's limit of Mobile Money payments waiting for a service is reached (K73): it returns the one given up.
  bool waitingLimit = false;

  @override
  Future<PaymentView> pay(LoginSession s, String c, String key, String purpose, String? target, String method, String? phone,
      int? amount, {String? replaces}) async {
    calls.add('pay:$purpose:$method:${phone ?? '-'}:${amount ?? '-'}');
    keys.add(key);
    replaced.add(replaces);
    // Same key, same payment, as on the server.
    if (payments.containsKey(key)) return PaymentView.parse({...payments[key]!, 'idempotentReplay': true});
    if (waitingLimit && replaces != null && !(method == 'credit' || method == 'earnings')) {
      return PaymentView.parse({...payments[replaces]!, 'idempotentReplay': true});
    }
    final charged = amount ?? rideAmount;
    final internal = method == 'credit' || method == 'earnings';
    if (internal && (method == 'credit' ? credit : earnings) < charged) throw const PhotoProblem(PhotoFailure.insufficientCredit);
    final json = paymentJson(key, purpose, target, method, charged, internal ? 'succeeded' : nextState, internal);
    payments[key] = json;
    return PaymentView.parse(json);
  }

  /// Payments whose state the next checks return as it is, instead of a confirmation.
  final frozen = <String>{};

  @override
  Future<PaymentView> payment(LoginSession s, String c, String id) async {
    calls.add('check:$id');
    if (failedChecks > 0) { failedChecks--; throw PhotoProblem(checkFailure); }
    if (frozen.contains(id)) return PaymentView.parse(payments[id]!);
    final json = {...payments[id]!, 'state': 'succeeded', 'checkoutUrl': null, 'applied': payments[id]!['purpose'] != 'topup', 'settledAt': iso(departure)};
    if (json['purpose'] == 'topup') credit += json['chargedXaf'] as int;
    payments[id] = json;
    return PaymentView.parse(json);
  }

  /// The next checks of a payment that get no answer, and why.
  int failedChecks = 0;
  PhotoFailure checkFailure = PhotoFailure.unavailable;

  /// The account is closed or signed out elsewhere: the server refuses the session everywhere.
  bool sessionRefused = false;

  /// Founder, 16 December 2026: the history of the money was touched, the server lets no withdrawal leave.
  bool withdrawalsPaused = false;
  /// The same day: the provider has not activated the withdrawals yet. Null: this server does not say it.
  bool? soon = false;
  bool refusedAsSoon = false;
  /// The provider refuses to send the next withdrawals: the whole sum is back at once.
  bool refusesWithdrawals = false;

  @override
  Future<LoginAccount> me(LoginSession s, String c) async {
    if (sessionRefused) throw const LoginProblem(LoginFailure.denied);
    return super.me(s, c);
  }

  /// The recent movements the server lists.
  List<Map<String, Object?>> lines = [{'at': iso(departure), 'pocket': 'earnings', 'amountXaf': 1200, 'kind': 'settlement'}];

  /// The next readings of the wallet that get no answer.
  int lostWallets = 0;
  WithdrawalView? lastWithdrawal;

  @override
  Future<WalletView> wallet(LoginSession s, String c) async {
    if (lostWallets > 0) { lostWallets--; throw const PhotoProblem(PhotoFailure.uncertain); }
    return WalletView.parse({'creditXaf': credit, 'earningsXaf': earnings, 'lines': lines});
  }

  @override
  Future<bool> withdrawalsSoon(LoginSession s, String c) async {
    return soon ?? (throw const PhotoProblem(PhotoFailure.notFound));
  }

  /// The founder's smallest withdrawal; null: this server does not say it. [raisedTo]: he raises it before the next one.
  int? minimum = 2000;
  int? raisedTo;

  @override
  Future<int> withdrawalMinimum(LoginSession s, String c) async =>
      minimum == null ? throw const PhotoProblem(PhotoFailure.notFound) : withdrawalMinimumXaf({'minimumXaf': minimum});

  /// What a withdrawal costs; null: this server does not say it. [feesMovedTo]: applied before the next withdrawal.
  WithdrawalFees? fees = withdrawalPrice;
  WithdrawalFees? feesMovedTo;

  @override
  Future<WithdrawalFees> withdrawalFees(LoginSession s, String c) async => fees ?? (throw const PhotoProblem(PhotoFailure.notFound));

  final withdrawalKeys = <String>[];

  @override
  Future<WithdrawalView> withdraw(LoginSession s, String c, String key, String pocket, int total, String method, String phone, {int? feeXaf}) async {
    calls.add('withdraw:$pocket:$total:$method:$phone');
    withdrawalKeys.add(key);
    if (withdrawalsPaused) throw const PhotoProblem(PhotoFailure.withdrawalsPaused);
    if (raisedTo != null) minimum = raisedTo;
    if (minimum != null && total < minimum!) throw const PhotoProblem(PhotoFailure.withdrawalTooSmall);
    if (refusedAsSoon) { soon = true; throw const PhotoProblem(PhotoFailure.withdrawalsSoon); }
    if (feesMovedTo != null) fees = feesMovedTo;
    final received = withdrawalReceived(pocket, method, total, fees ?? withdrawalPrice);
    if (feeXaf != null && total - received > feeXaf) throw const PhotoProblem(PhotoFailure.withdrawalFeeChanged);
    if (refusesWithdrawals) {
      return WithdrawalView.parse({'withdrawalId': key, 'pocket': pocket, 'method': method, 'amountXaf': received, 'feeXaf': total - received,
        'state': 'failed', 'createdAt': iso(departure), 'settledAt': iso(departure), 'idempotentReplay': false});
    }
    if (pocket == 'earnings') { earnings -= total; } else { credit -= total; }
    return lastWithdrawal = WithdrawalView.parse({'withdrawalId': key, 'pocket': pocket, 'method': method, 'amountXaf': received, 'feeXaf': total - received,
      'state': 'pending', 'createdAt': iso(departure), 'settledAt': null, 'idempotentReplay': false});
  }

  @override
  Future<WithdrawalView> withdrawal(LoginSession s, String c, String id) async {
    if (lostWallets > 0) { lostWallets--; throw const PhotoProblem(PhotoFailure.uncertain); }
    return lastWithdrawal!;
  }
  @override
  Future<SubscriptionPeriodView> buySubscription(LoginSession s, String c, String key) async => throw UnimplementedError();
}

Future<(LoginFlow, PayFixture)> open(WidgetTester tester, Widget Function(LoginFlow) page,
    {int? earnings, void Function(PayFixture)? before, Size size = const Size(900, 2400)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = PayFixture(session);
    if (earnings != null) gateway.earnings = earnings;
    before?.call(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  await tester.pumpWidget(MaterialApp(home: page(login)));
  await settle(tester);
  return (login, gateway);
}

void main() {
  test('lecture stricte : champ en trop, état inconnu ou montant négatif refusés', () {
    final ok = {'paymentId': randomLoginId(), 'purpose': 'topup', 'targetId': null, 'method': 'cm.mtn', 'chargedXaf': 5000,
      'creditedXaf': 5000, 'feeXaf': 0, 'state': 'pending', 'applied': false, 'createdAt': iso(departure), 'settledAt': null,
      'idempotentReplay': false, 'checkoutUrl': null};
    expect(PaymentView.parse(ok).pending, isTrue);
    expect(PaymentView.parse({...ok, 'checkoutUrl': 'https://payin.moneyfusion.net/payment/Tk8aZ31q/Marchand'}).checkoutUrl?.host,
        'payin.moneyfusion.net');
    // SasPay, the provider used since 23 November 2026: its page for Orange Money (docs.saspay.me, checkout_url).
    for (final page in ['https://saspay.me/pay/abc', 'https://checkout.saspay.me/pay/abc?x=1']) {
      expect(PaymentView.parse({...ok, 'method': 'cm.orange', 'checkoutUrl': page}).checkoutUrl.toString(), page);
    }
    for (final page in ['http://checkout.saspay.me/x', 'https://saspay.me.evil.example/x', 'https://notsaspay.me/x', 'https://a@evil.example/saspay.me',
        'http://payin.moneyfusion.net/x', 'https://moneyfusion.net.evil.example/x', 'javascript:alert(1)', 5]) {
      expect(() => PaymentView.parse({...ok, 'checkoutUrl': page}), throwsA(isA<PhotoProblem>()), reason: '$page');
    }
    expect(() => PaymentView.parse({...ok, 'phone': '+237670000000'}), throwsA(isA<PhotoProblem>()));
    expect(() => PaymentView.parse({...ok, 'state': 'paid'}), throwsA(isA<PhotoProblem>()));
    expect(() => PaymentView.parse({...ok, 'chargedXaf': -1}), throwsA(isA<PhotoProblem>()));
    expect(() => WalletView.parse({'creditXaf': 0, 'earningsXaf': 0, 'lines': [
      {'at': iso(departure), 'pocket': 'savings', 'amountXaf': 5, 'kind': 'deposit'}]}), throwsA(isA<PhotoProblem>()));
    expect(withdrawMin, 2000, reason: 'founder, 3 December 2026, until the server says his own (28 December)');
    expect([for (final xaf in [500, 2000, 10000]) withdrawalMinimumXaf({'minimumXaf': xaf})], [500, 2000, 10000]);
    for (final bad in <Object?>[null, 500, {'minimumXaf': 0}, {'minimumXaf': 499}, {'minimumXaf': 10001}, {'minimumXaf': '500'},
      {'minimumXaf': 500.5}, {'minimumXaf': 500, 'pocket': 'credit'}, const <String, Object?>{}]) {
      expect(() => withdrawalMinimumXaf(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
    // The same sums as the server (WithdrawalFeeTest): the fee is part of what leaves the pocket.
    for (final method in operatorLabels.keys) {
      expect(withdrawalReceived('credit', method, 2000), 1672);
      expect(withdrawalReceived('earnings', method, 2000), 1832);
      expect(withdrawalReceived('earnings', method, 10000), 9546);
      expect(withdrawalReceived('credit', method, 10000), 9149);
    }
  });

  test('bonus de parrainage : une ligne de gains acceptée, montant et date seulement', () {
    final wallet = WalletView.parse({'creditXaf': 0, 'earningsXaf': 250, 'lines': [
      {'at': iso(departure), 'pocket': 'earnings', 'amountXaf': 250, 'kind': 'referral_bonus'}]});
    expect(wallet.lines.single.kind, 'referral_bonus');
    expect(wallet.lines.single.amountXaf, 250);
    expect(() => WalletView.parse({'creditXaf': 0, 'earningsXaf': 250, 'lines': [
      {'at': iso(departure), 'pocket': 'earnings', 'amountXaf': 250, 'kind': 'referral_bonus', 'referee': 'Paul Etoa'}]}),
        throwsA(isA<PhotoProblem>()), reason: 'nothing about the referred person is read');
    expect(() => WalletView.parse({'creditXaf': 0, 'earningsXaf': 250, 'lines': [
      {'at': iso(departure), 'pocket': 'earnings', 'amountXaf': 250, 'kind': 'bonus'}]}), throwsA(isA<PhotoProblem>()),
        reason: 'an unknown kind is still refused');
  });

  test('bonus de parrainage repris : une ligne de gains en sortie, montant et date seulement ; jamais une entrée', () {
    final wallet = WalletView.parse({'creditXaf': 0, 'earningsXaf': 0, 'lines': [
      {'at': iso(departure), 'pocket': 'earnings', 'amountXaf': -250, 'kind': 'referral_bonus_reversal'},
      {'at': iso(departure), 'pocket': 'earnings', 'amountXaf': 250, 'kind': 'referral_bonus'}]});
    expect(wallet.lines.first.kind, 'referral_bonus_reversal');
    expect(wallet.lines.first.amountXaf, -250);
    expect(wallet.lines.first.pocket, 'earnings');
    expect(walletKinds, contains('referral_bonus_reversal'));
    expect(() => WalletView.parse({'creditXaf': 0, 'earningsXaf': 250, 'lines': [
      {'at': iso(departure), 'pocket': 'earnings', 'amountXaf': 250, 'kind': 'referral_bonus_reversal'}]}),
        throwsA(isA<PhotoProblem>()), reason: 'a bonus taken back is a debit, never money coming in');
    expect(() => WalletView.parse({'creditXaf': 0, 'earningsXaf': -250, 'lines': [
      {'at': iso(departure), 'pocket': 'earnings', 'amountXaf': -250, 'kind': 'referral_bonus_reversal', 'referee': 'Paul Etoa'}]}),
        throwsA(isA<PhotoProblem>()), reason: 'nothing about the referred person is read');
    expect(() => WalletView.parse({'creditXaf': 0, 'earningsXaf': -250, 'lines': [
      {'at': iso(departure), 'pocket': 'earnings', 'amountXaf': -250, 'kind': 'referral_bonus_reversed'}]}),
        throwsA(isA<PhotoProblem>()), reason: 'only the exact kind');
  });

  test('poche sous zéro : des gains repris après un remboursement sont lus, sans rien accepter d’autre', () {
    final wallet = WalletView.parse({'creditXaf': 2000, 'earningsXaf': -800, 'lines': [
      {'at': iso(departure), 'pocket': 'earnings', 'amountXaf': -800, 'kind': 'other'}]});
    expect(wallet.earningsXaf, -800);
    expect(walletDebtText(wallet), 'Tes gains sont négatifs\u00a0: tes prochaines courses les remettent à zéro.');
    expect(walletDebtText(WalletView.parse({'creditXaf': -300, 'earningsXaf': 0, 'lines': const []})),
        'Ton crédit est négatif\u00a0: une recharge le remet à zéro.');
    expect(walletDebtText(WalletView.parse({'creditXaf': 0, 'earningsXaf': 0, 'lines': const []})), isEmpty);
    for (final bad in [-100000001, 100000001, 1.5, '-800', null]) {
      expect(() => WalletView.parse({'creditXaf': 0, 'earningsXaf': bad, 'lines': const []}), throwsA(isA<PhotoProblem>()),
          reason: '$bad');
    }
  });

  testWidgets('Mon argent : des gains négatifs sont dits avec le moyen de revenir à zéro ; rien à retirer, pas de retrait',
      (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: -800);
    expect(find.text('-800\u00a0F'), findsOneWidget);
    expect(find.text('Tes gains sont négatifs\u00a0: tes prochaines courses les remettent à zéro.'), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(find.ancestor(of: find.text('Retirer'),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton))).onPressed, isNotNull,
        reason: 'the credit of 2 000\u00a0F can still be withdrawn');
    gateway.credit = 0;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(home: WalletPage(login: login, pollEvery: null)));
    await settle(tester);
    expect(tester.widget<ButtonStyleButton>(find.ancestor(of: find.text('Retirer'),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton))).onPressed, isNull,
        reason: 'nothing above zero to withdraw');
    expect(gateway.calls.where((c) => c.startsWith('withdraw')), isEmpty);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('Mon argent : un bonus de parrainage se lit « Bonus de parrainage · gains », avec son montant', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null));
    gateway.lines = [{'at': iso(departure), 'pocket': 'earnings', 'amountXaf': 250, 'kind': 'referral_bonus'}];
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(home: WalletPage(login: login, pollEvery: null)));
    await settle(tester);
    expect(find.text('Bonus de parrainage · gains'), findsOneWidget);
    expect(find.text('+250\u00a0F'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('Mon argent : une ligne de bonus montre le jour seulement, une recharge garde son heure', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null));
    final day = DateTime.utc(2026, 12, 4, 23); // minuit à Douala, le 5 décembre
    final topUp = DateTime.utc(2026, 12, 5, 9, 41);
    gateway.lines = [
      {'at': iso(day), 'pocket': 'earnings', 'amountXaf': 250, 'kind': 'referral_bonus'},
      {'at': iso(topUp), 'pocket': 'credit', 'amountXaf': 2000, 'kind': 'deposit'},
    ];
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(home: WalletPage(login: login, pollEvery: null)));
    await settle(tester);
    final bonus = find.widgetWithText(ListTile, 'Bonus de parrainage · gains');
    expect(find.descendant(of: bonus, matching: find.text('5 déc.')), findsOneWidget,
        reason: 'the day alone, never « 00:00 », and the Douala day whatever the zone of the phone running the test');
    final deposit = find.widgetWithText(ListTile, 'Recharge · crédit');
    final here = topUp.toLocal();
    expect(find.descendant(of: deposit, matching: find.text('${here.day} déc. à ${here.toString().substring(11, 16)}')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // The tester's recording of 16 December 2026: his driver read « Remboursement ou gain · gains » for what he had earned.
  testWidgets('Mon argent : un gain se lit comme un gain, un remboursement comme un remboursement, dans les deux langues', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null));
    final at = DateTime.utc(2026, 12, 16, 14, 30);
    gateway.lines = [
      {'at': iso(at), 'pocket': 'earnings', 'amountXaf': 252, 'kind': 'settlement'},
      {'at': iso(at), 'pocket': 'credit', 'amountXaf': 280, 'kind': 'settlement'},
    ];
    addTearDown(() => appLanguage.value = AppLanguage.fr);
    for (final (language, gain, refund, day) in const [(AppLanguage.fr, 'Gain d’un trajet', 'Remboursement · crédit', '16 déc. à '),
        (AppLanguage.en, 'Trip earnings', 'Refund · credit', '16 Dec at ')]) {
      appLanguage.value = language;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MaterialApp(home: WalletPage(login: login, pollEvery: null)));
      await settle(tester);
      expect(find.descendant(of: find.widgetWithText(ListTile, gain), matching: find.text('+252\u00a0F')), findsOneWidget);
      expect(find.descendant(of: find.widgetWithText(ListTile, refund), matching: find.text('+280\u00a0F')), findsOneWidget);
      expect(find.textContaining(day), findsNWidgets(2), reason: 'a date people read, not 2026-12-16');
    }
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // Independent review of the screens, 30 December 2026: « Mouvement · gains −561 F » said nothing of why the money left.
  testWidgets('Mon argent : un gain repris et un client remboursé le disent, dans les deux langues', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null));
    gateway.lines = [
      {'at': iso(departure), 'pocket': 'earnings', 'amountXaf': -561, 'kind': 'other'},
      {'at': iso(departure), 'pocket': 'credit', 'amountXaf': 660, 'kind': 'other'},
    ];
    addTearDown(() => appLanguage.value = AppLanguage.fr);
    for (final (language, taken, back) in const [(AppLanguage.fr, 'Gain repris', 'Argent rendu · crédit'),
        (AppLanguage.en, 'Earnings taken back', 'Money returned · credit')]) {
      appLanguage.value = language;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MaterialApp(home: WalletPage(login: login, pollEvery: null)));
      await settle(tester);
      expect(find.descendant(of: find.widgetWithText(ListTile, taken), matching: find.text('-561\u00a0F')), findsOneWidget);
      expect(find.descendant(of: find.widgetWithText(ListTile, back), matching: find.text('+660\u00a0F')), findsOneWidget);
      expect(find.textContaining('Mouvement'), findsNothing);
    }
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('Mon argent : un bonus repris se lit « Bonus de parrainage repris · gains », en sortie, sans la couleur des entrées',
      (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: 950);
    gateway.lines = [
      {'at': iso(departure), 'pocket': 'earnings', 'amountXaf': -250, 'kind': 'referral_bonus_reversal'},
      {'at': iso(departure), 'pocket': 'earnings', 'amountXaf': 250, 'kind': 'referral_bonus'},
    ];
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(home: WalletPage(login: login, pollEvery: null)));
    await settle(tester);
    expect(find.text('Bonus de parrainage repris · gains'), findsOneWidget);
    expect(find.text('Bonus de parrainage · gains'), findsOneWidget);
    final taken = find.descendant(of: find.widgetWithText(ListTile, 'Bonus de parrainage repris · gains'), matching: find.text('-250\u00a0F'));
    expect(taken, findsOneWidget, reason: 'money leaving: a minus sign, no plus');
    expect(find.text('+-250\u00a0F'), findsNothing);
    final paid = find.descendant(of: find.widgetWithText(ListTile, 'Bonus de parrainage · gains'), matching: find.text('+250\u00a0F'));
    expect(paid, findsOneWidget);
    final context = tester.element(taken);
    expect(tester.widget<Text>(taken).style?.color, Theme.of(context).colorScheme.onSurface);
    expect(tester.widget<Text>(taken).style?.color, isNot(tester.widget<Text>(paid).style?.color),
        reason: 'not the colour of money coming in');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('recharger : aucun frais, confirmation sur le téléphone puis crédit ajouté', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null));
    expect(find.text('2 000\u00a0F'), findsOneWidget);
    expect(find.text('1 200\u00a0F'), findsOneWidget);
    await tester.tap(find.text('Recharger'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '5000');
    await tester.tap(find.text('Continuer'));
    await tester.pumpAndSettle();
    expect(find.text('Aucun frais à la recharge.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '67 000 0000');
    await tester.tap(find.text('Payer 5 000\u00a0F'));
    await settle(tester);
    expect(gateway.calls.last, 'pay:topup:cm.mtn:+237670000000:5000');
    expect(find.textContaining('Confirme le paiement de 5 000\u00a0F sur ton téléphone'), findsOneWidget);
    await tester.tap(find.text('Vérifier'));
    await settle(tester);
    expect(find.text('Recharge reçue\u00a0: 5 000\u00a0F ajoutés à ton crédit Ouimoon.'), findsOneWidget);
    await tester.tap(find.text('Fermer'));
    await settle(tester);
    expect(find.text('7 000\u00a0F'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('MoneyFusion : la page de paiement s’ouvre une fois, puis par le bouton', (tester) async {
    final opened = <Uri>[];
    final (login, gateway) = await open(tester, (login) => Scaffold(body: PayDialog(login: login, purpose: 'topup', amountXaf: 5000,
        pollEvery: null, openPage: (page) async { opened.add(page); return true; })));
    gateway.nextPage = 'https://payin.moneyfusion.net/payment/Tk8aZ31q/Marchand';
    await tester.enterText(find.byType(TextField), '670000000');
    await tester.tap(find.text('Payer 5 000\u00a0F'));
    await settle(tester);
    expect(opened.map((u) => u.toString()), ['https://payin.moneyfusion.net/payment/Tk8aZ31q/Marchand']);
    expect(find.textContaining('Termine le paiement de 5 000\u00a0F sur la page de paiement'), findsOneWidget);
    await tester.tap(find.text('Ouvrir la page de paiement'));
    await settle(tester);
    expect(opened, hasLength(2));
    await tester.tap(find.text('Vérifier'));
    await settle(tester);
    expect(find.text('Recharge reçue\u00a0: 5 000\u00a0F ajoutés à ton crédit Ouimoon.'), findsOneWidget);
    expect(find.text('Ouvrir la page de paiement'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('Orange Money par SasPay : sa page de paiement s’ouvre, sans parler de MoneyFusion', (tester) async {
    final opened = <Uri>[];
    final (login, gateway) = await open(tester, (login) => Scaffold(body: PayDialog(login: login, purpose: 'topup', amountXaf: 5000,
        pollEvery: null, openPage: (page) async { opened.add(page); return true; })));
    gateway.nextPage = 'https://checkout.saspay.me/pay/abc';
    await tester.tap(find.text('Orange Money'));
    await tester.enterText(find.byType(TextField), '690000000');
    await tester.tap(find.text('Payer 5 000\u00a0F'));
    await settle(tester);
    expect(gateway.calls.last, 'pay:topup:cm.orange:+237690000000:5000');
    expect(opened.map((u) => u.toString()), ['https://checkout.saspay.me/pay/abc']);
    expect(find.textContaining('Termine le paiement de 5 000\u00a0F sur la page de paiement'), findsOneWidget);
    expect(find.textContaining('MoneyFusion'), findsNothing);
    await tester.tap(find.text('Vérifier'));
    await settle(tester);
    expect(find.text('Recharge reçue\u00a0: 5 000\u00a0F ajoutés à ton crédit Ouimoon.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('une vérification sans réponse n’arrête pas les suivantes : le paiement se confirme tout seul, sans message d’erreur', (tester) async {
    final (login, gateway) = await open(tester, (login) => Scaffold(body: PayDialog(login: login, purpose: 'topup', amountXaf: 5000)));
    await tester.enterText(find.byType(TextField), '670000000');
    await tester.tap(find.text('Payer 5 000\u00a0F'));
    await settle(tester);
    gateway.failedChecks = 2;
    for (var i = 0; i < 2; i++) {
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
      expect(find.textContaining('Confirme le paiement de 5 000\u00a0F sur ton téléphone'), findsOneWidget);
      expect(find.textContaining('momentanément indisponible'), findsNothing, reason: 'he has paid: the next check follows');
    }
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(find.text('Recharge reçue\u00a0: 5 000\u00a0F ajoutés à ton crédit Ouimoon.'), findsOneWidget);
    expect(gateway.calls.where((c) => c.startsWith('check:')), hasLength(3));
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('« Vérifier » refusé par la session : le message reste, et aucune vérification automatique ne repart', (tester) async {
    final (login, gateway) = await open(tester, (login) => Scaffold(body: PayDialog(login: login, purpose: 'topup', amountXaf: 5000)));
    await tester.enterText(find.byType(TextField), '670000000');
    await tester.tap(find.text('Payer 5 000\u00a0F'));
    await settle(tester);
    gateway..failedChecks = 1..checkFailure = PhotoFailure.denied;
    await tester.tap(find.text('Vérifier'));
    await settle(tester);
    expect(find.textContaining('La session est refusée'), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    await settle(tester);
    expect(gateway.calls.where((c) => c.startsWith('check:')), hasLength(1));
    expect(find.textContaining('Vérifie le montant'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('session perdue pendant le paiement : « Vérifier » le redit, sans faire croire que la vérification continue', (tester) async {
    final (login, gateway) = await open(tester, (login) => Scaffold(body: PayDialog(login: login, purpose: 'topup', amountXaf: 5000)));
    await tester.enterText(find.byType(TextField), '670000000');
    await tester.tap(find.text('Payer 5 000\u00a0F'));
    await settle(tester);
    gateway..failedChecks = 1..checkFailure = PhotoFailure.denied..sessionRefused = true;
    await tester.tap(find.text('Vérifier'));
    await settle(tester);
    expect(login.session, isNull);
    for (var i = 0; i < 2; i++) {
      expect(find.textContaining('La session est refusée'), findsOneWidget);
      await tester.tap(find.text('Vérifier'));
      await settle(tester);
      await tester.pump(const Duration(seconds: 8));
      await settle(tester);
    }
    expect(find.textContaining('La session est refusée'), findsOneWidget);
    expect(gateway.calls.where((c) => c.startsWith('check:')), hasLength(1));
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('page de paiement qui ne s’ouvre pas : c’est dit tant que le paiement attend', (tester) async {
    final (login, gateway) = await open(tester, (login) => Scaffold(body: PayDialog(login: login, purpose: 'topup', amountXaf: 5000,
        openPage: (page) async => false)));
    gateway..nextPage = 'https://checkout.saspay.me/pay/abc'..failedChecks = 2;
    await tester.enterText(find.byType(TextField), '690000000');
    await tester.tap(find.text('Payer 5 000\u00a0F'));
    await settle(tester);
    for (var i = 0; i < 2; i++) {
      expect(find.textContaining('La page de paiement ne s’est pas ouverte'), findsOneWidget);
      expect(find.text('Ouvrir la page de paiement'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
    }
    expect(find.textContaining('La page de paiement ne s’est pas ouverte'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(find.textContaining('Recharge reçue'), findsOneWidget);
    expect(find.textContaining('ne s’est pas ouverte'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('trente vérifications sans aucune réponse : la dernière le dit au client, puis il vérifie lui-même', (tester) async {
    final (login, gateway) = await open(tester, (login) => Scaffold(body: PayDialog(login: login, purpose: 'topup', amountXaf: 5000)));
    await tester.enterText(find.byType(TextField), '670000000');
    await tester.tap(find.text('Payer 5 000\u00a0F'));
    await settle(tester);
    gateway.failedChecks = 1000;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
    }
    expect(gateway.calls.where((c) => c.startsWith('check:')), hasLength(30));
    expect(find.textContaining('momentanément indisponible'), findsOneWidget);
    gateway.failedChecks = 0;
    await tester.tap(find.text('Vérifier'));
    await settle(tester);
    expect(find.text('Recharge reçue\u00a0: 5 000\u00a0F ajoutés à ton crédit Ouimoon.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('vérification sans réponse : dite si le client l’a demandée lui-même, et arrêtée quand sa session est refusée', (tester) async {
    final (login, gateway) = await open(tester, (login) => Scaffold(body: PayDialog(login: login, purpose: 'topup', amountXaf: 5000)));
    await tester.enterText(find.byType(TextField), '670000000');
    await tester.tap(find.text('Payer 5 000\u00a0F'));
    await settle(tester);
    gateway.failedChecks = 1;
    await tester.tap(find.text('Vérifier'));
    await settle(tester);
    expect(find.textContaining('momentanément indisponible'), findsOneWidget);
    gateway..failedChecks = 1..checkFailure = PhotoFailure.denied;
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    final asked = gateway.calls.where((c) => c.startsWith('check:')).length;
    expect(asked, 2);
    await tester.pump(const Duration(seconds: 20));
    await settle(tester);
    expect(gateway.calls.where((c) => c.startsWith('check:')), hasLength(asked));
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('paiement refusé sur le téléphone : rien de pris, nouvel essai avec une nouvelle clé', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null));
    gateway.nextState = 'failed';
    await tester.tap(find.text('Recharger'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '5000');
    await tester.tap(find.text('Continuer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '690000031');
    await tester.tap(find.text('Payer 5 000\u00a0F'));
    await settle(tester);
    expect(find.text('Paiement refusé ou annulé. Aucun argent n’a été pris.'), findsOneWidget);
    gateway.nextState = 'pending';
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), '670000000');
    await tester.tap(find.text('Payer 5 000\u00a0F'));
    await settle(tester);
    expect(find.textContaining('Confirme le paiement de 5 000\u00a0F'), findsOneWidget);
    expect(gateway.payments.length, 2, reason: 'a new key: the refused payment is not found again');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('retraits suspendus par la sécurité : la raison est dite, l’argent reste dans la poche', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: 5000);
    gateway.withdrawalsPaused = true;
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Mon numéro de retrait'), '600000000');
    await tester.enterText(find.widgetWithText(TextField, 'De 2 000 à 200 000\u00a0F, frais compris.'), '2000');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await settle(tester);
    expect(find.textContaining('Les retraits sont suspendus le temps d’une vérification'), findsOneWidget);
    expect(find.textContaining('Ton argent reste sur ton compte'), findsOneWidget);
    expect(gateway.earnings, 5000);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  test('ouverture des retraits : lecture stricte', () {
    expect(withdrawalOpeningSoon({'state': 'soon'}), isTrue);
    expect(withdrawalOpeningSoon({'state': 'open'}), isFalse);
    for (final wrong in [null, <String, Object?>{}, {'state': true}, {'state': 'closed'}, {'state': 'soon', 'phone': '+237600000000'}]) {
      expect(() => withdrawalOpeningSoon(wrong), throwsA(isA<PhotoProblem>()), reason: '$wrong');
    }
  });

  // Founder, 16 December 2026: « oui affiche le ».
  Future<void> tryWithdrawal(WidgetTester tester, [Size? size, bool allTheSame = false]) async {
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    if (allTheSame) {
      await tester.tap(find.text('Essayer quand même'));
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.widgetWithText(TextField, 'Mon numéro de retrait'), '600000000');
    await tester.enterText(find.widgetWithText(TextField, 'De 2 000 à 200 000\u00a0F, frais compris.'), '2000');
    await tester.pump();
    if (size != null) { tester.view.physicalSize = size; await tester.pumpAndSettle(); }
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await settle(tester);
    await tester.pumpAndSettle();
  }
  for (final size in const [Size(280, 653), Size(360, 640), Size(800, 360)]) {
    testWidgets('retraits pas encore activés : dits en maintenance, jamais comme un échec (${size.width.toInt()} de large)', (tester) async {
      final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: 5000);
      expect(find.text('Retraits en maintenance'), findsNothing);
      gateway.refusedAsSoon = true;
      await tryWithdrawal(tester, size);
      final window = find.byType(AlertDialog);
      expect(find.descendant(of: window, matching: find.text('Retraits en maintenance')).hitTestable(), findsOneWidget);
      expect(find.descendant(of: window, matching: find.textContaining('Ton argent est toujours sur ton compte Ouimoon')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'nothing overflows');
      await tester.tap(find.text('J’ai compris'));
      await tester.pumpAndSettle();
      expect(find.text('Retraits en maintenance', skipOffstage: false), findsOneWidget, reason: 'the page keeps it, before the next try');
      for (final wrong in ['Retrait non envoyé', 'Vérifie que ton numéro', 'a échoué', 'n’a pas pu être vérifiée']) {
        expect(find.textContaining(wrong, skipOffstage: false), findsNothing, reason: wrong);
      }
      expect(gateway.earnings, 5000);
      // The provider takes one: the notice goes away by itself, and the new request is not the refused one again.
      gateway.refusedAsSoon = false;
      gateway.soon = false;
      tester.view.physicalSize = const Size(900, 2400);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retirer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Essayer quand même'));
      await tester.pumpAndSettle();
      for (final written in ['2000', '+237600000000']) {
        expect(find.widgetWithText(TextField, written), findsOneWidget, reason: 'nothing has to be written again');
      }
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
      await tryWithdrawal(tester, null, true);
      expect(gateway.earnings, 3000);
      expect(gateway.withdrawalKeys.toSet(), hasLength(2));
      expect(find.text('Retraits en maintenance'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      login.dispose();
    });
  }

  testWidgets('retrait parti, solde illisible juste après : le retrait est dit, jamais « réessaie »', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: 5000);
    gateway.lostWallets = 1;
    await tryWithdrawal(tester);
    expect(find.textContaining('Retrait de 2 000\u00a0F en cours'), findsOneWidget);
    expect(find.textContaining('Le solde affiché n’est pas encore à jour\u00a0: touche la flèche en haut à droite.'), findsOneWidget);
    expect(find.textContaining('sans double paiement'), findsNothing, reason: 'a new try would be a second withdrawal');
    expect(find.text('5 000\u00a0F'), findsOneWidget);
    // Still no network: the withdrawal stays said, and nothing speaks of sending it again.
    for (final again in [find.byTooltip('Actualiser'), find.text('Vérifier le retrait')]) {
      gateway.lostWallets = 1;
      await tester.tap(again);
      await settle(tester);
      expect(find.textContaining('Retrait de 2 000\u00a0F en cours'), findsOneWidget);
      expect(find.textContaining('sans double paiement'), findsNothing);
    }
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('3 000\u00a0F'), findsOneWidget);
    expect(gateway.withdrawalKeys, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('retraits pas encore activés : dit avant tout essai ; un serveur qui ne le dit pas ne gêne pas la page', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: 5000);
    gateway.soon = true;
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('Retraits en maintenance'), findsOneWidget);
    expect(find.textContaining('Les retraits sont en maintenance pour le moment. Ton argent reste sur ton compte Ouimoon'), findsOneWidget);
    // « Retirer » says it at once, before anything is written (founder, 17 December 2026).
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    final window = find.byType(AlertDialog);
    expect(find.descendant(of: window, matching: find.text('Retraits en maintenance')), findsOneWidget);
    expect(find.descendant(of: window, matching: find.textContaining('Ton argent est toujours sur ton compte Ouimoon')), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('J’ai compris'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing, reason: 'no form opens behind it');
    expect(gateway.calls.where((c) => c.startsWith('withdraw:')), isEmpty);
    gateway.soon = null;
    await tester.pumpWidget(MaterialApp(home: WalletPage(key: UniqueKey(), login: login, pollEvery: null)));
    await settle(tester);
    expect(find.text('5 000\u00a0F'), findsOneWidget);
    expect(find.text('Retraits en maintenance'), findsNothing);
    expect(find.textContaining('n’a pas pu'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('retirer : la somme écrite comprend les frais, ce qui est reçu est annoncé avant (gains et crédit)', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: 5000);
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    final amount = find.widgetWithText(TextField, 'De 2 000 à 200 000\u00a0F, frais compris.');
    Future<void> refused(String sum, String reason) async {
      await tester.enterText(amount, sum);
      await tester.pump();
      expect(find.text(reason), findsNothing, reason: 'the old reason leaves as soon as something is corrected');
      expect(find.textContaining('Tu reçois'), findsNothing, reason: 'no sum is announced for a withdrawal that cannot leave');
      await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
      await tester.pumpAndSettle();
      expect(find.text(reason), findsOneWidget, reason: sum);
    }
    await tester.enterText(find.widgetWithText(TextField, 'Mon numéro de retrait'), '600000000');
    await refused('', 'Écris la somme à retirer, entre 2 000 et 200 000\u00a0F.');
    await refused('500', 'Le minimum est de 2 000\u00a0F\u00a0: écris une somme plus grande.');
    await refused('1999', 'Le minimum est de 2 000\u00a0F\u00a0: écris une somme plus grande.');
    await refused('200001', 'Le maximum est de 200 000\u00a0F par retrait.');
    await refused('5001', 'Cette poche contient 5 000\u00a0F\u00a0: écris une somme plus petite.');

    await tester.enterText(amount, '2000');
    await tester.pump();
    expect(find.text('Tu reçois 1 832\u00a0F · frais compris\u00a0: 168\u00a0F'), findsOneWidget);
    expect(find.textContaining('2 000\u00a0F coûtent 168\u00a0F de frais'), findsOneWidget);
    expect(find.textContaining('Un seul gros retrait coûte moins cher que plusieurs petits'), findsOneWidget);
    await tester.tap(find.text(operatorLabels['cm.orange']!));
    await tester.pump();
    expect(find.text('Tu reçois 1 832\u00a0F · frais compris\u00a0: 168\u00a0F'), findsOneWidget, reason: 'the same price by Orange since 30 December 2026');
    expect(find.text('Frais des gains, sur la somme reçue\u00a0: 3,7 % + 100\u00a0F, par MTN comme par Orange.'), findsOneWidget);
    await tester.tap(find.text(operatorLabels['cm.mtn']!));
    await tester.pump();
    await tester.tap(find.textContaining('Mon crédit (2 000\u00a0F)'));
    await tester.pump();
    expect(find.text('Tu reçois 1 672\u00a0F · frais compris\u00a0: 328\u00a0F'), findsOneWidget, reason: 'the credit also pays back the deposit fee');
    expect(find.textContaining('Le crédit sert à payer tes courses sans aucun frais'), findsOneWidget);
    expect(gateway.calls.where((call) => call.startsWith('withdraw')), isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await settle(tester);
    expect(gateway.calls.last, 'withdraw:credit:2000:cm.mtn:+237600000000', reason: 'a pocket of 2 000\u00a0F can be emptied');
    expect(gateway.credit, 0);
    expect(find.textContaining('Retrait de 2 000\u00a0F en cours\u00a0: tu reçois 1 672\u00a0F (328\u00a0F de frais)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  test('les frais de retrait du serveur (K108) : lecture stricte', () {
    Map<String, Object?> fee(Object? perMille, Object? fixed) => {'perMille': perMille, 'fixedXaf': fixed};
    Map<String, Object?> both(Object? a, Object? b) => {'cm.mtn': a, 'cm.orange': b};
    final read = withdrawalFeesOf({'pockets': {'earnings': both(fee(37, 100), fee(42, 150)), 'credit': both(fee(75, 220), fee(80, 270))}});
    expect((withdrawalReceived('earnings', 'cm.orange', 10000, read), withdrawalReceived('earnings', 'cm.mtn', 10000, read)), (9452, 9546));
    for (final bad in <Object?>[null, const <String, Object?>{}, {'pockets': {'earnings': both(fee(37, 100), fee(37, 100))}},
      {'pockets': {'earnings': both(fee(37, 100), fee(37, 100)), 'credit': both(fee(-1, 210), fee(70, 210))}},
      {'pockets': {'earnings': both(fee(37, 100), fee(37, 100)), 'credit': both(fee('70', 210), fee(70, 210))}},
      {'pockets': {'earnings': both(fee(37, 100), fee(37, 100)), 'credit': both(fee(501, 210), fee(70, 210))}},
      {'pockets': {'earnings': both(fee(37, 100), fee(37, 100)), 'credit': {'cm.mtn': fee(70, 210)}}}]) {
      expect(() => withdrawalFeesOf(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
  });

  // Founder, 30 December 2026: « Prévenir, je valide », « Les retraits seulement ».
  testWidgets('retirer : les frais suivent le serveur, par opérateur, et rien ne part au-dessus de ceux qui ont été lus', (tester) async {
    const dearer = {'earnings': {'cm.mtn': (perMille: 37, fixed: 100), 'cm.orange': (perMille: 42, fixed: 150)},
      'credit': {'cm.mtn': (perMille: 75, fixed: 220), 'cm.orange': (perMille: 80, fixed: 270)}};
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: 10000);
    gateway.feesMovedTo = dearer;
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Mon numéro de retrait'), '600000000');
    await tester.enterText(find.widgetWithText(TextField, 'De 2 000 à 200 000\u00a0F, frais compris.'), '10000');
    await tester.tap(find.text(operatorLabels['cm.orange']!));
    await tester.pump();
    expect(find.text('Tu reçois 9 546\u00a0F · frais compris\u00a0: 454\u00a0F'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await settle(tester);
    expect(find.text('Les frais de retrait viennent de changer. Rien n’est parti\u00a0: touche «\u00a0Retirer\u00a0» pour voir la nouvelle somme.'), findsOneWidget);
    expect(gateway.earnings, 10000);
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    expect(find.text('Tu reçois 9 452\u00a0F · frais compris\u00a0: 548\u00a0F'), findsOneWidget, reason: 'tout est encore écrit, avec les nouveaux frais');
    expect(find.text('Frais des gains, sur la somme reçue\u00a0: 4,2 % + 150\u00a0F par Orange Money.'), findsOneWidget);
    await tester.tap(find.text(operatorLabels['cm.mtn']!));
    await tester.pump();
    expect(find.text('Frais des gains, sur la somme reçue\u00a0: 3,7 % + 100\u00a0F par MTN Mobile Money.'), findsOneWidget);
    await tester.tap(find.text(operatorLabels['cm.orange']!));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await settle(tester);
    expect(gateway.earnings, 0);
    expect(find.textContaining('tu reçois 9 452\u00a0F (548\u00a0F de frais)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // Founder, 28 December 2026: « que je peux … mettre le minimum de retrait ».
  testWidgets('retirer : le minimum est celui du fondateur, plus bas comme plus haut', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: 1200,
        before: (g) => g.minimum = 600);
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    final amount = find.widgetWithText(TextField, 'De 600 à 200 000\u00a0F, frais compris.');
    await tester.enterText(find.widgetWithText(TextField, 'Mon numéro de retrait'), '600000000');
    await tester.enterText(amount, '599');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await tester.pumpAndSettle();
    expect(find.text('Le minimum est de 600\u00a0F\u00a0: écris une somme plus grande.'), findsOneWidget);
    expect(find.textContaining('600\u00a0F coûtent 118\u00a0F de frais'), findsOneWidget);
    // He raises it while this window is open: refused with the reason, nothing leaves, and the next window shows his.
    gateway.raisedTo = 1000;
    await tester.enterText(amount, '600');
    await tester.pump();
    expect(find.text('Tu reçois 482\u00a0F · frais compris\u00a0: 118\u00a0F'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await settle(tester);
    expect(find.text('Cette somme est sous le minimum de retrait. Rien n’est parti\u00a0: ton argent est toujours là.'), findsOneWidget);
    expect(gateway.earnings, 1200);
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'De 1 000 à 200 000\u00a0F, frais compris.'), '1000');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await settle(tester);
    expect(gateway.earnings, 200, reason: 'what he allows leaves');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('retirer : sans réponse du serveur sur le minimum, 2 000\u00a0F comme avant', (tester) async {
    final (login, _) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), before: (g) => g.minimum = null);
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'De 2 000 à 200 000\u00a0F, frais compris.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('retirer : sous le minimum, la poche le dit elle-même', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: 595);
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Mes gains (595\u00a0F)'));
    await tester.enterText(find.widgetWithText(TextField, 'De 2 000 à 200 000\u00a0F, frais compris.'), '500');
    await tester.enterText(find.widgetWithText(TextField, 'Mon numéro de retrait'), '600000000');
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await tester.pumpAndSettle();
    expect(find.text('Un retrait commence à 2 000\u00a0F et cette poche contient 595\u00a0F.'), findsOneWidget);
    expect(gateway.calls.where((call) => call.startsWith('withdraw')), isEmpty);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // Founder, 15 December 2026: « aucun message ne s'est affiché meme pas un message d'erreur ». The reason was there, at the
  // end of the scrolled part, under the phone's keyboard.
  for (final (name, size, keyboard) in const [
    ('petit téléphone, clavier ouvert', Size(320, 568), 250.0),
    ('téléphone courant, clavier ouvert', Size(360, 740), 300.0),
    ('iPhone, clavier fermé', Size(390, 844), 0.0),
    ('téléphone couché', Size(740, 360), 0.0),
  ]) {
    testWidgets('retirer : la raison du refus est visible sans rien faire défiler ($name)', (tester) async {
      final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: 5000);
      await tester.tap(find.text('Retirer'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = size;
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      final amount = find.widgetWithText(TextField, 'De 2 000 à 200 000\u00a0F, frais compris.');
      await tester.ensureVisible(amount);
      await tester.enterText(amount, '500');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
      await tester.pumpAndSettle();
      final reason = find.text('Le minimum est de 2 000\u00a0F\u00a0: écris une somme plus grande.');
      expect(tester.takeException(), isNull, reason: 'nothing overflows, keyboard still there');
      expect(tester.getRect(reason).top, inInclusiveRange(0, size.height - keyboard), reason: 'already in view above the keyboard');
      expect(tester.testTextInput.isVisible, isFalse, reason: 'the button closes the keyboard');
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'nothing overflows');
      final box = tester.getRect(reason), buttons = tester.getRect(find.widgetWithText(FilledButton, 'Retirer'));
      expect(reason.hitTestable(), findsOneWidget);
      expect(box.top, greaterThanOrEqualTo(0));
      expect(box.bottom, lessThanOrEqualTo(buttons.top), reason: 'whole, above the buttons');
      expect(gateway.calls.where((call) => call.startsWith('withdraw')), isEmpty);
      await tester.pumpWidget(const SizedBox());
      login.dispose();
    });
  }

  // Founder, 15 December 2026: « la personne a éssayer de faire un retrait de 2000frs mais ca n'est pas passé ».
  for (final size in const [Size(320, 568), Size(390, 844), Size(740, 360)]) {
    testWidgets('retirer : un envoi refusé le dit dans une fenêtre, argent rendu (${size.width.toInt()} de large)', (tester) async {
      final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: 2500);
      gateway.refusesWithdrawals = true;
      await tester.tap(find.text('Retirer'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'De 2 000 à 200 000\u00a0F, frais compris.'), '2000');
      await tester.enterText(find.widgetWithText(TextField, 'Mon numéro de retrait'), '600000000');
      await tester.tap(find.text(operatorLabels['cm.orange']!));
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
      await settle(tester);
      await tester.pumpAndSettle();
      expect(find.text('Retrait non envoyé').hitTestable(), findsOneWidget);
      expect(find.textContaining('Tes 2 000\u00a0F sont revenus dans Ouimoon, frais compris\u00a0: tu n’as rien perdu.').hitTestable(), findsOneWidget);
      expect(find.textContaining(operatorLabels['cm.orange']!), findsWidgets);
      expect(tester.takeException(), isNull, reason: 'nothing overflows');
      await tester.tap(find.text('J’ai compris'));
      await tester.pumpAndSettle();
      expect(find.text('Retrait non envoyé'), findsNothing);
      final line = find.text('Le retrait a échoué\u00a0: 2 000\u00a0F ont été rendus, frais compris.');
      expect(line, findsOneWidget, reason: 'the page keeps it');
      expect(tester.widget<Text>(line).style?.color, Theme.of(tester.element(line)).colorScheme.error);
      expect(gateway.calls.where((call) => call.startsWith('withdraw')), hasLength(1), reason: 'never sent twice by itself');
      await tester.pumpWidget(const SizedBox());
      login.dispose();
    });
  }

  testWidgets('payer : un numéro refusé se voit aussi, clavier ouvert', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null));
    showDialog<void>(context: tester.element(find.byType(WalletPage)),
        builder: (context) => PayDialog(login: login, purpose: 'ride', targetId: randomLoginId(), amountXaf: 800, pollEvery: null));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(320, 568);
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(TextField).last);
    await tester.enterText(find.byType(TextField).last, '12');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Payer 800\u00a0F'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    final reason = find.text('Vérifie le montant et le numéro (9 chiffres commençant par 6).');
    expect(reason.hitTestable(), findsOneWidget);
    expect(tester.getRect(reason).bottom, lessThanOrEqualTo(tester.getRect(find.text('Payer 800\u00a0F')).top));
    expect(tester.takeException(), isNull);
    expect(gateway.payments, isEmpty);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('payer : à 320 px, le numéro se voit dès l’ouverture, sous les opérateurs', (tester) async {
    final (login, _) = await open(tester, (login) => WalletPage(login: login, pollEvery: null));
    tester.view.physicalSize = const Size(320, 568);
    await tester.pumpAndSettle();
    showDialog<void>(context: tester.element(find.byType(WalletPage)),
        builder: (context) => PayDialog(login: login, purpose: 'ride', targetId: randomLoginId(), amountXaf: 800, pollEvery: null,
            until: DateTime.now().add(const Duration(minutes: 2, seconds: 40))));
    await tester.pumpAndSettle();
    expect(find.textContaining(RegExp(r'Encore 2:\d\d pour payer')), findsOneWidget, reason: 'the window hides the countdown of the page');
    final number = find.widgetWithText(TextField, 'Numéro qui paie');
    expect(number.hitTestable(), findsOneWidget);
    expect(tester.getRect(number).bottom, lessThanOrEqualTo(tester.getRect(find.text('Payer 800\u00a0F')).top), reason: 'whole, without a scroll');
    expect(tester.widget<TextField>(number).decoration?.hintText, '6XX XX XX XX');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('payer une réservation de voyage avec ses gains, sans Mobile Money', (tester) async {
    final (login, gateway) = await open(tester, (login) => VoyagesPage(login: login, pollEvery: null));
    gateway.earnings = 20000;
    gateway.reservations.add(reservationJson(gateway.voyageId));
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes réservations'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Payer'));
    await settle(tester);
    expect(find.text('Montant\u00a0: 12 000\u00a0F'), findsOneWidget);
    // The credit holds 2 000 F: said at once, and never chosen for nothing.
    expect(find.text('Pas assez pour ce paiement'), findsOneWidget);
    bool? chosen(String pocket) => tester.widget<RadioListTile<String>>(find.ancestor(of: find.textContaining(pocket),
        matching: find.byType(RadioListTile<String>))).enabled;
    expect(chosen('Mon crédit Ouimoon (2 000\u00a0F)'), isFalse);
    expect(chosen('Mes gains (20 000\u00a0F)'), isNot(isFalse));
    // Spent elsewhere in the meantime: the server still has the last word.
    gateway.earnings = 500;
    await tester.tap(find.textContaining('Mes gains (20 000\u00a0F)'));
    await tester.pump();
    await tester.tap(find.text('Payer 12 000\u00a0F'));
    await settle(tester);
    expect(find.text('Le solde de cette poche ne suffit pas.'), findsOneWidget);
    gateway.earnings = 20000;
    await tester.tap(find.text('Payer 12 000\u00a0F'));
    await settle(tester);
    expect(gateway.calls.last, 'pay:voyage:earnings:-:-');
    expect(find.text('Paiement confirmé.'), findsOneWidget);
    expect(find.text('12 000\u00a0F en sécurité chez Ouimoon'), findsOneWidget);
    expect(find.textContaining('Une part va à ton chauffeur quand tu montes, le reste quand tu es arrivé.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // Founder, 29 December 2026: « ca doit lui dire que son argent à été mis en sécurité et c'est uniquement à la fin de la
  // course qu'il sera débiter définitivement ou si il y'a un problème son argent sera re crédité sur son compte ».
  for (final size in const [Size(320, 568), Size(390, 844)]) {
    testWidgets('course payée, sur $size : la fenêtre dit que l’argent est en sécurité, quand il part et quand il revient', (tester) async {
      final (login, gateway) = await open(tester, (login) => Scaffold(body: PayDialog(login: login, purpose: 'ride', targetId: randomLoginId(),
          amountXaf: 800, pollEvery: null)), size: size);
      expect(find.textContaining('en sécurité'), findsNothing, reason: 'nothing is kept before the payment');
      await tester.ensureVisible(find.textContaining('Mon crédit Ouimoon'));
      await tester.tap(find.textContaining('Mon crédit Ouimoon'));
      await tester.pump();
      gateway.rideAmount = 800;
      await tester.ensureVisible(find.text('Payer 800\u00a0F'));
      await tester.tap(find.text('Payer 800\u00a0F'));
      await settle(tester);
      expect(find.text('C’est payé'), findsOneWidget);
      expect(find.text('800\u00a0F en sécurité chez Ouimoon'), findsOneWidget);
      expect(find.text('Ton chauffeur les reçoit seulement à la fin de la course. Si elle ne se fait pas, tout revient dans ton crédit Ouimoon.'), findsOneWidget);
      expect(find.text('Un problème\u00a0? Signale-le\u00a0: l’assistance peut te rembourser.'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Fermer').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      login.dispose();
    });
  }

  testWidgets('recharge et abonnement : rien n’est dit d’un argent en sécurité', (tester) async {
    for (final purpose in ['topup', 'subscription']) {
      final (login, _) = await open(tester, (login) => Scaffold(body: PayDialog(login: login, purpose: purpose, targetId: purpose == 'topup' ? null : randomLoginId(),
          amountXaf: 5000, pollEvery: null)));
      await tester.enterText(find.widgetWithText(TextField, 'Numéro qui paie'), '677112233');
      await tester.tap(find.text('Payer 5 000\u00a0F'));
      await settle(tester);
      await tester.tap(find.text('Vérifier'));
      await settle(tester);
      expect(find.text(purpose == 'topup' ? 'Recharge faite' : 'C’est payé'), findsOneWidget);
      expect(find.textContaining('en sécurité'), findsNothing, reason: purpose);
      await tester.pumpWidget(const SizedBox());
      login.dispose();
    }
  });

  testWidgets('fenêtre fermée puis rouverte : le même paiement est retrouvé, jamais un second débit', (tester) async {
    final (login, gateway) = await open(tester, (login) => VoyagesPage(login: login, pollEvery: null));
    gateway.reservations.add(reservationJson(gateway.voyageId));
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes réservations'));
    await tester.pumpAndSettle();
    Future<void> payByMtn() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Payer'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), '670000000');
      await tester.tap(find.text('Payer 12 000\u00a0F'));
      await settle(tester);
    }
    await payByMtn();
    expect(find.textContaining('Confirme le paiement de 12 000\u00a0F sur ton téléphone'), findsOneWidget);
    expect(find.textContaining('Un paiement était déjà en cours'), findsNothing);
    expect(find.text('Fermer cette fenêtre n’annule pas le paiement.'), findsOneWidget, reason: 'true: found again below');
    await tester.tap(find.text('Fermer'));
    await settle(tester);
    // The payer closed the window before confirming on the phone, then opens it again.
    await payByMtn();
    expect(gateway.keys, hasLength(2));
    expect(gateway.keys.last, gateway.keys.first, reason: 'the same service keeps its key while its payment may go through');
    expect(gateway.payments, hasLength(1));
    expect(find.textContaining('Un paiement était déjà en cours pour ce service (MTN Mobile Money)'), findsOneWidget);
    await tester.tap(find.text('Fermer'));
    await settle(tester);

    // Refused on the phone: the service is free again, the next window starts a new payment.
    gateway.payments[gateway.keys.first] = {...gateway.payments[gateway.keys.first]!, 'state': 'failed', 'checkoutUrl': null,
      'settledAt': iso(departure)};
    await payByMtn();
    expect(find.text('Paiement refusé ou annulé. Aucun argent n’a été pris.'), findsOneWidget);
    await tester.tap(find.text('Fermer'));
    await settle(tester);
    gateway.nextState = 'pending';
    await payByMtn();
    expect(gateway.keys.last, isNot(gateway.keys.first));
    expect(gateway.payments, hasLength(2));
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });
  // Functional audit of 21 December 2026 (F2, K73): a wrong digit in the MTN number, nothing comes on the phone, and the
  // seat is held three minutes only.
  testWidgets('paiement resté en attente : « Payer autrement » par Orange, puis par le crédit quand Mobile Money est au plus', (tester) async {
    final (login, gateway) = await open(tester, (login) => VoyagesPage(login: login, pollEvery: null));
    gateway.reservations.add(reservationJson(gateway.voyageId));
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes réservations'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Payer'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), '670000001');
    await tester.tap(find.text('Payer 12 000\u00a0F'));
    await settle(tester);
    expect(find.textContaining('Confirme le paiement de 12 000\u00a0F'), findsOneWidget);
    expect(find.text('Payer autrement'), findsNothing, reason: 'time first for the operator\'s request to reach the phone');
    await tester.pump(const Duration(seconds: 31));
    expect(find.textContaining('Rien ne vient\u00a0? Tu peux payer autrement'), findsOneWidget);
    expect(find.textContaining('l’argent de l’autre ira dans ton crédit Ouimoon'), findsOneWidget);
    final stuck = gateway.keys.single;
    expect(gateway.replaced.single, isNull);

    await tester.tap(find.text('Payer autrement'));
    await settle(tester);
    expect(find.text('Orange Money'), findsOneWidget, reason: 'the choice of the method is back');
    await tester.tap(find.text('Orange Money'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '690000000');
    await tester.tap(find.text('Payer 12 000\u00a0F'));
    await settle(tester);
    expect(gateway.calls.last, 'pay:voyage:cm.orange:+237690000000:-');
    expect(gateway.replaced.last, stuck, reason: 'the payment given up is named');
    expect(gateway.keys.last, isNot(stuck), reason: 'a new key: the same key would bring the first payment back');
    expect(gateway.payments, hasLength(2));
    expect(find.textContaining('Un paiement était déjà en cours'), findsNothing);

    // Mobile Money already asked as often as the server allows: it says so, and the credit stays possible.
    gateway.waitingLimit = true;
    final orange = gateway.keys.last;
    await tester.pump(const Duration(seconds: 31));
    await tester.tap(find.text('Payer autrement'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), '670000002');
    await tester.tap(find.text('Payer 12 000\u00a0F'));
    await settle(tester);
    expect(gateway.replaced.last, orange);
    expect(gateway.payments, hasLength(2), reason: 'nobody else is asked to pay');
    expect(find.textContaining('Mobile Money a déjà été sollicité'), findsOneWidget);
    // Found already waiting: the way out shows at once; the pockets are read again, with what arrived meanwhile.
    gateway.credit = 20000;
    await tester.tap(find.text('Payer autrement'));
    await settle(tester);
    await tester.tap(find.textContaining('Mon crédit Ouimoon'));
    await tester.pump();
    await tester.tap(find.text('Payer 12 000\u00a0F'));
    await settle(tester);
    expect(gateway.calls.last, 'pay:voyage:credit:-:-');
    expect(gateway.replaced.last, orange);
    expect(find.text('Paiement confirmé.'), findsOneWidget);
    expect(find.text('Payer autrement'), findsNothing, reason: 'paid: nothing to give up');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('recharge en attente : pas de « Payer autrement », elle ne bloque aucun service', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null));
    await tester.tap(find.text('Recharger'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '5000');
    await tester.tap(find.text('Continuer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '670000000');
    await tester.tap(find.text('Payer 5 000\u00a0F'));
    await settle(tester);
    expect(find.textContaining('Confirme le paiement de 5 000\u00a0F'), findsOneWidget);
    expect(find.text('Payer autrement'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });
  testWidgets('« Payer autrement » puis les deux confirmés : le second dit qu’il n’a pas servi, sans parler de délai', (tester) async {
    final (login, gateway) = await open(tester, (login) => VoyagesPage(login: login, pollEvery: null));
    gateway.reservations.add(reservationJson(gateway.voyageId));
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes réservations'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Payer'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), '670000001');
    await tester.tap(find.text('Payer 12 000\u00a0F'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 31));
    await tester.tap(find.text('Payer autrement'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), '670000009');
    await tester.tap(find.text('Payer 12 000\u00a0F'));
    await settle(tester);
    // The first one paid the seat; the second one is confirmed after it, its money in the credit.
    final second = gateway.keys.last;
    gateway.payments[second] = {...gateway.payments[second]!, 'state': 'succeeded', 'applied': false, 'checkoutUrl': null,
      'settledAt': iso(departure)};
    gateway.frozen.add(second);
    await tester.tap(find.text('Vérifier'));
    await settle(tester);
    expect(find.textContaining('Ce paiement n’a pas servi\u00a0: le service était déjà payé'), findsOneWidget);
    expect(find.textContaining('Paiement reçu après le délai'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });
}

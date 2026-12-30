import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/account_deletion_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/privacy/presentation/delete_account_page.dart';

import 'driver_document_test.dart' as fixture;
import 'my_data_test.dart' as data;

const _rightCode = '135790';

/// Mirrors the server rules of 5 December 2026 (blocker B2): what to finish first, the written renouncement of a small
/// balance, a code that works once, and every session ended by the closure.
class DeletionFixture extends data.PrivacyFixture implements AccountDeletionGateway {
  DeletionFixture(super.session);
  int credit = 0, earnings = 0;
  String? blocker, codeBlocker;
  /// What the server finds at the confirmation, after the code was sent (a dispute opened in between, say).
  String? confirmBlocker;
  bool closed = false;
  int loseConfirmations = 0;
  final codes = <String>[];
  final confirmations = <({String code, int renounceXaf})>[];
  /// Money arriving between the display and the confirmation (a late refund, say).
  int arrivesBeforeConfirmation = 0;
  /// The code requests are limited (429); [wait] is the server's Retry-After, when it sends one.
  bool limited = false;
  Duration? wait;

  bool get _renounceNeeded => blocker == null && credit + earnings > 0;

  @override
  Future<AccountDeletionCheck> deletionCheck(LoginSession s, String client) async {
    if (closed) throw const PhotoProblem(PhotoFailure.denied);
    return AccountDeletionCheck.parse({'creditXaf': credit, 'earningsXaf': earnings, 'blocker': blocker,
        'renounceNeeded': _renounceNeeded, 'delayDays': 30, 'withdrawFirstXaf': 2000});
  }

  @override
  Future<String> requestDeletionCode(LoginSession s, String client) async {
    if (closed) throw const PhotoProblem(PhotoFailure.denied);
    final refusal = codeBlocker ?? blocker;
    if (refusal != null) throw PhotoProblem(PhotoFailure.notEditable, refusal);
    if (limited) throw PhotoProblem(PhotoFailure.tooManyAttempts, 'TOO_MANY_ATTEMPTS', wait);
    codes.add(randomLoginId());
    return codes.last;
  }

  @override
  Future<DateTime> confirmDeletion(LoginSession s, String client, String codeId, String code, int renounceXaf) async {
    if (closed) throw const PhotoProblem(PhotoFailure.denied);
    if (codeId != codes.last || code != _rightCode) throw const PhotoProblem(PhotoFailure.wrongCode, 'WRONG_CODE');
    if (confirmBlocker case final refusal?) throw PhotoProblem(PhotoFailure.notEditable, refusal);
    credit += arrivesBeforeConfirmation;
    arrivesBeforeConfirmation = 0;
    if (renounceXaf != (_renounceNeeded ? credit + earnings : 0)) throw const PhotoProblem(PhotoFailure.notEditable, 'RENOUNCE_REQUIRED');
    confirmations.add((code: code, renounceXaf: renounceXaf));
    closed = true;
    if (loseConfirmations > 0) {
      loseConfirmations--;
      throw const PhotoProblem(PhotoFailure.uncertain);
    }
    return DateTime.utc(2027, 1, 4, 9);
  }
}

Future<(LoginFlow, DeletionFixture)> _open(WidgetTester tester, void Function(DeletionFixture) setUp) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final ready = (await tester.runAsync(() async {
    final session = fixture.grant();
    final LoginStore store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = DeletionFixture(session);
    setUp(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  await tester.pumpWidget(MaterialApp(home: DeleteAccountPage(login: ready.$1)));
  await _settle(tester);
  return ready;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

/// The button carrying [label] when there is one: « Supprimer mon compte » is also the page title.
Future<void> _tap(WidgetTester tester, String label) async {
  final buttons = find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
  final target = buttons.evaluate().isNotEmpty ? buttons.first : find.text(label).first;
  await tester.ensureVisible(target);
  await tester.tap(target);
  await _settle(tester);
}

bool _enabled(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)).first)
        .onPressed != null;

void main() {
  testWidgets('un solde à retirer passe d’abord : aucun code n’est envoyé', (tester) async {
    final (login, gateway) = await _open(tester, (g) { g.credit = 2500; g.blocker = 'MONEY_TO_WITHDRAW'; });
    expect(find.textContaining('Il te reste 2\u202f500\u00a0F sur ton compte. Retire-les d’abord'), findsOneWidget);
    expect(find.text('Recevoir le code par e-mail'), findsNothing);
    expect(gateway.codes, isEmpty);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('un petit solde : il faut y renoncer, un code faux ne ferme rien, le bon ferme et déconnecte', (tester) async {
    final (login, gateway) = await _open(tester, (g) { g.credit = 1500; g.earnings = 400; });
    expect(find.textContaining('Il te reste 1\u202f900\u00a0F (crédit 1\u202f500\u00a0F, gains 400\u00a0F)'), findsOneWidget);
    expect(_enabled(tester, 'Recevoir le code par e-mail'), isFalse, reason: 'rien sans le renoncement écrit');
    await _tap(tester, 'Je renonce à ces 1\u202f900\u00a0F');
    await _tap(tester, 'Recevoir le code par e-mail');
    expect(gateway.codes, hasLength(1));

    await tester.enterText(find.byType(TextField), '111111');
    await _tap(tester, 'Supprimer mon compte');
    expect(find.text('Code incorrect ou expiré. Vérifie l’e-mail, ou demande un nouveau code.'), findsOneWidget);
    expect(gateway.closed, isFalse);
    expect(login.session, isNotNull);

    await tester.enterText(find.byType(TextField), _rightCode);
    await _tap(tester, 'Supprimer mon compte');
    expect(gateway.confirmations.single.renounceXaf, 1900, reason: 'exactly the amount shown and accepted');
    expect(login.session, isNull, reason: 'les données de connexion locales sont effacées');
    expect(login.notice, contains('Il sera supprimé pour de bon le 4 janvier 2027'));
    expect(login.notice, contains('Reconnecte-toi avant cette date'));
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('le solde change avant la confirmation : le nouveau montant est montré, rien n’est fermé sans nouvel accord', (tester) async {
    final (login, gateway) = await _open(tester, (g) { g.credit = 1500; g.arrivesBeforeConfirmation = 300; });
    await _tap(tester, 'Je renonce à ces 1\u202f500\u00a0F');
    await _tap(tester, 'Recevoir le code par e-mail');
    await tester.enterText(find.byType(TextField), _rightCode);
    await _tap(tester, 'Supprimer mon compte');
    expect(gateway.closed, isFalse);
    expect(login.session, isNotNull);
    expect(find.textContaining('Ton solde a changé'), findsOneWidget);
    expect(find.text('Je renonce à ces 1\u202f800\u00a0F'), findsOneWidget);
    expect(_enabled(tester, 'Supprimer mon compte'), isFalse, reason: 'la case est décochée');

    await _tap(tester, 'Je renonce à ces 1\u202f800\u00a0F');
    await _tap(tester, 'Supprimer mon compte');
    expect(gateway.confirmations.single.renounceXaf, 1800);
    expect(gateway.codes, hasLength(1), reason: 'le même code sert encore');
    expect(login.session, isNull);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('le code n’arrive pas : la fermeture peut être demandée à l’équipe', (tester) async {
    final (login, gateway) = await _open(tester, (_) {});
    await _tap(tester, 'Recevoir le code par e-mail');
    expect(find.text('Tu ne reçois pas le code\u00a0?'), findsOneWidget);
    await _tap(tester, 'Demander la fermeture à l’équipe');
    expect(gateway.sent.single.kind, 'deletion');
    expect(find.textContaining('Elle te répond à l’adresse de ton compte'), findsOneWidget);
    expect(login.session, isNotNull);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('réponse perdue puis session refusée : le compte est bien fermé, on déconnecte', (tester) async {
    final (login, gateway) = await _open(tester, (g) => g.loseConfirmations = 1);
    await _tap(tester, 'Recevoir le code par e-mail');
    await tester.enterText(find.byType(TextField), _rightCode);
    await _tap(tester, 'Supprimer mon compte');
    expect(find.textContaining('Réessaie avec le même code'), findsOneWidget);
    expect(login.session, isNotNull);
    await _tap(tester, 'Supprimer mon compte');
    expect(gateway.confirmations, hasLength(1), reason: 'jamais deux fermetures');
    expect(login.session, isNull);
    expect(login.notice, contains('Ton compte est fermé'));
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('sans adresse e-mail : la fermeture est demandée à l’équipe', (tester) async {
    final (login, gateway) = await _open(tester, (g) => g.codeBlocker = 'NO_EMAIL');
    await _tap(tester, 'Recevoir le code par e-mail');
    expect(find.textContaining('n’a pas d’adresse e-mail'), findsOneWidget);
    await _tap(tester, 'Demander la fermeture à l’équipe');
    expect(gateway.sent.single.kind, 'deletion');
    expect(find.textContaining('Demande envoyée à l’équipe Ouimoon'), findsOneWidget);
    expect(login.session, isNotNull, reason: 'rien n’est fermé avant que l’équipe traite la demande');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // Review of 6 December 2026: a pocket below zero (a driver's earnings after a refund taken back from them) is settled
  // first, never erased with the account. The server shows the pockets at zero at least.
  testWidgets('un solde négatif passe d’abord : des mots vrais pour un client comme pour un chauffeur, aucun code', (tester) async {
    final (login, gateway) = await _open(tester, (g) => g.blocker = 'DEBT_TO_SETTLE');
    expect(find.text(blockerText('DEBT_TO_SETTLE', null)), findsOneWidget);
    expect(find.textContaining('Une recharge remet ton crédit à zéro'), findsOneWidget);
    expect(find.textContaining('si tu es chauffeur, tes prochaines courses remboursent tes gains'), findsOneWidget);
    expect(find.text('La réponse n’a pas pu être vérifiée. Réessaie.'), findsNothing);
    expect(find.text('Recevoir le code par e-mail'), findsNothing);
    expect(gateway.codes, isEmpty);
    // Once back to zero, checking again opens the way.
    gateway.blocker = null;
    await _tap(tester, 'Vérifier de nouveau');
    expect(find.textContaining('Ton solde Ouimoon est négatif'), findsNothing);
    expect(_enabled(tester, 'Recevoir le code par e-mail'), isTrue);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('une dette apparue après l’ouverture de la page : le refus du code la dit, rien n’est envoyé', (tester) async {
    final (login, gateway) = await _open(tester, (_) {});
    gateway.blocker = 'DEBT_TO_SETTLE';
    await _tap(tester, 'Recevoir le code par e-mail');
    expect(find.textContaining('Ton solde Ouimoon est négatif\u00a0: il doit d’abord revenir à zéro.'), findsOneWidget);
    expect(find.text('Cette action n’est pas possible maintenant. Réessaie.'), findsNothing);
    expect(gateway.codes, isEmpty);
    expect(find.byType(TextField), findsNothing, reason: 'no code field without a code sent');
    expect(login.session, isNotNull);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // Second review of 6 December 2026 (M-2): a driver whose ride or voyage has an open payment dispute waits for the
  // decision; he never escapes a refund by deleting his account.
  testWidgets('contestation de paiement en cours : le chauffeur attend la décision, aucun code', (tester) async {
    final (login, gateway) = await _open(tester, (g) { g.earnings = 3500; g.blocker = 'PAYMENT_DISPUTE_OPEN'; });
    expect(find.text('Un client conteste le paiement d’un de tes trajets\u00a0: attends la décision de l’assistance Ouimoon, puis reviens ici.'),
        findsOneWidget);
    expect(find.text('La réponse n’a pas pu être vérifiée. Réessaie.'), findsNothing);
    expect(find.text('Recevoir le code par e-mail'), findsNothing);
    expect(gateway.codes, isEmpty);
    // The dispute decided: checking again opens the way (here, money to withdraw first).
    gateway.blocker = 'MONEY_TO_WITHDRAW';
    await _tap(tester, 'Vérifier de nouveau');
    expect(find.textContaining('Un client conteste le paiement'), findsNothing);
    expect(find.textContaining('Il te reste 3\u202f500\u00a0F sur ton compte. Retire-les d’abord'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('une contestation ouverte après l’ouverture de la page : le refus du code la dit, rien n’est envoyé', (tester) async {
    final (login, gateway) = await _open(tester, (_) {});
    gateway.blocker = 'PAYMENT_DISPUTE_OPEN';
    await _tap(tester, 'Recevoir le code par e-mail');
    expect(find.textContaining('Un client conteste le paiement d’un de tes trajets'), findsOneWidget);
    expect(find.text('Cette action n’est pas possible maintenant. Réessaie.'), findsNothing);
    expect(gateway.codes, isEmpty);
    expect(find.byType(TextField), findsNothing);
    expect(login.session, isNotNull);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('la contestation s’ouvre entre le code et la confirmation : rien n’est fermé, le code est oublié', (tester) async {
    final (login, gateway) = await _open(tester, (_) {});
    await _tap(tester, 'Recevoir le code par e-mail');
    expect(gateway.codes, hasLength(1));
    gateway.blocker = 'PAYMENT_DISPUTE_OPEN';
    gateway.confirmBlocker = 'PAYMENT_DISPUTE_OPEN';
    await tester.enterText(find.byType(TextField), _rightCode);
    await _tap(tester, 'Supprimer mon compte');
    expect(gateway.closed, isFalse);
    expect(gateway.confirmations, isEmpty);
    expect(login.session, isNotNull);
    expect(find.textContaining('Un client conteste le paiement d’un de tes trajets'), findsOneWidget);
    expect(find.byType(TextField), findsNothing, reason: 'the code is forgotten');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // A blocker added by a newer server: the page keeps working, in general words.
  const unknown = 'Une opération en cours sur ton compte empêche encore sa suppression. Réessaie plus tard ou écris à l’assistance Ouimoon.';

  testWidgets('empêchement inconnu dans la vérification : des mots généraux, jamais « réponse illisible », aucun code', (tester) async {
    final (login, gateway) = await _open(tester, (g) => g.blocker = 'ACCOUNT_UNDER_REVIEW');
    expect(find.text(unknown), findsOneWidget);
    expect(find.text('La réponse n’a pas pu être vérifiée. Réessaie.'), findsNothing);
    expect(find.text('Recevoir le code par e-mail'), findsNothing);
    expect(find.text('Vérifier de nouveau'), findsOneWidget);
    gateway.blocker = null;
    await _tap(tester, 'Vérifier de nouveau');
    expect(find.text(unknown), findsNothing);
    expect(_enabled(tester, 'Recevoir le code par e-mail'), isTrue);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('empêchement inconnu dans le refus du code : des mots généraux, rien n’est envoyé', (tester) async {
    final (login, gateway) = await _open(tester, (_) {});
    gateway.blocker = 'ACCOUNT_UNDER_REVIEW';
    await _tap(tester, 'Recevoir le code par e-mail');
    expect(find.text(unknown), findsOneWidget);
    expect(find.text('Cette action n’est pas possible maintenant. Réessaie.'), findsNothing);
    expect(gateway.codes, isEmpty);
    expect(login.session, isNotNull);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('empêchement mal formé : la réponse reste illisible, rien n’est proposé', (tester) async {
    final (login, gateway) = await _open(tester, (g) => g.blocker = 'account_under_review');
    expect(find.text('La réponse n’a pas pu être vérifiée. Réessaie.'), findsOneWidget);
    expect(find.text(unknown), findsNothing);
    expect(find.text('Recevoir le code par e-mail'), findsNothing);
    expect(find.text('Réessayer'), findsOneWidget);
    expect(gateway.codes, isEmpty);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  test('lecture de la vérification : un nom connu ou de la même forme est gardé, tout le reste est refusé', () {
    Map<String, Object?> check(Object? blocker) => {'creditXaf': 0, 'earningsXaf': 0, 'blocker': blocker,
      'renounceNeeded': false, 'delayDays': 30, 'withdrawFirstXaf': 2000};
    for (final known in accountDeletionBlockers) {
      expect(AccountDeletionCheck.parse(check(known)).blocker, known);
    }
    expect(accountDeletionBlockers, contains('PAYMENT_DISPUTE_OPEN'));
    for (final newer in ['ACCOUNT_UNDER_REVIEW', 'MONEY_LEFT', 'SUSPENDED', 'ABC', 'A${'B' * 47}']) {
      expect(isDeletionBlocker(newer), isTrue, reason: newer);
      expect(AccountDeletionCheck.parse(check(newer)).blocker, newer);
    }
    expect(AccountDeletionCheck.parse(check(null)).blocker, isNull);
    for (final bad in <Object?>['account_under_review', 'Account_Under_Review', 'ACCOUNT-UNDER-REVIEW', 'ACCOUNT UNDER REVIEW',
        'ACCOUNT_2', '_STAFF', 'DÉBIT_EN_COURS', '<b>STAFF</b>', 'STAFF\n', ' STAFF', 'AB', '', 'A' * 49, 42, true, ['STAFF']]) {
      if (bad is String) expect(isDeletionBlocker(bad), isFalse, reason: bad);
      expect(() => AccountDeletionCheck.parse(check(bad)), throwsFormatException, reason: '$bad');
    }
    // Still one blocker at most, never with a renouncement.
    expect(() => AccountDeletionCheck.parse({...check('ACCOUNT_UNDER_REVIEW'), 'creditXaf': 500, 'renounceNeeded': true}),
        throwsFormatException);
  });

  for (final (wait, words) in [
    (const Duration(seconds: 840), 'Trop de demandes. Réessaie dans 14 minutes.'),
    (const Duration(seconds: 45), 'Trop de demandes. Réessaie dans une minute.'),
    (null, 'Trop d’essais. Réessaie dans 15 minutes.'),
  ]) {
    testWidgets('trop de codes demandés (${wait?.inSeconds ?? 'sans délai'}) : « $words »', (tester) async {
      final (login, gateway) = await _open(tester, (g) { g.limited = true; g.wait = wait; });
      await _tap(tester, 'Recevoir le code par e-mail');
      expect(find.text(words), findsOneWidget);
      expect(gateway.codes, isEmpty);
      await tester.pumpWidget(const SizedBox());
      login.dispose();
    });
  }
}

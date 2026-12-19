import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/presentation/sign_in_page.dart';

LoginSession grant() => LoginSession(
  randomLoginId(),
  randomLoginId(),
  base64Url.encode(List.filled(32, 7)).replaceAll('=', ''),
  DateTime.now().toUtc().add(const Duration(hours: 1)),
  DateTime.now().toUtc().add(const Duration(minutes: 10)),
);

Map<String, Object> accountResponse(LoginSession session, {DateTime? now}) => {
  'accountId': session.accountId,
  'sessionId': session.id,
  'absoluteExpiresAt': session.absoluteExpiresAt.toIso8601String(),
  'idleExpiresAt': session.idleExpiresAt.toIso8601String(),
  'accountState': 'ACTIVE',
  'roles': ['CLIENT'],
  'serverTime': (now ?? DateTime.now().toUtc()).toIso8601String(),
};

class MemoryStore implements LoginStore {
  String? raw;
  bool failWrites = false, failSessionWrite = false;
  @override
  Future<LoginSnapshot?> read() async =>
      raw == null ? null : LoginSnapshot.parse(raw!);
  @override
  Future<void> write(LoginSnapshot value) async {
    if (failWrites || (failSessionWrite && value.session != null)) {
      throw const LoginProblem(LoginFailure.storage);
    }
    raw = jsonEncode(value.toJson());
  }
}

/// The K41 e-mail routes as a fake server. It keeps every address and password it receives, so a test can prove what
/// was sent and that nothing of it reached the protected storage.
class Gateway implements LoginGateway, EmailSignInGateway {
  /// Every e-mail call, in order: `signup:<email>`, `code:<code>`, `signin:<email>`, `reset:<email>`, `newpassword:<code>`.
  final requests = <String>[], passwords = <String>[], logoutKeys = <String>[];
  final issuedIds = <String>[];
  LoginFailure? signUpFailure, codeFailure, signInFailure, resetFailure, logoutFailure, accountFailure;
  /// The Retry-After of a refusal on the e-mail routes, as the server sends with its 429 (null: none).
  Duration? failureWait;
  /// The server's code of a sign-in refusal (ACCOUNT_SUSPENDED for a suspended account; null: none).
  String? failureCode;
  int accountReads = 0;
  DateTime? accountServerTime;
  Completer<LoginAccount>? delayedAccount;
  Completer<String>? delayedSignUp;
  final session = grant();

  String _issue() {
    final id = randomLoginId();
    issuedIds.add(id);
    return id;
  }

  @override
  Future<LoginAccount> me(LoginSession session, String client) async {
    accountReads++;
    if (accountFailure != null) throw LoginProblem(accountFailure!);
    return delayedAccount?.future ??
        LoginAccount.parse(
          accountResponse(session, now: accountServerTime),
          session,
        );
  }

  /// Founder, 4 December 2026: the account opens at once (`register:<email>`).
  LoginFailure? registerFailure;
  @override
  Future<LoginSession> emailRegister(String email, String password, String client) async {
    requests.add('register:$email');
    passwords.add(password);
    if (registerFailure != null) throw LoginProblem(registerFailure!);
    return session;
  }

  @override
  Future<String> emailSignUp(String email, String password, String client) async {
    requests.add('signup:$email');
    passwords.add(password);
    if (signUpFailure != null) throw LoginProblem(signUpFailure!);
    return delayedSignUp?.future ?? _issue();
  }

  @override
  Future<LoginSession> confirmEmailSignUp(String signupId, String code, String client) async {
    requests.add('code:$code');
    expect(signupId, issuedIds.last, reason: 'the latest code sent is the one confirmed');
    if (codeFailure != null) throw LoginProblem(codeFailure!, retryAfter: failureWait);
    return session;
  }

  @override
  Future<LoginSession> emailSession(String email, String password, String client) async {
    requests.add('signin:$email');
    passwords.add(password);
    if (signInFailure != null) throw LoginProblem(signInFailure!, retryAfter: failureWait, code: failureCode);
    return session;
  }

  @override
  Future<String> passwordReset(String email, String client) async {
    requests.add('reset:$email');
    if (resetFailure != null) throw LoginProblem(resetFailure!);
    return _issue();
  }

  @override
  Future<LoginSession> confirmPasswordReset(String resetId, String code, String password, String client) async {
    requests.add('newpassword:$code');
    passwords.add(password);
    expect(resetId, issuedIds.last);
    if (codeFailure != null) throw LoginProblem(codeFailure!, retryAfter: failureWait);
    return session;
  }

  @override
  Future<void> revoke(LoginSession session, String client, String key) async {
    logoutKeys.add(key);
    if (logoutFailure != null) throw LoginProblem(logoutFailure!);
  }

  @override
  void dispose() {}
}

const paulEmail = 'paul.etoa@gmail.com', paulPassword = 'Ndole-et-plantain-2026';

/// A signed-in flow, opened by e-mail address and password.
Future<LoginFlow> signedIn(Gateway gateway, MemoryStore store) async {
  final flow = LoginFlow(gateway, store);
  await flow.initialize();
  await flow.signInWithEmail(paulEmail, paulPassword);
  return flow;
}

void main() {
  test('Inscription : le code part à l’adresse, le mot de passe reste en mémoire, le compte s’ouvre au bon code', () async {
    final store = MemoryStore(), gateway = Gateway();
    final flow = LoginFlow(gateway, store);
    await flow.initialize();
    await flow.startSignUp('  $paulEmail ', paulPassword);
    expect(gateway.requests, ['signup:$paulEmail']);
    expect(flow.signUpEmail, paulEmail);
    expect(flow.session, isNull);
    expect(store.raw!.contains(paulPassword), isFalse, reason: 'the password is never stored');
    expect(store.raw!.contains(paulEmail), isFalse, reason: 'nothing of the sign-up is stored');
    final firstCode = flow.signUpCodeId;

    await flow.resendSignUpCode();
    expect(gateway.requests.last, 'signup:$paulEmail');
    expect(gateway.passwords, [paulPassword, paulPassword], reason: 'the same password is sent again from memory');
    expect(flow.signUpCodeId, isNot(firstCode));

    gateway.codeFailure = LoginFailure.denied;
    await flow.confirmSignUp('135790');
    expect(flow.failure, LoginFailure.denied);
    expect(flow.session, isNull);
    expect(flow.signUpEmail, paulEmail, reason: 'a wrong code keeps the sign-up: the person types it again');

    gateway.codeFailure = null;
    await flow.confirmSignUp('246801');
    expect(flow.confirmedNow, isTrue);
    expect(flow.session!.id, gateway.session.id);
    expect(flow.signUpEmail, isNull);
    expect(store.raw, contains(gateway.session.id));
    expect(store.raw!.contains(paulPassword), isFalse);
    await flow.resendSignUpCode();
    expect(flow.failure, LoginFailure.invalid, reason: 'the password was forgotten with the sign-up');
    flow.dispose();
  });

  test('Un mot de passe trop faible ou une adresse mal formée ne partent jamais', () async {
    final gateway = Gateway();
    final flow = LoginFlow(gateway, MemoryStore());
    await flow.initialize();
    for (final (email, password) in [
      (paulEmail, 'court'),
      (paulEmail, 'aaaaabbbbbaaaaabbbbb'),
      (paulEmail, paulEmail),
      ('paul.etoa', paulPassword),
      ('paul etoa@gmail.com', paulPassword),
      (paulEmail, 'x' * 129),
    ]) {
      await flow.startSignUp(email, password);
      expect(flow.failure, LoginFailure.invalid, reason: '$email / ${password.length}');
    }
    await flow.confirmSignUp('12345');
    expect(flow.failure, LoginFailure.invalid);
    expect(gateway.requests, isEmpty);
    expect(isAcceptablePassword('abcdabcdab'), isTrue);
    expect(isAcceptablePassword('PAUL.ETOA@gmail.com', email: paulEmail), isFalse);
    flow.dispose();
  });

  test('Un mot de passe refusé, une adresse prise ou un e-mail fermé restent des refus distincts', () async {
    final gateway = Gateway();
    final flow = LoginFlow(gateway, MemoryStore());
    await flow.initialize();
    for (final failure in [LoginFailure.passwordRefused, LoginFailure.emailUnavailable, LoginFailure.limited]) {
      gateway.signUpFailure = failure;
      await flow.startSignUp(paulEmail, paulPassword);
      expect(flow.failure, failure);
      expect(flow.signUpEmail, isNull);
    }
    gateway.signUpFailure = null;
    await flow.startSignUp(paulEmail, paulPassword);
    gateway.codeFailure = LoginFailure.conflict;
    await flow.confirmSignUp('135790');
    expect(flow.failure, LoginFailure.conflict);
    flow.cancelSignUp();
    expect(flow.signUpEmail, isNull);
    expect(flow.failure, isNull);
    flow.dispose();
  });

  test('Connexion : un refus ne dit pas si l’adresse ou le mot de passe est faux, puis la session s’enregistre', () async {
    final store = MemoryStore(), gateway = Gateway()..signInFailure = LoginFailure.denied;
    final flow = LoginFlow(gateway, store);
    await flow.initialize();
    await flow.signInWithEmail(paulEmail, 'mauvais-mot-de-passe');
    expect(flow.failure, LoginFailure.denied);
    expect(flow.session, isNull);
    await flow.signInWithEmail(paulEmail, '');
    expect(flow.failure, LoginFailure.invalid);
    expect(gateway.requests, ['signin:$paulEmail']);
    gateway.signInFailure = null;
    await flow.signInWithEmail(paulEmail, paulPassword);
    expect(flow.confirmedNow, isTrue);
    expect(store.raw!.contains(paulPassword), isFalse);
    await flow.signInWithEmail(paulEmail, paulPassword);
    expect(flow.failure, LoginFailure.invalid, reason: 'no second sign-in over an open session');
    flow.dispose();
  });

  test('Mot de passe oublié : code puis nouveau mot de passe ; un mot de passe refusé garde le code', () async {
    final gateway = Gateway(), store = MemoryStore();
    final flow = LoginFlow(gateway, store);
    await flow.initialize();
    await flow.requestPasswordReset(paulEmail);
    expect(flow.resetEmail, paulEmail);
    await flow.confirmPasswordReset('135790', 'court');
    expect(flow.failure, LoginFailure.invalid, reason: 'checked on the phone before sending');
    gateway.codeFailure = LoginFailure.passwordRefused;
    await flow.confirmPasswordReset('135790', 'motdepasse123');
    expect(flow.failure, LoginFailure.passwordRefused);
    expect(flow.resetEmail, paulEmail, reason: 'the code stays valid: another password can be typed');
    await flow.resendResetCode();
    expect(gateway.requests.where((r) => r.startsWith('reset:')), hasLength(2));
    gateway.codeFailure = null;
    await flow.confirmPasswordReset('135790', paulPassword);
    expect(flow.confirmedNow, isTrue);
    expect(flow.resetEmail, isNull);
    expect(store.raw!.contains(paulPassword), isFalse);
    flow.dispose();
  });

  test('Déconnexion incertaine conservée, aucune reconnexion locale après redémarrage', () async {
    final store = MemoryStore(), gateway = Gateway();
    final flow = await signedIn(gateway, store);
    gateway.logoutFailure = LoginFailure.uncertain;
    await flow.revoke();
    expect(flow.logoutPending, isTrue);
    expect(flow.confirmedNow, isFalse);
    flow.dispose();
    final restored = LoginFlow(gateway, store);
    await restored.initialize();
    expect(restored.logoutPending, isTrue);
    expect(restored.confirmedNow, isFalse);
    await restored.signInWithEmail(paulEmail, paulPassword);
    expect(gateway.requests.length, 1);
    gateway.logoutFailure = null;
    await restored.revoke();
    expect(gateway.logoutKeys.toSet().length, 1);
    expect(restored.session, isNull);
    expect(store.raw!.contains(gateway.session.token), isFalse);
    expect(restored.notice, 'Déconnexion confirmée.');
    restored.dispose();
  });

  test('Un stockage indisponible bloque tout envoi et un échec après ouverture reste explicite', () async {
    final store = MemoryStore()..failWrites = true, gateway = Gateway();
    final flow = LoginFlow(gateway, store);
    await flow.initialize();
    await flow.startSignUp(paulEmail, paulPassword);
    expect(gateway.requests, isEmpty);
    store.failWrites = false;
    await flow.initialize();
    await flow.startSignUp(paulEmail, paulPassword);
    store.failSessionWrite = true;
    await flow.confirmSignUp('135790');
    expect(flow.sessionSaved, isFalse);
    expect(flow.confirmedNow, isFalse);
    expect(flow.failure, LoginFailure.storage);
    store.failSessionWrite = false;
    await flow.retrySessionStorage();
    expect(flow.sessionSaved, isTrue);
    expect(flow.confirmedNow, isFalse);
    flow.dispose();
  });

  test('Double appui bloqué : une seule inscription envoyée', () async {
    final gateway = Gateway()..delayedSignUp = Completer<String>();
    final flow = LoginFlow(gateway, MemoryStore());
    await flow.initialize();
    final pending = flow.startSignUp(paulEmail, paulPassword);
    await Future<void>.delayed(Duration.zero);
    await flow.startSignUp(paulEmail, paulPassword);
    expect(gateway.requests.length, 1);
    final id = randomLoginId();
    gateway.issuedIds.add(id);
    gateway.delayedSignUp!.complete(id);
    await pending;
    expect(flow.signUpCodeId, id);
    flow.dispose();
  });

  test('Un ancien enregistrement avec un numéro en attente de SMS se relit sans ce numéro', () async {
    final client = randomLoginId();
    final restored = LoginSnapshot.parse(jsonEncode({
      'version': 3, 'client': client, 'session': null, 'logoutKey': null, 'profileCommand': null,
      'applicationCommand': null,
      'attempt': {'phone': '+237600000000', 'requestKey': randomLoginId(), 'seed': 'x', 'challenge': null},
    }));
    expect(restored.client, client);
    expect(restored.session, isNull);
    expect(jsonEncode(restored.toJson()).contains('+237'), isFalse);
  });

  test(
    'Une session restaurée attend la réponse du serveur avant confirmation',
    () async {
      final store = MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: grant()));
      final gateway = Gateway()..delayedAccount = Completer<LoginAccount>();
      final flow = LoginFlow(gateway, store);
      final initialization = flow.initialize();
      await Future<void>.delayed(Duration.zero);
      expect(flow.session, isNotNull);
      expect(flow.confirmedNow, isFalse);
      expect(flow.account, isNull);
      expect(flow.logoutPending, isFalse);
      gateway.delayedAccount!.complete(
        LoginAccount.parse(accountResponse(flow.session!), flow.session!),
      );
      await initialization;
      expect(flow.confirmedNow, isTrue);
      expect(flow.account, isNotNull);
      expect(gateway.accountReads, 1);
      expect(gateway.requests, isEmpty);
      flow.dispose();
    },
  );

  test(
    'A02 ne fournit aucun droit et la vérification du compte reste explicite',
    () async {
      final gateway = Gateway(), store = MemoryStore();
      final flow = await signedIn(gateway, store);
      expect(flow.confirmedNow, isTrue);
      expect(flow.account, isNull);
      expect(gateway.accountReads, 0);
      await flow.checkAccount();
      expect(flow.account?.accountId, gateway.session.accountId);
      expect(gateway.accountReads, 1);
      expect(gateway.requests.length, 1);
      final saved = jsonDecode(store.raw!) as Map;
      expect(
        saved.keys,
        unorderedEquals([
          'version',
          'client',
          'attempt',
          'session',
          'logoutKey',
          'profileCommand',
          'applicationCommand',
        ]),
      );
      expect(saved['version'], 3);
      expect(saved['profileCommand'], isNull);
      expect(saved['applicationCommand'], isNull);
      expect(store.raw!.contains('roles'), isFalse);
      flow.dispose();
    },
  );

  test(
    'Le temps serveur confirme un compte même si la date du téléphone diverge',
    () async {
      final serverTime = DateTime.utc(2000, 1, 1);
      final source = grant();
      final session = LoginSession(
        source.id,
        source.accountId,
        source.token,
        serverTime.add(const Duration(hours: 1)),
        serverTime.add(const Duration(minutes: 10)),
      );
      final store = MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: session));
      final gateway = Gateway()..accountServerTime = serverTime;
      final flow = LoginFlow(gateway, store);
      await flow.initialize();
      expect(flow.confirmedNow, isTrue);
      expect(flow.locallyExpired, isFalse);
      expect(flow.account, isNotNull);
      flow.dispose();
    },
  );

  test(
    'Les dates actualisées de /me sont sauvegardées sans changer le jeton',
    () async {
      final source = grant(), store = MemoryStore();
      final response = accountResponse(source);
      final refreshedIdle = source.idleExpiresAt.add(
        const Duration(minutes: 2),
      );
      response['idleExpiresAt'] = refreshedIdle.toIso8601String();
      final gateway = Gateway()..delayedAccount = Completer<LoginAccount>();
      gateway.delayedAccount!.complete(LoginAccount.parse(response, source));
      await store.write(LoginSnapshot(randomLoginId(), session: source));
      final flow = LoginFlow(gateway, store);
      await flow.initialize();
      final saved = (await store.read())!.session!;
      expect(saved.idleExpiresAt, refreshedIdle);
      expect(saved.absoluteExpiresAt, source.absoluteExpiresAt);
      expect(saved.token, source.token);
      expect(flow.account, isNotNull);
      flow.dispose();
    },
  );

  test(
    'Une session révoquée ou expirée est effacée sans nouvelle demande de connexion',
    () async {
      for (final expired in [false, true]) {
        final source = grant();
        final session = expired
            ? LoginSession(
                source.id,
                source.accountId,
                source.token,
                DateTime.now().toUtc().subtract(const Duration(hours: 1)),
                DateTime.now().toUtc().subtract(const Duration(hours: 2)),
              )
            : source;
        final store = MemoryStore();
        await store.write(LoginSnapshot(randomLoginId(), session: session));
        final gateway = Gateway()..accountFailure = LoginFailure.denied;
        final flow = LoginFlow(gateway, store);
        await flow.initialize();
        expect(flow.session, isNull);
        expect(flow.account, isNull);
        expect(flow.confirmedNow, isFalse);
        expect((await store.read())!.session, isNull);
        expect(store.raw!.contains(source.token), isFalse);
        expect(gateway.accountReads, 1);
        expect(gateway.requests, isEmpty);
        expect(flow.notice, contains('n’est plus acceptée'));
        flow.dispose();
      }
    },
  );

  test('Réseau, service indisponible ou mauvaise réponse gardent une session non confirmée', () async {
    for (final failure in [
      LoginFailure.uncertain,
      LoginFailure.unavailable,
      LoginFailure.invalidResponse,
    ]) {
      final store = MemoryStore(), gateway = Gateway();
      await store.write(
        LoginSnapshot(randomLoginId(), session: gateway.session),
      );
      final flow = LoginFlow(gateway, store);
      await flow.initialize();
      expect(flow.account, isNotNull);
      final before = store.raw;
      gateway.accountFailure = failure;
      await flow.checkAccount();
      expect(flow.failure, failure);
      expect(flow.account, isNull);
      expect(flow.confirmedNow, isFalse);
      expect(store.raw, before);
      gateway.accountFailure = null;
      await flow.checkAccount();
      expect(flow.account, isNotNull);
      expect(gateway.requests, isEmpty);
      flow.dispose();
    }
  });

  test('Échec du stockage après /me : aucun droit après la seule reprise d’écriture', () async {
    final store = MemoryStore(), gateway = Gateway();
    await store.write(LoginSnapshot(randomLoginId(), session: gateway.session));
    store.failSessionWrite = true;
    final flow = LoginFlow(gateway, store);
    await flow.initialize();
    expect(flow.failure, LoginFailure.storage);
    expect(flow.sessionSaved, isFalse);
    expect(flow.account, isNull);
    expect(flow.confirmedNow, isFalse);
    store.failSessionWrite = false;
    await flow.retrySessionStorage();
    expect(flow.sessionSaved, isTrue);
    expect(flow.account, isNull);
    expect(flow.confirmedNow, isFalse);
    expect(gateway.accountReads, 1);
    await flow.checkAccount();
    expect(flow.account, isNotNull);
    flow.dispose();
  });

  test('Échec de l’effacement après refus : reprise locale sans réutiliser la session', () async {
    final store = MemoryStore(),
        gateway = Gateway()..accountFailure = LoginFailure.denied;
    await store.write(LoginSnapshot(randomLoginId(), session: gateway.session));
    store.failWrites = true;
    final flow = LoginFlow(gateway, store);
    await flow.initialize();
    expect(flow.failure, LoginFailure.storage);
    expect(flow.cleanupPending, isTrue);
    expect(flow.account, isNull);
    expect(flow.confirmedNow, isFalse);
    expect((await store.read())!.session, isNotNull);
    await flow.checkAccount();
    await flow.retrySessionStorage();
    expect(gateway.accountReads, 1);
    store.failWrites = false;
    await flow.retrySessionCleanup();
    expect(flow.cleanupPending, isFalse);
    expect(flow.session, isNull);
    expect((await store.read())!.session, isNull);
    expect(gateway.accountReads, 1);
    flow.dispose();
  });

  test(
    'La déconnexion persistée termine avant toute lecture de compte',
    () async {
      final store = MemoryStore(), gateway = Gateway();
      final key = randomLoginId();
      await store.write(
        LoginSnapshot(
          randomLoginId(),
          session: gateway.session,
          logoutKey: key,
        ),
      );
      final flow = LoginFlow(gateway, store);
      await flow.initialize();
      expect(gateway.logoutKeys, [key]);
      expect(gateway.accountReads, 0);
      expect(flow.session, isNull);
      expect(flow.notice, 'Déconnexion confirmée.');
      flow.dispose();
    },
  );

  test('Lecture et révocation restent sérialisées ; aucun /me après déconnexion en attente', () async {
    final store = MemoryStore(),
        gateway = Gateway()..delayedAccount = Completer<LoginAccount>();
    await store.write(LoginSnapshot(randomLoginId(), session: gateway.session));
    final flow = LoginFlow(gateway, store);
    final initialized = flow.initialize();
    await Future<void>.delayed(Duration.zero);
    await flow.checkAccount();
    await flow.revoke();
    expect(gateway.accountReads, 1);
    expect(gateway.logoutKeys, isEmpty);
    gateway.delayedAccount!.complete(
      LoginAccount.parse(accountResponse(gateway.session), gateway.session),
    );
    await initialized;
    gateway.logoutFailure = LoginFailure.uncertain;
    await flow.revoke();
    expect(flow.logoutPending, isTrue);
    expect(flow.account, isNull);
    await flow.checkAccount();
    expect(gateway.accountReads, 1);
    expect(flow.confirmedNow, isFalse);
    flow.dispose();
  });

  test(
    'La réponse de session doit être exacte et ne se journalise pas en clair',
    () {
      final session = grant();
      expect(LoginSession.parse(session.toJson()).id, session.id);
      for (final value in [
        null,
        {},
        {...session.toJson(), 'role': 'ADMIN'},
        {...session.toJson(), 'token': 'invalid'},
        {
          ...session.toJson(),
          'idleExpiresAt': session.absoluteExpiresAt
              .add(const Duration(hours: 1))
              .toIso8601String(),
        },
      ]) {
        expect(() => LoginSession.parse(value), throwsA(isA<LoginProblem>()));
      }
      expect(session.toString().contains(session.token), isFalse);
      expect(parseStartedId({'signupId': session.id}, 'signupId'), session.id);
      for (final value in [null, {}, {'signupId': 'pas-un-identifiant'}, {'signupId': session.id, 'email': paulEmail}]) {
        expect(() => parseStartedId(value, 'signupId'), throwsA(isA<LoginProblem>()));
      }
      expect(
        () => LoginSnapshot.parse(
          jsonEncode({
            'version': 1,
            'client': randomLoginId(),
            'session': null,
            'attempt': null,
            'logoutKey': randomLoginId(),
          }),
        ),
        throwsA(isA<LoginProblem>()),
      );
    },
  );

  testWidgets('La page du compte suit la session, sans afficher le jeton', (tester) async {
    final gateway = Gateway();
    final visible = LoginFlow(gateway, MemoryStore());
    await tester.pumpWidget(MaterialApp(home: SignInPage(flow: visible)));
    await tester.pumpAndSettle();
    expect(find.text('Connecte-toi à Ouimoon'), findsOneWidget);
    expect(find.byType(TextField), findsNothing, reason: 'no SMS form any more');
    await visible.signInWithEmail(paulEmail, paulPassword);
    await tester.pumpAndSettle();
    expect(find.text('Connexion confirmée'), findsOneWidget);
    expect(find.text(gateway.session.token), findsNothing);
    expect(find.textContaining(paulPassword), findsNothing);
    await tester.tap(find.text('Se déconnecter'));
    await tester.pumpAndSettle();
    expect(find.text('Déconnexion confirmée.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    visible.dispose();
  });

  testWidgets(
    'La reprise réseau affiche seulement un compte confirmé et masque les identifiants',
    (tester) async {
      final gateway = Gateway()..accountFailure = LoginFailure.unavailable;
      final store = MemoryStore();
      await store.write(
        LoginSnapshot(randomLoginId(), session: gateway.session),
      );
      final flow = LoginFlow(gateway, store);
      await tester.pumpWidget(MaterialApp(home: SignInPage(flow: flow)));
      await tester.pumpAndSettle();
      expect(find.text('Connexion enregistrée'), findsOneWidget);
      expect(find.textContaining('Ton compte est actif'), findsNothing);
      expect(find.text('Réessayer la vérification du compte'), findsOneWidget);
      gateway.accountFailure = null;
      await tester.tap(find.text('Réessayer la vérification du compte'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Ton compte est actif'), findsOneWidget);
      expect(find.text(gateway.session.accountId), findsNothing);
      expect(find.text(gateway.session.id), findsNothing);
      expect(find.text(gateway.session.token), findsNothing);
      expect(gateway.requests, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      flow.dispose();
    },
  );

  testWidgets(
    'Un effacement bloqué n’affiche aucun accès ni bouton de nouvelle vérification',
    (tester) async {
      final gateway = Gateway()..accountFailure = LoginFailure.denied;
      final store = MemoryStore();
      await store.write(
        LoginSnapshot(randomLoginId(), session: gateway.session),
      );
      store.failWrites = true;
      final flow = LoginFlow(gateway, store);
      await tester.pumpWidget(MaterialApp(home: SignInPage(flow: flow)));
      await tester.pumpAndSettle();
      expect(find.text('Connexion refusée'), findsOneWidget);
      expect(find.text('Terminer l’effacement local'), findsOneWidget);
      expect(find.text('Se déconnecter'), findsNothing);
      expect(find.text('Vérifier mon compte'), findsNothing);
      expect(find.textContaining('Ton compte est actif'), findsNothing);
      store.failWrites = false;
      await tester.tap(find.text('Terminer l’effacement local'));
      await tester.pumpAndSettle();
      expect(find.text('Connecte-toi à Ouimoon'), findsOneWidget);
      expect(gateway.accountReads, 1);
      expect(gateway.requests, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      flow.dispose();
    },
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/home/presentation/account_tab.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/account_email_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/presentation/account_email_page.dart';
import 'package:waka_mobile/features/identity/presentation/sign_in_methods_page.dart';
import 'package:waka_mobile/features/identity/presentation/welcome_page.dart';

import 'google_sign_in_test.dart' show GoogleGateway, withRealHttp;
import 'login_flow_test.dart' show MemoryStore;
import 'navigation_test.dart' show SignUpGateway;

const _typo = 'paul.etoa@gmial.com', _paul = 'paul.etoa@gmail.com', _password = 'Soleil de Kribi 7';

class EmailGateway extends GoogleGateway implements AccountEmailGateway {
  AccountEmail? own = const AccountEmail(email: _typo, confirmed: false, changeable: true, proof: AccountEmailProof.password);
  final calls = <String>[];
  LoginProblem? refusal;
  String? _target;
  int reads = 0;

  void _refuse() {
    final problem = refusal;
    refusal = null;
    if (problem != null) throw problem;
  }

  @override
  Future<AccountEmail> accountEmail(LoginSession session, String client) async {
    reads++;
    return own ?? (throw const LoginProblem(LoginFailure.invalidResponse));
  }
  @override
  Future<String> requestEmailConfirmation(LoginSession session, String client) async {
    calls.add('confirmer');
    _refuse();
    return codeId = randomLoginId();
  }
  @override
  Future<void> confirmEmail(LoginSession session, String client, String codeId, String code) async {
    expect(codeId, this.codeId);
    calls.add('code:$code');
    _refuse();
    own = AccountEmail(email: own!.email, confirmed: true, changeable: own!.changeable, proof: own!.proof);
  }
  @override
  Future<String> requestEmailChange(LoginSession session, String client, String email, {String? password, String? idToken}) async {
    calls.add('changer:$email:${password ?? idToken}');
    _refuse();
    _target = email;
    return codeId = randomLoginId();
  }
  @override
  Future<void> confirmEmailChange(LoginSession session, String client, String codeId, String code) async {
    expect(codeId, this.codeId);
    calls.add('nouveau:$code');
    _refuse();
    own = AccountEmail(email: _target, confirmed: true, changeable: true, proof: own!.proof, payoutNumberFrom: DateTime.utc(2026, 12, 24, 9));
  }
}

/// K81: the account's address seen, confirmed and changed by its owner, and a mistyped address noticed at sign-up.
void main() {
  final idToken = '${base64Url.encode(utf8.encode('{"alg":"RS256"}')).replaceAll('=', '')}.'
      '${base64Url.encode(utf8.encode('{"sub":"108234567890123456789"}')).replaceAll('=', '')}.c2lnbmF0dXJl';
  final email = find.byKey(const ValueKey('email')), code = find.byKey(const ValueKey('code'));
  final current = find.byKey(const ValueKey('Ton mot de passe actuel'));

  test('une faute courante est repérée, une vraie adresse ne l’est jamais', () {
    for (final (typed, meant) in [
      ('paul.etoa@gmial.com', _paul), ('paul.etoa@gmail.con', _paul), ('paul.etoa@gmail.cm', _paul), ('paul.etoa@gmail.fr', _paul),
      ('paul.etoa@gmail', _paul), ('paul.etoa@gmal.com', _paul), ('paul.etoa@gmial.con', _paul), (' Paul.Etoa@GMAIL.CO ', 'Paul.Etoa@gmail.com'),
      ('marie.ngo@hotmial.com', 'marie.ngo@hotmail.com'), ('marie.ngo@hotmail.con', 'marie.ngo@hotmail.com'),
      ('marie.ngo@yaho.fr', 'marie.ngo@yahoo.fr'), ('marie.ngo@yahoo.con', 'marie.ngo@yahoo.com'), ('marie.ngo@outlok.com', 'marie.ngo@outlook.com'),
      ('marie.ngo@iclould.com', 'marie.ngo@icloud.com'),
    ]) {
      expect(suggestedAddress(typed), meant, reason: typed);
    }
    for (final right in [_paul, 'marie.ngo@yahoo.fr', 'marie.ngo@ymail.com', 'marie.ngo@mail.com', 'marie.ngo@gmx.com', 'marie.ngo@orange.cm',
        'marie.ngo@camtel.cm', 'marie.ngo@univ-yaounde1.cm', 'marie.ngo@live.fr', 'marie.ngo@outlook.be', 'contact@ouimoon.com', '', '@', 'paul', 'paul@',
        '@gmial.com', 'a@b@gmial.com', 'paul etoa@gmial.com', '${'a' * 400}@exemple.cm']) {
      expect(suggestedAddress(right), isNull, reason: right);
    }
  });

  test('réponse du serveur : lue avec un champ de plus, refusée si elle se contredit', () {
    final own = AccountEmail.parse({'email': _typo, 'confirmed': false, 'changeable': true, 'proof': 'password', 'payoutNumberFrom': null, 'later': 1});
    expect([own.email, own.confirmed, own.changeable, own.proof, own.payoutNumberFrom], [_typo, false, true, AccountEmailProof.password, null]);
    expect(AccountEmail.parse({'email': _paul, 'confirmed': true, 'changeable': true, 'proof': 'google', 'payoutNumberFrom': '2026-12-24T09:00:00Z'})
        .payoutNumberFrom, DateTime.utc(2026, 12, 24, 9));
    expect(AccountEmail.parse({'email': _paul, 'confirmed': true, 'changeable': true, 'proof': 'empreinte'}).changeable, isFalse,
        reason: 'a proof this version cannot give');
    for (final bad in [null, [], {}, {'email': 3, 'confirmed': true, 'changeable': true}, {'email': null, 'confirmed': true, 'changeable': false},
        {'email': _paul, 'confirmed': 'oui', 'changeable': true}]) {
      expect(() => AccountEmail.parse(bad), throwsA(isA<LoginProblem>()));
    }
  });

  test('les routes du serveur : une seule preuve, et le motif exact de chaque refus', () => withRealHttp(() async {
    final token = base64Url.encode(List.filled(32, 7)).replaceAll('=', ''), context = randomLoginId(), id = randomLoginId();
    final session = LoginSession(randomLoginId(), randomLoginId(), token, DateTime.now().toUtc().add(const Duration(hours: 1)),
        DateTime.now().toUtc().add(const Duration(minutes: 10)));
    final seen = <String>[];
    int? status;
    var problem = '';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      expect(request.headers.value('Authorization'), 'Bearer $token');
      expect(request.headers.value('X-Waka-Client-Instance'), context);
      final body = await utf8.decoder.bind(request).join();
      seen.add('${request.method} ${request.uri} $body');
      final response = request.response;
      response.headers.set('Cache-Control', 'no-store');
      if (status != null) {
        response.statusCode = status;
        response.headers.contentType = ContentType('application', 'problem+json');
        if (status == 429) response.headers.set('Retry-After', '2700');
        response.write(jsonEncode({'code': problem}));
      } else if (request.method == 'GET') {
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode({'email': _typo, 'confirmed': false, 'changeable': true, 'proof': 'password', 'payoutNumberFrom': null}));
      } else if (request.uri.path.endsWith('/verifications')) {
        response.statusCode = 204;
      } else {
        response.statusCode = 202;
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode({'codeId': id}));
      }
      await response.close();
    });
    final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}', releaseMode: false));
    try {
      expect((await client.accountEmail(session, context)).email, _typo);
      expect(await client.requestEmailConfirmation(session, context), id);
      await client.confirmEmail(session, context, id, '135790');
      expect(await client.requestEmailChange(session, context, ' $_paul ', password: _password), id);
      expect(await client.requestEmailChange(session, context, _paul, idToken: idToken), id);
      await client.confirmEmailChange(session, context, id, '135790');
      expect(seen, [
        'GET /api/v1/me/email ',
        'POST /api/v1/me/email-confirmations {}',
        'POST /api/v1/me/email-confirmations/$id/verifications {"code":"135790"}',
        'POST /api/v1/me/email-changes {"email":"$_paul","password":"$_password"}',
        'POST /api/v1/me/email-changes {"email":"$_paul","idToken":"$idToken"}',
        'POST /api/v1/me/email-changes/$id/verifications {"code":"135790"}',
      ]);
      final sent = seen.length;
      for (final wrong in [
        () => client.requestEmailChange(session, context, _paul),
        () => client.requestEmailChange(session, context, _paul, password: _password, idToken: idToken),
        () => client.requestEmailChange(session, context, 'paul', password: _password),
        () => client.requestEmailChange(session, context, _paul, password: ''),
        () => client.confirmEmailChange(session, context, 'x', '135790'),
        () => client.confirmEmail(session, context, id, '1357'),
      ]) {
        await expectLater(wrong(), throwsA(isA<LoginProblem>().having((p) => p.failure, 'failure', LoginFailure.invalid)));
      }
      expect(seen.length, sent, reason: 'nothing malformed is sent');
      for (final (answer, word) in [(422, 'WRONG_PROOF'), (422, 'EMAIL_UNCHANGED'), (409, 'TEAM_ACCOUNT'), (409, 'PROOF_NEEDED')]) {
        status = answer;
        problem = word;
        await expectLater(client.requestEmailChange(session, context, _paul, password: _password),
            throwsA(isA<LoginProblem>().having((p) => p.code, 'code', word)));
      }
      status = 429;
      await expectLater(client.requestEmailConfirmation(session, context),
          throwsA(isA<LoginProblem>().having((p) => p.retryAfter, 'retryAfter', const Duration(minutes: 45))));
      status = 404;
      await expectLater(client.accountEmail(session, context), throwsA(isA<LoginProblem>()), reason: 'an older server');
    } finally {
      client.dispose();
      await server.close(force: true);
    }
  }));

  Future<LoginFlow> signedIn(EmailGateway gateway) async {
    final login = LoginFlow(gateway, MemoryStore());
    addTearDown(login.dispose);
    await login.initialize();
    await login.signInWithGoogle(idToken);
    await login.checkAccount();
    return login;
  }
  Future<void> show(WidgetTester tester, Widget page, {Size size = const Size(390, 1100)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: page));
    await tester.pumpAndSettle();
  }

  testWidgets('Compte : une adresse non confirmée se voit, se confirme par un code, puis devient une simple ligne', (tester) async {
    final gateway = EmailGateway();
    await show(tester, AccountTab(login: await signedIn(gateway)));
    expect(find.text(_typo), findsOneWidget);
    expect(find.text('Adresse e-mail non confirmée'), findsOneWidget);
    expect(find.text('Moyens de connexion'), findsOneWidget, reason: 'nothing else is blocked');
    await tester.tap(find.text('Confirmer par un code'));
    await tester.pumpAndSettle();
    expect(gateway.calls, ['confirmer'], reason: 'one touch sends the code');
    expect(find.text('Entre le code envoyé à $_typo'), findsOneWidget);
    gateway.refusal = const LoginProblem(LoginFailure.alreadyLinked, code: 'WRONG_CODE');
    await tester.enterText(code, '111111');
    await tester.pumpAndSettle();
    expect(find.text('Code incorrect ou expiré.'), findsOneWidget);
    expect(find.text('Entre le code envoyé à $_typo'), findsOneWidget, reason: 'the same code may be typed again');
    await tester.enterText(code, '135790');
    await tester.pumpAndSettle();
    expect(gateway.calls, ['confirmer', 'code:111111', 'code:135790']);
    expect(find.text('Ton adresse est confirmée.'), findsOneWidget);
    expect(find.text('Confirmée'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Adresse e-mail non confirmée'), findsNothing);
    expect(find.text('Confirmée'), findsOneWidget);
    expect(find.text(_typo), findsOneWidget);
  });

  testWidgets('changer d’adresse : mot de passe, code à la nouvelle adresse, délai du numéro de retrait annoncé', (tester) async {
    final gateway = EmailGateway();
    await show(tester, AccountTab(login: await signedIn(gateway)));
    await tester.tap(find.text('Changer d’adresse'));
    await tester.pumpAndSettle();
    expect(find.text('Adresse actuelle\u00a0: $_typo'), findsOneWidget);
    expect(find.textContaining('pendant 48 heures'), findsOneWidget, reason: 'said before, not after');
    expect(find.text('Ton adresse actuelle sera prévenue du changement.'), findsNothing, reason: 'never confirmed: it may be a stranger’s');
    await tester.tap(find.text('Recevoir un code'));
    await tester.pumpAndSettle();
    expect(find.text('Vérifie ton adresse e-mail, par exemple paul.etoa@gmail.com.'), findsOneWidget);
    expect(find.text('Saisis ton mot de passe.'), findsOneWidget);
    expect(gateway.calls, isEmpty);

    await tester.enterText(email, 'paul.etoa@gmail.con');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Utiliser $_paul\u00a0?'));
    await tester.pumpAndSettle();
    await tester.enterText(current, 'Chutes de la Lobe 9');
    gateway.refusal = const LoginProblem(LoginFailure.alreadyLinked, code: 'WRONG_PROOF');
    await tester.tap(find.text('Recevoir un code'));
    await tester.pumpAndSettle();
    expect(find.text('Mot de passe incorrect.'), findsOneWidget);
    expect(tester.widget<TextField>(current).controller!.text, isEmpty);
    await tester.enterText(current, _password);
    await tester.tap(find.text('Recevoir un code'));
    await tester.pumpAndSettle();
    expect(gateway.calls, ['changer:$_paul:Chutes de la Lobe 9', 'changer:$_paul:$_password']);
    expect(find.text('Entre le code envoyé à $_paul'), findsOneWidget);
    await tester.pump(const Duration(seconds: 61));
    await tester.tap(find.text('Renvoyer le code'));
    await tester.pumpAndSettle();
    expect(gateway.calls.last, 'changer:$_paul:$_password', reason: 'a new code without typing everything again');
    gateway.refusal = const LoginProblem(LoginFailure.conflict, code: 'EMAIL_ALREADY_USED');
    await tester.enterText(code, '111111');
    await tester.pumpAndSettle();
    expect(find.text('Cette adresse ne peut pas être utilisée. Choisis-en une autre.'), findsOneWidget);
    await tester.enterText(code, '135790');
    await tester.pumpAndSettle();
    expect(find.text(_paul), findsOneWidget);
    expect(find.text('Ton adresse est changée et confirmée. Utilise-la maintenant pour te connecter.'), findsOneWidget);
    expect(find.textContaining('à partir du 24 décembre à 10\u202fh (heure du Cameroun)'), findsOneWidget);
  });

  testWidgets('sans mot de passe, le compte Google sert de preuve, une seule fois', (tester) async {
    final gateway = EmailGateway()
      ..own = const AccountEmail(email: 'grace.ndongo@gmail.com', confirmed: true, changeable: true, proof: AccountEmailProof.google);
    await show(tester, AccountEmailPage(login: await signedIn(gateway), start: AccountEmailStart.change,
        googleButton: (onToken, enabled) => FilledButton(onPressed: enabled ? () => onToken(idToken) : null, child: const Text('Google'))));
    expect(current, findsNothing);
    expect(find.text('Ton adresse actuelle sera prévenue du changement.'), findsOneWidget);
    await tester.enterText(email, _paul);
    gateway.refusal = const LoginProblem(LoginFailure.alreadyLinked, code: 'WRONG_PROOF');
    await tester.tap(find.text('Google'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Google n’a pas confirmé que c’est toi.'), findsOneWidget);
    await tester.tap(find.text('Google'));
    await tester.pumpAndSettle();
    expect(gateway.calls, ['changer:$_paul:$idToken', 'changer:$_paul:$idToken']);
    expect(find.textContaining('Renvoyer le code'), findsNothing, reason: 'the proof is used: it must be given again');
    await tester.tap(find.text('Corriger l’adresse ou demander un autre code'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(email).controller!.text, _paul, reason: 'the address stays typed');
  });

  testWidgets('un membre de l’équipe lit pourquoi son adresse ne se change pas ici', (tester) async {
    final gateway = EmailGateway()
      ..own = const AccountEmail(email: 'grace.ndongo@gmail.com', confirmed: true, changeable: false, proof: AccountEmailProof.password);
    final login = await signedIn(gateway);
    await show(tester, AccountEmailPage(login: login, start: AccountEmailStart.change));
    expect(find.text('Changer d’adresse'), findsNothing);
    expect(email, findsNothing);
    expect(find.textContaining('fait partie de l’équipe Ouimoon'), findsOneWidget);
  });

  testWidgets('Moyens de connexion : l’adresse en clair, et le numéro de retrait attend après un changement', (tester) async {
    final gateway = EmailGateway()..own = AccountEmail(email: _paul, confirmed: true, changeable: true, proof: AccountEmailProof.password,
        payoutNumberFrom: DateTime.utc(2026, 12, 24, 9));
    await show(tester, SignInMethodsPage(login: await signedIn(gateway)));
    expect(find.text(_paul), findsOneWidget);
    expect(find.textContaining('Pour protéger ton argent'), findsOneWidget);
    expect(find.text('Ajouter mon numéro de retrait'), findsNothing, reason: 'no button that would be refused');
    await tester.tap(find.text(_paul));
    await tester.pumpAndSettle();
    expect(find.byType(AccountEmailPage), findsOneWidget);
  });

  testWidgets('avec un serveur plus ancien, Compte et Moyens de connexion restent comme avant', (tester) async {
    final gateway = EmailGateway()..own = null;
    final login = await signedIn(gateway);
    await show(tester, AccountTab(login: login));
    expect(find.text('Adresse e-mail'), findsNothing);
    expect(find.textContaining('onfirmée'), findsNothing);
    await show(tester, SignInMethodsPage(login: login));
    expect(find.text('Ajouter mon numéro de retrait'), findsOneWidget);
    expect(find.textContaining('illisible'), findsNothing);
  });

  group('à l’inscription', () {
    Future<SignUpGateway> signUp(WidgetTester tester, String address, {Size size = const Size(390, 844)}) async {
      final gateway = SignUpGateway();
      final flow = LoginFlow(gateway, MemoryStore());
      addTearDown(flow.dispose);
      await show(tester, WelcomePage(flow: flow, home: (context, f) => const Text('carte')), size: size);
      await tester.tap(find.text('Créer un compte'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('address-in-clear')), findsNothing);
      await tester.enterText(email, address);
      await tester.enterText(find.byKey(const ValueKey('Mot de passe')), _password);
      await tester.pumpAndSettle();
      expect(find.text('Ton adresse\u00a0:'), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const ValueKey('address-in-clear'))).data, address);
      expect(tester.takeException(), isNull);
      return gateway;
    }

    testWidgets('l’adresse juste est montrée en clair, sans question de plus', (tester) async {
      final gateway = await signUp(tester, _paul);
      await tester.tap(find.text('Créer mon compte'));
      await tester.pumpAndSettle();
      expect(gateway.requests, ['register:$_paul']);
    });
    testWidgets('sur 360 x 640, l’adresse en clair et le bouton se voient ensemble, sans défiler', (tester) async {
      // Measured with the real font: the one of the tests is much wider.
      await tester.runAsync(() async {
        final font = FontLoader('Manrope');
        for (final weight in [400, 500, 600, 700]) { font.addFont(rootBundle.load('assets/fonts/Manrope-$weight.ttf')); }
        await font.load();
      });
      await signUp(tester, _paul, size: const Size(360, 640));
      expect(tester.getRect(find.widgetWithText(FilledButton, 'Créer mon compte')).bottom, lessThanOrEqualTo(640));
      expect(tester.getRect(find.byKey(const ValueKey('address-in-clear'))).top, greaterThanOrEqualTo(0));
    });
    testWidgets('une faute se corrige d’un toucher', (tester) async {
      final gateway = await signUp(tester, _typo);
      await tester.tap(find.text('Utiliser $_paul\u00a0?'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Créer mon compte'));
      await tester.pumpAndSettle();
      expect(gateway.requests, ['register:$_paul']);
    });
    testWidgets('sinon la question est posée une fois : corriger, garder, ou revenir', (tester) async {
      final gateway = await signUp(tester, _typo);
      await tester.tap(find.text('Créer mon compte'));
      await tester.pumpAndSettle();
      expect(find.text('C’est bien ton adresse\u00a0?'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(gateway.requests, isEmpty, reason: 'closing the question creates nothing');
      await tester.tap(find.text('Créer mon compte'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Corriger'));
      await tester.pumpAndSettle();
      expect(gateway.requests, ['register:$_paul']);
    });
    testWidgets('une adresse inhabituelle peut être gardée', (tester) async {
      final gateway = await signUp(tester, _typo);
      await tester.tap(find.text('Créer mon compte'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Garder mon adresse'));
      await tester.pumpAndSettle();
      expect(gateway.requests, ['register:$_typo']);
    });
  });

  for (final size in const [Size(320, 568), Size(360, 640), Size(844, 390)]) {
    testWidgets('${size.width.toInt()} x ${size.height.toInt()}, texte agrandi : rien ne déborde, tout se touche', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final semantics = tester.ensureSemantics();
      final login = await signedIn(EmailGateway()..own = const AccountEmail(email: 'marie-antoinette.ngo.bikoko.epse.mvondo@hotmial.com',
          confirmed: false, changeable: true, proof: AccountEmailProof.password));
      await show(tester, AccountTab(login: login), size: size);
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      for (final start in AccountEmailStart.values) {
        await show(tester, AccountEmailPage(key: ValueKey(start), login: login, start: start), size: size);
        expect(tester.takeException(), isNull, reason: '$start');
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
      }
      semantics.dispose();
    });
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/core/platform/address_code.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/commercial_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/referral_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/presentation/invitation_code.dart';
import 'package:waka_mobile/features/identity/presentation/welcome_page.dart';
import 'package:waka_mobile/features/identity/presentation/welcome_question.dart';

import 'login_flow_test.dart' show MemoryStore, paulEmail, paulPassword;
import 'navigation_test.dart' show SignUpGateway;

/// Mirrors K92: one answer, one commercial, before the first sending.
class WelcomeServer extends SignUpGateway implements WelcomeGateway, ReferralGateway, SponsorInvitationGateway {
  bool ask = true, codeOpen = true, failing = false;
  bool? clientOpen;
  PhotoFailure? codeRefusal;
  CodeSide? codeSide;
  SponsorInvitation invitation = const SponsorInvitation(open: true, ask: true);
  Duration delay = Duration.zero;
  String? commercial;
  final calls = <String>[];
  static const emile = 'EMBRGA', sponsor = 'BCDFGH78';

  @override
  Future<WelcomeView> welcome(LoginSession s, String client) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (failing) throw const PhotoProblem(PhotoFailure.uncertain);
    return WelcomeView(ask: ask, commercial: commercial, codeOpen: codeOpen && commercial == null, clientOpen: clientOpen);
  }
  @override
  Future<void> answerWelcome(LoginSession s, String client, String source) async {
    if (failing) throw const PhotoProblem(PhotoFailure.uncertain);
    calls.add('answer:$source');
  }
  @override
  Future<CommercialName> lookCommercial(LoginSession s, String client, String code) async {
    calls.add('look:$code');
    if (code != emile) throw const PhotoProblem(PhotoFailure.codeNotRecognized);
    return const CommercialName('Emile M.', 'YAOUNDE');
  }
  @override
  Future<String> attachCommercial(LoginSession s, String client, String code, CodeSide side) async {
    calls.add('attach:$code');
    codeSide = side;
    if (codeRefusal != null) throw PhotoProblem(codeRefusal!);
    return commercial = 'Emile M.';
  }
  @override
  Future<SponsorInvitation> sponsorInvitation(LoginSession s, String client) async => invitation;
  @override
  Future<void> answerSponsorInvitation(LoginSession s, String client, String answer) async {
    if (failing) throw const PhotoProblem(PhotoFailure.uncertain);
    calls.add('invitation:$answer');
  }
  @override
  Future<ReferralView> referral(LoginSession s, String client) => throw UnimplementedError();
  @override
  Future<LinkageView> attachReferrer(LoginSession s, String client, String code) async {
    calls.add('sponsor:$code');
    if (code != sponsor) throw const PhotoProblem(PhotoFailure.codeNotRecognized);
    return LinkageView(DateTime.utc(2026, 12, 24), true);
  }
}

final _question = find.text('Comment as-tu connu Ouimoon\u00a0?');
final _codeField = find.byKey(const Key('invitation-code'));
final _codeTitle = find.text('Tu as un code de parrainage\u00a0?');
final _save = find.text('Enregistrer ce code');
final _map = find.text('carte de Paul Etoa');

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.tap(what);
  await tester.pumpAndSettle();
}

/// Past the question, to the code.
Future<void> _toCode(WidgetTester tester) => _tap(tester, find.text('Passer'));

/// The button turns while the name is being shown: time passes instead of waiting for it to stop.
Future<void> _continueToName(WidgetTester tester) async {
  await tester.ensureVisible(_save);
  await tester.tap(_save);
  for (var i = 0; i < 6; i++) { await tester.pump(const Duration(milliseconds: 100)); }
}

/// A new account, up to its name: what comes next is what these tests look at.
Future<WelcomeServer> _signUp(WidgetTester tester, {void Function(WelcomeServer s)? before, Size size = const Size(390, 844)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final server = WelcomeServer();
  before?.call(server);
  final flow = LoginFlow(server, MemoryStore());
  addTearDown(flow.dispose);
  await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: WelcomePage(flow: flow,
      home: (context, f) => Scaffold(body: Text('carte de ${f.profile!.displayName}')))));
  await tester.pumpAndSettle();
  await _tap(tester, find.text('Créer un compte'));
  await tester.enterText(find.byKey(const ValueKey('email')), paulEmail);
  await tester.enterText(find.byKey(const ValueKey('Mot de passe')), paulPassword);
  await _tap(tester, find.text('Créer mon compte'));
  if (find.byKey(const ValueKey('code')).evaluate().isNotEmpty) {
    await tester.enterText(find.byKey(const ValueKey('code')), server.codes.isEmpty ? '123456' : server.codes.last);
    await tester.pumpAndSettle();
  }
  await tester.enterText(find.byType(TextField), 'Paul Etoa');
  await _tap(tester, find.text('C’est parti'));
  return server;
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('lecture stricte des réponses du serveur', () {
    const good = {'ask': true, 'source': null, 'commercial': null, 'codeOpen': true};
    expect(WelcomeView.parse(good).ask, isTrue);
    // K119: from a server of before, a client has the same moment as a driver; from the new one, his own.
    expect(WelcomeView.parse(good).openFor(CodeSide.client), isTrue);
    expect(WelcomeView.parse({...good, 'clientOpen': false}).openFor(CodeSide.client), isFalse);
    expect(WelcomeView.parse({...good, 'clientOpen': false}).openFor(CodeSide.driver), isTrue);
    for (final bad in [{...good, 'ask': 1}, {...good, 'source': 'RADIO'}, {...good, 'commercial': ''}, {...good, 'phone': '6'}, {...good, 'clientOpen': null}, {...good, 'clientOpen': 'yes'}, null]) {
      expect(() => WelcomeView.parse(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
    expect(() => CommercialName.parse({'name': 'Emile M.', 'city': 'PARIS'}), throwsA(isA<PhotoProblem>()));
    expect(cleanCode(' emb-rga '), 'EMBRGA');
    expect(isInvitationCode('EMBRGA') && isInvitationCode('BCDFGH78'), isTrue);
    expect(isInvitationCode('EMBRG0') || isInvitationCode('EMBRGAA'), isFalse);
  });

  testWidgets('après la création du compte : la question, puis le code, puis la carte', (tester) async {
    final server = await _signUp(tester);
    expect(_question, findsOneWidget);
    expect(_codeField, findsNothing);
    await _tap(tester, find.text('Continuer'));
    expect(find.text('Choisis une réponse, ou touche «\u00a0Passer\u00a0».'), findsOneWidget);
    await _tap(tester, find.text('Un proche'));
    await _tap(tester, find.text('Continuer'));
    expect(_codeTitle, findsOneWidget);
    expect(find.textContaining('avant ta première course'), findsOneWidget);
    expect(_map, findsNothing);
    await _tap(tester, find.text('Plus tard'));
    expect(server.calls, ['answer:FRIEND'], reason: 'the first ride asks again by itself');
    expect(_map, findsOneWidget);
  });

  testWidgets('« Je n’ai pas de code » : dit au serveur, plus jamais demandé', (tester) async {
    final server = await _signUp(tester);
    await _toCode(tester);
    await _tap(tester, find.text('Je n’ai pas de code'));
    expect(server.calls, unorderedEquals(['invitation:NONE', 'answer:SKIPPED']));
    expect(_map, findsOneWidget);
  });

  for (final (why, invitation) in [('déjà répondu', const SponsorInvitation(open: true, ask: false)), ('trop tard', const SponsorInvitation(open: false, ask: false))]) {
    testWidgets('code $why : la question d’ouverture revient seule, jamais le code', (tester) async {
      final server = await _signUp(tester, before: (s) => s.invitation = invitation);
      await _tap(tester, find.text('Un proche'));
      await _tap(tester, find.text('Continuer'));
      expect(_codeTitle, findsNothing);
      expect(server.calls, ['answer:FRIEND']);
      expect(_map, findsOneWidget);
    });
  }

  testWidgets('« Plus tard » et « Je n’ai pas de code » disent chacun ce qu’ils font', (tester) async {
    await _signUp(tester);
    await _toCode(tester);
    expect(find.widgetWithText(OutlinedButton, 'Plus tard'), findsOneWidget);
    expect(find.text('On te le redemande à ta première course.'), findsOneWidget);
    expect(find.text('On ne te le demandera plus.'), findsOneWidget);
  });

  testWidgets('la flèche revient à la question, la réponse gardée', (tester) async {
    await _signUp(tester);
    await _tap(tester, find.text('Un proche'));
    await _tap(tester, find.text('Continuer'));
    await _tap(tester, find.byTooltip('Retour'));
    expect(_question, findsOneWidget);
    expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('source-FRIEND'))).selected, isTrue);
  });

  testWidgets('sans réseau, rien ne retient la personne ; la question revient à la prochaine ouverture', (tester) async {
    final server = await _signUp(tester);
    server.failing = true;
    await _toCode(tester);
    await _tap(tester, find.text('Plus tard'));
    expect(_map, findsOneWidget);
    expect(await doesWelcomeWait(), isTrue);
  });

  testWidgets('sans réponse du serveur ou déjà répondu, rien ne retient la personne', (tester) async {
    await _signUp(tester, before: (s) => s.failing = true);
    expect(_question, findsNothing);
    expect(_map, findsOneWidget);
  });

  testWidgets('un compte à qui on ne demande rien va droit à la carte', (tester) async {
    await _signUp(tester, before: (s) => s.ask = false);
    expect(_question, findsNothing);
    expect(_map, findsOneWidget);
  });

  testWidgets('au code, l’étiquette de la case se lit en entier, même sur le plus petit écran', (tester) async {
    await _signUp(tester, size: const Size(280, 653));
    await _toCode(tester);
    final label = find.descendant(of: find.byKey(const Key('invitation-code')), matching: find.text('Le code reçu'));
    expect(label, findsOneWidget);
    expect(tester.renderObject<RenderParagraph>(find.descendant(of: label, matching: find.byType(RichText))).didExceedMaxLines, isFalse);
    expect(find.textContaining('ton parrain ou d’un prospecteur Ouimoon'), findsOneWidget, reason: 'both codes are still announced');
  });

  testWidgets('le code d’un prospecteur : son nom est montré, « Non » n’enregistre rien, « Oui » l’enregistre', (tester) async {
    final server = await _signUp(tester);
    await _toCode(tester);
    await tester.enterText(_codeField, 'emb rga');
    await _continueToName(tester);
    expect(find.text('Emile M. · Yaoundé'), findsOneWidget);
    expect(find.textContaining('verra ton prénom, l’initiale de ton nom'), findsOneWidget, reason: 'told before the yes: « named » depends on it');
    expect(find.textContaining('tu n’auras pas de parrain'), findsOneWidget);
    await _tap(tester, find.text('Non, corriger'));
    expect(server.commercial, isNull);
    expect(_codeTitle, findsOneWidget);
    await _continueToName(tester);
    await _tap(tester, find.text('Oui, enregistrer'));
    expect(server.calls, ['look:EMBRGA', 'look:EMBRGA', 'attach:EMBRGA', 'answer:COMMERCIAL']);
    expect(server.codeSide, CodeSide.driver);
    expect(_map, findsOneWidget);
  });

  testWidgets('le code d’un parrain garde son chemin ; un code faux se voit sous la case', (tester) async {
    final server = await _signUp(tester);
    await _toCode(tester);
    await _tap(tester, _save);
    expect(find.textContaining('6 ou 8 caractères'), findsOneWidget, reason: 'empty: nothing is sent');
    await tester.enterText(_codeField, 'ABC');
    await _tap(tester, _save);
    expect(find.textContaining('6 ou 8 caractères'), findsOneWidget);
    await tester.enterText(_codeField, 'ZZZZZZ');
    await _tap(tester, _save);
    expect(find.textContaining('n’est pas reconnu'), findsOneWidget);
    await tester.enterText(_codeField, WelcomeServer.sponsor);
    await _tap(tester, _save);
    expect(server.calls, ['look:ZZZZZZ', 'sponsor:BCDFGH78', 'answer:FRIEND']);
    expect(_map, findsOneWidget);
  });

  testWidgets('le code du QR est déjà dans la case, puis oublié une fois enregistré', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'ouimoon.commercialCode': 'EMBRGA'});
    final server = await _signUp(tester);
    await _tap(tester, find.text('Continuer'));
    expect(tester.widget<TextField>(_codeField).controller!.text, 'EMBRGA');
    await _continueToName(tester);
    await _tap(tester, find.text('Oui, enregistrer'));
    expect(server.commercial, 'Emile M.');
    expect(await scannedCode(), isNull);
  });

  group('sur le site des clients (1er janvier 2027)', () {
    setUp(() => appVariant = AppVariant.client);
    tearDown(() => appVariant = AppVariant.combined);

    testWidgets('le code du QR compte la personne comme cliente, et le lien d’un parrain est oublié', (tester) async {
      FlutterSecureStorage.setMockInitialValues({'ouimoon.commercialCode': 'EMBRGA', 'ouimoon.sponsorCode': WelcomeServer.sponsor});
      final server = await _signUp(tester);
      await _tap(tester, find.text('Continuer'));
      // A prospector's code is no sponsor's: the page does not call it so.
      expect(find.textContaining('On t’a donné un code'), findsOneWidget);
      expect(find.textContaining('parrainage'), findsNothing);
      await _continueToName(tester);
      await _tap(tester, find.text('Oui, enregistrer'));
      expect(server.codeSide, CodeSide.client);
      expect(await sponsorCodeFromLink(), isNull, reason: 'no sponsor can be kept any more');
    });

    testWidgets('après une première course, le code du QR n’est plus proposé', (tester) async {
      FlutterSecureStorage.setMockInitialValues({'ouimoon.commercialCode': 'EMBRGA'});
      await _signUp(tester, before: (s) => s.clientOpen = false);
      await _toCode(tester);
      expect(tester.widget<TextField>(_codeField).controller!.text, isEmpty);
    });

    for (final (refusal, words) in [
      (PhotoFailure.referralWindowClosed, 'avant ta première course, ton premier voyage ou l’envoi d’un dossier chauffeur'),
      (PhotoFailure.selfReferral, 'C’est ton propre code'),
      (PhotoFailure.referrerAlreadySet, 'Un parrain ou un prospecteur est déjà enregistré'),
    ]) {
      testWidgets('refus « ${refusal.name} » : dit sous la case, avec les mots d’un client', (tester) async {
        await _signUp(tester, before: (s) => s.codeRefusal = refusal);
        await _toCode(tester);
        await tester.enterText(_codeField, 'EMBRGA');
        await _continueToName(tester);
        await _tap(tester, find.text('Oui, enregistrer'));
        expect(find.textContaining(words), findsWidgets);
        expect(find.textContaining('avant l’envoi du dossier'), findsNothing, reason: 'la raison d’un chauffeur, pas celle d’un client');
        expect(_map, findsNothing);
      });
    }

    for (final size in const [Size(320, 568), Size(844, 390), Size(280, 653)]) {
      testWidgets('ce que voit le prospecteur se lit en entier sur ${size.width.toInt()} × ${size.height.toInt()}', (tester) async {
        final server = await _signUp(tester, size: size);
        await _toCode(tester);
        await tester.enterText(_codeField, 'EMBRGA');
        await _continueToName(tester);
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text('Une fois enregistré, il ne peut plus être changé.'));
        await _tap(tester, find.text('Oui, enregistrer'));
        expect(server.commercial, 'Emile M.');
      });
    }
  });

  test('seule l’adresse /inscription ouvre l’inscription', () {
    for (final path in ['/inscription', '/inscription/', '/Inscription']) { expect(isSignUpPath(path), isTrue, reason: path); }
    for (final path in ['/', '', '/inscriptions', '/inscription/x', '/x/inscription', '//inscription']) {
      expect(isSignUpPath(path), isFalse, reason: path);
    }
  });

  testWidgets('le lien direct ouvre « Crée ton compte », et le retour mène à l’accueil', (tester) async {
    final flow = LoginFlow(WelcomeServer(), MemoryStore());
    addTearDown(flow.dispose);
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: WelcomePage(flow: flow, signUpFirst: true)));
    await tester.pumpAndSettle();
    expect(find.text('Crée ton compte'), findsOneWidget);
    expect(find.text('Créer un compte'), findsNothing);
    await _tap(tester, find.byTooltip('Retour'));
    expect(find.text('Créer un compte'), findsOneWidget);
  });

  testWidgets('le lien d’un parrain : son code est déjà dans la case, rien ne part sans un oui, puis il est oublié', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'ouimoon.sponsorCode': WelcomeServer.sponsor});
    final server = await _signUp(tester);
    await _tap(tester, find.text('Continuer'));
    expect(tester.widget<TextField>(_codeField).controller!.text, WelcomeServer.sponsor);
    expect(server.calls, isEmpty);
    await _tap(tester, _save);
    expect(server.calls, ['sponsor:BCDFGH78', 'answer:FRIEND']);
    expect(await sponsorCodeFromLink(), isNull);
  });

  testWidgets('le lien d’un parrain et « Je n’ai pas de code » : le code n’est plus proposé', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'ouimoon.sponsorCode': WelcomeServer.sponsor});
    final server = await _signUp(tester);
    await _tap(tester, find.text('Continuer'));
    await _tap(tester, find.text('Je n’ai pas de code'));
    expect(server.calls, isNot(contains('sponsor:BCDFGH78')));
    expect(await sponsorCodeFromLink(), isNull);
  });

  testWidgets('le lien d’un parrain n’efface pas le code d’un prospecteur, qui passe d’abord', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'ouimoon.commercialCode': 'EMBRGA', 'ouimoon.sponsorCode': WelcomeServer.sponsor});
    await _signUp(tester);
    await _tap(tester, find.text('Continuer'));
    expect(tester.widget<TextField>(_codeField).controller!.text, 'EMBRGA');
    expect(await sponsorCodeFromLink(), WelcomeServer.sponsor);
  });

  testWidgets('un code abîmé dans le téléphone est ignoré', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'ouimoon.sponsorCode': '<b>BCDFGH</b>'});
    await _signUp(tester);
    await _toCode(tester);
    expect(tester.widget<TextField>(_codeField).controller!.text, isEmpty);
  });

  testWidgets('application fermée avant la réponse : la question revient, et jamais après une réponse', (tester) async {
    await _signUp(tester);
    expect(await doesWelcomeWait(), isTrue);
    await _tap(tester, find.text('Un proche'));
    await _tap(tester, find.text('Continuer'));
    await _tap(tester, find.text('Plus tard'));
    expect(await doesWelcomeWait(), isFalse);
  });

  for (final size in const [Size(320, 568), Size(844, 390)]) {
    testWidgets('la question tient sur un écran de ${size.width.toInt()} × ${size.height.toInt()}', (tester) async {
      await _signUp(tester, size: size);
      expect(_question, findsOneWidget);
      expect(tester.takeException(), isNull);
      await _toCode(tester);
      expect(_codeTitle, findsOneWidget);
      expect(tester.takeException(), isNull);
      await _tap(tester, find.text('Je n’ai pas de code'));
      expect(_map, findsOneWidget);
    });
  }

  group('à l’envoi du dossier chauffeur', () {
    Future<(WelcomeServer, GlobalKey<CommercialCodeCardState>)> card(WidgetTester tester, {void Function(WelcomeServer s)? before, bool settled = true}) async {
      final server = WelcomeServer()..name = 'Paul Etoa';
      before?.call(server);
      final flow = LoginFlow(server, MemoryStore());
      addTearDown(flow.dispose);
      await flow.initialize();
      await flow.signInWithEmail(paulEmail, paulPassword);
      await flow.checkAccount();
      final key = GlobalKey<CommercialCodeCardState>();
      await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: Scaffold(body: CommercialCodeCard(key: key, login: flow))));
      if (settled) await tester.pumpAndSettle();
      return (server, key);
    }

    testWidgets('un code tapé et oublié est enregistré avant l’envoi ; un code faux retient l’envoi', (tester) async {
      final (server, key) = await card(tester);
      expect(await key.currentState!.keepTyped(), isTrue, reason: 'an empty box never stops the sending');
      await tester.enterText(find.byKey(const Key('commercial-code')), 'ABC');
      expect(await key.currentState!.keepTyped(), isFalse);
      await tester.enterText(find.byKey(const Key('commercial-code')), 'ZZZZZZ');
      expect(await key.currentState!.keepTyped(), isFalse);
      await tester.enterText(find.byKey(const Key('commercial-code')), 'EMBRGA');
      final kept = key.currentState!.keepTyped();
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Oui, enregistrer'));
      expect(await kept, isTrue);
      expect(server.commercial, 'Emile M.');
      expect(find.text('Inscrit avec Emile M.'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('réseau lent ou coupé : le code scanné n’est jamais perdu à l’envoi', (tester) async {
      FlutterSecureStorage.setMockInitialValues({'ouimoon.commercialCode': 'EMBRGA'});
      final (slow, key) = await card(tester, before: (s) => s.delay = const Duration(seconds: 3), settled: false);
      final kept = key.currentState!.keepTyped();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Oui, enregistrer'));
      expect(await kept, isTrue);
      expect(slow.commercial, 'Emile M.');

      await tester.pumpWidget(const SizedBox());
      FlutterSecureStorage.setMockInitialValues({'ouimoon.commercialCode': 'EMBRGA'});
      await card(tester, before: (s) => s.failing = true);
      expect(tester.widget<TextField>(find.byKey(const Key('commercial-code'))).controller!.text, 'EMBRGA');
    });

    testWidgets('un code refusé dit comment envoyer sans lui, et n’use qu’un seul essai', (tester) async {
      final (server, key) = await card(tester);
      await tester.enterText(find.byKey(const Key('commercial-code')), 'ZZZZZZ');
      expect(await key.currentState!.keepTyped(), isFalse);
      expect(await key.currentState!.keepTyped(), isFalse);
      await tester.pump();
      expect(server.calls.where((c) => c == 'look:ZZZZZZ'), hasLength(1));
      expect(find.textContaining('Pour envoyer sans code, vide la case.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('commercial-code')), '');
      expect(await key.currentState!.keepTyped(), isTrue);
    });

    testWidgets('dossier déjà envoyé : aucune case ; déjà inscrit : le nom du prospecteur', (tester) async {
      await card(tester, before: (s) => s.codeOpen = false);
      expect(find.byType(TextField), findsNothing);
      await card(tester, before: (s) => s.commercial = 'Emile M.');
      expect(find.text('Inscrit avec Emile M.'), findsOneWidget);
    });
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/app.dart';
import 'package:waka_mobile/core/presentation/ouimoon_launch.dart';
import 'package:waka_mobile/core/presentation/theme_choice.dart';
import 'package:waka_mobile/core/presentation/waka_logo.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/profile_models.dart';
import 'package:waka_mobile/features/identity/presentation/welcome_page.dart';

import 'login_flow_test.dart' show Gateway, MemoryStore, paulEmail, paulPassword;

final _email = find.byKey(const ValueKey('email'));
final _password = find.byKey(const ValueKey('Mot de passe'));
final _code = find.byKey(const ValueKey('code'));

/// The e-mail login server of login_flow_test, plus a profile that starts without a name.
class SignUpGateway extends Gateway implements ProfileGateway {
  String? name;
  Iterable<String> get codes => requests.where((r) => r.startsWith('code:')).map((r) => r.substring(5));

  ProfileSnapshot _profile(LoginSession s) => ProfileSnapshot(accountId: s.accountId, version: name == null ? 1 : 2,
      displayName: name, updatedAt: null, serverTime: DateTime.now().toUtc(), replay: false);
  @override
  Future<ProfileSnapshot> profile(LoginSession session, String client) async => _profile(session);
  @override
  Future<ProfileSnapshot> updateProfile(LoginSession session, String client, ProfileCommand command) async {
    name = command.displayName;
    return _profile(session);
  }
}

Future<SignUpGateway> _open(
  WidgetTester tester, {
  MemoryStore? store,
  SignUpGateway? gateway,
  bool animateLaunch = false,
}) async {
  final server = gateway ?? SignUpGateway();
  final flow = LoginFlow(server, store ?? MemoryStore());
  addTearDown(flow.dispose);
  await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: WelcomePage(flow: flow, animateLaunch: animateLaunch,
      home: (context, f) => Scaffold(body: Text('carte de ${f.profile!.displayName}')))));
  await tester.pumpAndSettle();
  return server;
}

void main() {
  testWidgets('au lancement, le mot ouimoon zoome sur la boucle avant le formulaire', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final flow = LoginFlow(SignUpGateway(), MemoryStore());
    addTearDown(flow.dispose);

    await tester.pumpWidget(WakaApp(flow: flow));
    // The word as on the web splash, drawn with its outlines; the dot of the « i » leaves as the car (6 December 2026).
    expect(find.bySemanticsLabel('Ouimoon'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    final painter = tester
        .widget<CustomPaint>(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is OuimoonLaunchPainter))
        .painter! as OuimoonLaunchPainter;
    const screen = Size(320, 640);
    final initial = ouimoonLaunchCamera(painter.moment, screen);

    // The car first leaves the dot and drives to the loop (1 600 ms), then the camera ends its move onto the loop
    // 900 ms later. Frame by frame: the opening's clock never takes a long step at once (12 December 2026).
    for (var t = 0; t < 10 + 1600 + 900; t += 10) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    final zoomed = ouimoonLaunchCamera(painter.moment, screen);
    expect(flow.ready, isTrue);
    expect(painter.moment, closeTo(2500, 1));
    expect(zoomed.scale, greaterThan(initial.scale * 1.5));
    expect(zoomed.centre.dx, closeTo(197.07, 0.5), reason: 'the middle of the loop, in the middle of the screen');
    expect(zoomed.centre.dy, closeTo(5, 0.5));

    await tester.pumpAndSettle();
    expect(find.byType(OuimoonLaunch), findsNothing);
    expect(find.text('Bienvenue sur Ouimoon'), findsOneWidget);
  });

  testWidgets('la réduction des animations ouvre directement le formulaire', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final flow = LoginFlow(SignUpGateway(), MemoryStore());
    addTearDown(flow.dispose);

    await tester.pumpWidget(WakaApp(flow: flow));
    expect(find.byType(OuimoonLaunch), findsNothing);
    await tester.pump();
    expect(find.text('Bienvenue sur Ouimoon'), findsOneWidget);
  });

  testWidgets('Créer un compte : adresse et mot de passe, sans code, nom complet, puis la carte', (tester) async {
    final server = await _open(tester);
    expect(find.byType(WakaLogo), findsOneWidget);
    expect(find.text('Bienvenue sur Ouimoon'), findsOneWidget);
    expect(find.byType(TextField), findsNothing, reason: 'the welcome asks for a choice first');
    await tester.tap(find.text('Créer un compte'));
    await tester.pumpAndSettle();
    expect(find.text('Crée ton compte'), findsOneWidget);
    expect(find.text('De 10 à 128 caractères'), findsOneWidget);
    expect(find.text('Déjà un compte\u00a0? Se connecter'), findsOneWidget);
    expect(find.textContaining('numéro'), findsNothing, reason: 'no phone number to open an account any more');
    await tester.enterText(_email, 'paul.etoa');
    await tester.enterText(_password, 'court');
    await tester.tap(find.text('Créer mon compte'));
    await tester.pumpAndSettle();
    expect(find.text('Vérifie ton adresse e-mail, par exemple paul.etoa@gmail.com.'), findsOneWidget);
    expect(find.text(passwordRule), findsOneWidget);
    expect(server.requests, isEmpty);

    await tester.enterText(_email, paulEmail);
    await tester.enterText(_password, paulPassword);
    await tester.tap(find.text('Créer mon compte'));
    await tester.pumpAndSettle();
    expect(server.requests, ['register:$paulEmail'], reason: 'one request, no code to wait for');
    expect(_code, findsNothing);
    expect(find.textContaining('Entre le code'), findsNothing);

    expect(find.text('Ton nom complet'), findsOneWidget);
    expect(find.text('Ton chauffeur verra seulement ton prénom ou ton surnom.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Paul');
    await tester.tap(find.text('C’est parti'));
    await tester.pumpAndSettle();
    expect(find.text('Ton prénom et ton nom.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '  Paul   Etoa ');
    await tester.tap(find.text('C’est parti'));
    await tester.pumpAndSettle();
    expect(server.name, 'Paul Etoa');
    expect(find.text('carte de Paul Etoa'), findsOneWidget);
  });

  testWidgets('une adresse déjà inscrite ou un mot de passe refusé sont dits clairement, avec la suite à faire', (tester) async {
    final server = await _open(tester);
    await tester.tap(find.text('Créer un compte'));
    await tester.pumpAndSettle();
    await tester.enterText(_email, paulEmail);
    await tester.enterText(_password, paulPassword);
    server.registerFailure = LoginFailure.passwordRefused;
    await tester.tap(find.text('Créer mon compte'));
    await tester.pumpAndSettle();
    expect(find.text(passwordRule), findsOneWidget);
    server.registerFailure = LoginFailure.limited;
    await tester.tap(find.text('Créer mon compte'));
    await tester.pumpAndSettle();
    expect(find.text('Trop d’essais. Réessaie dans 15 minutes.'), findsOneWidget);
    server.registerFailure = LoginFailure.conflict;
    await tester.tap(find.text('Créer mon compte'));
    await tester.pumpAndSettle();
    expect(find.text('Cette adresse a déjà un compte. Connecte-toi, ou choisis «\u00a0Mot de passe oublié\u00a0».'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Me connecter avec cette adresse'));
    await tester.pumpAndSettle();
    expect(find.text('Connecte-toi'), findsOneWidget);
    expect(tester.widget<TextField>(_email).controller!.text, paulEmail, reason: 'the address stays');
    expect(find.text('Mot de passe oublié\u00a0?'), findsOneWidget);
  });

  testWidgets('après le lancement, un client déjà inscrit arrive directement sur la carte', (tester) async {
    final store = MemoryStore(), server = SignUpGateway()..name = 'Awa Ngono';
    final first = LoginFlow(server, store);
    await first.initialize();
    await first.signInWithEmail(paulEmail, paulPassword);
    first.dispose();
    await _open(tester, store: store, gateway: server, animateLaunch: true);
    expect(find.text('carte de Awa Ngono'), findsOneWidget);
    expect(find.text('Bienvenue sur Ouimoon'), findsNothing);
  });

  testWidgets('J’ai déjà un compte : adresse et mot de passe, un refus ne dit pas lequel est faux, puis la carte',
      (tester) async {
    final server = await _open(tester, gateway: SignUpGateway()..name = 'Awa Ngono');
    await tester.tap(find.text('J’ai déjà un compte'));
    await tester.pumpAndSettle();
    expect(find.text('Connecte-toi'), findsOneWidget);
    expect(find.text('Mot de passe oublié\u00a0?'), findsOneWidget);
    expect(find.text('Pas encore de compte\u00a0? Créer un compte'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Se connecter'));
    await tester.pumpAndSettle();
    expect(find.text('Saisis ton mot de passe.'), findsOneWidget);
    expect(server.requests, isEmpty);
    server.signInFailure = LoginFailure.denied;
    await tester.enterText(_email, paulEmail);
    await tester.enterText(_password, 'pas-le-bon-2026');
    await tester.tap(find.widgetWithText(FilledButton, 'Se connecter'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Adresse ou mot de passe incorrect.'), findsOneWidget);
    // Founder, 19 December 2026: the right password of a suspended account gets the reason, and where to ask.
    server.failureCode = 'ACCOUNT_SUSPENDED';
    await tester.tap(find.widgetWithText(FilledButton, 'Se connecter'));
    await tester.pumpAndSettle();
    expect(find.text('Ton compte est suspendu. Pour en savoir plus, écris-nous à assistance@ouimoon.com.'), findsOneWidget);
    expect(find.textContaining('Adresse ou mot de passe incorrect.'), findsNothing);
    expect(find.text('carte de Awa Ngono'), findsNothing);
    server.failureCode = null;
    server.signInFailure = LoginFailure.limited;
    await tester.tap(find.widgetWithText(FilledButton, 'Se connecter'));
    await tester.pumpAndSettle();
    expect(find.text('Trop d’essais. Réessaie dans 15 minutes.'), findsOneWidget);
    server.signInFailure = null;
    await tester.enterText(_password, paulPassword);
    await tester.tap(find.widgetWithText(FilledButton, 'Se connecter'));
    await tester.pumpAndSettle();
    expect(find.text('carte de Awa Ngono'), findsOneWidget);
    expect(find.text('Ton nom complet'), findsNothing);
  });

  testWidgets('Mot de passe oublié : un code, un nouveau mot de passe, puis le compte s’ouvre', (tester) async {
    final server = await _open(tester, gateway: SignUpGateway()..name = 'Awa Ngono');
    await tester.tap(find.text('J’ai déjà un compte'));
    await tester.pumpAndSettle();
    await tester.enterText(_email, paulEmail);
    await tester.tap(find.text('Mot de passe oublié\u00a0?'));
    await tester.pumpAndSettle();
    expect(find.text('Mot de passe oublié'), findsOneWidget);
    await tester.tap(find.text('Recevoir un code'));
    await tester.pumpAndSettle();
    expect(server.requests, ['reset:$paulEmail']);
    expect(find.text('Entre le code envoyé à $paulEmail'), findsOneWidget);
    final newPassword = find.byKey(const ValueKey('Nouveau mot de passe'));
    await tester.tap(find.text('Changer le mot de passe'));
    await tester.pumpAndSettle();
    expect(find.text('Saisis les 6 chiffres du code.'), findsOneWidget);
    await tester.enterText(_code, '135790');
    await tester.enterText(newPassword, 'motdepasse123');
    server.codeFailure = LoginFailure.passwordRefused;
    await tester.tap(find.text('Changer le mot de passe'));
    await tester.pumpAndSettle();
    expect(find.text(passwordRule), findsOneWidget);
    expect(tester.widget<TextField>(_code).controller!.text, '135790', reason: 'the code stays valid');
    server.codeFailure = null;
    await tester.enterText(newPassword, paulPassword);
    await tester.tap(find.text('Changer le mot de passe'));
    await tester.pumpAndSettle();
    expect(server.passwords.last, paulPassword);
    expect(find.text('carte de Awa Ngono'), findsOneWidget);
  });

  // The server limits the e-mail routes (review of 6 December 2026): 20 per phone in 15 minutes and 60 a day, 120 per
  // network in 15 minutes and 1 200 a day, with Retry-After on its 429. Each of the three screens says the wait.
  testWidgets('se connecter refusé pour trop d’essais : l’attente donnée par le serveur est dite, puis le compte s’ouvre',
      (tester) async {
    final server = await _open(tester, gateway: SignUpGateway()..name = 'Awa Ngono');
    await tester.tap(find.text('J’ai déjà un compte'));
    await tester.pumpAndSettle();
    await tester.enterText(_email, paulEmail);
    await tester.enterText(_password, paulPassword);
    server
      ..signInFailure = LoginFailure.limited
      ..failureWait = const Duration(seconds: 570);
    await tester.tap(find.widgetWithText(FilledButton, 'Se connecter'));
    await tester.pumpAndSettle();
    expect(find.text('Trop de demandes. Réessaie dans 10 minutes.'), findsOneWidget);
    expect(find.text('carte de Awa Ngono'), findsNothing);
    // The daily limit: a wait beyond an hour is said in hours, never shorter than the server's.
    server.failureWait = const Duration(hours: 5, minutes: 10);
    await tester.tap(find.widgetWithText(FilledButton, 'Se connecter'));
    await tester.pumpAndSettle();
    expect(find.text('Trop de demandes. Réessaie dans 6 heures.'), findsOneWidget);
    server
      ..signInFailure = null
      ..failureWait = null;
    await tester.tap(find.widgetWithText(FilledButton, 'Se connecter'));
    await tester.pumpAndSettle();
    expect(find.text('carte de Awa Ngono'), findsOneWidget);
  });

  testWidgets('code d’inscription refusé pour trop d’essais : l’attente est dite sous le code, qui reste saisi', (tester) async {
    final server = SignUpGateway()..name = 'Paul Etoa';
    final flow = LoginFlow(server, MemoryStore());
    addTearDown(flow.dispose);
    await flow.initialize();
    await flow.startSignUp(paulEmail, paulPassword);
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: WelcomePage(flow: flow,
        home: (context, f) => Scaffold(body: Text('carte de ${f.profile!.displayName}')))));
    await tester.pumpAndSettle();
    expect(find.text('Entre le code envoyé à $paulEmail'), findsOneWidget);
    server
      ..codeFailure = LoginFailure.limited
      ..failureWait = const Duration(minutes: 12);
    await tester.enterText(_code, '135790');
    await tester.pumpAndSettle();
    expect(server.codes, ['135790']);
    expect(find.text('Trop de demandes. Réessaie dans 12 minutes.'), findsOneWidget);
    expect(tester.widget<TextField>(_code).controller!.text, '135790', reason: 'only a wrong code is erased');
    expect(find.text('carte de Paul Etoa'), findsNothing);
  });

  testWidgets('nouveau mot de passe refusé pour trop d’essais : l’attente est dite sous le code, sinon les mots habituels',
      (tester) async {
    final server = await _open(tester, gateway: SignUpGateway()..name = 'Awa Ngono');
    await tester.tap(find.text('J’ai déjà un compte'));
    await tester.pumpAndSettle();
    await tester.enterText(_email, paulEmail);
    await tester.tap(find.text('Mot de passe oublié\u00a0?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recevoir un code'));
    await tester.pumpAndSettle();
    await tester.enterText(_code, '135790');
    await tester.enterText(find.byKey(const ValueKey('Nouveau mot de passe')), paulPassword);
    server
      ..codeFailure = LoginFailure.limited
      ..failureWait = const Duration(seconds: 60);
    await tester.tap(find.text('Changer le mot de passe'));
    await tester.pumpAndSettle();
    expect(find.text('Trop de demandes. Réessaie dans une minute.'), findsOneWidget);
    expect(tester.widget<TextField>(_code).controller!.text, '135790', reason: 'only a wrong code is erased');
    // A 429 without Retry-After keeps the screen's usual words.
    server.failureWait = null;
    await tester.tap(find.text('Changer le mot de passe'));
    await tester.pumpAndSettle();
    expect(find.text('Trop d’essais. Réessaie dans 15 minutes.'), findsOneWidget);
    server.codeFailure = null;
    await tester.tap(find.text('Changer le mot de passe'));
    await tester.pumpAndSettle();
    expect(find.text('carte de Awa Ngono'), findsOneWidget);
  });

  // Fondateur, 26 décembre 2026 : « permet à celui qui le rempli de voir son mot de passe tout le long et spécifie le
  // nombre de caractère maximum aussi ».
  testWidgets('le mot de passe se voit pendant toute la saisie, l’œil le cache', (tester) async {
    await _open(tester);
    await tester.tap(find.text('J’ai déjà un compte'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_password).obscureText, isFalse);
    expect(find.text('128 caractères au maximum'), findsOneWidget);
    await tester.enterText(_password, 'Marche-du-matin7');
    await tester.pump();
    expect(find.text('Majuscule\u00a0: 1er caractère'), findsOneWidget);
    expect(find.text('16/128'), findsOneWidget);
    await tester.tap(find.byTooltip('Masquer le mot de passe'));
    await tester.pump();
    expect(tester.widget<TextField>(_password).obscureText, isTrue);
    expect(find.textContaining('Majuscule'), findsNothing, reason: 'hidden, nothing about it is said either');
    expect(find.text('16/128'), findsOneWidget);
    await tester.tap(find.byTooltip('Afficher le mot de passe'));
    await tester.pump();
    expect(tester.widget<TextField>(_password).obscureText, isFalse);
    // The keyboard keeps every character as typed, and learns nothing.
    final field = tester.widget<TextField>(_password);
    expect((field.autocorrect, field.enableSuggestions, field.enableIMEPersonalizedLearning), (false, false, false));
    expect((field.smartDashesType, field.smartQuotesType), (SmartDashesType.disabled, SmartQuotesType.disabled));
    expect(tester.widget<TextField>(_password).autofillHints, [AutofillHints.password]);
    expect(tester.widget<TextField>(_email).keyboardType, TextInputType.emailAddress);
  });

  testWidgets('les deux écrans se rejoignent et le retour ramène à l’accueil', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Créer un compte'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_password).autofillHints, [AutofillHints.newPassword]);
    await tester.ensureVisible(find.text('Déjà un compte\u00a0? Se connecter')); // a low window scrolls to it
    await tester.tap(find.text('Déjà un compte\u00a0? Se connecter'));
    await tester.pumpAndSettle();
    expect(find.text('Connecte-toi'), findsOneWidget);
    await tester.tap(find.text('Pas encore de compte\u00a0? Créer un compte'));
    await tester.pumpAndSettle();
    expect(find.text('Crée ton compte'), findsOneWidget);
    await tester.tap(find.byTooltip('Retour'));
    await tester.pumpAndSettle();
    expect(find.text('Bienvenue sur Ouimoon'), findsOneWidget);
  });

  testWidgets('changer son nom ne fait pas quitter les écrans principaux', (tester) async {
    final store = MemoryStore(), server = SignUpGateway()..name = 'Awa Ngono';
    final flow = LoginFlow(server, store);
    addTearDown(flow.dispose);
    await flow.initialize();
    await flow.signInWithEmail(paulEmail, paulPassword);
    await flow.checkAccount();
    var built = 0;
    await tester.pumpWidget(MaterialApp(home: WelcomePage(flow: flow, home: (context, f) {
      return _Counted(onCreate: () => built++, name: f.profile?.displayName ?? '');
    })));
    await tester.pumpAndSettle();
    expect(built, 1);
    await flow.saveDisplayName('Awa Ngono Mbida');
    await tester.pumpAndSettle();
    expect(server.name, 'Awa Ngono Mbida');
    expect(built, 1, reason: 'the same screens stay: the tab in use is kept');
  });

  testWidgets('trois thèmes : sombre par défaut (fondateur, 10 décembre), clair noir et blanc, Cameroun', (tester) async {
    expect(wakaThemeChoice.value, WakaThemeChoice.dark);
    final light = buildWakaTheme();
    expect(light.colorScheme.primary, const Color(0xFF000000));
    expect(light.colorScheme.surface, const Color(0xFFFFFFFF));
    expect(buildWakaTheme(WakaThemeChoice.dark).brightness, Brightness.dark);
    final cameroon = buildWakaTheme(WakaThemeChoice.cameroon);
    expect([cameroon.colorScheme.primary, cameroon.colorScheme.secondary, cameroon.colorScheme.error],
        [cameroonGreen, cameroonYellow, cameroonRed]);

    final flow = LoginFlow(SignUpGateway(), MemoryStore());
    addTearDown(flow.dispose);
    await tester.pumpWidget(WakaApp(flow: flow));
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(find.text('Bienvenue sur Ouimoon'))).brightness, Brightness.dark);
    wakaThemeChoice.value = WakaThemeChoice.light;
    addTearDown(() => wakaThemeChoice.value = WakaThemeChoice.dark);
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(find.text('Bienvenue sur Ouimoon'))).colorScheme.primary, const Color(0xFF000000));
  });

  testWidgets('petit écran et texte agrandi : le premier écran reste utilisable et accessible', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final semantics = tester.ensureSemantics();
    try {
      await _open(tester);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('J’ai déjà un compte'));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await tester.tap(find.text('Créer un compte'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Créer mon compte'));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await tester.tap(find.text('Déjà un compte\u00a0? Se connecter'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Mot de passe oublié\u00a0?'));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    } finally {
      semantics.dispose();
    }
  });
}

class _Counted extends StatefulWidget {
  const _Counted({required this.onCreate, required this.name});
  final VoidCallback onCreate;
  final String name;
  @override
  State<_Counted> createState() => _CountedState();
}

class _CountedState extends State<_Counted> {
  @override
  void initState() {
    super.initState();
    widget.onCreate();
  }

  @override
  Widget build(BuildContext context) => Scaffold(body: Text(widget.name));
}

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
    expect(find.text('ouim'), findsOneWidget);
    expect(find.text('n'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    final loop = find.byType(WakaInfinityMark);
    final initial = tester.getRect(loop);

    await tester.pump(const Duration(milliseconds: 1180));
    final zoomed = tester.getRect(loop);
    expect(flow.ready, isTrue);
    expect(zoomed.width, greaterThan(initial.width * 1.5));
    expect(zoomed.center.dx, closeTo(160, 1));
    expect(zoomed.center.dy, closeTo(320, 1));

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

  testWidgets('Créer un compte : adresse, mot de passe, code validé au 6e chiffre, nom complet, puis la carte', (tester) async {
    final server = await _open(tester);
    expect(find.byType(WakaLogo), findsOneWidget);
    expect(find.text('Bienvenue sur Ouimoon'), findsOneWidget);
    expect(find.byType(TextField), findsNothing, reason: 'the welcome asks for a choice first');
    await tester.tap(find.text('Créer un compte'));
    await tester.pumpAndSettle();
    expect(find.text('Crée ton compte'), findsOneWidget);
    expect(find.text('10 caractères minimum'), findsOneWidget);
    expect(find.text('Déjà un compte ? Se connecter'), findsOneWidget);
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
    expect(server.requests, ['signup:$paulEmail']);
    expect(find.text('Entre le code envoyé à $paulEmail'), findsOneWidget);
    expect(find.text('Renvoyer le code dans 60 s'), findsOneWidget);
    await tester.enterText(_code, '48213');
    await tester.pumpAndSettle();
    expect(server.codes, isEmpty, reason: 'nothing sent before the sixth digit');
    await tester.enterText(_code, '482130');
    await tester.pumpAndSettle();
    expect(server.codes, ['482130'], reason: 'no button: the sixth digit sends it');

    expect(find.text('Ton nom complet'), findsOneWidget);
    expect(find.text('Dernière étape : ton chauffeur verra ce nom.'), findsOneWidget);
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

  testWidgets('le code : renvoi après 60 secondes avec le même mot de passe, code faux effacé, retour à l’adresse',
      (tester) async {
    final server = await _open(tester);
    await tester.tap(find.text('Créer un compte'));
    await tester.pumpAndSettle();
    await tester.enterText(_email, paulEmail);
    await tester.enterText(_password, paulPassword);
    await tester.tap(find.text('Créer mon compte'));
    await tester.pumpAndSettle();
    final waiting = find.widgetWithText(TextButton, 'Renvoyer le code dans 60 s');
    expect(tester.widget<TextButton>(waiting).onPressed, isNull);
    await tester.pump(const Duration(seconds: 30));
    expect(find.text('Renvoyer le code dans 30 s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 31));
    await tester.tap(find.text('Renvoyer le code'));
    await tester.pumpAndSettle();
    expect(server.requests, ['signup:$paulEmail', 'signup:$paulEmail']);
    expect(server.passwords, [paulPassword, paulPassword]);

    server.codeFailure = LoginFailure.denied;
    await tester.enterText(_code, '111111');
    await tester.pumpAndSettle();
    expect(find.text('Code incorrect ou expiré.'), findsOneWidget);
    expect(tester.widget<TextField>(_code).controller!.text, isEmpty);

    await tester.tap(find.byTooltip('Retour'));
    await tester.pumpAndSettle();
    expect(find.text('Crée ton compte'), findsOneWidget);
    expect(tester.widget<TextField>(_email).controller!.text, paulEmail, reason: 'the address stays, to correct it');
  });

  testWidgets('une adresse déjà inscrite, un mot de passe refusé ou un e-mail fermé sont dits clairement', (tester) async {
    final server = await _open(tester);
    await tester.tap(find.text('Créer un compte'));
    await tester.pumpAndSettle();
    await tester.enterText(_email, paulEmail);
    await tester.enterText(_password, paulPassword);
    server.signUpFailure = LoginFailure.emailUnavailable;
    await tester.tap(find.text('Créer mon compte'));
    await tester.pumpAndSettle();
    expect(find.text('L’envoi des e-mails n’est pas encore ouvert. Utilise Google pour l’instant.'), findsOneWidget);
    server.signUpFailure = LoginFailure.passwordRefused;
    await tester.tap(find.text('Créer mon compte'));
    await tester.pumpAndSettle();
    expect(find.text(passwordRule), findsOneWidget);
    server.signUpFailure = null;
    await tester.tap(find.text('Créer mon compte'));
    await tester.pumpAndSettle();
    server.codeFailure = LoginFailure.conflict;
    await tester.enterText(_code, '135790');
    await tester.pumpAndSettle();
    expect(find.text('Cette adresse a déjà un compte. Connecte-toi.'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Se connecter'));
    await tester.pumpAndSettle();
    expect(find.text('Connecte-toi'), findsOneWidget);
    expect(tester.widget<TextField>(_email).controller!.text, paulEmail);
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
    expect(find.text('Mot de passe oublié ?'), findsOneWidget);
    expect(find.text('Pas encore de compte ? Créer un compte'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Se connecter'));
    await tester.pumpAndSettle();
    expect(find.text('Saisis ton mot de passe.'), findsOneWidget);
    expect(server.requests, isEmpty);
    server.signInFailure = LoginFailure.denied;
    await tester.enterText(_email, paulEmail);
    await tester.enterText(_password, 'pas-le-bon-2026');
    await tester.tap(find.widgetWithText(FilledButton, 'Se connecter'));
    await tester.pumpAndSettle();
    expect(find.text('Adresse ou mot de passe incorrect.'), findsOneWidget);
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
    await tester.tap(find.text('Mot de passe oublié ?'));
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

  testWidgets('l’œil affiche puis masque le mot de passe', (tester) async {
    await _open(tester);
    await tester.tap(find.text('J’ai déjà un compte'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_password).obscureText, isTrue);
    await tester.tap(find.byTooltip('Afficher le mot de passe'));
    await tester.pump();
    expect(tester.widget<TextField>(_password).obscureText, isFalse);
    await tester.tap(find.byTooltip('Masquer le mot de passe'));
    await tester.pump();
    expect(tester.widget<TextField>(_password).obscureText, isTrue);
    expect(tester.widget<TextField>(_password).autofillHints, [AutofillHints.password]);
    expect(tester.widget<TextField>(_email).keyboardType, TextInputType.emailAddress);
  });

  testWidgets('les deux écrans se rejoignent et le retour ramène à l’accueil', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Créer un compte'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_password).autofillHints, [AutofillHints.newPassword]);
    await tester.tap(find.text('Déjà un compte ? Se connecter'));
    await tester.pumpAndSettle();
    expect(find.text('Connecte-toi'), findsOneWidget);
    await tester.tap(find.text('Pas encore de compte ? Créer un compte'));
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

  testWidgets('trois thèmes : clair noir et blanc par défaut, sombre, Cameroun', (tester) async {
    expect(wakaThemeChoice.value, WakaThemeChoice.light);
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
    expect(Theme.of(tester.element(find.text('Bienvenue sur Ouimoon'))).colorScheme.primary, const Color(0xFF000000));
    wakaThemeChoice.value = WakaThemeChoice.dark;
    addTearDown(() => wakaThemeChoice.value = WakaThemeChoice.light);
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(find.text('Bienvenue sur Ouimoon'))).brightness, Brightness.dark);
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
      await tester.tap(find.text('Déjà un compte ? Se connecter'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Mot de passe oublié ?'));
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

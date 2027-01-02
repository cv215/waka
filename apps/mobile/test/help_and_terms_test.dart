import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_build.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/help/presentation/help_page.dart';
import 'package:waka_mobile/features/help/presentation/legal_links.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/presentation/welcome_page.dart';

import 'login_flow_test.dart' show MemoryStore;
import 'navigation_test.dart' show SignUpGateway;

void main() {
  late AppVariant before;
  setUp(() => before = appVariant);
  tearDown(() { appVariant = before; appLanguage.value = AppLanguage.fr; });

  Future<List<Uri>> show(WidgetTester tester, {Size size = const Size(360, 740), bool opens = true, double scale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final opened = <Uri>[];
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: HelpPage(open: (link) async { opened.add(link); return opens; })));
    await tester.pumpAndSettle();
    return opened;
  }

  test('les conditions sont une vraie page du site, reliée à la confidentialité, sans promesse d’un avocat', () {
    final page = File('web/conditions.html').readAsStringSync();
    for (final word in ['18 ans', 'espèces', '12 heures', '15 %', '30 %', 'assistance@ouimoon.com', 'confidentialite.html', 'supprimer-mon-compte.html']) {
      expect(page, contains(word), reason: word);
    }
    expect(page.contains('—'), isFalse);
    final privacy = File('web/confidentialite.html').readAsStringSync();
    // K88: « Mes offres sur mesure » says what it looks at, that it waits for an agreement, and how to stop.
    for (final word in ['conditions.html', '« Mes offres sur mesure »', 'seulement si vous l\'activez', 'Vous arrêtez quand vous voulez']) {
      expect(privacy, contains(word), reason: word);
    }
    // K109: the link between the two accounts and the answer kept are said, and what the sponsor never sees.
    for (final word in ['<strong>Le parrainage</strong>', 'le lien entre vos deux comptes', 'jamais votre nom ni vos trajets']) {
      expect(privacy, contains(word), reason: word);
    }
    // The Play Store compares this page with the data declared: the ride's messages and photos (RideChatService.KEPT).
    for (final word in ['Les messages et les photos entre le client et le chauffeur', 'effacés après 90 jours']) {
      expect(privacy, contains(word), reason: word);
    }
    expect(privacy.contains('—'), isFalse);
  });

  test('la page des vidéos : une vidéo par fonction, rien de téléchargé avant la lecture', () {
    final page = File('web/comment-ca-marche.html').readAsStringSync();
    final videos = RegExp(r'<video [^>]*>').allMatches(page).map((m) => m[0]!).toList();
    // Founder, 31 December 2026: one video per feature, the clients' and the drivers'.
    expect(videos, hasLength(29));
    for (final video in videos) {
      for (final word in ['controls', 'playsinline', 'preload="none"', 'poster="videos/', 'aria-label="']) {
        expect(video, contains(word), reason: word);
      }
    }
    final names = RegExp(r'<source src="videos/([a-z0-9-]+)\.mp4" type="video/mp4">').allMatches(page).map((m) => m[1]!).toList();
    expect(names.toSet(), hasLength(videos.length));
    for (final name in names) {
      expect(page, contains('<details id="$name">'));
      // The pictures too wait until they are about to be seen.
      expect(page, contains('<img src="videos/$name.webp" alt="" width="360" height="640" loading="lazy" decoding="async">'));
    }
    for (final part in ['clients', 'chauffeurs']) {
      expect(page, contains('<a href="#$part">'));
      expect(page, contains('<section id="$part">'));
    }
    expect(page, contains('avant la première course ou le premier voyage'));
    // One small file of the site, nothing inside the page: it works under the strictest rules, and without the file too.
    expect(RegExp(r'<script[^>]*>').allMatches(page).map((m) => m[0]), ['<script src="comment-ca-marche.js" defer>']);
    for (final word in ['http://', '—', '__', 'onclick', 'onplay']) {
      expect(page.contains(word), isFalse, reason: word);
    }
    // Two voices never speak together, and a closed video is silent.
    final script = File('web/comment-ca-marche.js').readAsStringSync();
    expect(script, contains("addEventListener('play'"));
    expect(script, contains("addEventListener('toggle'"));
  });

  testWidgets('Aide : les vidéos en tête, ouvertes sur le site', (tester) async {
    final opened = <Uri>[];
    openLegalLink = (link) async { opened.add(link); return true; };
    addTearDown(resetLegalLink);
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: const HelpPage()));
    await tester.tap(find.text('Comment ça marche, en vidéo'));
    await tester.pumpAndSettle();
    expect(opened.single.toString(), 'https://ouimoon.com/comment-ca-marche.html');
    expect(find.text('Où mettre le code de mon parrain\u00a0?', skipOffstage: false), findsOneWidget);
  });

  test('les pages du site s’ouvrent en https sur l’adresse du serveur, ou sur ouimoon.com', () {
    expect(legalPage(LegalPage.terms).toString(), 'https://ouimoon.com/conditions.html');
    expect(legalPage(LegalPage.privacy, base: Uri.parse('https://demo.ouimoon.com')).toString(), 'https://demo.ouimoon.com/confidentialite.html');
  });

  testWidgets('créer un compte : l’âge, les conditions et la confidentialité avant le bouton, chacune s’ouvre', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <Uri>[];
    openLegalLink = (link) async { opened.add(link); return true; };
    addTearDown(resetLegalLink);
    final flow = LoginFlow(SignUpGateway(), MemoryStore());
    addTearDown(flow.dispose);
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: WelcomePage(flow: flow)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Créer un compte'));
    await tester.pumpAndSettle();
    expect(find.textContaining('18 ans ou plus'), findsOneWidget);
    await tester.tapOnText(find.textRange.ofSubstring('conditions d’utilisation'));
    await tester.tapOnText(find.textRange.ofSubstring('règles de confidentialité'));
    await tester.pumpAndSettle();
    expect(opened.map((l) => l.path), ['/conditions.html', '/confidentialite.html']);
    expect(tester.takeException(), isNull);
    // Read before the button that accepts it.
    expect(tester.getTopLeft(find.textContaining('18 ans ou plus')).dy, lessThan(tester.getTopLeft(find.text('Créer mon compte')).dy));
  });

  for (final size in const [Size(360, 640), Size(360, 740), Size(390, 844)]) {
    testWidgets('créer un compte sur ${size.width.toInt()} x ${size.height.toInt()} : le bouton reste à l’écran, sans défiler', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final flow = LoginFlow(SignUpGateway(), MemoryStore());
      addTearDown(flow.dispose);
      await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: WelcomePage(flow: flow)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Créer un compte'));
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(find.text('Créer mon compte')).dy, lessThan(size.height));
    });
  }

  testWidgets('Aide : les réponses s’ouvrent, l’assistance s’écrit avec la version de l’application', (tester) async {
    appVariant = AppVariant.client;
    final opened = await show(tester);
    expect(find.text('Aide'), findsOneWidget);
    expect(find.text('Mon paiement n’est pas passé'), findsOneWidget);
    expect(find.textContaining('Payer autrement'), findsNothing);
    await tester.tap(find.text('Mon paiement n’est pas passé'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Payer autrement'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Écrire à l’assistance'), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Écrire à l’assistance'));
    await tester.pumpAndSettle();
    expect((opened.single.scheme, opened.single.path), ('mailto', 'assistance@ouimoon.com'));
    expect(Uri.decodeComponent(opened.single.query), contains('Ouimoon, version $appBuild'));
    expect(Uri.decodeComponent(opened.single.query), isNot(contains('+')), reason: 'spaces stay spaces in every mail app');
  });

  testWidgets('le chauffeur a ses propres réponses', (tester) async {
    appVariant = AppVariant.driver;
    await show(tester);
    expect(find.text('Je ne reçois pas de courses'), findsOneWidget);
    expect(find.text('Mon paiement n’est pas passé'), findsNothing);
  });

  testWidgets('sans application d’e-mail, l’adresse est écrite et se copie', (tester) async {
    await show(tester, opens: false);
    await tester.scrollUntilVisible(find.text('Écrire à l’assistance'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Écrire à l’assistance'));
    await tester.pumpAndSettle();
    expect(find.textContaining('assistance@ouimoon.com'), findsWidgets);
    expect(find.text('Copier l’adresse'), findsOneWidget);
  });

  testWidgets('petit écran, texte agrandi, anglais : rien ne déborde', (tester) async {
    appLanguage.value = AppLanguage.en;
    await show(tester, size: const Size(280, 653), scale: 1.6);
    expect(find.text('Help'), findsOneWidget);
    for (final tile in tester.widgetList<ExpansionTile>(find.byType(ExpansionTile)).toList()) {
      expect(tile.title, isNotNull);
    }
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

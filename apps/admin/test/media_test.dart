import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_api.dart' show ApiProblem;
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/media_files.dart';
import 'package:waka_admin/src/media_page.dart';
import 'package:waka_admin/src/models.dart';

import 'governance_test.dart' as g;

/// A real 1 x 1 PNG, and the first bytes of a PDF.
final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=');
final pdf = Uint8List.fromList(utf8.encode('%PDF-1.7\n1 0 obj << /Type /Catalog >> endobj\n%%EOF\n'));

Map<String, Object?> media({String? id, required String name, String type = 'image/png', int size = 1258291, int? width = 1080,
    int? height = 1350, String by = 'Laure Mbarga', bool mine = false}) => {
  'id': id ?? g.id(), 'name': name, 'contentType': type, 'sizeBytes': size,
  'width': type == 'application/pdf' ? null : width, 'height': type == 'application/pdf' ? null : height,
  'uploadedBy': by, 'uploadedAt': '2026-12-05T09:00:00Z', 'mine': mine,
};

http.Response bytes(Uint8List body, String type) =>
    http.Response.bytes(body, 200, headers: {'content-type': type, 'cache-control': 'private, no-store'});
http.Response noContent() => http.Response('', 204, headers: {'cache-control': 'no-store'});

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

Future<void> open(WidgetTester tester, AgentSession s, {MediaPicker? picker, MediaSaver? saver}) async {
  tester.view.physicalSize = const Size(360, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(),
      home: Scaffold(body: MediaPage(session: s, picker: picker, saver: saver))));
  await settle(tester);
}

void main() {
  test('médiathèque : lecture stricte, et le type lu dans les premiers octets', () {
    final image = MediaItem.parse(media(name: 'Affiche lancement Yaoundé'));
    expect(image.width, 1080);
    expect(MediaItem.parse(media(name: 'Programme formation chauffeurs', type: 'application/pdf')).isImage, isFalse);
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('un SVG', media(name: 'Logo', type: 'image/svg+xml')),
      ('un PDF avec des dimensions', {...media(name: 'Programme', type: 'application/pdf'), 'width': 800}),
      ('une image sans dimensions', media(name: 'Logo', width: null)),
      ('une image de plus de 8000 pixels', media(name: 'Logo', width: 9000)),
      ('un nom de plus de 80 caractères', media(name: 'A' * 81)),
      ('un nom qui inverse le sens de lecture', media(name: 'Affiche${String.fromCharCode(0x202E)}gnp.exe')),
      ('plus de 10 Mo', media(name: 'Logo', size: 10 * 1024 * 1024 + 1)),
      ('un chemin de stockage en plus', {...media(name: 'Logo'), 'storagePath': '/srv/media/logo.png'}),
      ('« mine » qui n’est pas un booléen', {...media(name: 'Logo'), 'mine': 'oui'}),
    ]) {
      expect(() => MediaItem.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
    expect(() => MediaItem.parseList(List.filled(501, media(name: 'Logo'))), throwsA(isA<ResponseShapeError>()));
    expect(mediaTypeOf(png), 'image/png');
    expect(mediaTypeOf(const [0xFF, 0xD8, 0xFF, 0xE0]), 'image/jpeg');
    expect(mediaTypeOf(pdf), 'application/pdf');
    expect(mediaTypeOf(utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"></svg>')), isNull);
    expect(mediaTypeOf(utf8.encode('<html><body>Affiche</body></html>')), isNull);
    expect(downloadName(MediaItem.parse(media(name: 'Plan : étape 1/2', type: 'application/pdf'))), 'Plan étape 1 2.pdf');
    expect(downloadName(image), 'Affiche lancement Yaoundé.png');
    expect(suggestedMediaName('affiche_lancement_yaounde.png'), 'affiche lancement yaounde');
    expect(sizeLabel(1258291), '1,2 Mo');
  });

  test('image trop grande (422 IMAGE_TOO_BIG) : la limite dite en français, jamais le code brut', () {
    const expected = 'Image trop grande : 8\u202f000 pixels de côté et 17,5 millions de pixels au plus (un A3 à 300 dpi). Réduis-la puis réessaie.';
    expect(mediaMessage(const ApiProblem(422, 'IMAGE_TOO_BIG'), upload: true), expected);
    expect(mediaMessage(const ApiProblem(422, 'IMAGE_TOO_BIG')), expected);
    expect(mediaMessage(const ApiProblem(422, 'IMAGE_TOO_BIG')), isNot(contains('IMAGE_TOO_BIG')));
  });

  testWidgets('médiathèque : vignette pour l’image, icône pour le PDF, le PDF téléchargé, jamais affiché', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['MEDIA'])))!;
    final poster = media(name: 'Affiche lancement Yaoundé');
    final guide = media(name: 'Programme formation chauffeurs', type: 'application/pdf', size: 482000, by: 'Aïcha Bello', mine: true);
    server.on('GET /api/v1/admin/media', (_) => g.json(200, [poster, guide]));
    server.on('GET /api/v1/admin/media/${poster['id']}/content', (_) => bytes(png, 'image/png'));
    server.on('GET /api/v1/admin/media/${guide['id']}/content', (_) => bytes(pdf, 'application/pdf'));
    final saved = <(String, Uint8List)>[];
    await open(tester, s, saver: (name, data) => saved.add((name, data)));

    expect(find.text('Affiche lancement Yaoundé'), findsOneWidget);
    expect(find.text('Programme formation chauffeurs'), findsOneWidget);
    expect(find.text('PDF'), findsOneWidget, reason: 'le PDF a une icône, pas un aperçu');
    expect(find.text('5 déc. · Toi'), findsOneWidget);
    expect(find.text('5 déc. · Laure Mbarga'), findsOneWidget);
    List<String> contents() => [for (final r in server.requests) if (r.url.path.endsWith('/content')) r.url.path];
    expect(contents(), ['/api/v1/admin/media/${poster['id']}/content'], reason: 'seule l’image est lue pour sa vignette');
    expect(find.byTooltip('Supprimer'), findsOneWidget, reason: 'un membre ne supprime que ses propres fichiers');

    await tester.tap(find.byTooltip('Télécharger').last);
    await settle(tester);
    expect(contents().last, '/api/v1/admin/media/${guide['id']}/content');
    expect(saved.single.$1, 'Programme formation chauffeurs.pdf');
    expect(saved.single.$2, pdf);
    expect(find.text('Téléchargement lancé : Programme formation chauffeurs.pdf'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
  });

  testWidgets('PDF (fondateur, 6 décembre) : le rappel d’ouvrir un PDF téléchargé dans le navigateur, près des téléchargements',
      (tester) async {
    const reminder = 'Ouvre les PDF téléchargés dans ton navigateur (Chrome, Safari…), pas dans Acrobat ou un autre lecteur.';
    final (server, s, _) = (await tester.runAsync(() => g.ready(['MEDIA'])))!;
    final poster = media(name: 'Affiche lancement Yaoundé');
    final guide = media(name: 'Programme formation chauffeurs', type: 'application/pdf', size: 482000, by: 'Christian Ndzana');
    server.on('GET /api/v1/admin/media', (_) => g.json(200, [poster]));
    server.on('GET /api/v1/admin/media', (_) => g.json(200, [poster, guide]));
    server.on('GET /api/v1/admin/media/${poster['id']}/content', (_) => bytes(png, 'image/png'));
    await open(tester, s);
    expect(find.text(reminder), findsNothing, reason: 'des images seulement : pas de PDF à ouvrir');

    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text(reminder), findsOneWidget, reason: 'un PDF dans la liste : le rappel est juste au-dessus');
    expect(tester.getTopLeft(find.text(reminder)).dy, lessThan(tester.getTopLeft(find.byTooltip('Télécharger').first).dy));
    expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
  });

  testWidgets('envoi : multipart avec le nom et une clé d’idempotence, la même clé après une réponse perdue', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['MEDIA'])))!;
    final created = media(name: 'Affiche lancement Yaoundé', size: png.length, width: 1, height: 1, by: 'Christian Ndzana', mine: true);
    server.on('GET /api/v1/admin/media', (_) => g.json(200, []));
    server.on('POST /api/v1/admin/media', (_) => throw http.ClientException('connexion coupée'));
    server.on('POST /api/v1/admin/media', (_) => g.json(201, created));
    server.on('GET /api/v1/admin/media/${created['id']}/content', (_) => bytes(png, 'image/png'));
    await open(tester, s, picker: (max) async => PickedMedia('affiche_lancement_yaounde.png', png.length, png));
    expect(find.text('Aucun fichier pour l’instant'), findsOneWidget);

    await tester.tap(find.text('Ajouter un fichier'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Nom du fichier'), findsOneWidget);
    expect(find.text('affiche lancement yaounde'), findsOneWidget, reason: 'le nom du fichier, sans extension, comme point de départ');
    await tester.enterText(find.widgetWithText(TextField, 'Nom du fichier'), 'Affiche lancement Yaoundé');
    await tester.tap(find.text('Envoyer'));
    await settle(tester);
    expect(find.textContaining('Pas de réponse fiable du serveur'), findsOneWidget);

    await tester.tap(find.text('Réessayer l’envoi'));
    await settle(tester);
    final posts = server.requests.where((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/media').toList();
    expect(posts, hasLength(2));
    for (final post in posts) {
      expect(post.headers['content-type'], startsWith('multipart/form-data; boundary='));
      expect(post.headers['X-Waka-Admin-Session'], g.adminToken);
      final body = utf8.decode(post.bodyBytes, allowMalformed: true);
      expect(body, contains('form-data; name="name"\r\ncontent-type: text/plain; charset=utf-8'));
      expect(body, contains('\r\n\r\nAffiche lancement Yaoundé\r\n'));
      expect(body, contains('name="file"; filename="fichier.png"'));
      expect(body, isNot(contains('affiche_lancement_yaounde')), reason: 'le nom du fichier sur l’appareil ne part pas');
    }
    expect(uuidPattern.hasMatch(posts.first.headers['Idempotency-Key']!), isTrue);
    expect(posts.last.headers['Idempotency-Key'], posts.first.headers['Idempotency-Key'], reason: 'jamais deux fois le même fichier');
    expect(find.text('« Affiche lancement Yaoundé » est dans la médiathèque.'), findsOneWidget);
    expect(find.text('5 déc. · Toi'), findsOneWidget);
    expect(find.text('Réessayer l’envoi'), findsNothing);
  });

  testWidgets('envoi : chaque refus a son message en français, et un SVG ou un fichier trop lourd ne part même pas', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['MEDIA'])))!;
    server.on('GET /api/v1/admin/media', (_) => g.json(200, []));
    var next = PickedMedia('affiche.png', png.length, png);
    await open(tester, s, picker: (max) async => next);
    Future<void> send() async {
      await tester.tap(find.text('Ajouter un fichier'));
      await tester.pumpAndSettle();
      if (find.text('Envoyer').evaluate().isEmpty) return;
      await tester.enterText(find.widgetWithText(TextField, 'Nom du fichier'), 'Affiche marché Mokolo');
      await tester.tap(find.text('Envoyer'));
      await settle(tester);
    }
    for (final (answer, expected) in [
      (g.problem(415, 'UNSUPPORTED_MEDIA'), 'Format refusé : la médiathèque accepte seulement les images PNG ou JPEG et les PDF.'),
      (g.problem(413, 'MEDIA_TOO_LARGE'), 'Fichier trop lourd : 10 Mo au plus. Réduis l’image ou allège le PDF, puis réessaie.'),
      (http.Response('<html>Request Entity Too Large</html>', 413, headers: {'content-type': 'text/html'}),
          'Fichier trop lourd : 10 Mo au plus. Réduis l’image ou allège le PDF, puis réessaie.'),
      (g.problem(422, 'IMAGE_TOO_BIG'),
          'Image trop grande : 8\u202f000 pixels de côté et 17,5 millions de pixels au plus (un A3 à 300 dpi). Réduis-la puis réessaie.'),
      (g.problem(429, 'TOO_MANY_REQUESTS'), 'Tu as déjà envoyé 50 fichiers aujourd’hui : c’est la limite. Réessaie demain.'),
      (g.problem(507, 'MEDIA_LIBRARY_FULL'),
          'La médiathèque est pleine (2 Go). Supprime des fichiers qui ne servent plus, ou préviens le fondateur.'),
    ]) {
      server.routes['POST /api/v1/admin/media'] = [(_) => answer];
      await send();
      expect(find.text(expected), findsOneWidget, reason: '${answer.statusCode}');
      expect(find.text('Réessayer l’envoi'), findsNothing, reason: 'un refus net ne se renvoie pas tel quel');
    }
    final sent = server.requests.where((r) => r.method == 'POST').length;
    next = PickedMedia('logo.svg', 60, Uint8List.fromList(utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"></svg>')));
    await send();
    expect(find.text('Format refusé : la médiathèque accepte seulement les images PNG ou JPEG et les PDF.'), findsOneWidget);
    next = const PickedMedia('clip lancement.mp4', 52428800, null);
    await send();
    expect(find.text('Fichier trop lourd : 10 Mo au plus. Réduis l’image ou allège le PDF, puis réessaie.'), findsOneWidget);
    expect(server.requests.where((r) => r.method == 'POST').length, sent, reason: 'rien ne part sans être un PNG, un JPEG ou un PDF');
  });

  testWidgets('suppression : confirmation d’abord, bouton absent sur le fichier d’un autre pour un membre', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['MEDIA'])))!;
    final poster = media(name: 'Affiche lancement Yaoundé');
    final guide = media(name: 'Programme formation chauffeurs', type: 'application/pdf', mine: true);
    server.on('GET /api/v1/admin/media', (_) => g.json(200, [poster, guide]));
    server.on('GET /api/v1/admin/media/${poster['id']}/content', (_) => bytes(png, 'image/png'));
    server.on('DELETE /api/v1/admin/media/${guide['id']}', (_) => noContent());
    await open(tester, s);
    expect(find.byTooltip('Supprimer'), findsOneWidget);

    await tester.tap(find.byTooltip('Supprimer'));
    await tester.pumpAndSettle();
    expect(find.text('Supprimer ce fichier ?'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.method == 'DELETE'), isEmpty, reason: 'rien ne part sans confirmation');

    await tester.tap(find.byTooltip('Supprimer'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Supprimer'));
    await settle(tester);
    expect(server.requests.where((r) => r.method == 'DELETE').single.url.path, '/api/v1/admin/media/${guide['id']}');
    expect(find.text('« Programme formation chauffeurs » est supprimé.'), findsOneWidget);
    expect(find.text('Programme formation chauffeurs'), findsNothing);
    expect(find.text('Affiche lancement Yaoundé'), findsOneWidget);
  });

  testWidgets('suppression : un responsable voit le bouton partout, et un refus du serveur est expliqué', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['MEDIA', 'TEAM'])))!;
    expect(s.canDeleteAnyMedia, isTrue);
    final poster = media(name: 'Affiche lancement Yaoundé');
    final guide = media(name: 'Programme formation chauffeurs', type: 'application/pdf', mine: true);
    server.on('GET /api/v1/admin/media', (_) => g.json(200, [poster, guide]));
    server.on('GET /api/v1/admin/media/${poster['id']}/content', (_) => bytes(png, 'image/png'));
    server.on('DELETE /api/v1/admin/media/${poster['id']}', (_) => g.problem(403, 'POST_NOT_ALLOWED'));
    await open(tester, s);
    expect(find.byTooltip('Supprimer'), findsNWidgets(2));
    await tester.tap(find.byTooltip('Supprimer').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Supprimer'));
    await settle(tester);
    expect(find.text('Seuls la personne qui a envoyé ce fichier, le responsable du service, le suppléant et le fondateur peuvent le '
        'supprimer.'), findsOneWidget);
    expect(find.text('Affiche lancement Yaoundé'), findsOneWidget, reason: 'refusé : le fichier reste');
  });
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/identity_videos_page.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/pages.dart';
import 'package:waka_admin/src/statistics_page.dart';

import 'admin_test.dart' show detailJson, id, now;
import 'governance_test.dart' as g;

Map<String, Object?> item({bool driver = true, String? videoId, String? sentAt}) => {
  'videoId': videoId ?? id(), 'person': driver ? 'driver' : 'client', 'applicationId': driver ? id() : null,
  'sentAt': sentAt ?? now(), 'durationMs': 9000, 'byteSize': 4200000, 'width': 720, 'height': 1280,
};

Map<String, Object?> city(String code, String label, List<int> n) => {
  'city': code, 'label': label, 'active7': n[0], 'active30': n[1], 'active90': n[2], 'connected': n[3],
  'connectedDrivers': n[4], 'connectedClients': n[5],
};

Map<String, Object?> cities() => {
  'generatedAt': '2026-12-06T18:00:00.123456789Z',
  'cities': [
    city('YAOUNDE', 'Yaoundé', [2, 3, 3, 3, 1, 2]),
    city('DOUALA', 'Douala', [0, 0, 1, 0, 0, 0]),
    city('AUTRE', 'Autre ville', [1, 1, 1, 1, 0, 1]),
    city('INCONNUE', 'Ville non connue', [0, 0, 0, 4, 0, 4]),
  ],
  'total': city('TOUTES', 'Toutes les villes', [3, 4, 4, 8, 1, 7]),
};

/// The first bytes of an MP4: enough for the administration's check (the server checked the whole file).
final mp4 = Uint8List.fromList([0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D, ...List.filled(64, 7)]);
http.Response video(Uint8List bytes, {String type = 'video/mp4'}) =>
    http.Response.bytes(bytes, 200, headers: {'content-type': type, 'cache-control': 'no-store'});

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

void main() {
  test('lecture stricte : la vidéo d’un dossier, la file et les villes', () {
    final app = id();
    expect(Detail.parse(detailJson(app)).identityVideo, isNull, reason: 'an older answer without the field');
    expect(Detail.parse({...detailJson(app), 'identityVideo': null}).identityVideo, isNull);
    final refused = Detail.parse({...detailJson(app), 'identityVideo':
        {'videoId': id(), 'state': 'refused', 'reasonCode': 'CARD_UNREADABLE', 'contentAvailable': true}}).identityVideo!;
    expect(refused.accepted, isFalse);
    for (final bad in <Object?>[
      {'videoId': id(), 'state': 'refused', 'reasonCode': null, 'contentAvailable': true},
      {'videoId': id(), 'state': 'accepted', 'reasonCode': 'CARD_UNREADABLE', 'contentAvailable': true},
      {'videoId': id(), 'state': 'refused', 'reasonCode': 'ANYTHING_ELSE', 'contentAvailable': true},
      {'videoId': id(), 'state': 'verified', 'reasonCode': null, 'contentAvailable': true},
      {'videoId': id(), 'state': 'accepted', 'reasonCode': null, 'contentAvailable': true, 'accountId': id()},
    ]) {
      expect(() => Detail.parse({...detailJson(app), 'identityVideo': bad}), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }

    expect(IdentityVideoItem.parseList([item(), item(driver: false)]), hasLength(2));
    for (final bad in [
      [{...item(), 'applicationId': null}],
      [{...item(), 'email': 'paul.etoa@gmail.com'}],
      [{...item(), 'person': 'agent'}],
      [{...item(), 'byteSize': 20000000}],
      [item(videoId: '33333333-3333-4333-8333-333333333333'), item(videoId: '33333333-3333-4333-8333-333333333333')],
    ]) {
      expect(() => IdentityVideoItem.parseList(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }

    final view = ActiveByCity.parse(cities());
    expect(view.cities.map((c) => c.city), ['YAOUNDE', 'DOUALA', 'AUTRE', 'INCONNUE']);
    expect(view.total.connectedDrivers, 1);
    Map<String, Object?> changed(void Function(Map<String, Object?>) change) {
      final m = cities();
      change(m);
      return m;
    }
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('chauffeurs et clients ne font pas les connectés', changed((m) => (m['total'] as Map)['connectedClients'] = 6)),
      ('plus d’actifs en 7 jours qu’en 30', changed((m) => ((m['cities'] as List)[0] as Map)['active7'] = 9)),
      ('un nom de personne', changed((m) => ((m['cities'] as List)[0] as Map)['driverName'] = 'Christian Ndzana')),
      ('une ville en double', changed((m) => (m['cities'] as List).add(city('DOUALA', 'Douala', [0, 0, 0, 0, 0, 0])))),
      ('un code de ville libre', changed((m) => ((m['cities'] as List)[1] as Map)['city'] = 'Douala, Akwa')),
    ]) {
      expect(() => ActiveByCity.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
  });

  testWidgets('la vidéo n’est gardée que si c’est bien une vidéo ; une décision mal formée ne part pas', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final videoId = id();
    final route = 'GET /api/v1/admin/identity-videos/$videoId/content';
    for (final (reason, answer) in <(String, http.Response)>[
      ('une page à la place', video(Uint8List.fromList(utf8.encode('<html><script>alert(1)</script></html>')), type: 'video/mp4')),
      ('un type annoncé faux', video(mp4, type: 'text/html')),
      ('sans « no-store »', http.Response.bytes(mp4, 200, headers: {'content-type': 'video/mp4'})),
    ]) {
      server.routes[route] = [(_) => answer];
      await tester.runAsync(() => expectLater(s.api.identityVideoContent(s.client!, s.clientRef, s.admin!, videoId),
          throwsA(isA<ApiProblem>()), reason: reason));
    }
    server.routes[route] = [(_) => video(mp4)];
    final (bytes, type) = (await tester.runAsync(() => s.api.identityVideoContent(s.client!, s.clientRef, s.admin!, videoId)))!;
    expect((bytes.length, type), (mp4.length, 'video/mp4'));
    expect(server.requests.last.headers['X-Waka-Admin-Session'], g.adminToken);

    final before = server.requests.length;
    for (final (action, reason) in [('accept', 'CARD_UNREADABLE'), ('refuse', null), ('refuse', 'FREE_TEXT'), ('erase', null)]) {
      await tester.runAsync(() => expectLater(
          s.api.decideIdentityVideo(s.client!, s.clientRef, s.admin!, id(), videoId, action, reason),
          throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400))));
    }
    expect(server.requests.length, before, reason: 'nothing sent');
  });

  testWidgets('file : les chauffeurs d’abord ; regarder, refuser avec un motif, une réponse perdue reprise avec la même clé',
      (tester) async {
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final older = DateTime.now().toUtc().subtract(const Duration(hours: 5)).toIso8601String();
    final driverVideo = id();
    server.on('GET /api/v1/admin/identity-videos', (_) => g.json(200, [item(driver: false, sentAt: older), item(videoId: driverVideo)]));
    server.on('GET /api/v1/admin/identity-videos', (_) => g.json(200, [item(driver: false, sentAt: older)]));
    server.on('GET /api/v1/admin/identity-videos/$driverVideo/content', (_) => video(mp4));
    final decisions = '/api/v1/admin/identity-videos/$driverVideo/decisions';
    server.on('POST $decisions', (_) => g.problem(503, 'SERVICE_UNAVAILABLE'));
    server.on('POST $decisions', (_) => g.json(200, {'videoId': driverVideo, 'state': 'refused', 'reasonCode': 'CARD_UNREADABLE',
      'decidedAt': now(), 'eraseAfter': now(), 'idempotentReplay': false}));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: IdentityVideosPage(session: s)));
    await settle(tester);
    final rows = find.textContaining('· vidéo');
    expect(tester.widget<Text>(rows.first).data, 'Chauffeur · vidéo du dossier', reason: 'the driver first, even if more recent');
    expect(find.text('Client · vidéo facultative'), findsOneWidget);

    await tester.tap(find.text('Chauffeur · vidéo du dossier'));
    await settle(tester);
    expect(server.requests.where((r) => r.url.path.endsWith('/content')), isEmpty, reason: 'read only on request');
    await tester.tap(find.text('Regarder la vidéo (lecture tracée)'));
    await settle(tester);
    expect(find.textContaining('Vidéo chargée (video/mp4'), findsOneWidget);
    expect(find.text('Ouvrir le dossier chauffeur'), findsOneWidget);

    await tester.tap(find.text('Refuser'));
    await tester.pump();
    final save = find.widgetWithText(FilledButton, 'Enregistrer la décision');
    expect(tester.widget<FilledButton>(save).onPressed, isNull, reason: 'a refusal always says why');
    await tester.tap(find.text('Carte illisible'));
    await tester.pump();
    await tester.ensureVisible(save);
    await tester.tap(save);
    await settle(tester);
    expect(find.text('Service momentanément indisponible.'), findsOneWidget);
    await tester.tap(save);
    await settle(tester);
    final posts = server.requests.where((r) => r.method == 'POST' && r.url.path == decisions).toList();
    expect(posts, hasLength(2));
    expect(posts[0].headers['Idempotency-Key'], posts[1].headers['Idempotency-Key'], reason: 'same decision, same key');
    expect(jsonDecode(posts[1].body), {'action': 'refuse', 'reasonCode': 'CARD_UNREADABLE'});
    expect(find.text('Chauffeur · vidéo du dossier'), findsNothing, reason: 'back on the list, read again');
    expect(tester.takeException(), isNull);
  });

  testWidgets('une vidéo déjà décidée le dit, sans « action refusée »', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final it = IdentityVideoItem.parseList([item(driver: false)]).single;
    server.on('POST /api/v1/admin/identity-videos/${it.videoId}/decisions', (_) => g.problem(409, 'ALREADY_DECIDED'));
    server.on('GET /api/v1/admin/identity-videos/${it.videoId}/content', (_) => g.problem(503, 'SERVICE_UNAVAILABLE'));
    server.on('GET /api/v1/admin/identity-videos/${it.videoId}/content', (_) => video(mp4));
    await tester.pumpWidget(MaterialApp(home: IdentityVideoReviewPage(session: s, item: it)));
    // Never decided unseen (review of 28 December 2026).
    final save = find.widgetWithText(FilledButton, 'Enregistrer la décision');
    bool open() => tester.widget<FilledButton>(save).onPressed != null;
    expect(open(), isFalse, reason: 'not watched yet');
    expect(find.text('Regarde d’abord la vidéo pour pouvoir décider.'), findsOneWidget);
    await tester.tap(find.text('Regarder la vidéo (lecture tracée)'));
    await settle(tester);
    expect(open(), isFalse, reason: 'a video that could not be shown is never accepted');
    await tester.tap(find.text('Refuser'));
    await tester.pump();
    expect(find.text('Choisis un motif : la personne le lit.'), findsOneWidget);
    await tester.tap(find.text('Vidéo inutilisable'));
    await tester.pump();
    expect(open(), isTrue, reason: 'but it may be refused');
    await tester.tap(find.text('Accepter'));
    await tester.pump();
    await tester.tap(find.text('Regarder la vidéo (lecture tracée)'));
    await settle(tester);
    expect(open(), isTrue);
    await tester.tap(save);
    await settle(tester);
    expect(find.textContaining('a déjà reçu une décision'), findsOneWidget);
    expect(find.text('Ouvrir le dossier chauffeur'), findsNothing, reason: 'a client has no driver file');
  });

  testWidgets('examen d’un dossier : l’approbation attend une vidéo d’identité acceptée', (tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final app = id();
    server.on('GET /api/v1/admin/driver-applications/$app', (_) => g.json(200, {...detailJson(app, toConfirm: false),
      'identityVideo': {'videoId': id(), 'state': 'received', 'reasonCode': null, 'contentAvailable': true}}));
    await tester.pumpWidget(MaterialApp(home: ReviewPage(session: s, applicationId: app)));
    await settle(tester);
    expect(find.textContaining('Envoyée, à examiner dans « Vidéos d’identité »'), findsOneWidget);
    await tester.tap(find.text('Approuver'));
    await tester.pumpAndSettle(); // le motif APPLICATION_COMPLETE est prérempli
    expect(find.textContaining('la vidéo d’identité du candidat doit d’abord être acceptée'), findsOneWidget);
  });

  // Mobiles partout: the examiners may open the administration on a phone; the smallest and the lowest formats.
  for (final size in const [Size(280, 653), Size(320, 568), Size(360, 640), Size(800, 360)]) {
    testWidgets('${size.width.toInt()}×${size.height.toInt()} : file et examen d’une vidéo, sans débordement', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
      final driverVideo = id();
      server.on('GET /api/v1/admin/identity-videos', (_) => g.json(200, [item(videoId: driverVideo), item(driver: false)]));
      server.on('GET /api/v1/admin/identity-videos/$driverVideo/content', (_) => video(mp4));
      await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: IdentityVideosPage(session: s)));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'list');
      await tester.tap(find.text('Chauffeur · vidéo du dossier'));
      await settle(tester);
      await tester.tap(find.text('Regarder la vidéo (lecture tracée)'));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'video');
      // The review page's list is built lazily: scroll it until each part is there.
      final page = find.descendant(of: find.byType(IdentityVideoReviewPage), matching: find.byType(Scrollable)).first;
      final refuse = find.text('Refuser');
      await tester.scrollUntilVisible(refuse, 120, scrollable: page);
      await tester.ensureVisible(refuse);
      await tester.pumpAndSettle();
      await tester.tap(refuse);
      await tester.pump();
      final reason = find.text('Carte illisible');
      await tester.scrollUntilVisible(reason, 120, scrollable: page);
      await tester.ensureVisible(reason);
      await tester.pumpAndSettle();
      await tester.tap(reason);
      await tester.pump();
      await tester.scrollUntilVisible(find.widgetWithText(FilledButton, 'Enregistrer la décision'), 120, scrollable: page);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer la décision')).onPressed, isNotNull);
      expect(tester.takeException(), isNull, reason: 'decision with its reasons');
    });
  }

  testWidgets('statistiques par ville : définitions à la demande, chaque ville et le total', (tester) async {
    tester.view.physicalSize = const Size(360, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['STATISTICS'])))!;
    server.on('GET /api/v1/admin/statistics/cities', (_) => g.json(200, cities()));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: StatisticsPage(session: s))));
    await settle(tester);
    expect(server.requests.where((r) => r.url.path == '/api/v1/admin/statistics/cities').single.url.query, isEmpty);
    await tester.scrollUntilVisible(find.text('Toutes les villes'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Par ville'), findsOneWidget);
    final help = find.text('Qui est compté par ville ?');
    expect(help, findsOneWidget);
    expect(find.textContaining('compté dans la ville de départ'), findsNothing);
    expect(find.textContaining('chauffeur si son dossier est accepté'), findsNothing);
    await tester.ensureVisible(help);
    await tester.tap(help);
    await tester.pumpAndSettle();
    expect(find.textContaining('compté dans la ville de départ'), findsOneWidget);
    expect(find.textContaining('chauffeur si son dossier est accepté'), findsOneWidget);
    for (final label in ['Yaoundé', 'Douala', 'Autre ville', 'Ville non connue', 'Toutes les villes']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('dont chauffeurs'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'the table scrolls sideways on a 360 px phone');
  });
}


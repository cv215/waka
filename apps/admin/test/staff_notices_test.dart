import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/pages.dart' show ReviewPage;
import 'package:waka_admin/src/shell.dart';
import 'package:waka_admin/src/staff_notices.dart';
import 'package:waka_admin/src/staff_push.dart';

import 'admin_test.dart' as a show detailJson;
import 'governance_test.dart' as g;
import 'workspace_test.dart' as w show application;

/// Founder, 16 December 2026: « je veux etre notifié par mon compte admin et que les autres membre le soit aussi sur ce qui
/// concerne leur travail ». A browser played by the test.
class FakePush extends StaffPush {
  FakePush({this.reach = PushReach.ready, this.accepts = true, this.owner, this.device, this.opening}) : subscription = owner != null;
  @override
  PushReach reach;
  bool accepts, subscription, answers = true;
  @override
  String? owner, device;
  @override
  String? stopped;
  String? opening;
  int asked = 0, made = 0;
  void Function(String section)? opened;
  void Function()? arrived;

  @override
  bool get phone => true;
  @override
  bool get apple => false;
  @override
  Future<bool> subscribed() async => subscription;
  @override
  Future<String?> token(String publicKey, {required bool ask}) async {
    if (ask) asked++;
    if (!accepts) return null;
    if (!answers) throw const PushUnreachable();
    if (!subscription) made++;
    subscription = true;
    return 'wp1.adresse$made.cle.secret';
  }
  @override
  Future<void> unsubscribe() async => subscription = false;
  @override
  void remember(String? account, String? device) { owner = account; this.device = device; if (account != null) stopped = null; }
  @override
  String? takeOpening() { final one = opening; opening = null; return one; }
  @override
  void listen({void Function(String section)? opened, void Function()? arrived}) { this.opened = opened; this.arrived = arrived; }
}

http.Response empty() => http.Response('', 204, headers: {'cache-control': 'no-store'});
const key = 'BPublicKey';
Map<String, Object?> notice(String kind, String text, String many, String section,
        {bool urgent = false, bool read = false, bool done = false, Duration age = const Duration(hours: 2)}) =>
    {'id': g.id(), 'kind': kind, 'text': text, 'many': many, 'section': section, 'urgent': urgent,
      'since': DateTime.now().toUtc().subtract(age + const Duration(minutes: 1)).toIso8601String(), 'read': read, 'done': done};
Map<String, Object?> file({bool read = false, bool done = false, Duration age = const Duration(hours: 2)}) => notice('DRIVER_FILE',
    'Nouveau dossier de chauffeur à examiner', 'dossiers de chauffeur à examiner', 'applications', read: read, done: done, age: age);
Map<String, Object?> subject(String code, String label, {bool on = true, bool always = false}) =>
    {'code': code, 'label': label, 'on': on, 'always': always};
Map<String, Object?> device(String id, {String label = 'Chrome · Android', String? refusedSince}) =>
    {'id': id, 'label': label, 'since': g.now(), 'refusedSince': refusedSince};
Map<String, Object?> settings({List<Object?> devices = const [], bool files = true, String? publicKey = key}) => {
  'subjects': [subject('danger', 'Danger signalé', always: true), subject('files', 'Dossiers de chauffeurs', on: files)],
  'devices': devices, 'publicKey': publicKey, 'maxDevices': 5,
};

Future<(g.Server, AgentSession, FakePush)> ready(WidgetTester tester, {FakePush? push, List<String> functions = const ['ADMISSION', 'ASSISTANCE'],
    int unread = 2, bool urgent = false, List<Object?>? notices, Map<String, Object?>? answers}) async {
  final phone = push ?? FakePush();
  final server = g.Server();
  final s = AgentSession(server.api(), push: phone);
  await tester.runAsync(() async {
    final account = g.id();
    if (phone.owner == 'moi') phone.owner = account;
    server.on('POST /api/v1/auth/email-sessions', (_) => g.json(200,
        {'sessionId': g.id(), 'accountId': account, 'tokenType': 'Bearer', 'token': g.token, 'absoluteExpiresAt': g.now(), 'idleExpiresAt': g.now()}));
    server.on('POST /api/v1/admin/sessions', (_) => g.json(201, {'adminSessionToken': g.adminToken, 'adminSessionId': g.id(),
      'functions': functions, 'idleExpiresAt': g.now(), 'absoluteExpiresAt': g.now(), 'serverTime': g.now()}));
    await s.signIn('paul.etoa@gmail.com', 'Ndole-et-plantain-2026');
    await s.openWithAuthenticator('123456');
  });
  server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {'items': [], 'next': null}));
  server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
  server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
  server.on('GET /api/v1/admin/notices/unread', (_) => g.json(200, {'count': unread, 'urgent': urgent}));
  if (notices != null) server.on('GET /api/v1/admin/notices', (_) => g.json(200, {'notices': notices, 'asOf': '2026-12-16T14:30:00.123456Z'}));
  server.on('POST /api/v1/admin/notices/read', (_) => empty());
  server.on('GET /api/v1/admin/notices/settings', (_) => g.json(200, answers ?? settings()));
  return (server, s, phone);
}

/// The administration's own typeface: the tests' one is far wider than any real one.
Future<void> realTypeface(WidgetTester tester) => tester.runAsync(() async {
  final font = FontLoader('Manrope');
  for (final weight in [400, 500, 600, 700]) {
    font.addFont(File('assets/fonts/Manrope-$weight.ttf').readAsBytes().then((bytes) => bytes.buffer.asByteData()));
  }
  await font.load();
});

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
  }
}

Future<void> show(WidgetTester tester, AgentSession s, {Size size = const Size(390, 844), ThemeData? theme}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: theme, home: Workspace(session: s)));
  await settle(tester);
}

Iterable<String> calls(g.Server server, String part) =>
    server.requests.where((r) => r.url.path.contains(part)).map((r) => '${r.method} ${r.url.path}');

void main() {
  test('lecture stricte : rien d’inattendu, aucun champ en plus', () {
    expect(StaffNotice.parse(file()).section, 'applications');
    expect(() => StaffNotice.parse({...file(), 'name': 'Paul Etoa'}), throwsA(isA<ResponseShapeError>()));
    expect(() => StaffNotice.parse({...file(), 'urgent': 'oui'}), throwsA(isA<ResponseShapeError>()));
    expect(NoticeSettings.parse(settings(publicKey: null)).publicKey, isNull);
    expect(() => NoticeSettings.parse({...settings(), 'email': 'x'}), throwsA(isA<ResponseShapeError>()));
  });

  test('les mêmes choses font une ligne, l’urgent d’abord, le traité à la fin', () {
    final lines = NoticeLine.of([
      file(age: const Duration(minutes: 5)), file(read: true, done: true), file(read: true, age: const Duration(hours: 9)),
      notice('DANGER', 'Danger signalé', 'dangers signalés', 'assistance', urgent: true, age: const Duration(days: 1)),
    ].map(StaffNotice.parse).toList());
    expect(lines.map((line) => (line.text, line.done, line.unread)), [
      ('Danger signalé', false, true), ('2 dossiers de chauffeur à examiner', false, true),
      ('Nouveau dossier de chauffeur', true, false)], reason: 'déjà traité : plus rien « à examiner »');
    expect(NoticeLine.of([for (var i = 0; i < 2; i++) StaffNotice.parse(notice('REFUND', 'Remboursement à accorder ou à refuser',
        'remboursements à accorder ou à refuser', 'finance', done: true))]).single.text, '2 remboursements');
  });

  testWidgets('« Actualiser » qui échoue le dit, même avec une liste déjà affichée', (tester) async {
    final (server, s, _) = await ready(tester, notices: [file()]);
    await show(tester, s);
    await tester.tap(find.byTooltip('Notifications, 2 non lues'));
    await settle(tester);
    server.routes['GET /api/v1/admin/notices'] = [(_) => g.problem(503, 'SERVICE_UNAVAILABLE')];
    server.routes['GET /api/v1/admin/notices/settings'] = [(_) => g.problem(503, 'SERVICE_UNAVAILABLE')];
    await tester.tap(find.byTooltip('Actualiser').last);
    await settle(tester);
    expect(find.textContaining('Les notifications n’ont pas pu être lues'), findsOneWidget);
    expect(find.text('Réessayer'), findsOneWidget);
    expect(find.text('Nouveau dossier de chauffeur à examiner'), findsOneWidget, reason: 'l’ancienne liste reste lisible');
  });

  testWidgets('la cloche compte, la liste s’ouvre et devient lue, une ligne mène à sa page', (tester) async {
    final (server, s, _) = await ready(tester, notices: [file(), file(age: const Duration(hours: 5)), file(read: true, done: true)]);
    await show(tester, s);
    expect(find.byTooltip('Notifications, 2 non lues'), findsOneWidget);
    await tester.tap(find.byTooltip('Notifications, 2 non lues'));
    await settle(tester);
    expect(find.text('2 dossiers de chauffeur à examiner'), findsOneWidget);
    expect(find.text('Le plus récent : il y a 2 h'), findsOneWidget);
    expect(find.text('Nouveau'), findsOneWidget);
    expect(find.text('Déjà traité'), findsOneWidget);
    final read = server.requests.singleWhere((r) => r.url.path.endsWith('/notices/read'));
    expect(jsonDecode(read.body), {'asOf': '2026-12-16T14:30:00.123456Z'}, reason: 'le moment exact de la liste, à la microseconde');
    await tester.tap(find.text('2 dossiers de chauffeur à examiner'));
    await settle(tester);
    expect(find.text('Réglages des notifications'), findsNothing);
    expect(find.byTooltip('Notifications'), findsOneWidget, reason: 'plus rien de non lu');
    expect(calls(server, '/work-items').length, greaterThanOrEqualTo(2), reason: 'la page des candidatures est lue');
    expect(tester.takeException(), isNull);
  });

  testWidgets('ordinateur : un panneau à côté du travail', (tester) async {
    final (_, s, _) = await ready(tester, notices: [], unread: 0);
    await show(tester, s, size: const Size(1280, 800));
    await tester.tap(find.byTooltip('Notifications'));
    await settle(tester);
    expect(find.text('Rien ne t’attend'), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('notices-phone-off'))).width, lessThan(440));
    await tester.tapAt(const Offset(100, 400));
    await settle(tester);
    expect(find.text('Rien ne t’attend'), findsNothing);
  });

  testWidgets('« Activer » : le navigateur demande, le serveur envoie une première notification, et la page le dit', (tester) async {
    final (server, s, push) = await ready(tester, notices: []);
    final id = g.id();
    server.on('POST /api/v1/admin/notices/devices', (_) => g.json(200, {'id': id, 'reached': true}));
    await show(tester, s);
    expect(push.asked, 0, reason: 'jamais de question sans un geste');
    await tester.tap(find.byTooltip('Notifications, 2 non lues'));
    await settle(tester);
    server.routes['GET /api/v1/admin/notices/settings'] = [(_) => g.json(200, settings(devices: [device(id)]))];
    await tester.tap(find.text('Activer les notifications'));
    await settle(tester);
    expect(push.asked, 1);
    expect((push.owner, push.device), (s.client!.accountId, id));
    expect(jsonDecode(server.requests.lastWhere((r) => r.url.path.endsWith('/devices')).body), {'token': 'wp1.adresse1.cle.secret', 'confirm': 'yes'});
    expect(find.textContaining('sans son : si tu ne la vois pas, balaie depuis le haut de l’écran.'), findsOneWidget);
    expect(find.text('Activer les notifications'), findsNothing);
  });

  testWidgets('chaque refus se voit, avec ce qui le répare', (tester) async {
    final (server, s, push) = await ready(tester, notices: [], push: FakePush(accepts: false));
    await show(tester, s);
    await tester.tap(find.byTooltip('Notifications, 2 non lues'));
    await settle(tester);
    await tester.tap(find.text('Activer les notifications'));
    await settle(tester);
    expect(find.textContaining('n’ont pas été autorisées sur ce téléphone'), findsOneWidget);
    // Allowed, but the browser's own service does not answer: never called a refusal, and the same button tries again.
    push..accepts = true..answers = false;
    await tester.tap(find.text('Activer les notifications'));
    await settle(tester);
    expect(find.textContaining('n’ont pas été autorisées'), findsNothing);
    expect(find.textContaining('ne répond pas. Vérifie ta connexion'), findsOneWidget);
    expect(find.text('Activer les notifications'), findsOneWidget);
    push..accepts = false..answers = true;
    push.accepts = true;
    server.on('POST /api/v1/admin/notices/devices', (_) => g.problem(429, 'TOO_MANY_REQUESTS'));
    await tester.tap(find.text('Activer les notifications'));
    await settle(tester);
    expect(find.textContaining('Trop d’essais en une heure'), findsOneWidget, reason: 'jamais la phrase des codes envoyés par e-mail');
    server.routes['POST /api/v1/admin/notices/devices'] = [(_) => g.json(200, {'id': g.id(), 'reached': false})];
    await tester.tap(find.text('Activer les notifications'));
    await settle(tester);
    expect(find.textContaining('la première notification n’est pas partie'), findsOneWidget);

    for (final (reach, words) in [(PushReach.blocked, 'Les notifications sont bloquées ici'),
        (PushReach.homeScreen, 'Sur iPhone, il faut d’abord l’icône'), (PushReach.none, 'Pas de notification sur ce téléphone')]) {
      push.reach = reach;
      await tester.tap(find.byTooltip('Actualiser').last);
      await settle(tester);
      expect(find.text(words), findsOneWidget);
      expect(find.text('Activer les notifications'), findsNothing);
    }
  });

  testWidgets('un téléphone refusé par le service se répare avec « Réactiver », et l’ancien est oublié', (tester) async {
    final old = g.id(), fresh = g.id();
    final (server, s, push) = await ready(tester, notices: [], push: FakePush(owner: 'moi', device: old),
        answers: settings(devices: [device(old, refusedSince: g.now())]));
    server.on('POST /api/v1/admin/notices/devices', (request) =>
        g.json(200, {'id': request.body.contains('"no"') ? old : fresh, 'reached': request.body.contains('"no"') ? null : true}));
    server.on('DELETE /api/v1/admin/notices/devices/$old', (_) => empty());
    await show(tester, s);
    await tester.tap(find.byTooltip('Notifications, 2 non lues'));
    await settle(tester);
    expect(find.text('Ce téléphone ne reçoit plus rien'), findsOneWidget);
    server.routes['GET /api/v1/admin/notices/settings'] = [(_) => g.json(200, settings(devices: [device(fresh)]))];
    await tester.tap(find.text('Réactiver les notifications'));
    await settle(tester);
    expect(push.made, 1, reason: 'un nouvel abonnement, pas l’ancien');
    expect(push.device, fresh);
    expect(calls(server, '/devices/$old'), ['DELETE /api/v1/admin/notices/devices/$old']);
  });

  testWidgets('réglages : un sujet se coupe, une urgence jamais, un appareil se retire', (tester) async {
    final other = g.id();
    final (server, s, _) = await ready(tester, notices: [], answers: settings(devices: [device(other, label: 'Safari · iPhone')]));
    server.on('PUT /api/v1/admin/notices/subjects/files', (_) => g.problem(503, 'SERVICE_UNAVAILABLE'));
    server.on('PUT /api/v1/admin/notices/subjects/files', (_) => g.json(200, settings(files: false, devices: [device(other, label: 'Safari · iPhone')])));
    server.on('DELETE /api/v1/admin/notices/devices/$other', (_) => empty());
    await show(tester, s);
    await tester.tap(find.byTooltip('Notifications, 2 non lues'));
    await settle(tester);
    await tester.tap(find.byTooltip('Réglages des notifications'));
    await settle(tester);
    expect(find.byType(Switch), findsOneWidget, reason: 'le danger n’a pas d’interrupteur');
    expect(find.text('Toujours'), findsOneWidget);
    await tester.tap(find.text('Dossiers de chauffeurs'));
    await settle(tester);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue, reason: 'refusé : rien n’a changé');
    expect(find.text('Service momentanément indisponible.'), findsOneWidget);
    await tester.tap(find.text('Dossiers de chauffeurs'));
    await settle(tester);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    expect(jsonDecode(server.requests.lastWhere((r) => r.method == 'PUT').body), {'state': 'off'});
    server.routes['GET /api/v1/admin/notices/settings'] = [(_) => g.json(200, settings(files: false))];
    await tester.tap(find.text('Retirer'));
    await settle(tester);
    expect(find.text('Safari · iPhone ne reçoit plus rien.'), findsOneWidget);
    await tester.tap(find.byTooltip('Retour aux notifications'));
    await settle(tester);
    expect(find.text('Rien ne t’attend'), findsOneWidget);
  });

  testWidgets('une notification touchée ouvre le travail dont elle parle, jamais une rubrique qu’on n’a pas', (tester) async {
    final (server, s, push) = await ready(tester, notices: [file()], push: FakePush(opening: 'applications'));
    await show(tester, s);
    expect(calls(server, '/notices').where((c) => c == 'GET /api/v1/admin/notices'), isEmpty, reason: 'droit à la page');
    expect(push.opening, isNull, reason: 'une seule fois');
    push.opened!('finance');
    await settle(tester);
    expect(find.text('Nouveau dossier de chauffeur à examiner'), findsOneWidget, reason: 'sans l’argent : la liste, pas la page');
    push.opened!('assistance');
    await settle(tester);
    expect(find.text('Nouveau dossier de chauffeur à examiner'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('un texte en cours n’est jamais effacé par une notification', (tester) async {
    final (server, s, push) = await ready(tester, functions: ['PRIVACY'], notices: [
      notice('PRIVACY_REQUEST', 'Demande sur des données personnelles à traiter', 'demandes', 'privacy')]);
    server.on('GET /api/v1/admin/privacy-requests', (_) => g.json(200, []));
    await show(tester, s);
    final field = find.byType(EditableText);
    await tester.enterText(field.first, 'aline.mbarga@gmail.com');
    push.opened!('privacy');
    await settle(tester);
    expect(find.text('Ouvrir ce travail ?'), findsOneWidget);
    await tester.tap(find.text('Rester ici'));
    await settle(tester);
    expect(find.text('aline.mbarga@gmail.com'), findsOneWidget);
    // The same from the bell.
    await tester.tap(find.byTooltip('Notifications, 2 non lues'));
    await settle(tester);
    await tester.tap(find.text('Demande sur des données personnelles à traiter'));
    await settle(tester);
    await tester.tap(find.text('Rester ici'));
    await settle(tester);
    expect(find.text('aline.mbarga@gmail.com'), findsOneWidget);
    // Never a dead end: the same question opens the page read again.
    push.opened!('privacy');
    await settle(tester);
    final before = calls(server, '/privacy-requests').length;
    await tester.tap(find.text('Ouvrir'));
    await settle(tester);
    expect(find.text('aline.mbarga@gmail.com'), findsNothing);
    expect(calls(server, '/privacy-requests').length, before + 1);
    // And a window open above the page stays, whatever is in it, until the person says so.
    final above = TextEditingController(text: 'Réponse au client');
    addTearDown(above.dispose);
    unawaited(showDialog<void>(context: tester.element(find.byType(Workspace)), builder: (_) => AlertDialog(content: TextField(controller: above))));
    await settle(tester);
    push.opened!('privacy');
    await settle(tester);
    expect(find.text('Réponse au client'), findsOneWidget);
    await tester.tap(find.text('Rester ici'));
    await settle(tester);
    expect(find.text('Réponse au client'), findsOneWidget);
    push.opened!('privacy');
    await settle(tester);
    await tester.tap(find.text('Ouvrir'));
    await settle(tester);
    expect(find.text('Réponse au client'), findsNothing);
    expect(find.byType(Workspace), findsOneWidget);
  });

  testWidgets('une page déjà ouverte est relue sans question, même avec un motif prérempli par Ouimoon', (tester) async {
    final (server, s, push) = await ready(tester, functions: ['ASSISTANCE'], notices: []);
    server.on('GET /api/v1/admin/unsettled-voyage-seats', (_) => g.json(200, []));
    await show(tester, s, size: const Size(600, 1800));
    push.opened!('assistance');
    await settle(tester);
    expect(find.text('PASSENGER_IDENTIFIED'), findsOneWidget, reason: 'prérempli, jamais touché');
    for (var i = 0; i < 2; i++) {
      final before = calls(server, '/locked-voyages').length;
      push.opened!('assistance');
      await settle(tester);
      expect(find.text('Ouvrir ce travail ?'), findsNothing);
      expect(calls(server, '/locked-voyages').length, before + 1, reason: 'le nouveau danger est dans la liste');
    }
    final before = calls(server, '/incidents').length;
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(calls(server, '/incidents').length, before + 1);
  });

  testWidgets('session finie pendant une pause : la liste se ferme une seule fois, jamais la page de dessous', (tester) async {
    for (final size in const [Size(390, 844), Size(1280, 800)]) {
      final (server, s, _) = await ready(tester, notices: []);
      await show(tester, s, size: size);
      for (final route in ['GET /api/v1/admin/notices', 'GET /api/v1/admin/notices/settings']) {
        server.routes[route] = [(_) => g.problem(401, 'INVALID_ADMIN_SESSION')];
      }
      await tester.tap(find.byTooltip('Notifications, 2 non lues'));
      await tester.pump();
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await settle(tester);
      expect(s.admin, isNull);
      expect(find.byType(Workspace), findsOneWidget, reason: 'jamais un écran vide');
      expect(find.byTooltip('Réglages des notifications'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('un dossier en cours d’examen n’est jamais fermé sans question, sur téléphone comme sur grand écran', (tester) async {
    final app = g.id();
    for (final size in const [Size(390, 844), Size(1280, 900)]) {
      final (server, s, push) = await ready(tester, notices: [file()]);
      server.routes['GET /api/v1/admin/work-items'] = [(_) => g.json(200, {'items':
          [{...w.application('taxi', const Duration(hours: 30)), 'applicationId': app}], 'next': null})];
      server.on('GET /api/v1/admin/driver-applications/$app', (_) => g.json(200, a.detailJson(app)));
      await show(tester, s, size: size);
      Future<void> examine() async {
        await tester.tap(find.text('Candidature taxi').first);
        await settle(tester);
        expect(find.byType(ReviewPage), findsOneWidget);
      }
      Future<void> answer(String word) async { await tester.tap(find.text(word)); await settle(tester); }
      await examine();
      // Straight from the phone's notification.
      push.opened!('assistance');
      await settle(tester);
      expect(find.text('Ouvrir ce travail ?'), findsOneWidget);
      await answer('Rester ici');
      expect(find.byType(ReviewPage), findsOneWidget, reason: '$size');
      // The morning's grouped notification opens the list above the file: its line asks too, and is never a dead end.
      push.opened!('notices');
      await settle(tester);
      await answer('Nouveau dossier de chauffeur à examiner');
      expect(find.byTooltip('Réglages des notifications'), findsNothing);
      await answer('Rester ici');
      expect(find.byType(ReviewPage), findsOneWidget, reason: '$size');
      // The list open above the file, then a danger touched: the list alone closes, then the question.
      push.opened!('notices');
      await settle(tester);
      push.opened!('applications');
      await settle(tester);
      expect(find.byTooltip('Réglages des notifications'), findsNothing);
      expect(find.byType(ReviewPage), findsOneWidget, reason: '$size');
      // Another one touched while the question waits: one question, and the latest work.
      final before = calls(server, '/locked-voyages').length;
      push.opened!('assistance');
      push.opened!('notices');
      await settle(tester);
      expect(find.text('Ouvrir ce travail ?'), findsOneWidget);
      await answer('Ouvrir');
      expect(find.text('Ouvrir ce travail ?'), findsNothing);
      expect(find.byType(ReviewPage), findsNothing);
      expect(calls(server, '/locked-voyages').length, greaterThan(before), reason: 'l’assistance est lue');
      expect(find.text('Incidents'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('de retour après « Se déconnecter » ou un nouveau mot de passe : l’arrêt des notifications est dit, avec le bouton qui répare',
      (tester) async {
    await realTypeface(tester);
    for (final size in const [Size(280, 653), Size(320, 568), Size(1280, 800)]) {
      final (_, s, push) = await ready(tester, notices: []);
      push.stopped = s.client!.accountId;
      await show(tester, s, size: size, theme: buildAdminTheme());
      expect(find.text('Cet appareil ne reçoit plus tes notifications.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Réactiver'));
      await settle(tester);
      expect(find.text('Activer les notifications'), findsOneWidget);
      expect(push.stopped, isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      // Somebody else on this browser is not told about it.
      final (_, other, shared) = await ready(tester, notices: []);
      shared.stopped = g.id();
      await show(tester, other, size: size, theme: buildAdminTheme());
      expect(find.text('Cet appareil ne reçoit plus tes notifications.'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('la cloche ne garde jamais ouverte une administration que personne n’utilise', (tester) async {
    final (server, s, push) = await ready(tester, notices: []);
    var clock = DateTime(2026, 12, 16, 15);
    final bell = NoticeBell(s, now: () => clock)..start();
    Future<int> after(Duration time) async {
      for (var passed = Duration.zero; passed < time; passed += const Duration(minutes: 1)) {
        clock = clock.add(const Duration(minutes: 1));
        await tester.pump(const Duration(minutes: 1));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      }
      return calls(server, '/unread').length;
    }
    final soon = await after(const Duration(minutes: 5));
    expect(soon, lessThanOrEqualTo(2), reason: 'plus rien après deux minutes sans un geste');
    expect(await after(const Duration(minutes: 30)), soon);
    bell.arrived();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    expect(calls(server, '/unread').length, soon, reason: 'une notification reçue ne prolonge pas non plus la session');
    bell.touch();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    expect(calls(server, '/unread').length, soon + 1);
    expect((bell.count, bell.news), (2, false));
    bell.dispose();
    expect(push.asked, 0);
  });

  testWidgets('la cloche n’interrompt jamais le travail : session finie ou serveur en panne, elle se tait', (tester) async {
    final (server, s, _) = await ready(tester, notices: []);
    server.routes['GET /api/v1/admin/notices/unread'] = [(_) => g.problem(401, 'INVALID_ADMIN_SESSION')];
    final bell = NoticeBell(s);
    await tester.runAsync(bell.refresh);
    expect(s.step, AgentStep.ready);
    expect(bell.count, 0);
    bell.dispose();
  });

  testWidgets('à l’ouverture, l’adresse du téléphone est gardée à jour sans question ; retiré ailleurs, il se tait', (tester) async {
    final mine = g.id();
    final (server, s, push) = await ready(tester, push: FakePush(owner: 'moi', device: mine), answers: settings(devices: [device(mine)]));
    server.on('POST /api/v1/admin/notices/devices', (_) => g.json(200, {'id': mine, 'reached': null}));
    final bell = NoticeBell(s);
    expect(await tester.runAsync(bell.keepPhone), isFalse);
    expect(jsonDecode(server.requests.last.body)['confirm'], 'no');
    expect((push.asked, push.subscription), (0, true));
    // The browser dropped its subscription: made again without a question.
    push.subscription = false;
    expect(await tester.runAsync(bell.keepPhone), isFalse);
    expect((push.asked, push.subscription, push.owner), (0, true, s.client!.accountId));
    server.routes['GET /api/v1/admin/notices/settings'] = [(_) => g.json(200, settings())];
    expect(await tester.runAsync(bell.keepPhone), isTrue, reason: 'retiré ailleurs ou nouveau mot de passe : la page le dit');
    expect((push.subscription, push.owner), (false, null));
    expect(await tester.runAsync(bell.keepPhone), isFalse, reason: 'une seule fois');
    // Refused since in the phone's settings.
    push..owner = s.client!.accountId..device = mine..reach = PushReach.blocked;
    server.routes['GET /api/v1/admin/notices/settings'] = [(_) => g.json(200, settings(devices: [device(mine)]))];
    expect(await tester.runAsync(bell.keepPhone), isTrue);
    push.reach = PushReach.ready;

    push..owner = g.id()..device = mine..subscription = true;
    final before = server.requests.length;
    expect(await tester.runAsync(bell.keepPhone), isFalse);
    expect((push.subscription, push.owner, server.requests.length), (false, null, before),
        reason: 'activé par une autre personne : jamais repris en silence au nom de celle-ci');
    bell.dispose();
  });

  testWidgets('« Se déconnecter » : ce téléphone ne reçoit plus rien, même sans réponse du serveur', (tester) async {
    for (final answers in [true, false]) {
      final mine = g.id();
      final (server, s, push) = await ready(tester, push: FakePush(owner: 'moi', device: mine));
      if (answers) server.on('DELETE /api/v1/admin/notices/devices/$mine', (_) => empty());
      await tester.runAsync(s.logout);
      expect((push.subscription, push.owner, push.device), (false, null, null));
      expect(push.stopped, isNotNull, reason: 'dit au retour de cette personne');
      if (!answers) {
        // The browser's memory was emptied while its subscription lived on: signing out ends it all the same.
        final (_, other, forgetful) = await ready(tester, push: FakePush()..subscription = true);
        await tester.runAsync(other.logout);
        expect(forgetful.subscription, isFalse);
      }
      final order = server.requests.map((r) => r.url.path).toList();
      expect(order.indexWhere((p) => p.endsWith('/devices/$mine')), lessThan(order.indexWhere((p) => p.endsWith('/sessions/current/revocations'))),
          reason: 'avant la fin de la session, sinon le serveur refuserait');
    }
  });

  testWidgets('petits et grands écrans : rien ne déborde, page et réglages', (tester) async {
    await realTypeface(tester);
    for (final size in const [Size(280, 653), Size(320, 568), Size(360, 640), Size(844, 390), Size(1280, 800)]) {
      final (_, s, _) = await ready(tester, unread: 120, urgent: true, notices: [
        notice('DANGER', 'Danger signalé', 'dangers signalés', 'assistance', urgent: true),
        notice('PRIVACY_REQUEST', 'Demande sur des données personnelles à traiter', 'demandes sur des données personnelles à traiter', 'privacy'),
        file(), file(read: true, done: true)],
        answers: settings(devices: [device(g.id(), label: 'Navigateur Samsung Internet · Android')]));
      await show(tester, s, size: size, theme: buildAdminTheme());
      await tester.tap(find.byTooltip('Notifications, 120 non lues, urgent'));
      await settle(tester);
      expect(find.text('Urgent'), findsOneWidget);
      await tester.tap(find.byTooltip('Réglages des notifications'));
      await settle(tester);
      final problem = tester.takeException();
      expect(problem, isNull, reason: '$size');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });
}

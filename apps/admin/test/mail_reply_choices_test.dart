import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/assistance_pages.dart';
import 'package:waka_admin/src/support_mail.dart';

import 'governance_test.dart' as g;

const _base = '/api/v1/admin/support-mail';
const _to = 'agent-test@example.org';

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await _settle(tester);
}

String _field(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(Key(key))).controller!.text;

Future<void> _mount(WidgetTester tester, AgentSession session, {bool privacy = false, double height = 1800}) async {
  tester.view.physicalSize = Size(320, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final page = privacy ? PrivacyPage(session: session) : SupportMailPage(session: session);
  await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: page)));
  await _settle(tester);
}

String _conversation(g.Server server, {bool verified = true, String subject = 'Dossier chauffeur'}) {
  final id = g.id();
  final thread = {
    'id': id, 'reference': 'K7M2QX9B', 'correspondent': _to, 'subject': subject, 'lastMessageAt': g.now(),
    'lastDirection': 'in', 'messageCount': 1, 'verified': verified,
  };
  server.on('GET $_base/threads', (_) => g.json(200, {'threads': [thread], 'next': null, 'canManageAccess': false}));
  server.on('GET $_base/threads/$id', (_) => g.json(200, {
    'thread': thread,
    'messages': [
      {'id': g.id(), 'direction': 'in', 'subject': subject, 'text': 'Bonjour.', 'at': g.now(), 'sentBy': null,
        'state': null, 'attachments': [], 'refusedAttachments': 0, 'verified': verified},
    ],
  }));
  return id;
}

void main() {
  testWidgets('Réponse vérifiée · les pièces choisies restent dans le brouillon jusqu’à l’envoi', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['SUPPORT_MAIL'])))!;
    final id = _conversation(server);
    final route = '$_base/threads/$id/replies';
    server.on('POST $route', (_) => g.problem(503, 'SERVICE_UNAVAILABLE'));
    server.on('POST $route', (_) => g.json(200, {'threadId': id, 'messageId': g.id(), 'state': 'sent', 'replay': false}));
    await _mount(tester, s);
    await _tap(tester, 'mail-thread-$id');
    await tester.enterText(find.byKey(const Key('mail-answer')), 'Bonjour Marie,');
    await _tap(tester, 'reply-mail-answer');
    await _tap(tester, 'reply-mail-answer-identity');
    await _tap(tester, 'reply-mail-answer-licence');
    await _tap(tester, 'reply-mail-answer-apply');
    final both = _field(tester, 'mail-answer');
    expect(both, contains('Bonjour Marie,'));
    expect(both, contains('carte d’identité'));
    expect(both, contains('permis de conduire'));
    expect('uniquement dans l’application Ouimoon'.allMatches(both), hasLength(2));
    await _tap(tester, 'reply-mail-answer');
    await _tap(tester, 'reply-mail-answer-identity');
    await _tap(tester, 'reply-mail-answer-apply');
    final draft = _field(tester, 'mail-answer');
    expect(draft, contains('Bonjour Marie,'));
    expect(draft, isNot(contains('carte d’identité')));
    expect('permis de conduire'.allMatches(draft), hasLength(1));
    expect(server.requests.where((r) => r.url.path == route), isEmpty);
    await _tap(tester, 'mail-send');
    expect(_field(tester, 'mail-answer'), draft);
    await _tap(tester, 'mail-send');
    final sent = server.requests.where((r) => r.url.path == route).map((r) => jsonDecode(r.body) as Map).toList();
    expect(sent, hasLength(2));
    expect(sent.first, {'key': sent.last['key'], 'text': draft});
    expect(sent.last, sent.first);
    expect(_field(tester, 'mail-answer'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Nouvel e-mail · choix sans envoi et conservation de l’adresse et de l’objet', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['SUPPORT_MAIL'])))!;
    await _mount(tester, s);
    await _tap(tester, 'mail-compose');
    await tester.enterText(find.byKey(const Key('mail-to')), _to);
    await tester.enterText(find.byKey(const Key('mail-subject')), 'Dossier chauffeur');
    await _tap(tester, 'reply-mail-text');
    await _tap(tester, 'reply-mail-text-registration');
    await _tap(tester, 'reply-mail-text-apply');
    expect(_field(tester, 'mail-text'), contains('carte grise du véhicule uniquement dans l’application Ouimoon'));
    expect(_field(tester, 'mail-to'), _to);
    expect(_field(tester, 'mail-subject'), 'Dossier chauffeur');
    expect(server.requests.where((r) => r.url.path == '$_base/messages'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final verified in [false, true]) {
    testWidgets(verified ? 'Fil de confidentialité rouvert · choix génériques' : 'Adresse non vérifiée · alerte et choix génériques',
        (tester) async {
      final (server, s, _) = (await tester.runAsync(() => g.ready(['SUPPORT_MAIL'])))!;
      final id = _conversation(server, verified: verified, subject: verified ? 'Ta demande de suppression de compte' : 'Bonjour');
      await _mount(tester, s, height: 568);
      await _tap(tester, 'mail-thread-$id');
      if (!verified) expect(find.byKey(const Key('mail-unverified')), findsOneWidget);
      await _tap(tester, 'reply-mail-answer');
      expect(find.byKey(const Key('reply-mail-answer-identity')), findsNothing);
      expect(find.byKey(const Key('reply-mail-answer-step')), findsNothing);
      await _tap(tester, 'reply-mail-answer-security');
      await _tap(tester, 'reply-mail-answer-apply');
      expect(_field(tester, 'mail-answer'), contains('n’envoyez aucun document personnel'));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Demande de données · même si l’objet change, seules les phrases génériques sont proposées', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['PRIVACY', 'SUPPORT_MAIL'])))!;
    final id = g.id();
    const path = '/api/v1/admin/privacy-requests';
    server.on('GET $path', (_) => g.json(200, [
      {'requestId': id, 'kind': 'access', 'state': 'received', 'receivedAt': g.now(),
        'details': null, 'outcome': null, 'outcomeReason': null},
    ]));
    server.on('GET $path/$id/contact', (_) => g.json(200, {'requestId': id, 'email': _to}));
    await _mount(tester, s, privacy: true);
    await _tap(tester, 'contact-$id');
    await tester.tap(find.text('Écrire'));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('mail-subject')), 'Votre demande');
    await _tap(tester, 'reply-mail-text');
    expect(find.byKey(const Key('reply-mail-text-licence')), findsNothing);
    await _tap(tester, 'reply-mail-text-privacy');
    await _tap(tester, 'reply-mail-text-apply');
    expect(_field(tester, 'mail-text'), contains('« Mes données »'));
    expect(_field(tester, 'mail-to'), _to);
    expect(_field(tester, 'mail-subject'), 'Votre demande');
    expect(server.requests.where((r) => r.url.path == '$_base/messages' || r.url.path.endsWith('/closures')), isEmpty);
    expect(tester.takeException(), isNull);
  });
}

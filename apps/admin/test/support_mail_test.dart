import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/shell.dart';
import 'package:waka_admin/src/support_mail.dart';
import 'package:waka_admin/src/tasks.dart';

import 'governance_test.dart' as g;

const _base = '/api/v1/admin/support-mail';
final _thread = g.id(), _message = g.id(), _attachment = g.id(), _answer = g.id();

Map<String, Object?> _threadJson({String direction = 'in', int count = 1, bool verified = true}) => {
  'id': _thread, 'reference': 'K7M2QX9B', 'correspondent': 'herve.manga@gmail.com', 'subject': 'Remboursement de ma course',
  'lastMessageAt': '2026-12-13T09:05:00Z', 'lastDirection': direction, 'messageCount': count, 'verified': verified,
};

Map<String, Object?> _incoming({bool verified = true}) => {
  'id': _message, 'direction': 'in', 'subject': 'Remboursement de ma course',
  'text': 'Bonjour, ma course de mardi a été payée deux fois. <script>alert(1)</script> https://exemple.com/payer',
  'at': '2026-12-13T09:05:00Z', 'sentBy': null, 'state': null,
  'attachments': [{'id': _attachment, 'name': 'recu.png', 'type': 'image/png', 'size': 16}], 'refusedAttachments': 2,
  'verified': verified,
};

Map<String, Object?> _outgoing({String state = 'sent'}) => {
  'id': _answer, 'direction': 'out', 'subject': 'Re: Remboursement de ma course [#K7M2QX9B]',
  'text': 'Bonjour Hervé, le second paiement vous sera remboursé sous 48 heures.', 'at': '2026-12-13T09:20:00Z',
  'sentBy': 'amina.nkoulou@yahoo.fr', 'state': state, 'attachments': [], 'refusedAttachments': 0, 'verified': null,
};

final _png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52]);

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

void main() {
  test('boîte assistance : lecture stricte de ce que le serveur renvoie', () {
    final inbox = MailInbox.parse({'threads': [_threadJson()], 'next': null, 'canManageAccess': false});
    expect(inbox.threads.single.reference, 'K7M2QX9B');
    final conversation = MailConversation.parse({'thread': _threadJson(), 'messages': [_incoming(), _outgoing()]});
    expect(conversation.messages.first.incoming, isTrue);
    expect(conversation.messages.last.sentBy, 'amina.nkoulou@yahoo.fr');
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('un champ en plus', {..._incoming(), 'html': '<p>Bonjour</p>'}),
      ('un reçu ne porte pas de nom de membre', {..._incoming(), 'sentBy': 'amina.nkoulou@yahoo.fr'}),
      ('un reçu n’a pas d’état d’envoi', {..._incoming(), 'state': 'sent'}),
      ('un envoi a un état connu', _outgoing(state: 'queued')),
      ('un reçu dit si son adresse est vérifiée', {..._incoming(), 'verified': null}),
      ('un envoi n’a pas d’adresse à vérifier', {..._outgoing(), 'verified': true}),
      ('un envoi ne porte pas de pièce jointe', {..._outgoing(), 'attachments': _incoming()['attachments']}),
      ('pièce jointe d’un type refusé', {..._incoming(), 'attachments': [{'id': _attachment, 'name': 'page.html', 'type': 'text/html', 'size': 10}]}),
      ('pièce jointe trop grande', {..._incoming(), 'attachments': [{'id': _attachment, 'name': 'scan.pdf', 'type': 'application/pdf', 'size': 6000000}]}),
    ]) {
      expect(() => MailMessage.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
    expect(() => MailThread.parse({..._threadJson(), 'verified': 'oui'}), throwsA(isA<ResponseShapeError>()));
    expect(() => MailThread.parse({..._threadJson(), 'reference': 'K7M2QX9I'}), throwsA(isA<ResponseShapeError>()),
        reason: 'pas de I, O, 0 ni 1 dans une référence');
    expect(() => MailInbox.parse({'threads': [_threadJson()], 'next': 'page-2', 'canManageAccess': false}),
        throwsA(isA<ResponseShapeError>()));
    expect(mailAddressAccepted('Herve.Manga@Gmail.com'), isTrue);
    expect(mailAddressAccepted('paul@ouimoon.com'), isFalse, reason: 'jamais vers Ouimoon');
    expect(mailAddressAccepted('herve.manga@gmail.com\r\nBcc: espion@exemple.com'), isFalse);
    expect(mailSubjectAccepted('Votre dossier\r\nBcc: espion@exemple.com'), isFalse);
    expect(mailSubjectAccepted('Re: [#K7M2QX9B]'), isFalse, reason: 'la référence est ajoutée par le serveur');
    expect(mailTextAccepted('a' * 10001), isFalse);
    expect(mailBytesMatch('application/pdf', Uint8List.fromList(utf8.encode('<html><script>alert(1)</script>'))), isFalse);
    expect(mailBytesMatch('image/png', _png), isTrue);
  });

  testWidgets('boîte assistance : la section n’apparaît qu’avec l’accès', (tester) async {
    final (_, without, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    expect(sectionsFor(without), isNot(contains(AdminSection.supportMail)));
    final (_, member, _) = (await tester.runAsync(() => g.ready(['SUPPORT_MAIL'])))!;
    expect(sectionsFor(member), [AdminSection.supportMail]);
  });

  testWidgets('boîte assistance : lire en texte simple, répondre une seule fois, réessayer après un échec', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['SUPPORT_MAIL'])))!;
    server.on('GET $_base/threads', (_) => g.json(200, {'threads': [_threadJson()], 'next': null, 'canManageAccess': false}));
    server.on('GET $_base/threads/$_thread', (_) => g.json(200, {'thread': _threadJson(), 'messages': [_incoming()]}));
    server.on('GET $_base/attachments/$_attachment', (_) => http.Response.bytes(_png, 200, headers: {'content-type': 'image/png'}));
    server.on('POST $_base/threads/$_thread/replies', (_) => g.json(503, {'code': 'SERVICE_UNAVAILABLE'}, type: 'application/problem+json'));
    server.on('POST $_base/threads/$_thread/replies',
        (_) => g.json(200, {'threadId': _thread, 'messageId': _answer, 'state': 'sent', 'replay': false}));
    final saved = <String>[];
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(
        body: SupportMailPage(session: s, saver: (name, bytes) => saved.add(name)))));
    await _settle(tester);
    expect(find.text('herve.manga@gmail.com'), findsOneWidget);
    expect(find.byKey(const Key('mail-access')), findsNothing, reason: 'un membre ne donne pas l’accès');

    await tester.tap(find.byKey(ValueKey('mail-thread-$_thread')));
    await _settle(tester);
    // The script and the link are words on the screen, nothing else.
    expect(find.textContaining('<script>alert(1)</script> https://exemple.com/payer'), findsOneWidget);
    expect(find.textContaining('2 pièces jointes n’ont pas été gardées'), findsOneWidget);
    expect(find.textContaining('référence #K7M2QX9B'), findsOneWidget);
    expect(find.byKey(const Key('mail-unverified')), findsNothing, reason: 'adresse vérifiée par Cloudflare');

    await tester.enterText(find.byKey(const Key('mail-answer')), 'Bonjour Hervé, le second paiement vous sera remboursé.');
    await tester.pump();
    await tester.tap(find.byKey(const Key('mail-send')));
    await _settle(tester);
    expect(find.textContaining('L’e-mail n’est pas parti'), findsOneWidget);
    await tester.tap(find.byKey(const Key('mail-send')));
    await _settle(tester);
    final replies = server.requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/replies')).toList();
    expect(replies, hasLength(2));
    final first = jsonDecode(replies[0].body) as Map, second = jsonDecode(replies[1].body) as Map;
    expect(second['key'], first['key'], reason: 'le même e-mail, envoyé une seule fois par le serveur');
    expect(first.keys.toSet(), {'key', 'text'}, reason: 'jamais d’adresse choisie par la page pour une réponse');
    expect(find.textContaining('Réponse envoyée à herve.manga@gmail.com'), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('mail-attachment-$_attachment')));
    await _settle(tester);
    expect(find.text('Fermer'), findsOneWidget, reason: 'une image s’ouvre en aperçu');
    await tester.tap(find.text('Télécharger'));
    expect(saved, ['recu.png']);
  });

  testWidgets('boîte assistance : une adresse non vérifiée est signalée avant de répondre', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['SUPPORT_MAIL'])))!;
    server.on('GET $_base/threads', (_) => g.json(200, {'threads': [_threadJson(verified: false)], 'next': null, 'canManageAccess': false}));
    server.on('GET $_base/threads/$_thread', (_) => g.json(200, {'thread': _threadJson(verified: false), 'messages': [_incoming(verified: false)]}));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: SupportMailPage(session: s))));
    await _settle(tester);
    await tester.tap(find.byKey(ValueKey('mail-thread-$_thread')));
    await _settle(tester);
    expect(find.byKey(const Key('mail-unverified')), findsOneWidget);
    expect(find.textContaining('adresse non vérifiée'), findsOneWidget, reason: 'le message lui-même le dit aussi');
  });

  test('boîte assistance : une pièce jointe dont les premiers octets ne correspondent pas est refusée', () async {
    final (server, s, _) = await g.ready(['SUPPORT_MAIL']);
    server.on('GET $_base/attachments/$_attachment', (_) => http.Response.bytes(
        Uint8List.fromList(List.filled(16, 0x3C)), 200, headers: {'content-type': 'image/png'}));
    final attachment = MailAttachment.parse({'id': _attachment, 'name': 'recu.png', 'type': 'image/png', 'size': 16});
    await expectLater(s.api.supportAttachment(s.client!, s.clientRef, s.admin!, attachment), throwsA(isA<ApiProblem>()));
    server.on('GET $_base/attachments/$_attachment', (_) => http.Response.bytes(_png, 200, headers: {'content-type': 'text/html'}));
    await expectLater(s.api.supportAttachment(s.client!, s.clientRef, s.admin!, attachment), throwsA(isA<ApiProblem>()),
        reason: 'le type annoncé doit être celui de la pièce jointe');
  });

  testWidgets('boîte assistance : le chef donne l’accès à un membre de son service', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['SUPPORT_MAIL', 'TEAM', 'ASSISTANCE'])))!;
    final amina = g.id(), christian = g.id(), denis = g.id(), grant = g.id();
    // K119: on a break, nothing opens for him and nothing can be given to him.
    final rests = {'accountId': denis, 'email': 'denis.ngono@gmail.com', 'post': 'SERVICE_CLIENT', 'level': 'MEMBRE', 'grantId': null, 'grantedByYou': false,
      'mayChange': false, 'pausedAt': g.now()};
    Map<String, Object?> member(String id, String email, {String? grantId}) => {'accountId': id, 'email': email,
      'post': 'SERVICE_CLIENT', 'level': 'MEMBRE', 'grantId': grantId, 'grantedByYou': grantId != null, 'mayChange': true};
    server.on('GET $_base/threads', (_) => g.json(200, {'threads': [], 'next': null, 'canManageAccess': true}));
    server.on('GET $_base/access', (_) => g.json(200, {'superAdmin': false,
      'members': [member(amina, 'amina.nkoulou@yahoo.fr'), member(christian, 'christian.ndzana@gmail.com'), rests]}));
    server.on('GET $_base/access', (_) => g.json(200, {'superAdmin': false,
      'members': [member(amina, 'amina.nkoulou@yahoo.fr', grantId: grant), member(christian, 'christian.ndzana@gmail.com'), rests]}));
    server.on('POST $_base/access', (_) => g.json(200, member(amina, 'amina.nkoulou@yahoo.fr', grantId: grant)));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: SupportMailPage(session: s))));
    await _settle(tester);
    expect(find.text('Aucun e-mail pour l’instant.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('mail-access')));
    await _settle(tester);
    expect(find.textContaining('Ils ne peuvent pas le transmettre'), findsOneWidget);
    final resting = find.byKey(ValueKey('mail-member-$denis'));
    expect(find.descendant(of: resting, matching: find.textContaining('en pause, aucun accès ne marche')), findsOneWidget);
    expect(find.descendant(of: resting, matching: find.text('Donner')), findsNothing);
    await tester.tap(find.descendant(of: find.byKey(ValueKey('mail-member-$amina')), matching: find.text('Donner')));
    await _settle(tester);
    final post = server.requests.lastWhere((r) => r.method == 'POST' && r.url.path == '$_base/access');
    expect(jsonDecode(post.body), {'accountId': amina});
    expect(find.text('Accès donné à amina.nkoulou@yahoo.fr.'), findsOneWidget);
    expect(find.descendant(of: find.byKey(ValueKey('mail-member-$amina')), matching: find.text('Retirer')), findsOneWidget);
  });
}

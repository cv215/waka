import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/pages.dart';

import 'admin_layout_test.dart' show mount;
import 'admin_test.dart' show detailJson;
import 'governance_test.dart' as g;
import 'staff_notices_test.dart' show settle;

const _base = '/api/v1/admin/driver-applications';

Map<String, Object?> _missing(String app) {
  final detail = detailJson(app);
  // PH01 and PH02 are absent. PH03 to PH06 are present. The transport
  // licence is still to be confirmed and must not be requested.
  detail['photos'] = (detail['photos'] as List).skip(2).toList();
  final requirements = detail['requirements'] as List;
  detail['requirements'] = [
    <String, Object?>{...(requirements.first as Map).cast<String, Object?>(),
      'documentId': null, 'reviewState': null, 'validUntil': null},
    ...requirements.skip(1),
  ];
  return detail;
}

Future<g.Server> _open(WidgetTester tester, String app, Map<String, Object?> detail,
    {Size size = const Size(1200, 4200), double scale = 1}) async {
  final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
  server.on('GET $_base/$app', (_) => g.json(200, detail));
  server.on('POST $_base/$app/decisions', (_) => g.json(201, {'applicationId': app}));
  await mount(tester, ReviewPage(session: s, applicationId: app, onDone: () {}), size: size, scale: scale);
  return server;
}

Finder _line(String id) => find.byKey(Key('request-$id'));
bool? _checked(WidgetTester tester, String id) => tester.widget<CheckboxListTile>(_line(id)).value;
Finder get _field => find.widgetWithText(TextField, 'Explication pour le candidat (facultative)');
String _draft(WidgetTester tester) => tester.widget<TextField>(_field).controller!.text;
Finder get _save => find.widgetWithText(FilledButton, 'Enregistrer la décision');

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<Map<String, dynamic>> _send(WidgetTester tester, g.Server server, String app) async {
  expect(tester.widget<FilledButton>(_save).onPressed, isNotNull);
  await tester.ensureVisible(_save);
  await tester.tap(_save);
  await settle(tester);
  final request = server.requests.singleWhere((r) => r.method == 'POST' && r.url.path == '$_base/$app/decisions');
  final body = jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>;
  expect(body['expectedVersion'], 3);
  expect(body['action'], 'request_correction');
  expect(body.containsKey('waivers'), isFalse);
  expect(tester.takeException(), isNull);
  return body;
}

void main() {
  testWidgets('La demande ne cite que les éléments cochés et ne juge pas les pièces absentes', (tester) async {
    final app = g.id();
    final server = await _open(tester, app, _missing(app));
    expect(_checked(tester, 'all'), isTrue);
    expect(_checked(tester, 'doc-INSURANCE'), isTrue);
    expect(_checked(tester, 'photos'), isTrue);
    expect(_draft(tester), contains('Il manque 3 éléments'));
    expect(_draft(tester), isNot(contains('manquant, à envoyer')));
    expect(_line('doc-TRANSPORT_LICENCE'), findsNothing);
    expect(_draft(tester), isNot(contains('Licence de transport')));
    await _tap(tester, _line('photos'));
    expect(_checked(tester, 'all'), isNull);
    expect(_draft(tester), contains('Attestation d’assurance'));
    expect(_draft(tester), isNot(contains('Photo «')));
    await _tap(tester, _line('expand-photos'));
    expect(_line('photo-PH03'), findsNothing);
    await _tap(tester, _line('photo-PH01'));
    expect(_checked(tester, 'photos'), isNull);
    expect(_checked(tester, 'photo-PH02'), isFalse);
    await _tap(tester, _line('doc-INSURANCE'));
    final draft = _draft(tester);
    expect(draft, contains('Photo « Avant »'));
    expect(draft, isNot(contains('Arrière')));
    expect(draft, isNot(contains('assurance')));
    final body = await _send(tester, server, app);
    expect(body['details'], draft);
    expect(body['reasonCode'], 'MISSING_ITEMS');
    expect(body['photoDecisions'], isEmpty);
    expect(body['documentDecisions'], isEmpty);
  });

  testWidgets('Tout décocher bloque une demande vide et ne rend pas le dossier approuvable', (tester) async {
    final app = g.id();
    final server = await _open(tester, app, _missing(app));
    await _tap(tester, _line('all'));
    expect(_checked(tester, 'all'), isFalse);
    expect(_checked(tester, 'photos'), isFalse);
    expect(_checked(tester, 'doc-INSURANCE'), isFalse);
    expect(_draft(tester), isEmpty);
    expect(tester.widget<FilledButton>(_save).onPressed, isNull);
    expect(find.text('Coche un élément ou écris une demande.'), findsOneWidget);
    await _tap(tester, find.text('Approuver'));
    expect(_line('all'), findsNothing);
    expect(tester.widget<FilledButton>(_save).onPressed, isNull);
    await _tap(tester, find.text('Demander une correction'));
    expect(_checked(tester, 'all'), isFalse);
    await _tap(tester, _line('all'));
    expect(_checked(tester, 'photos'), isTrue);
    expect(_checked(tester, 'doc-INSURANCE'), isTrue);
    expect(_draft(tester), contains('Attestation d’assurance'));
    expect(tester.widget<FilledButton>(_save).onPressed, isNotNull);
    expect(server.requests.where((r) => r.url.path.endsWith('/decisions')), isEmpty);
  });

  testWidgets('Une correction décochée disparaît du POST et son motif revient si on la recoche', (tester) async {
    final app = g.id();
    final detail = detailJson(app, toConfirm: false);
    final document = ((detail['requirements'] as List).first as Map)['documentId'];
    final photo = ((detail['photos'] as List).first as Map)['fileId'];
    final server = await _open(tester, app, detail);
    final correction = find.widgetWithText(ChoiceChip, 'À corriger');
    await _tap(tester, correction.last);
    final reason = find.descendant(
        of: find.byWidgetPredicate((w) => w is InputDecorator && w.decoration.labelText == 'Motif de correction'),
        matching: find.byType(DropdownButton<String>));
    await _tap(tester, reason);
    await _tap(tester, find.text('Pas la pièce demandée · DOCUMENT_WRONG_TYPE').last);
    await _tap(tester, _line('fix-$document'));
    expect(_checked(tester, 'fix-$document'), isFalse);
    expect(tester.widget<FilledButton>(_save).onPressed, isNull);
    await _tap(tester, _line('fix-$document'));
    expect(tester.widget<DropdownButton<String>>(reason).value, 'DOCUMENT_WRONG_TYPE');
    expect(_draft(tester), contains('ce n’est pas la pièce demandée'));
    await _tap(tester, correction.first);
    await _tap(tester, _line('fix-$document'));
    expect(_checked(tester, 'fix-$photo'), isTrue);
    final body = await _send(tester, server, app);
    expect(body['reasonCode'], 'PHOTO_UNUSABLE');
    expect(body['documentDecisions'], isEmpty, reason: 'une omission ne vaut ni validation ni correction');
    expect(body['photoDecisions'], [
      {'fileId': photo, 'view': 'PH01', 'result': 'to_correct', 'reasonCode': 'PHOTO_UNUSABLE'},
    ]);
    expect(body['details'], contains('Photo « Avant »'));
    expect(body['details'], isNot(contains('assurance')));
  });

  testWidgets('Une réponse personnalisée reste intacte et impose une relecture si la sélection change', (tester) async {
    final app = g.id();
    final server = await _open(tester, app, _missing(app));
    const text = 'Ajoute uniquement ton attestation d’assurance dans l’application.';
    await tester.enterText(_field, text);
    await tester.pump();
    await _tap(tester, _line('photos'));
    expect(_draft(tester), text);
    expect(find.textContaining('La sélection a changé'), findsOneWidget);
    expect(tester.widget<FilledButton>(_save).onPressed, isNull);
    expect(server.requests.where((r) => r.url.path.endsWith('/decisions')), isEmpty);
    await _tap(tester, find.text('Garder mon texte'));
    expect(find.textContaining('La sélection a changé'), findsNothing);
    final body = await _send(tester, server, app);
    expect(body['details'], text);
  });

  testWidgets('Une note ajoutée est conservée pendant le choix des informations du véhicule', (tester) async {
    final app = g.id();
    final detail = _missing(app);
    final application = detail['application'] as Map;
    application['missingVehicleFields'] = ['brand', 'year'];
    final server = await _open(tester, app, detail);
    const note = 'Merci de bien vérifier l’année.';
    await tester.enterText(_field, '${_draft(tester)}\n$note');
    await tester.pump();
    await _tap(tester, _line('expand-vehicle'));
    await _tap(tester, _line('field-brand'));
    expect(_checked(tester, 'vehicle'), isNull);
    await _tap(tester, _line('photos'));
    await _tap(tester, _line('doc-INSURANCE'));
    final body = await _send(tester, server, app);
    expect(body['details'], allOf(contains('Véhicule : Année'), isNot(contains('Marque')), endsWith(note)));
  });

  testWidgets('320 px et texte agrandi · détailler et sélectionner une photo', (tester) async {
    final app = g.id();
    await _open(tester, app, _missing(app), size: const Size(320, 568), scale: 1.3);
    final page = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(_line('expand-photos'), 200, scrollable: page);
    await _tap(tester, _line('expand-photos'));
    await _tap(tester, _line('photo-PH01'));
    expect(_checked(tester, 'photos'), isNull);
    expect(_checked(tester, 'photo-PH01'), isFalse);
    expect(_checked(tester, 'photo-PH02'), isTrue);
    await tester.scrollUntilVisible(_save, 180, scrollable: page);
    expect(_save.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

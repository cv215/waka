import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/founder_notes_page.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/pages.dart';

import 'governance_test.dart' as g;

const _text = '''# Carnet du fondateur

## 2. Ce que SasPay nous prend

| Opération | MTN | Orange |
|---|---|---|
| Encaissement | 3,5 % | 3,5 % |

- Le client ne paie **jamais** de frais.
  - sous-point
1. Minimum de retrait à 2 000 F ?

<script>alert(1)</script> [lien](https://exemple.cm)
''';

void main() {
  test('lecture stricte du carnet', () {
    final notes = FounderNotes.parse({'present': true, 'text': _text, 'updatedAt': g.now()});
    expect(notes.present, isTrue);
    expect(FounderNotes.parse({'present': false, 'text': '', 'updatedAt': null}).present, isFalse);
    for (final bad in [
      {'present': true, 'text': _text},
      {'present': true, 'text': _text, 'updatedAt': null},
      {'present': false, 'text': 'x', 'updatedAt': null},
      {'present': false, 'text': '', 'updatedAt': g.now()},
      {'present': 'oui', 'text': '', 'updatedAt': null},
      {'present': true, 'text': 'a' * (FounderNotes.maxChars + 1), 'updatedAt': g.now()},
      {'present': true, 'text': _text, 'updatedAt': g.now(), 'path': '/etc/waka'},
    ]) {
      expect(() => FounderNotes.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  testWidgets('le super administrateur lit son carnet, mis en forme et sans rien interpréter', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET /api/v1/admin/founder-notes', (_) => g.json(200, {'present': true, 'text': _text, 'updatedAt': g.now()}));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: FounderNotesPage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Carnet du fondateur'), findsOneWidget);
    expect(find.text('2. Ce que SasPay nous prend'), findsOneWidget);
    expect(find.text('Encaissement'), findsOneWidget);
    expect(find.text('3,5 %'), findsNWidgets(2));
    expect(find.textContaining('---'), findsNothing);
    expect(find.text('Le client ne paie jamais de frais.'), findsOneWidget);
    expect(find.text('sous-point'), findsOneWidget);
    expect(find.text('1.'), findsOneWidget);
    expect(find.text('<script>alert(1)</script> [lien](https://exemple.cm)'), findsOneWidget);
    expect(find.textContaining('Visible par le fondateur et par qui il en a donné l’accès'), findsOneWidget);
    final request = server.requests.lastWhere((r) => r.url.path == '/api/v1/admin/founder-notes');
    expect(request.headers['X-Waka-Admin-Session'], g.adminToken);
  });

  testWidgets('fondateur, 22 décembre (« une checklist dans mon côté admin ») : fait et à faire se distinguent, en mots aussi', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) => ListView(children: markdownBlocks(context,
        '- [ ] Trouver **12 testeurs**\n- [x] Compte Play Console\n- [autre] une ligne ordinaire'))))));
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
    expect(find.byIcon(Icons.check_box), findsOneWidget);
    expect(find.text('Trouver 12 testeurs', findRichText: true), findsOneWidget);
    expect(find.text('•'), findsOneWidget, reason: 'une ligne ordinaire garde son point');
    expect(find.bySemanticsLabel(RegExp('À faire')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Fait')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('carnet absent : un message simple', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET /api/v1/admin/founder-notes', (_) => g.json(200, {'present': false, 'text': '', 'updatedAt': null}));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: FounderNotesPage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pas encore de carnet'), findsOneWidget);
  });

  testWidgets('un agent sans accès super administrateur ne voit pas l’onglet et ne le demande jamais', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['FINANCE', 'AUDIT'])))!;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Workspace(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Carnet du fondateur'), findsNothing);
    expect(server.requests.where((r) => r.url.path.contains('founder-notes')), isEmpty);
  });
}

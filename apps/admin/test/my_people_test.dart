import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/commercials_models.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/my_people_page.dart';
import 'package:waka_admin/src/qr_square.dart';
import 'package:waka_admin/src/shell.dart' show sectionsFor;
import 'package:waka_admin/src/tasks.dart' show AdminSection;

import 'governance_test.dart' as g;

const _path = '/api/v1/admin/prospecting';

Map<String, Object?> person(String? name, {String side = 'driver', String step = 'registered', bool kept = true, bool closed = false, String at = '2027-01-01T23:30:00Z'}) =>
    {'name': name, 'nameKept': kept, 'closed': closed, 'side': side, 'step': step, 'linkedAt': at};

Map<String, Object?> mine(List<Object?> people, {bool active = true, int drivers = 3, int clients = 2, int month = 1, bool more = false}) => {
  'name': 'Serge Ndongo', 'city': 'DOUALA', 'code': 'KRTWPQ', 'active': active, 'drivers': drivers, 'driversSent': drivers == 0 ? 0 : 2, 'driversApproved': drivers == 0 ? 0 : 1,
  'clients': clients, 'clientsRidden': clients == 0 ? 0 : 1, 'monthDrivers': month, 'monthClients': 0, 'people': people, 'more': more};

/// K119: « dans leur espace ils peuvent voir le nom des personnes qu'ils ont enregistré et leur nombre ».
void main() {
  Future<g.Server> open(WidgetTester tester, Object? Function() answer, {Size size = const Size(1000, 1800), double scale = 1, bool dark = true}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    AdminColors.dark = dark;
    addTearDown(() => AdminColors.dark = true);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['PROSPECTION'])))!;
    server.on('GET $_path', (_) { final a = answer(); return a == null ? g.problem(503, 'SERVICE_UNAVAILABLE') : g.json(200, a); });
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: Scaffold(body: MyPeoplePage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    return server;
  }

  test('sa page est la première, et il n’a aucune autre rubrique de travail', () async {
    final (_, s, _) = await g.ready(['PROSPECTION']);
    expect(sectionsFor(s).first, AdminSection.prospecting);
    expect(sectionsFor(s).toSet().difference({AdminSection.prospecting, AdminSection.messages}), isEmpty);
    final (_, other, _) = await g.ready(['ADMISSION', 'FINANCE', 'TEAM']);
    expect(sectionsFor(other), isNot(contains(AdminSection.prospecting)));
  });

  test('lecture stricte : rien de plus qu’un prénom et une initiale n’est accepté', () {
    expect(MyPeople.parse(mine([person('Amina N.')])).people.single.name, 'Amina N.');
    for (final bad in [
      mine([{...person('Amina N.'), 'accountId': g.id()}]), mine([{...person('Amina N.'), 'phone': '699'}]), mine([person('Amina N.', side: 'guest')]), mine([person('Amina N.', closed: true)]),
      mine([person('Amina N.', step: 'rich')]), {...mine([]), 'code': 'KRTWP0'}, {...mine([]), 'drivers': -1}, {...mine([]), 'email': 'serge.ndongo@gmail.com'},
    ]) {
      expect(() => MyPeople.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  testWidgets('le nombre, les noms, les chauffeurs et les clients à part, et ses deux QR', (tester) async {
    await open(tester, () => mine([person('Paul E.', step: 'approved'), person('Amina N.', side: 'client', step: 'ridden'), person(null, kept: false), person(null, side: 'client'), person(null, closed: true)]));
    expect(find.text('5'), findsWidgets);
    expect(find.text('personnes inscrites avec ton code'), findsOneWidget);
    expect(find.text('Dont 1 ce mois-ci.'), findsOneWidget);
    expect(find.text('3 chauffeurs'), findsOneWidget);
    expect(find.text('2 dossiers envoyés · 1 validé'), findsOneWidget);
    expect(find.text('2 clients'), findsOneWidget);
    expect(find.text('1 a fait sa première course'), findsOneWidget);
    expect(find.text('Inscrit avec l’ancienne version, sans son nom'), findsOneWidget);
    expect(find.text('Nom pas encore écrit'), findsOneWidget);
    expect(find.text('Compte fermé'), findsOneWidget);
    expect(find.text('Chauffeur · inscrit le 02/01/2027'), findsWidgets, reason: '23 h 30 UTC : déjà le 2 au Cameroun');
    expect(tester.widget<QrSquare>(find.byType(QrSquare)).data, 'https://chauffeur.ouimoon.com/?c=KRTWPQ');
    await tester.tap(find.descendant(of: find.byType(SegmentedButton<bool>), matching: find.text('Client')));
    await tester.pumpAndSettle();
    expect(tester.widget<QrSquare>(find.byType(QrSquare)).data, 'https://ouimoon.com/inscription?c=KRTWPQ');
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Clients'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Clients'));
    await tester.pumpAndSettle();
    expect(find.text('Amina N.'), findsOneWidget);
    expect(find.text('Paul E.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sur un téléphone : les états alignés à droite, la date sur une seule ligne', (tester) async {
    await open(tester, () => mine([person('Ines T.', side: 'client', step: 'ridden'), person('Henri B.', step: 'approved'), person('Grace A.', side: 'client')]), size: const Size(560, 900)); // the font of the tests is wider than the real one
    await tester.scrollUntilVisible(find.text('Grace A.'), 120, scrollable: find.byType(Scrollable).first);
    final ends = [for (final word in ['Première course faite', 'Validé', 'Inscrit']) tester.getTopRight(find.text(word)).dx];
    expect(ends.toSet().length, 1, reason: '$ends');
    expect(tester.getSize(find.textContaining('inscrit le').last).height, lessThan(24), reason: 'la date ne se coupe pas en deux');
  });

  testWidgets('personne encore : quoi faire ; code en pause : dit, sans QR', (tester) async {
    await open(tester, () => mine([], drivers: 0, clients: 0, month: 0, active: false));
    expect(find.textContaining('Montre ton QR ou donne ton code'), findsOneWidget);
    expect(find.text('Personne ce mois-ci.'), findsOneWidget);
    expect(find.text('Ton code ne compte plus personne pour le moment.'), findsOneWidget);
    expect(find.byType(QrSquare), findsNothing);
  });

  testWidgets('une panne se dit, et « Réessayer » relit', (tester) async {
    var down = true;
    final server = await open(tester, () => down ? null : mine([person('Paul E.')]));
    expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
    down = false;
    await tester.tap(find.text('Réessayer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Paul E.'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path == _path).every((r) => r.url.query.isEmpty), isTrue, reason: 'il ne demande jamais les inscrits d’un autre');
  });

  for (final (size, scale, dark) in const [(Size(280, 653), 1.0, true), (Size(320, 568), 1.3, false), (Size(360, 640), 1.0, true), (Size(430, 932), 1.0, false), (Size(844, 390), 1.0, true), (Size(1280, 800), 1.0, false)]) {
    testWidgets('${size.width.toInt()} × ${size.height.toInt()}, texte × $scale, ${dark ? 'sombre' : 'clair'} : rien ne déborde', (tester) async {
      await open(tester, () => mine([for (var i = 0; i < 12; i++) person('Marie-Bernadette N.', side: i.isEven ? 'driver' : 'client', step: i.isEven ? 'sent' : 'ridden')],
          drivers: 1234, clients: 987, month: 45, more: true), size: size, scale: scale, dark: dark);
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(find.textContaining('Les 300 plus récents'), 200, scrollable: find.byType(Scrollable).first);
      expect(tester.takeException(), isNull);
    });
  }
}

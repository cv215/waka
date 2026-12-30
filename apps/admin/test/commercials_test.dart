import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/commercials_models.dart';
import 'package:waka_admin/src/commercials_page.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/qr_square.dart';

import 'governance_test.dart' as g;

final _emile = g.id();

Map<String, Object?> commercial({String? id, String name = 'Emile Mballa', bool active = true, int registered = 5, int sent = 3, int approved = 2, int toCheck = 0}) => {
  'id': id ?? _emile, 'name': name, 'city': 'YAOUNDE', 'code': 'EMBRGA', 'active': active, 'createdAt': '2026-12-02T08:00:00Z',
  'registered': registered, 'sent': sent, 'approved': approved, 'toCheck': toCheck, 'allRegistered': registered + 4, 'allSent': sent + 4, 'allApproved': approved + 1,
};

Map<String, Object?> month(List<Object?> commercials, {String month = '2026-12', bool mayManage = true, bool mayReadDrivers = true}) => {
  'month': month, 'commercials': commercials, 'mayManage': mayManage, 'mayReadDrivers': mayReadDrivers,
  'sources': [{'source': 'FRIEND', 'count': 3}, {'source': 'COMMERCIAL', 'count': 9}, {'source': 'SKIPPED', 'count': 2}],
};

Map<String, Object?> driver({String? name = 'Paul Etoa', String? category = 'taxi', String? state = 'approved', String? sentAt = '2026-12-05T10:00:00Z',
    String? approvedAt = '2026-12-06T23:30:00Z', String account = 'open', bool sameCar = false}) => {
  'accountId': g.id(), 'name': name, 'category': category, 'fileState': state, 'account': account, 'sameCar': sameCar, 'linkedAt': '2026-12-04T09:00:00Z', 'sentAt': sentAt, 'approvedAt': approvedAt,
};

void main() {
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
  }

  Future<g.Server> open(WidgetTester tester, List<String> functions, List<Object?> answers, {Size size = const Size(1200, 1800), double scale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(functions)))!;
    for (final a in answers) { server.on('GET /api/v1/admin/commercials/months/2026-12', (_) => g.json(200, a)); }
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
      home: Scaffold(body: CommercialsPage(session: s, clock: () => DateTime.utc(2026, 12, 24))),
    ));
    await settle(tester);
    return server;
  }

  test('lecture stricte : un compte impossible ou un champ de trop est refusé', () {
    expect(CommercialMonth.parse(month([commercial()])).commercials.single.approved, 2);
    for (final bad in <Map<String, Object?>>[
      month([{...commercial(), 'phone': '699'}]),
      month([{...commercial(), 'code': 'EMBRG0'}]),
      month([{...commercial(), 'registered': 99}]),
      month([{...commercial(), 'approved': -1}]),
      month([{...commercial(), 'city': 'PARIS'}]),
      month([commercial(toCheck: 3)]),
      month([], month: '2026-13'),
      {...month([]), 'sources': [{'source': 'RADIO', 'count': 1}]},
    ]) {
      expect(() => CommercialMonth.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
    expect(CommercialDriver.parse(driver()).standing, 'Validé');
    expect(CommercialDriver.parse(driver(category: null, state: null, sentAt: null, approvedAt: null)).standing, 'Inscrit, pas de dossier');
    expect(CommercialDriver.parse(driver(state: 'correction_requested', approvedAt: null)).standing, 'Correction demandée');
    expect(() => CommercialDriver.parse(driver(category: null)), throwsA(isA<ResponseShapeError>()));
  });

  test('le lien du QR ouvre le site chauffeur avec le code', () => expect(commercialLink('EMBRGA'), 'https://chauffeur.ouimoon.com/?c=EMBRGA'));

  testWidgets('le fondateur crée un commercial, voit son QR, ses chauffeurs, puis l’arrête', (tester) async {
    final server = await open(tester, ['HABILITATIONS', 'PROMOTION_APPROVAL', 'ADMISSION'],
        [month([]), month([commercial(registered: 0, sent: 0, approved: 0)]), month([commercial(active: false)])]);
    expect(find.textContaining('Aucun commercial pour l’instant'), findsOneWidget);
    server.on('POST /api/v1/admin/commercials', (_) => g.json(200, commercial(registered: 0, sent: 0, approved: 0)));
    server.on('GET /api/v1/admin/commercials/$_emile/drivers', (_) => g.json(200, {'drivers': [driver(), driver(name: null, state: 'submitted', approvedAt: null)], 'more': false}));
    server.on('POST /api/v1/admin/commercials/$_emile/changes', (_) => g.json(200, commercial(active: false)));

    await tester.tap(find.text('Nouveau commercial'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Emile');
    await tester.tap(find.text('Créer son code'));
    await tester.pump();
    expect(find.text('Son prénom et son nom, sans chiffre.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '  Emile   Mballa ');
    await tester.tap(find.text('Créer son code'));
    await settle(tester);
    final sent = jsonDecode(server.requests.lastWhere((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/commercials').body) as Map<String, dynamic>;
    expect(uuidPattern.hasMatch(sent.remove('commercialId') as String), isTrue);
    expect(sent, {'name': 'Emile Mballa', 'city': 'YAOUNDE'});
    expect(tester.widget<QrSquare>(find.byType(QrSquare)).data, 'https://chauffeur.ouimoon.com/?c=EMBRGA');
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();
    expect(find.text('Aucun chauffeur validé ce mois-ci.'), findsOneWidget);

    await tester.tap(find.text('Voir ses chauffeurs'));
    await settle(tester);
    expect(find.text('Paul Etoa'), findsOneWidget);
    expect(find.text('Validé le 07/12/2026'), findsOneWidget, reason: '23 h 30 UTC : déjà le 7 au Cameroun');
    expect(find.text('Sans nom'), findsOneWidget);
    expect(find.text('Dossier à examiner'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Arrêter'));
    await tester.pumpAndSettle();
    expect(find.text('Arrêter Emile Mballa\u00a0?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Arrêter'));
    await settle(tester);
    expect(jsonDecode(server.requests.lastWhere((r) => r.url.path.endsWith('/changes')).body), {'action': 'stop'});
    expect(find.text('Arrêté'), findsOneWidget);
    expect(find.text('Son QR'), findsNothing, reason: 'un code arrêté ne se distribue plus');
    expect(find.text('Reprendre'), findsOneWidget);
  });

  testWidgets('un compte suspendu ou une voiture en double se voit avant de payer', (tester) async {
    final server = await open(tester, ['HABILITATIONS', 'PROMOTION_APPROVAL', 'ADMISSION'], [month([commercial(toCheck: 2)])], size: const Size(320, 900), scale: 1.3);
    expect(find.text('2 validés à vérifier avant de payer'), findsOneWidget);
    server.on('GET /api/v1/admin/commercials/$_emile/drivers', (_) => g.json(200, {'drivers': [driver(sameCar: true, account: 'suspended'), driver(name: null, account: 'closed')], 'more': false}));
    await tester.ensureVisible(find.text('Voir ses chauffeurs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Voir ses chauffeurs'));
    await settle(tester);
    for (final doubt in ['Compte suspendu', 'Même voiture qu’un autre compte', 'Compte fermé']) { expect(find.text(doubt), findsOneWidget); }
    expect(find.textContaining('deux chauffeurs peuvent partager un taxi'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('les finances lisent les comptes, sans noms de chauffeurs ni création', (tester) async {
    await open(tester, ['FINANCE', 'PROMOTION_APPROVAL'], [month([commercial()], mayManage: false, mayReadDrivers: false)]);
    expect(find.text('2 chauffeurs validés ce mois-ci.'), findsOneWidget);
    expect(find.text('Depuis le début : 3 validés, 7 envoyés, 9 inscrits.'), findsOneWidget);
    for (final hidden in ['Nouveau commercial', 'Voir ses chauffeurs', 'Arrêter']) { expect(find.text(hidden), findsNothing); }
    expect(find.text('2 personnes ont passé la question.'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Un commercial')).dy, lessThan(tester.getTopLeft(find.text('Un proche')).dy));
    expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_left)).onPressed, isNull, reason: 'rien avant décembre 2026');
    expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_right)).onPressed, isNull);
  });

  for (final size in const [Size(320, 568), Size(390, 844), Size(844, 390)]) {
    testWidgets('la page et le QR tiennent sur ${size.width.toInt()} × ${size.height.toInt()}, texte agrandi', (tester) async {
      await open(tester, ['HABILITATIONS', 'PROMOTION_APPROVAL', 'ADMISSION'],
          [month([commercial(name: 'Marie-Bernadette Ngo Bassong Epse Atangana', registered: 1234, sent: 999, approved: 888)])], size: size, scale: 1.3);
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(find.text('Son QR'), 120, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.text('Son QR'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Son QR'));
      await tester.pumpAndSettle();
      expect(find.byType(QrSquare), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

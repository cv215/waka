import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/commercials_models.dart';
import 'package:waka_admin/src/commercials_page.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/prospector_code.dart';
import 'package:waka_admin/src/qr_square.dart';

import 'governance_test.dart' as g;
import 'team_fixtures.dart' as f;

final _emile = g.id();

Map<String, Object?> commercial({String? id, String name = 'Emile Mballa', bool active = true, int registered = 5, int sent = 3, int approved = 2, int toCheck = 0,
    String holder = 'NONE', String? accountId, int clients = 7, int ridden = 1}) => {
  'id': id ?? _emile, 'name': name, 'city': 'YAOUNDE', 'code': 'EMBRGA', 'active': active, 'holder': holder, 'accountId': accountId, 'createdAt': '2026-12-02T08:00:00Z',
  'registered': registered, 'sent': sent, 'approved': approved, 'toCheck': toCheck, 'allRegistered': registered + 4, 'allSent': sent + 4, 'allApproved': approved + 1,
  'clients': clients, 'clientsRidden': ridden, 'allClients': clients + 20, 'allClientsRidden': ridden + 8,
};

Map<String, Object?> month(List<Object?> commercials, {String month = '2026-12', bool mayManage = true, bool mayReadDrivers = true}) => {
  'month': month, 'commercials': commercials, 'mayManage': mayManage, 'mayReadDrivers': mayReadDrivers,
  'sources': [{'source': 'FRIEND', 'count': 3}, {'source': 'COMMERCIAL', 'count': 9}, {'source': 'SKIPPED', 'count': 2}],
};

Map<String, Object?> driver({String? name = 'Paul Etoa', String? category = 'taxi', String? state = 'approved', String? sentAt = '2026-12-05T10:00:00Z',
    String? approvedAt = '2026-12-06T23:30:00Z', String account = 'open', bool sameCar = false, String side = 'driver', String? firstRideAt, String? id}) => {
  'accountId': id ?? g.id(), 'name': name, 'category': category, 'fileState': state, 'account': account, 'sameCar': sameCar, 'linkedAt': '2026-12-04T09:00:00Z', 'sentAt': sentAt, 'approvedAt': approvedAt,
  'side': side, 'firstRideAt': firstRideAt,
};

Map<String, Object?> client({String? name = 'Amina Nkoulou', String? firstRideAt}) =>
    driver(name: name, category: null, state: null, sentAt: null, approvedAt: null, side: 'client', firstRideAt: firstRideAt);

void main() {
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
  }

  Future<g.Server> open(WidgetTester tester, List<String> functions, List<Object?> answers, {Size size = const Size(1200, 1800), double scale = 1, Map<String, Object?>? team}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(functions)))!;
    for (final a in answers) { server.on('GET /api/v1/admin/commercials/months/2026-12', (_) => g.json(200, a)); }
    if (team != null) server.on('GET /api/v1/admin/team', (_) => g.json(200, team));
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
      month([commercial(holder: 'GONE')]),
      month([commercial(accountId: 'serge')]),
      month([commercial(holder: 'LEFT', active: false, accountId: g.id())]),
      month([commercial(clients: 0, ridden: 20)]),
      month([], month: '2026-13'),
      {...month([]), 'sources': [{'source': 'RADIO', 'count': 1}]},
    ]) {
      expect(() => CommercialMonth.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
    expect(CommercialDriver.parse(driver()).standing, 'Validé');
    expect(CommercialDriver.parse(driver(category: null, state: null, sentAt: null, approvedAt: null)).standing, 'Inscrit, pas de dossier');
    expect(CommercialDriver.parse(driver(state: 'correction_requested', approvedAt: null)).standing, 'Correction demandée');
    expect(() => CommercialDriver.parse(driver(category: null)), throwsA(isA<ResponseShapeError>()));
    expect(CommercialDriver.parse(client()).standing, 'Inscrit, pas encore de course');
    expect(CommercialDriver.parse(client(firstRideAt: '2026-12-09T10:00:00Z')).standing, 'Première course faite');
    expect(() => CommercialDriver.parse(driver(side: 'client')), throwsA(isA<ResponseShapeError>()), reason: 'un client n’a pas de dossier');
  });

  test('le lien du QR ouvre le site chauffeur, ou l’inscription d’un client, avec le code', () {
    expect(commercialLink('EMBRGA'), 'https://chauffeur.ouimoon.com/?c=EMBRGA');
    expect(commercialLink('EMBRGA', client: true), 'https://ouimoon.com/inscription?c=EMBRGA');
  });

  testWidgets('le fondateur nomme un prospecteur qui a un compte ; un refus reste dans la fenêtre', (tester) async {
    final server = await open(tester, ['HABILITATIONS', 'PROMOTION_APPROVAL', 'ADMISSION', 'TEAM'], [month([commercial(), commercial(id: g.id(), name: 'Rose Nkoulou', holder: 'WORKING')])],
        team: f.team([], assignable: [f.assignable('PROSPECTEUR'), f.assignable('MARKETING')]));
    expect(find.text('Sans compte'), findsOneWidget, reason: 'Emile d’avant ; Rose travaille : rien à signaler');
    expect(find.text('Relier à son compte'), findsOneWidget);
    expect(find.text('Arrêter'), findsOneWidget, reason: 'un prospecteur avec un compte se met en pause sur sa fiche');
    server.on('POST /api/v1/admin/team/invitations', (_) => g.problem(409, 'ACCOUNT_REQUIRED'));
    server.on('POST /api/v1/admin/team/invitations', (_) => g.json(201, {'invitationId': g.id(), 'email': 'serge.ndongo@gmail.com', 'post': 'PROSPECTEUR', 'level': 'MEMBRE',
      'createdAt': g.now(), 'expiresAt': g.now(), 'state': 'pending', 'cancellable': true}));
    await tester.tap(find.text('Nommer un prospecteur'));
    await tester.pumpAndSettle();
    expect(find.textContaining('doit déjà avoir un compte Ouimoon'), findsOneWidget);
    expect(find.text('Poste proposé'), findsNothing, reason: 'le poste est déjà choisi');
    await tester.enterText(find.byType(TextField), 'Serge.Ndongo@gmail.com');
    await tester.tap(find.text('Envoyer l’invitation'));
    await settle(tester);
    expect(find.text('Choisis sa ville.'), findsOneWidget, reason: 'aucune ville choisie à sa place');
    expect(server.requests.where((r) => r.url.path.endsWith('/invitations')), isEmpty);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Douala'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Envoyer l’invitation'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsOneWidget, reason: 'la fenêtre reste ouverte avec la raison');
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.byIcon(Icons.error_outline_rounded)), findsOneWidget);
    await tester.tap(find.text('Envoyer l’invitation'));
    await settle(tester);
    expect(jsonDecode(server.requests.lastWhere((r) => r.url.path.endsWith('/invitations')).body),
        {'email': 'serge.ndongo@gmail.com', 'post': 'PROSPECTEUR', 'level': 'MEMBRE', 'city': 'DOUALA'});
    expect(find.textContaining('Son code marchera dès qu’il l’aura acceptée.'), findsOneWidget);

    await tester.tap(find.text('Relier à son compte'));
    await tester.pumpAndSettle();
    expect(find.text('Relier Emile Mballa à son compte'), findsOneWidget);
    expect(find.textContaining('Il garde son code EMBRGA'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'emile.mballa@gmail.com');
    await tester.tap(find.text('Envoyer l’invitation'));
    await settle(tester);
    expect(jsonDecode(server.requests.lastWhere((r) => r.url.path.endsWith('/invitations')).body),
        {'email': 'emile.mballa@gmail.com', 'post': 'PROSPECTEUR', 'level': 'MEMBRE', 'commercialId': _emile});
    expect(tester.takeException(), isNull);
  });

  testWidgets('ses deux QR, ses chauffeurs et ses clients à part, puis l’arrêt d’un ancien sans compte', (tester) async {
    final server = await open(tester, ['HABILITATIONS', 'PROMOTION_APPROVAL', 'ADMISSION'], [month([commercial()]), month([commercial(active: false)])]);
    expect(find.text('Nommer un prospecteur'), findsNothing, reason: 'sans l’accès Équipe, personne à nommer');
    expect(find.text('Inscrits ce mois-ci : 5\u00a0chauffeurs, 7\u00a0clients.'), findsOneWidget);
    expect(find.text('Première course'), findsOneWidget, reason: 'une seule : au singulier');
    expect(find.text('Premières courses'), findsNothing);
    server.on('GET /api/v1/admin/commercials/$_emile/drivers', (_) => g.json(200, {'drivers': [driver(), driver(name: null, state: 'submitted', approvedAt: null),
      client(firstRideAt: '2026-12-09T23:30:00Z')], 'more': false}));
    server.on('POST /api/v1/admin/commercials/$_emile/changes', (_) => g.json(200, commercial(active: false)));
    await tester.tap(find.text('Son QR'));
    await tester.pumpAndSettle();
    expect(tester.widget<QrSquare>(find.byType(QrSquare)).data, 'https://chauffeur.ouimoon.com/?c=EMBRGA');
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Client')));
    await tester.pumpAndSettle();
    expect(tester.widget<QrSquare>(find.byType(QrSquare)).data, 'https://ouimoon.com/inscription?c=EMBRGA');
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Voir ses inscrits'));
    await settle(tester);
    expect(find.text('Chauffeurs (2)'), findsOneWidget);
    expect(find.text('Paul Etoa'), findsOneWidget);
    expect(find.text('Amina Nkoulou'), findsNothing, reason: 'les clients ne sont pas mélangés aux chauffeurs');
    expect(find.text('Validé le 07/12/2026'), findsOneWidget, reason: '23 h 30 UTC : déjà le 7 au Cameroun');
    expect(find.text('Sans nom'), findsOneWidget);
    expect(find.text('Dossier à examiner'), findsOneWidget);
    await tester.tap(find.text('Clients (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Amina Nkoulou'), findsOneWidget);
    expect(find.text('Première course faite'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^inscrit le')), findsNothing, reason: 'sans dossier, la ligne commence par une majuscule');
    expect(find.textContaining('première course le 10/12/2026'), findsOneWidget);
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

  testWidgets('un inscrit ouvre sa fiche, sauf un compte fermé ; sans l’assistance, rien ne s’ouvre', (tester) async {
    final paul = g.id();
    for (final functions in const [['HABILITATIONS', 'ASSISTANCE', 'PROMOTION_APPROVAL', 'ADMISSION'], ['PROMOTION_APPROVAL', 'ADMISSION']]) {
      final server = await open(tester, functions, [month([commercial()], mayManage: false)]);
      server.on('GET /api/v1/admin/commercials/$_emile/drivers', (_) => g.json(200, {'drivers': [driver(id: paul), driver(name: null, account: 'closed')], 'more': false}));
      await tester.tap(find.text('Voir ses inscrits'));
      await settle(tester);
      expect(find.text('Inscrits · Emile Mballa'), findsOneWidget);
      final opens = functions.contains('ASSISTANCE');
      expect(find.byIcon(Icons.chevron_right), opens ? findsOneWidget : findsNothing, reason: 'le compte fermé n’a plus de fiche');
      await tester.tap(find.text('Paul Etoa'));
      await settle(tester);
      expect(server.requests.where((r) => r.url.path == '/api/v1/admin/people/$paul').length, opens ? 1 : 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('« Sa fiche d’équipe » : pour qui gère l’équipe, et le retour dit quand la personne n’y est plus', (tester) async {
    final serge = g.id();
    final serges = commercial(name: 'Serge Ndongo', holder: 'WORKING', accountId: serge);
    await open(tester, ['PROMOTION_APPROVAL'], [month([serges], mayManage: false, mayReadDrivers: false)]);
    expect(find.text('Sa fiche d’équipe'), findsNothing);
    await tester.pumpWidget(const SizedBox());

    final server = await open(tester, ['HABILITATIONS', 'PROMOTION_APPROVAL', 'ADMISSION', 'TEAM'], [month([serges, commercial()])], team: f.team([
      f.member('PROSPECTEUR', 'MEMBRE', accountId: serge, name: 'Serge Ndongo', email: 'serge.ndongo@gmail.com', manageable: true, accesses: [f.access('PROSPECTION')])]));
    expect(find.text('Sa fiche d’équipe'), findsOneWidget, reason: 'Emile n’a pas de compte');
    await tester.tap(find.text('Sa fiche d’équipe'));
    await settle(tester);
    expect(find.text('serge.ndongo@gmail.com'), findsWidgets);
    expect(find.text('Mettre en pause'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    server.routes['GET /api/v1/admin/team'] = [(_) => g.json(200, f.team([]))];
    await tester.tap(find.text('Sa fiche d’équipe'));
    await settle(tester);
    expect(find.text('Serge Ndongo n’est plus dans l’équipe.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('en pause ou parti : dit sur la carte, son code ne se distribue plus', (tester) async {
    await open(tester, ['HABILITATIONS', 'PROMOTION_APPROVAL', 'ADMISSION'],
        [month([commercial(holder: 'PAUSED', active: false), commercial(id: g.id(), name: 'Rose Nkoulou', holder: 'LEFT', active: false)])]);
    expect(find.text('En pause'), findsOneWidget);
    expect(find.text('N’est plus prospecteur'), findsOneWidget);
    for (final hidden in ['Son QR', 'Arrêter', 'Reprendre', 'Relier à son compte']) { expect(find.text(hidden), findsNothing, reason: hidden); }
    expect(find.text('Voir ses inscrits'), findsNWidgets(2), reason: 'ses inscrits restent comptés');
  });

  testWidgets('un compte suspendu ou une voiture en double se voit avant de payer', (tester) async {
    final server = await open(tester, ['HABILITATIONS', 'PROMOTION_APPROVAL', 'ADMISSION'], [month([commercial(toCheck: 2)])], size: const Size(320, 900), scale: 1.3);
    expect(find.text('2 dossiers validés à vérifier avant de payer'), findsOneWidget);
    server.on('GET /api/v1/admin/commercials/$_emile/drivers', (_) => g.json(200, {'drivers': [driver(sameCar: true, account: 'suspended'), driver(name: null, account: 'closed')], 'more': false}));
    await tester.ensureVisible(find.text('Voir ses inscrits'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Voir ses inscrits'));
    await settle(tester);
    for (final doubt in ['Compte suspendu', 'Même voiture qu’un autre compte', 'Compte fermé']) { expect(find.text(doubt), findsOneWidget); }
    expect(find.textContaining('deux chauffeurs peuvent partager un taxi'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('les finances lisent les comptes, sans noms ni nomination', (tester) async {
    await open(tester, ['FINANCE', 'PROMOTION_APPROVAL'], [month([commercial()], mayManage: false, mayReadDrivers: false)]);
    expect(find.text('Depuis le début : 9\u00a0inscrits, 7\u00a0dossiers envoyés, 3\u00a0validés.'), findsOneWidget);
    expect(find.text('Depuis le début : 27\u00a0inscrits, 9\u00a0premières courses.'), findsOneWidget);
    for (final hidden in ['Nommer un prospecteur', 'Relier à son compte', 'Voir ses inscrits', 'Arrêter']) { expect(find.text(hidden), findsNothing); }
    expect(find.text('2 personnes ont passé la question.'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Un prospecteur')).dy, lessThan(tester.getTopLeft(find.text('Un proche')).dy));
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

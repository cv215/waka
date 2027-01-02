import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/models.dart' show ResponseShapeError;
import 'package:waka_admin/src/pages.dart' show ReviewPage;
import 'package:waka_admin/src/people.dart';
import 'package:waka_admin/src/people_page.dart';
import 'package:waka_admin/src/shell.dart';
import 'package:waka_admin/src/tasks.dart' show AdminSection;

import 'account_sheet_test.dart' as a;
import 'governance_test.dart' as g;
import 'identity_videos_test.dart' show settle;

/// Founder, 21 December 2026 (« il nous faut garder les infos des utilisateurs dans l'admin et meme de ceux des
/// chauffeurs »): « Personnes », the list, the search and the whole sheet of a client or of a driver.
const _people = '/api/v1/admin/people';

Map<String, Object?> line(String account, {String? name = 'Marie Ngo', String? email = 'ma…@gmail.com', String kind = 'client', bool team = false,
    String state = 'active'}) => {'accountId': account, 'name': name, 'email': email, 'kind': kind, 'team': team,
  'registeredAt': '2026-12-18T09:30:00.123456Z', 'lastOpenedAt': '2026-12-21T07:05:00Z', 'state': state};

Map<String, Object?> pageJson(List<Map<String, Object?>> people, {String? next, bool cap = false, bool totals = true, int? remaining = 119}) => {
  'people': people, 'next': next, 'capReached': cap, 'namesRead': 20000,
  'totals': totals ? {'accounts': 1254, 'clients': 1200, 'drivers': 54, 'suspended': 3} : null, 'remaining': remaining};

Map<String, Object?> trip({String kind = 'ride', String role = 'client', String? from = 'Yaoundé', String? to, String state = 'finished'}) => {
  'kind': kind, 'role': role, 'at': '2026-12-20T16:00:00Z', 'from': from, 'to': to, 'seats': 2, 'priceXaf': 12000, 'state': state};

Map<String, Object?> driverJson({String? application, String category = 'private', String state = 'approved', bool subscription = true, int paidDays = 0}) => {
  'category': category, 'applicationId': application, 'fileState': state, 'submittedAt': '2026-12-10T08:00:00Z',
  'updatedAt': '2026-12-11T08:00:00Z',
  'vehicle': {'brand': 'Kia', 'model': 'Rio', 'year': 2018, 'color': 'Grise', 'registration': 'LT 455-CD', 'seats': 3},
  'subscriptionOn': subscription, 'trialStartedAt': '2026-12-12T08:00:00Z', 'trialEndsAt': subscription ? '2027-01-11T08:00:00Z' : null,
  'paidUntil': null, 'paidDaysLeft': paidDays, 'ridesDriven': 41,
  'voyagesDriven': 2, 'earningsXaf': 9000, 'earnedXaf': 112000, 'withdrawnXaf': 103000};

Map<String, Object?> sheet(String account, {String? name = 'Marie Ngo', String kind = 'client', Map<String, Object?>? driver,
    Map<String, Object?>? block, List<Map<String, Object?>>? latest, int? remaining = 59, Map<String, Object?>? origin}) => {
  'accountId': account, 'name': name, 'shownToDrivers': 'Marie', 'email': 'marie.ngo@gmail.com', 'emailVerified': true,
  'signIn': ['email', 'google'], 'kind': kind, 'registeredAt': '2026-12-18T09:30:00Z', 'lastOpenedAt': '2026-12-21T07:05:00Z',
  'devices': [{'kind': 'iphone_home', 'lastOpenedAt': '2026-12-21T07:05:00Z'}, {'kind': 'computer', 'lastOpenedAt': '2026-12-19T07:05:00Z'}],
  'account': block ?? {...a.sheetJson(account, rides: 0), 'driver': driver != null},
  'client': {'ridesFinished': 17, 'ridesCancelled': 4, 'voyageSeats': 3, 'spentXaf': 45600, 'heldXaf': 1250, 'creditXaf': 2750, 'earningsXaf': 0},
  'driver': driver, 'withdrawalNumber': {'registered': true, 'lastDigits': '31'}, 'incidents': {'reported': 1, 'against': 2},
  'latest': latest ?? [trip(kind: 'voyage', from: 'Yaoundé, gare de Mvan', to: 'Douala, Akwa', state: 'confirmed'), trip()],
  'remaining': remaining, 'origin': origin};

http.Response limited(int seconds) => http.Response(jsonEncode({'status': 429, 'code': 'RATE_LIMITED'}), 429,
    headers: {'content-type': 'application/problem+json', 'cache-control': 'no-store', 'retry-after': '$seconds'});

Future<(g.Server, AgentSession)> show(WidgetTester tester, List<String> functions, Size size, void Function(g.Server) answers,
    {bool dark = true}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (server, s, _) = (await tester.runAsync(() => g.ready(functions)))!;
  answers(server);
  await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(dark: dark), home: Scaffold(body: PeoplePage(session: s))));
  await settle(tester);
  return (server, s);
}

List<Object?> bodies(g.Server server) => [for (final r in server.requests.where((r) => r.url.path == _people)) jsonDecode(r.body)];

void main() {
  const phone = Size(320, 640), tall = Size(390, 3600), computer = Size(1440, 2600);

  test('lecture stricte de la liste : ni champ en plus, ni compte en double, ni total impossible', () {
    final one = g.id(), next = '1766223000000000_$one';
    final page = PeoplePageData.parse(pageJson([line(one, kind: 'taxi'), line(g.id(), name: null, email: null, state: 'suspended')], next: next));
    expect(page.next, next);
    expect(page.people.first.drives, isTrue);
    expect(page.people.last.suspended, isTrue);
    expect(page.people.last.name, isNull);
    expect(page.totals!.drivers, 54);
    expect(PeoplePageData.parse(pageJson([], totals: false, remaining: null)).remaining, isNull);
    for (final (reason, wrong) in <(String, Map<String, Object?>)>[
      ('un numéro de téléphone', pageJson([{...line(one), 'phone': '+237600000001'}])),
      ('un genre inconnu', pageJson([line(one, kind: 'admin')])),
      ('un état inconnu', pageJson([line(one, state: 'closing')])),
      ('le même compte deux fois', pageJson([line(one), line(one)])),
      ('une page trop longue', pageJson([for (var i = 0; i < 31; i++) line(g.id())])),
      ('un curseur illisible', pageJson([], next: 'suite')),
      ('des totaux qui ne tombent pas juste', {...pageJson([]), 'totals': {'accounts': 10, 'clients': 9, 'drivers': 2, 'suspended': 0}}),
      ('un reste négatif', pageJson([], remaining: -1)),
    ]) {
      expect(() => PeoplePageData.parse(wrong), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
  });

  test('lecture stricte de la fiche : jamais plus de deux chiffres du numéro, jamais la fiche d’un autre', () async {
    final account = g.id();
    final read = PersonSheet.parse(sheet(account, kind: 'private', driver: driverJson(), latest: [trip(role: 'driver'),
      trip(kind: 'voyage', role: 'driver', to: 'Kribi', state: 'published')]));
    expect(read.driver!.vehicle!.registration, 'LT 455-CD');
    expect(read.latest.last.state, 'Publié');
    expect(read.numberEnd, '31');
    for (final (reason, wrong) in <(String, Map<String, Object?>)>[
      ('le numéro entier', {...sheet(account), 'withdrawalNumber': {'registered': true, 'lastDigits': '677000031'}}),
      ('trois chiffres', {...sheet(account), 'withdrawalNumber': {'registered': true, 'lastDigits': '031'}}),
      ('des chiffres sans numéro', {...sheet(account), 'withdrawalNumber': {'registered': false, 'lastDigits': '31'}}),
      ('le bloc d’un autre compte', {...sheet(account), 'account': a.sheetJson(g.id())}),
      ('une connexion inconnue', {...sheet(account), 'signIn': ['facebook']}),
      ('aucune connexion', {...sheet(account), 'signIn': []}),
      ('un trajet de trop', sheet(account, latest: [for (var i = 0; i < 21; i++) trip()])),
      ('un état de voyage sur une course', sheet(account, latest: [trip(state: 'no_show')])),
      ('un champ en plus', {...sheet(account), 'position': [3.8, 11.5]}),
      ('un état de dossier inconnu', sheet(account, driver: driverJson(state: 'banned'))),
    ]) {
      expect(() => PersonSheet.parse(wrong), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
    final (server, s, _) = await g.ready(['ASSISTANCE']);
    server.on('GET $_people/$account', (_) => g.json(200, sheet(g.id())));
    await expectLater(s.api.person(s.client!, s.clientRef, s.admin!, account), throwsA(isA<ResponseShapeError>()));
  });

  test('client : la recherche part dans le corps, jamais dans l’adresse', () async {
    final (server, s, _) = await g.ready(['ASSISTANCE']);
    final cursor = '1766223000000000_${g.id()}';
    server.on('POST $_people', (_) => g.json(200, pageJson([])));
    await s.api.people(s.client!, s.clientRef, s.admin!, filter: 'drivers', search: 'Hélène Nkoa', cursor: cursor);
    final request = server.requests.last;
    expect(request.url.toString(), 'http://localhost:8080$_people');
    expect(jsonDecode(request.body), {'filter': 'drivers', 'search': 'Hélène Nkoa', 'cursor': cursor});
    expect(request.headers['X-Waka-Admin-Session'], g.adminToken);
    await s.api.people(s.client!, s.clientRef, s.admin!, filter: 'all');
    expect(jsonDecode(server.requests.last.body), {'filter': 'all'});
    final sent = server.requests.length;
    await expectLater(s.api.people(s.client!, s.clientRef, s.admin!, filter: 'team'), throwsA(isA<ApiProblem>()));
    await expectLater(s.api.people(s.client!, s.clientRef, s.admin!, filter: 'all', cursor: 'suite'), throwsA(isA<ResponseShapeError>()));
    expect(server.requests.length, sent);
  });

  test('menu : « Personnes » pour le super administrateur et l’assistance seulement', () async {
    Future<List<AdminSection>> of(List<String> functions) async => sectionsFor((await g.ready(functions)).$2);
    expect(await of(['HABILITATIONS']), contains(AdminSection.people));
    expect(await of(['ASSISTANCE']), contains(AdminSection.people));
    for (final other in ['ADMISSION', 'FINANCE', 'AUDIT', 'PRIVACY', 'TEAM', 'STATISTICS', 'MEDIA', 'PROMOTIONS', 'EMAIL_BUDGET', 'CONNECTION_ZONES', 'SUPPORT_MAIL']) {
      expect(await of([other]), isNot(contains(AdminSection.people)), reason: other);
    }
    expect(sectionIcon(AdminSection.people), Icons.people_outline);
  });

  testWidgets('la liste sur un téléphone de 320 px : totaux, filtres, suite, puis la fiche dans une nouvelle page', (tester) async {
    final marie = g.id(), paul = g.id(), script = g.id(), cursor = '1766223000000000_$paul';
    final (server, _) = await show(tester, ['ASSISTANCE'], phone, (server) {
      server.on('POST $_people', (_) => g.json(200, pageJson([line(marie, kind: 'taxi'), line(paul, name: 'Paul Etoa', state: 'suspended'),
        line(g.id(), name: null, email: null, kind: 'application')], next: cursor)));
      server.on('POST $_people', (_) => g.json(200, pageJson([line(script, name: '<script>alert(1)</script>')], totals: false, remaining: 118)));
      server.on('GET $_people/$marie', (_) => g.json(200, sheet(marie, kind: 'taxi', driver: driverJson(category: 'taxi'))));
    });
    expect(tester.takeException(), isNull);
    expect(bodies(server), [{'filter': 'all'}]);
    expect(find.text('1 254'), findsOneWidget);
    expect(find.text('Comptes ouverts'), findsOneWidget);
    expect(find.text('54'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Afficher la suite'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Marie Ngo'), findsOneWidget);
    expect(find.text('ma…@gmail.com'), findsWidgets);
    expect(find.text('Suspendu'), findsOneWidget);
    expect(find.text('Nom non renseigné'), findsOneWidget);
    expect(find.text('Chauffeur taxi'), findsOneWidget);
    expect(find.text('Inscription : 18/12/2026'), findsWidgets);
    expect(find.text('App ouverte : 21/12/2026 à 08:05'), findsWidgets);
    await tester.ensureVisible(find.text('Afficher la suite'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Afficher la suite'));
    await settle(tester);
    expect(bodies(server).last, {'filter': 'all', 'cursor': cursor});
    await tester.scrollUntilVisible(find.text('<script>alert(1)</script>'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('<script>alert(1)</script>'), findsOneWidget, reason: 'a name is text, whatever it holds');
    expect(find.text('Afficher la suite'), findsNothing);
    await tester.scrollUntilVisible(find.text('Marie Ngo'), -200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Marie Ngo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Marie Ngo'));
    await settle(tester);
    expect(server.requests.last.url.path, '$_people/$marie');
    expect(find.byType(PersonSheetView), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget, reason: 'its own page on a phone');
    expect(find.text('marie.ngo@gmail.com'), findsOneWidget, reason: 'the whole address, in the sheet only');
    expect(find.bySemanticsLabel(RegExp('marie.ngo@gmail.com')), findsOneWidget, reason: 'and said by a screen reader');
    expect(tester.takeException(), isNull);
  });

  testWidgets('la fiche d’un chauffeur, côte à côte sur un ordinateur : tout ce que le serveur sait, aucun export', (tester) async {
    final samuel = g.id();
    final (server, _) = await show(tester, ['ASSISTANCE'], computer, (server) {
      server.on('POST $_people', (_) => g.json(200, pageJson([line(samuel, name: 'Samuel Ondoa', kind: 'private')])));
      server.on('GET $_people/$samuel', (_) => g.json(200, sheet(samuel, name: 'Samuel Ondoa', kind: 'private', driver: driverJson())));
    }, dark: false);
    expect(find.text('Choisis une personne pour voir sa fiche ici.'), findsOneWidget);
    await tester.tap(find.text('Samuel Ondoa'));
    await settle(tester);
    expect(find.byType(BackButton), findsNothing);
    expect(find.text('Samuel Ondoa'), findsNWidgets(2), reason: 'the list stays beside the sheet');
    for (final text in ['Marie', 'E-mail et mot de passe, Google', '18 décembre 2026', '21 décembre 2026 à 08:05', 'iPhone, icône d’accueil : 21 décembre 2026 à 08:05\nOrdinateur : 19 décembre 2026 à 08:05',
      'Voiture personnelle', 'Validé, envoyé le 10 décembre 2026', 'Kia Rio, 2018, grise', 'LT 455-CD', '3', 'Jusqu’au 11 janvier 2027',
      'Aucun abonnement payé', '41', '9 000\u00a0F', '112 000\u00a0F', '103 000\u00a0F', '17', '45 600\u00a0F', '1 250\u00a0F', '2 750\u00a0F',
      'Vérifié, se termine par 31', 'Signalements contre cette personne',
      'Yaoundé, gare de Mvan vers Douala, Akwa']) {
      expect(find.text(text), findsWidgets, reason: text);
    }
    expect(find.text('Actif'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Suspendre le compte'), findsOneWidget);
    expect(find.text('Ouvrir son dossier de chauffeur'), findsNothing, reason: 'this agent does not examine files');
    expect(find.textContaining('59 autres fiches'), findsOneWidget);
    expect(find.textContaining(RegExp('Export|CSV|Tout copier|Télécharger')), findsNothing);
    expect(server.requests.where((r) => r.url.path.startsWith('$_people/')), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('abonnement éteint : la fiche le dit, avec les jours payés gardés', (tester) async {
    final samuel = g.id();
    await show(tester, ['ASSISTANCE'], tall, (server) {
      server.on('POST $_people', (_) => g.json(200, pageJson([line(samuel, name: 'Samuel Ondoa', kind: 'private')])));
      server.on('GET $_people/$samuel', (_) => g.json(200, sheet(samuel, kind: 'private', driver: driverJson(subscription: false, paidDays: 12))));
    });
    await tester.tap(find.text('Samuel Ondoa'));
    await settle(tester);
    expect(find.text('Éteint : il conduit sans payer'), findsOneWidget);
    expect(find.text('12, gardés'), findsOneWidget);
    expect(find.text('Essai gratuit'), findsNothing);
  });

  testWidgets('le dossier du chauffeur s’ouvre seulement quand le serveur en donne le numéro', (tester) async {
    final samuel = g.id(), application = g.id();
    await show(tester, ['ASSISTANCE', 'ADMISSION'], tall, (server) {
      server.on('POST $_people', (_) => g.json(200, pageJson([line(samuel, name: 'Samuel Ondoa', kind: 'private')])));
      server.on('GET $_people/$samuel', (_) => g.json(200, sheet(samuel, kind: 'private', driver: driverJson(application: application))));
    });
    await tester.tap(find.text('Samuel Ondoa'));
    await settle(tester);
    await tester.tap(find.text('Ouvrir son dossier de chauffeur'));
    await settle(tester);
    expect(tester.widget<ReviewPage>(find.byType(ReviewPage)).applicationId, application);
  });

  testWidgets('dossier pas encore envoyé : ouvert au super administrateur, expliqué aux autres', (tester) async {
    final samuel = g.id(), application = g.id();
    void answers(g.Server server) {
      server.on('POST $_people', (_) => g.json(200, pageJson([line(samuel, name: 'Samuel Ondoa', kind: 'private')])));
      server.on('GET $_people/$samuel', (_) => g.json(200, sheet(samuel, kind: 'private',
          driver: driverJson(application: application, state: 'draft'))));
    }
    await show(tester, ['ASSISTANCE', 'ADMISSION'], tall, answers);
    await tester.tap(find.text('Samuel Ondoa'));
    await settle(tester);
    expect(find.text('Ouvrir son dossier de chauffeur'), findsNothing);
    expect(find.textContaining('seul le super administrateur peut l’ouvrir'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await show(tester, ['HABILITATIONS', 'ADMISSION'], tall, answers);
    await tester.tap(find.text('Samuel Ondoa'));
    await settle(tester);
    await tester.tap(find.text('Ouvrir son dossier de chauffeur'));
    await settle(tester);
    expect(tester.widget<ReviewPage>(find.byType(ReviewPage)).applicationId, application);
    expect(find.text('Réessayer'), findsOneWidget, reason: 'une panne se répare depuis l’écran');
  });

  testWidgets('suspendre depuis la fiche : le même bloc qu’en assistance, et la liste le montre aussitôt', (tester) async {
    final paul = g.id();
    final history = [a.decision('suspend', a.reason)];
    final (server, _) = await show(tester, ['ASSISTANCE'], computer, (server) {
      server.on('POST $_people', (_) => g.json(200, pageJson([line(paul, name: 'Paul Etoa')])));
      server.on('GET $_people/$paul', (_) => g.json(200, sheet(paul, name: 'Paul Etoa')));
      server.on('POST /api/v1/admin/accounts/$paul/suspensions', (_) => g.json(200, a.sheetJson(paul, state: 'suspended', history: history)));
    });
    await tester.tap(find.text('Paul Etoa'));
    await settle(tester);
    expect(find.widgetWithText(TextField, 'Identifiant du compte'), findsNothing, reason: 'the account is known');
    expect(find.text('Suspendu'), findsNothing);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Suspendre le compte'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Suspendre le compte'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Motif de la suspension'), a.reason);
    await tester.pump();
    await tester.tap(find.text('Je confirme la suspension de ce compte.'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Suspendre'));
    await settle(tester);
    expect(jsonDecode(server.requests.last.body), {'reason': a.reason});
    expect(find.text('Suspendu'), findsNWidgets(2), reason: 'in the list and in the sheet');
    expect(find.widgetWithText(FilledButton, 'Lever la suspension'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path == '$_people/$paul'), hasLength(1), reason: 'the sheet is not read again');
  });

  testWidgets('chercher : par nom, sans résultat, arrêtée au plafond, puis revenir à la liste', (tester) async {
    final (server, _) = await show(tester, ['HABILITATIONS'], tall, (server) {
      server.on('POST $_people', (_) => g.json(200, pageJson([line(g.id(), email: 'marie.ngo@gmail.com', team: true)], remaining: null)));
      server.on('POST $_people', (_) => g.json(200, pageJson([], totals: false, remaining: null)));
      server.on('POST $_people', (_) => g.json(200, pageJson([line(g.id(), name: 'Paul Etoa')], totals: false, cap: true, remaining: null)));
      server.on('POST $_people', (_) => g.json(200, pageJson([line(g.id())], remaining: null)));
    });
    expect(find.text('Équipe'), findsOneWidget);
    expect(find.textContaining('sur 24 heures'), findsNothing, reason: 'the super administrator has no daily limit');
    final field = find.byKey(const Key('people-search'));
    // Too short: said at once, nothing sent.
    await tester.enterText(field, ' p ');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Chercher'));
    await settle(tester);
    expect(find.textContaining('au moins 2 lettres'), findsOneWidget);
    expect(bodies(server), hasLength(1));
    await tester.enterText(field, ' Kribi ');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Chercher'));
    await settle(tester);
    expect(bodies(server).last, {'filter': 'all', 'search': 'Kribi'});
    expect(find.text('Personne ne correspond à cette recherche.'), findsOneWidget);
    expect(find.text('1 254'), findsOneWidget, reason: 'the totals stay');
    await tester.enterText(field, 'paul');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);
    expect(find.text('Paul Etoa'), findsOneWidget);
    expect(find.textContaining('20 000 comptes les plus récents'), findsOneWidget);
    await tester.tap(find.byTooltip('Effacer la recherche'));
    await settle(tester);
    expect(bodies(server).last, {'filter': 'all'});
    expect(find.text('Marie Ngo'), findsOneWidget);
  });

  testWidgets('les filtres : le choix part au serveur, une liste vide le dit', (tester) async {
    final (server, _) = await show(tester, ['ASSISTANCE'], tall, (server) {
      server.on('POST $_people', (_) => g.json(200, pageJson([line(g.id())])));
      server.on('POST $_people', (_) => g.json(200, pageJson([])));
    });
    await tester.tap(find.widgetWithText(ChoiceChip, 'Suspendus'));
    await settle(tester);
    expect(bodies(server).last, {'filter': 'suspended'});
    expect(find.text('Personne dans cette liste pour l’instant.'), findsOneWidget);
    expect(find.text('Marie Ngo'), findsNothing);
  });

  testWidgets('limite atteinte, coupure et refus : dits à l’endroit du geste, avec « Réessayer »', (tester) async {
    final marie = g.id(), cursor = '1766223000000000_$marie';
    final (server, _) = await show(tester, ['ASSISTANCE'], tall, (server) {
      server.on('POST $_people', (_) => throw http.ClientException('coupure'));
      server.on('POST $_people', (_) => g.json(200, pageJson([line(marie)], next: cursor)));
      server.on('POST $_people', (_) => limited(11400));
      server.on('GET $_people/$marie', (_) => limited(1500));
      server.on('GET $_people/$marie', (_) => g.problem(404, 'RESOURCE_NOT_FOUND'));
      server.on('GET $_people/$marie', (_) => g.json(200, sheet(marie)));
    });
    expect(find.text('Pas de réponse fiable du serveur. Vérifie ta connexion, puis réessaie.'), findsOneWidget);
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('Marie Ngo'), findsOneWidget);
    await tester.tap(find.text('Afficher la suite'));
    await settle(tester);
    expect(find.text('Limite atteinte : 120 lectures de la liste ou recherches sur 24 heures. Réessaie dans environ 3 heures.'), findsOneWidget);
    expect(find.text('Marie Ngo'), findsOneWidget, reason: 'what was read stays');
    await tester.tap(find.text('Marie Ngo'));
    await settle(tester);
    expect(find.text('Limite atteinte : 60 fiches différentes sur 24 heures. Celles que tu as déjà ouvertes restent lisibles. '
        'Réessaie dans 25 minutes.'), findsOneWidget);
    expect(find.text('marie.ngo@gmail.com'), findsNothing);
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.textContaining('Aucun compte ouvert à ton niveau'), findsOneWidget);
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('marie.ngo@gmail.com'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path == '$_people/$marie'), hasLength(3));
  });

  testWidgets('sur un petit téléphone, un refus vient à l’écran en entier avec son bouton', (tester) async {
    await show(tester, ['ASSISTANCE'], const Size(320, 640), (server) {
      server.on('POST $_people', (_) => g.json(200, pageJson([line(g.id())])));
      server.on('POST $_people', (_) => limited(11400));
    });
    await tester.enterText(find.byKey(const Key('people-search')), 'marie');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);
    expect(tester.getTopLeft(find.textContaining('Limite atteinte')).dy, greaterThan(0));
    expect(tester.getBottomLeft(find.text('Réessayer')).dy, lessThan(640));
    expect(find.text('Réessayer').hitTestable(), findsOneWidget);
  });

  testWidgets('sans l’habilitation, la page le dit', (tester) async {
    await show(tester, ['ASSISTANCE'], tall, (server) => server.on('POST $_people', (_) => g.problem(403, 'ACTION_NOT_ALLOWED')));
    expect(find.text('Seuls le super administrateur et l’assistance peuvent voir les personnes.'), findsOneWidget);
  });

  testWidgets('clair et sombre, du petit téléphone à l’ordinateur : rien ne déborde, même un nom et une adresse très longs', (tester) async {
    final long = 'Marie-Angélique Ngo Bakoumedjeu épouse Tchoupo-Moting ' * 2, address = '${'marie.angelique.ngo.bakoumedjeu' * 3}@ouimoon-assistance.com';
    for (final dark in [true, false]) {
      for (final size in const [Size(280, 653), Size(320, 640), Size(390, 844), Size(844, 390), Size(768, 1024), Size(1180, 700), Size(1920, 1080)]) {
        final account = g.id();
        await show(tester, ['ASSISTANCE', 'ADMISSION'], size, (server) {
          server.on('POST $_people', (_) => g.json(200, pageJson([line(account, name: long, email: address, kind: 'private', state: 'suspended')])));
          server.on('GET $_people/$account', (_) => g.json(200, {...sheet(account, name: long, kind: 'private', driver: driverJson(application: g.id())),
            'email': address}));
        }, dark: dark);
        // The totals never push the list out of a small phone: two by two at least.
        expect(tester.getTopLeft(find.text('Clients').first).dy, tester.getTopLeft(find.text('Comptes ouverts')).dy, reason: '$size');
        final row = find.byKey(ValueKey('person-$account'));
        await tester.scrollUntilVisible(row, 120, scrollable: find.byType(Scrollable).first);
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await tester.tap(row);
        await settle(tester);
        final sheetView = find.descendant(of: find.byType(PersonSheetView), matching: find.byType(Scrollable)).first;
        await tester.scrollUntilVisible(find.text('Dernières courses et derniers voyages'), 300, scrollable: sheetView);
        expect(tester.takeException(), isNull, reason: '$size ${dark ? 'sombre' : 'clair'}');
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  group('K119 : d’où vient la personne, et le parrain que le fondateur lui donne', () {
    Map<String, Object?> origin({Map<String, Object?>? sponsor, String? at, bool given = false, String? prospector = 'Serge Ndongo', bool mayGive = true}) => {
      'sponsor': sponsor, 'sponsoredAt': at, 'given': given, 'prospector': prospector, 'prospectedAt': prospector == null ? null : '2027-01-01T09:00:00Z', 'mayGive': mayGive};

    Future<void> reach(WidgetTester tester) async {
      await tester.scrollUntilVisible(find.text('Marie Ngo'), 120, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Marie Ngo'));
      await settle(tester);
      await tester.scrollUntilVisible(find.text('Lui donner un parrain'), 120, scrollable: find.byType(Scrollable).last);
      await tester.pumpAndSettle();
    }
    Finder inDialog(Finder what) => find.descendant(of: find.byType(AlertDialog), matching: what);
    Future<void> search(WidgetTester tester, String words) async {
      await tester.enterText(find.byType(TextField), words);
      await tester.tap(find.text('Chercher').last);
      await settle(tester);
    }
    List<Object?> sent(g.Server server, String end) => [for (final r in server.requests) if (r.url.path.endsWith(end)) jsonDecode(r.body)];

    testWidgets('sans parrain : cherché par son nom, choisi dans la liste, puis une seule confirmation', (tester) async {
      final marie = g.id(), paul = g.id(), other = g.id(), gone = g.id();
      final (server, _) = await show(tester, ['HABILITATIONS', 'ASSISTANCE'], phone, (server) {
        server.on('POST $_people', (_) => g.json(200, pageJson([line(marie)])));
        server.on('POST $_people', (_) => g.json(200, pageJson([line(marie), line(paul, name: 'Paul Etoa', email: 'pa…@gmail.com'),
          line(other, name: 'Paul Etoa', email: 'et…@yahoo.fr', kind: 'taxi'), line(gone, name: 'Paul Etoa', state: 'suspended')], cap: true, totals: false)));
        server.on('GET $_people/$marie', (_) => g.json(200, sheet(marie, origin: origin())));
        server.on('GET $_people/$marie', (_) => g.json(200, sheet(marie, origin: origin(sponsor: {'accountId': paul, 'name': 'Paul Etoa'}, at: '2027-01-01T18:00:00Z', given: true, mayGive: false))));
        server.on('POST $_people/$marie/sponsor-lookups', (_) => g.json(200, {'accountId': paul, 'name': 'Paul Etoa'}));
        server.on('POST $_people/$marie/sponsors', (_) => g.json(200, {'accountId': paul, 'name': 'Paul Etoa'}));
      });
      await reach(tester);
      expect(find.textContaining('Inscription avec le code de Serge Ndongo'), findsOneWidget);
      expect(find.text('Aucun parrain.'), findsOneWidget);
      await tester.tap(find.text('Lui donner un parrain'));
      await tester.pumpAndSettle();
      await search(tester, 'P');
      expect(find.textContaining('au moins 2 lettres'), findsOneWidget);
      await search(tester, 'paul etoa');
      expect(inDialog(find.byType(ListTile)), findsNWidgets(2), reason: 'ni Marie elle-même, ni le compte suspendu');
      expect(find.textContaining('et…@yahoo.fr'), findsOneWidget, reason: 'deux Paul Etoa : l’adresse les distingue');
      expect(find.textContaining('D’autres comptes correspondent'), findsNothing, reason: 'la limite de lecture n’est pas une suite de la liste');
      expect(find.textContaining('seuls les 20\u202f000 comptes les plus récents'), findsOneWidget);
      expect(sent(server, '/sponsor-lookups'), isEmpty);
      await tester.tap(find.byKey(ValueKey('sponsor-$paul')));
      await settle(tester);
      expect(sent(server, '/sponsor-lookups'), [{'sponsor': paul}]);
      expect(find.text('Paul Etoa devient le parrain de Marie Ngo.'), findsOneWidget);
      expect(inDialog(find.text('pa…@gmail.com')), findsOneWidget);
      expect(find.textContaining('C’est définitif'), findsOneWidget);
      expect(find.textContaining('n’a pas la réduction des filleuls'), findsOneWidget);
      expect(sent(server, '/sponsors'), isEmpty, reason: 'rien n’est donné avant le dernier bouton');
      await tester.tap(find.text('Choisir quelqu’un d’autre'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('sponsor-$paul')));
      await settle(tester);
      await tester.tap(find.text('Donner ce parrain'));
      await settle(tester);
      expect(sent(server, '/sponsors'), [{'sponsor': paul}]);
      expect(find.textContaining('Parrain : Paul Etoa'), findsOneWidget);
      expect(find.textContaining('donné par toi'), findsOneWidget);
      expect(find.text('Lui donner un parrain'), findsNothing, reason: 'un parrain ne change plus');
      expect(tester.takeException(), isNull);
    });

    testWidgets('par son code aussi ; un nom écrit comme un code reste un nom', (tester) async {
      final marie = g.id(), paul = g.id();
      final (server, _) = await show(tester, ['HABILITATIONS', 'ASSISTANCE'], phone, (server) {
        server.on('POST $_people', (_) => g.json(200, pageJson([line(marie)])));
        server.on('POST $_people', (_) => g.json(200, pageJson([], totals: false)));
        server.on('GET $_people/$marie', (_) => g.json(200, sheet(marie, origin: origin())));
        server.on('POST $_people/$marie/sponsor-lookups', (_) => g.problem(404, 'SPONSOR_NOT_FOUND'));
        server.on('POST $_people/$marie/sponsor-lookups', (_) => g.problem(409, 'SPONSOR_NOT_POSSIBLE'));
        server.on('POST $_people/$marie/sponsor-lookups', (_) => g.json(200, {'accountId': paul, 'name': 'Paul Etoa'}));
      });
      await reach(tester);
      await tester.tap(find.text('Lui donner un parrain'));
      await tester.pumpAndSettle();
      final before = sent(server, '/people').length;
      await search(tester, 'Bertrand');
      expect(sent(server, '/sponsor-lookups'), [{'sponsor': 'BERTRAND'}]);
      expect(sent(server, '/people').length, before + 1);
      expect(find.text('Aucun compte ouvert ne correspond.'), findsOneWidget);
      await search(tester, ' abcd efgh ');
      expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget, reason: 'refusé : la raison reste dans la fenêtre');
      expect(sent(server, '/people').length, before + 1, reason: 'un refus n’est pas une recherche');
      await search(tester, ' abcd efgh ');
      expect(sent(server, '/sponsor-lookups').last, {'sponsor': 'ABCDEFGH'});
      expect(find.text('Paul Etoa devient le parrain de Marie Ngo.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('l’assistance ne voit ni le bloc ni le bouton', (tester) async {
      final marie = g.id();
      await show(tester, ['ASSISTANCE'], tall, (server) {
        server.on('POST $_people', (_) => g.json(200, pageJson([line(marie)])));
        server.on('GET $_people/$marie', (_) => g.json(200, sheet(marie)));
      });
      await tester.scrollUntilVisible(find.text('Marie Ngo'), 120, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Marie Ngo'));
      await settle(tester);
      expect(find.text('D’où vient cette personne'), findsNothing);
      expect(find.text('Lui donner un parrain'), findsNothing);
    });
  });

  testWidgets('dans l’administration : la page est au menu et prend toute la largeur d’un ordinateur', (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    server.on('POST $_people', (_) => g.json(200, pageJson([line(g.id())])));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Workspace(session: s)));
    await settle(tester);
    await tester.tap(find.text('Personnes'));
    await settle(tester);
    expect(find.text('Marie Ngo'), findsOneWidget);
    expect(tester.getSize(find.byType(PeoplePage)).width, greaterThan(1100));
    expect(find.text('Choisis une personne pour voir sa fiche ici.'), findsOneWidget);
  });
}

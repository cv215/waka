import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/filed_documents.dart';
import 'package:waka_admin/src/filed_documents_page.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/pages.dart';

import 'driver_pieces_test.dart' show jpeg, size;
import 'governance_test.dart' as g;
import 'identity_videos_test.dart' show mp4, video;
import 'vehicle_conditions_test.dart' show settle;

/// Founder, 26 December 2026 (« fais en sorte que les doc envoyé une fois validé ou non soit ranger et classer et daté et nommé
/// par le nom du chauffeur dans un lot chauffeur + nom de sa ville pareil pour les clients c'est important »). Who may read
/// what is the server's; here, what the administration reads, shows, and the name of the file saved.
const root = '/api/v1/admin/filed-documents';

Map<String, Object?> folder(String lot, String city, String label, int people, int documents) =>
    {'lot': lot, 'city': city, 'label': label, 'people': people, 'documents': documents};

Map<String, Object?> person({String? account, String? name = 'Paul Etoa', int documents = 9, int waiting = 0, int refused = 0}) =>
    {'accountId': account ?? g.id(), 'name': name, 'documents': documents, 'waiting': waiting, 'refused': refused, 'lastSentAt': '2026-12-26T18:00:00Z'};

Map<String, Object?> doc({String? id, String kind = 'document', String code = 'DRIVING_LICENCE', String label = 'Permis de conduire, recto',
    String state = 'accepted', String sentAt = '2026-12-26T18:00:00Z', String? decidedAt = '2026-12-27T08:10:00Z', String? validUntil,
    bool current = true, bool available = true, String? extension}) => {
  'id': id ?? g.id(), 'kind': kind, 'code': code, 'label': label, 'state': state, 'sentAt': sentAt,
  'decidedAt': state == 'waiting' || state == 'replaced' ? null : decidedAt, 'validUntil': validUntil, 'current': current, 'available': available,
  'extension': extension ?? (kind == 'video' ? 'mp4' : 'jpg'),
};

Map<String, Object?> papers(String account, List<Map<String, Object?>> documents, {String? name = 'Paul Etoa', String lot = 'drivers',
    String city = 'DOUALA', String cityLabel = 'Douala'}) =>
    {'accountId': account, 'name': name, 'lot': lot, 'city': city, 'cityLabel': cityLabel, 'documents': documents};

http.Response picture(http.Request _) => http.Response.bytes(jpeg, 200, headers: {'content-type': 'image/jpeg', 'cache-control': 'no-store'});

typedef Saved = List<(String, Uint8List)>;

/// The administration's server, with Douala, Yaoundé and the clients of an unknown town.
Future<(g.Server, AgentSession, Saved)> open(WidgetTester tester, void Function(g.Server) answers, {bool dark = true, double scale = 1}) async {
  final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
  answers(server);
  final saved = <(String, Uint8List)>[];
  await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(dark: dark),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
      home: FiledDocumentsPage(session: s, saver: (name, bytes) => saved.add((name, bytes)))));
  await settle(tester);
  return (server, s, saved);
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  // A long list builds only what is near the screen.
  if (finder.evaluate().isEmpty) await tester.scrollUntilVisible(finder, 120, scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await settle(tester);
}

Iterable<String> contents(g.Server server) => server.requests.map((r) => r.url.path).where((path) => path.endsWith('/content'));

/// Straight to the documents of Paul Etoa, in Douala.
Future<(g.Server, Saved)> openPaul(WidgetTester tester, List<Map<String, Object?>> documents, {void Function(g.Server)? answers}) async {
  final paul = g.id();
  final (server, _, saved) = await open(tester, (server) {
    server.on('GET $root', (_) => g.json(200, {'folders': [folder('drivers', 'DOUALA', 'Douala', 1, documents.length)]}));
    server.on('GET $root/drivers/DOUALA', (_) => g.json(200, {'people': [person(account: paul, documents: documents.length)], 'more': false}));
    server.on('GET /api/v1/admin/people/$paul/filed-documents', (_) => g.json(200, papers(paul, documents)));
    answers?.call(server);
  });
  await tap(tester, find.text('Douala'));
  await tap(tester, find.text('Paul Etoa'));
  return (server, saved);
}

void main() {
  String name({String city = 'Douala', String? person = 'Paul Etoa', String document = 'Permis de conduire, recto', DateTime? sentAt,
      FiledState state = FiledState.accepted, String extension = 'jpg'}) =>
      filedFileName(city: city, person: person, document: document, sentAt: sentAt ?? DateTime.utc(2026, 12, 26, 18), state: state, extension: extension);

  group('Nom du fichier', () {
    test('ville, personne, document, date d’envoi à Douala et résultat', () {
      expect(name(), 'Douala - Paul Etoa - Permis de conduire recto - 2026-12-26 - validé.jpg');
      expect(name(state: FiledState.refused), endsWith(' - 2026-12-26 - refusé.jpg'));
      expect(name(state: FiledState.waiting), endsWith(' - en attente.jpg'));
      expect(name(state: FiledState.replaced), endsWith(' - remplacé.jpg'));
      expect(name(document: 'Vidéo d’identité', extension: 'mp4'), 'Douala - Paul Etoa - Vidéo d’identité - 2026-12-26 - validé.mp4');
    });

    test('la date est celle de Douala, une heure après UTC, même au passage de l’année', () {
      expect(name(sentAt: DateTime.utc(2026, 12, 31, 22, 59, 59)), contains(' - 2026-12-31 - '));
      expect(name(sentAt: DateTime.utc(2026, 12, 31, 23)), contains(' - 2027-01-01 - '));
      expect(name(sentAt: DateTime.utc(2027, 3, 1, 7)), contains(' - 2027-03-01 - '));
    });

    test('nom ou ville absents, ou faits seulement de caractères interdits', () {
      expect(name(person: null), startsWith('Douala - Sans nom - Permis'));
      expect(name(person: '   '), contains(' - Sans nom - '));
      expect(name(person: '???***'), contains(' - Sans nom - '));
      expect(name(person: '...'), contains(' - Sans nom - '));
      expect(name(city: 'Ville inconnue'), startsWith('Ville inconnue - Paul Etoa'));
      expect(name(city: ''), startsWith('Ville inconnue - '));
      expect(name(document: '<>'), contains(' - Document - '));
    });

    test('rien de ce que Windows interdit, aucun caractère caché ni dossier inventé', () {
      final trap = name(city: 'Douala\\..', person: '../../Paul: "Etoa"\n<b>*?|\u0007.exe. . ', document: 'Carte/grise\t.');
      expect(trap, 'Douala - Paul Etoa b .exe - Carte grise - 2026-12-26 - validé.jpg');
      // The character that turns « gpj.exe » into « exe.jpg » on screen, and the invisible ones.
      expect(name(person: 'Paul\u202Egpj.exe\u200B\uFEFF Etoa'), 'Douala - Paulgpj.exe Etoa - Permis de conduire recto - 2026-12-26 - validé.jpg');
      final forbidden = RegExp(r'[\\/:*?"<>|\u0000-\u001F\u007F-\u009F]');
      for (var code = 0; code < 0x2100; code++) {
        final made = name(person: 'P${String.fromCharCode(code)}E');
        expect(forbidden.hasMatch(made), isFalse, reason: 'U+${code.toRadixString(16)}');
        expect(made, endsWith('.jpg'));
      }
      expect(name(person: 'Aminata Njoya-Mbarga, épse N’Gué'), contains(' - Aminata Njoya-Mbarga épse N’Gué - '), reason: 'un vrai nom reste entier');
    });

    test('120 caractères au plus : la date, le résultat et l’extension restent entiers', () {
      final long = name(person: 'Aminata ' * 40, document: 'Attestation d’assurance en cours de validité couvrant le transport de passagers proposé',
          state: FiledState.waiting, extension: 'webm');
      expect(long.length, lessThanOrEqualTo(120));
      expect(long, startsWith('Douala - Aminata '));
      expect(long, endsWith(' - 2026-12-26 - en attente.webm'));
      expect(long, isNot(contains('  ')));
      expect(long, isNot(contains(' - - ')));
      final emoji = name(person: '👩🏾‍✈️' * 60);
      expect(emoji.length, lessThanOrEqualTo(120));
      expect(emoji.runes.where((r) => r >= 0xD800 && r <= 0xDFFF), isEmpty, reason: 'aucun caractère coupé en deux');
      expect(name(city: 'D' * 300, person: 'P' * 300, document: 'C' * 300).length, lessThanOrEqualTo(120));
    });
  });

  test('recherche : sans accents ni majuscules, les mots dans n’importe quel ordre', () {
    for (final (who, search, found) in const [
      ('Paul Etoa', 'etoa', true), ('Paul Etoa', '  ETOA   pau ', true), ('Hélène Nkoa', 'helene', true), ('Helene Nkoa', 'Hélène', true),
      ('Paul Etoa', 'aminata', false), ('Paul Etoa', 'paul nkoa', false), ('Paul Etoa', '', true), (null, '', true), (null, 'paul', false),
      ('Œdipe N’Gué', "oedipe n'gue", true),
    ]) {
      expect(nameMatches(who, search), found, reason: '$who / $search');
    }
  });

  test('lecture stricte : lots, villes, personnes et documents', () {
    final folders = FiledFolder.parseList({'folders': [folder('drivers', 'DOUALA', 'Douala', 12, 140), folder('clients', 'INCONNUE', 'Ville inconnue', 3, 3)]});
    expect((folders.first.lot, folders.first.label, folders.first.people, folders.first.documents), ('drivers', 'Douala', 12, 140));
    for (final bad in <Object?>[
      [], {'folders': null}, {'folders': [], 'more': false}, {'folders': [folder('team', 'DOUALA', 'Douala', 1, 1)]},
      {'folders': [folder('drivers', '../x', 'Douala', 1, 1)]}, {'folders': [folder('drivers', 'DOUALA', '', 1, 1)]},
      {'folders': [folder('drivers', 'DOUALA', 'Douala', -1, 1)]},
      {'folders': [folder('drivers', 'DOUALA', 'Douala', 1, 1), folder('drivers', 'DOUALA', 'Douala', 2, 2)]},
      {'folders': [{...folder('drivers', 'DOUALA', 'Douala', 1, 1), 'names': ['Paul Etoa']}]},
    ]) {
      expect(() => FiledFolder.parseList(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
    final twice = g.id();
    expect(FiledPeople.parse({'people': [person(name: null)], 'more': true}).people.single.name, isNull);
    for (final bad in <Object?>[
      {'people': []}, {'people': [person(account: twice), person(account: twice)], 'more': false},
      {'people': [{...person(), 'email': 'paul.etoa@gmail.com'}], 'more': false}, {'people': [person(documents: -1)], 'more': false},
      {'people': [for (var i = 0; i < 501; i++) person()], 'more': true}, {'people': [], 'more': 'non'},
    ]) {
      expect(() => FiledPeople.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '${(bad as Map).keys} ${'$bad'.length}');
    }
    final account = g.id();
    final read = FiledSheet.parse(papers(account, [doc(validUntil: '2027-03-01'), doc(kind: 'video', code: 'IDENTITY_VIDEO', label: 'Vidéo d’identité', extension: 'webm')]));
    expect((read.documents.first.validUntil, read.documents.first.state, read.documents.last.extension), (DateTime.utc(2027, 3), FiledState.accepted, 'webm'));
    for (final bad in <Object?>[
      {...papers(account, []), 'phone': '+237650000000'}, papers(account, [doc(state: 'approved')]), papers(account, [doc(kind: 'pdf')]),
      papers(account, [doc(extension: 'exe')]), papers(account, [doc(extension: 'mp4')]), papers(account, [doc(kind: 'video', extension: 'jpg')]),
      papers(account, [doc(id: twice), doc(id: twice)]), papers(account, [doc(id: '../1')]), papers(account, [{...doc(), 'sentAt': '26/12/2026'}]),
      papers(account, [{...doc(), 'path': '/srv/x.jpg'}]), papers(account, [], lot: 'team'), papers(account, [doc(validUntil: 'demain')]),
    ]) {
      expect(() => FiledSheet.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  test('un intitulé trop long du catalogue laisse la place au nom court du reste de l’administration', () {
    String shown(Map<String, Object?> value) => FiledSheet.parse(papers(g.id(), [value])).documents.single.name;
    expect(shown(doc()), 'Permis de conduire, recto');
    expect(shown(doc(code: 'INSURANCE', label: 'Attestation d’assurance en cours de validité couvrant le transport de passagers proposé')), 'Attestation d’assurance');
    expect(shown(doc(code: 'NEW_PAPER', label: 'Un nouveau papier dont le nom est vraiment très long')), 'Un nouveau papier dont le nom est vraiment très long');
    expect(shown(doc(kind: 'photo', code: 'PH02', label: 'Photo du véhicule, arrière')), 'Photo du véhicule, arrière');
  });

  test('client : chemins exacts ; un lot ou une ville inventés ne partent jamais ; jamais les documents d’un autre', () async {
    final (server, s, _) = await g.ready(['ADMISSION']);
    final account = g.id();
    server.on('GET $root/clients/INCONNUE', (_) => g.json(200, {'people': [], 'more': false}));
    server.on('GET /api/v1/admin/people/$account/filed-documents', (_) => g.json(200, papers(g.id(), [])));
    await s.api.filedPeople(s.client!, s.clientRef, s.admin!, 'clients', 'INCONNUE');
    expect(server.requests.last.url.toString(), 'http://localhost:8080$root/clients/INCONNUE');
    expect(server.requests.last.headers['X-Waka-Admin-Session'], g.adminToken);
    final sent = server.requests.length;
    for (final (lot, city) in const [('team', 'DOUALA'), ('drivers', '../people'), ('drivers', 'douala?x=1'), ('', 'DOUALA')]) {
      await expectLater(s.api.filedPeople(s.client!, s.clientRef, s.admin!, lot, city), throwsA(isA<ApiProblem>()), reason: '$lot/$city');
    }
    expect(server.requests.length, sent);
    await expectLater(s.api.filedOf(s.client!, s.clientRef, s.admin!, account), throwsA(isA<ResponseShapeError>()));
  });

  testWidgets('depuis « Candidatures » : les lots et leurs villes, une ville, une personne ; retour et fil d’Ariane remontent', (tester) async {
    size(tester, const Size(390, 2800));
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final paul = g.id();
    server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {'items': [], 'next': null}));
    server.on('GET $root', (_) => g.json(200, {'folders': [folder('drivers', 'INCONNUE', 'Ville inconnue', 40, 300), folder('drivers', 'DOUALA', 'Douala', 12, 1140),
      folder('clients', 'YAOUNDE', 'Yaoundé', 1, 1)]}));
    server.on('GET $root/drivers/DOUALA', (_) => g.json(200, {'people': [person(account: g.id(), name: 'Aminata Njoya', documents: 1),
      person(account: paul, waiting: 1, refused: 2), person(name: null)], 'more': false}));
    server.on('GET /api/v1/admin/people/$paul/filed-documents', (_) => g.json(200, papers(paul, [doc()])));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: QueuePage(session: s))));
    await settle(tester);
    expect(server.requests.where((r) => r.url.path.startsWith(root)), isEmpty, reason: 'rien avant l’appui');
    await tap(tester, find.byKey(const Key('open-filed-documents')));

    expect(find.text('Chauffeurs'), findsWidgets);
    expect(find.text('Clients'), findsOneWidget);
    expect(find.text('12 personnes · 1\u202f140 documents'), findsOneWidget);
    expect(find.text('1 personne · 1 document'), findsWidgets);
    expect(tester.getTopLeft(find.text('Ville inconnue')).dy, greaterThan(tester.getTopLeft(find.text('Douala')).dy), reason: 'les vraies villes d’abord');
    await tap(tester, find.text('Douala'));
    expect(find.text('Paul Etoa'), findsOneWidget);
    expect(find.text('Nom non renseigné'), findsOneWidget);
    expect(find.text('9 documents · 1 en attente · 2 refusés\nDernier envoi le 26/12/2026'), findsOneWidget);
    expect(find.text('1 document\nDernier envoi le 26/12/2026'), findsOneWidget);
    await tap(tester, find.text('Paul Etoa'));
    expect(find.text('Permis de conduire, recto'), findsOneWidget);
    // The path: two steps to press, and where we are.
    expect(find.widgetWithText(TextButton, 'Chauffeurs'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Douala'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Paul Etoa'), findsNothing);

    // The back button of the browser or of the phone: one level at a time.
    Future<void> back() async { await tester.binding.handlePopRoute(); await settle(tester); }
    await back();
    expect(find.text('Aminata Njoya'), findsOneWidget);
    expect(find.text('Permis de conduire, recto'), findsNothing);
    await back();
    expect(find.text('Yaoundé'), findsOneWidget);
    await back();
    expect(find.byKey(const Key('open-filed-documents')), findsOneWidget);

    // The path: one level, then two at once; and the arrow at the top.
    await tap(tester, find.byKey(const Key('open-filed-documents')));
    await tap(tester, find.text('Douala'));
    await tap(tester, find.text('Paul Etoa'));
    await tap(tester, find.widgetWithText(TextButton, 'Douala'));
    expect(find.text('Aminata Njoya'), findsOneWidget);
    await tap(tester, find.text('Paul Etoa'));
    await tap(tester, find.widgetWithText(TextButton, 'Chauffeurs'));
    expect(find.text('Yaoundé'), findsOneWidget);
    expect(find.text('Aminata Njoya'), findsNothing);
    await tap(tester, find.text('Douala'));
    await tap(tester, find.byType(BackButton));
    expect(find.text('Yaoundé'), findsOneWidget);
    expect(contents(server), isEmpty, reason: 'jamais une image ouverte toute seule');
    expect(tester.takeException(), isNull);
  });

  testWidgets('recherche par nom dans la ville ; une liste coupée à 500 le dit', (tester) async {
    size(tester, const Size(390, 1600));
    await open(tester, (server) {
      server.on('GET $root', (_) => g.json(200, {'folders': [folder('clients', 'DOUALA', 'Douala', 612, 612)]}));
      server.on('GET $root/clients/DOUALA', (_) => g.json(200, {'people': [person(name: 'Aminata Njoya'), person(name: 'Hélène Nkoa'), person()], 'more': true}));
    });
    await tap(tester, find.text('Douala'));
    expect(find.textContaining('plus de 500 personnes'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'helene');
    await settle(tester);
    expect(find.text('Hélène Nkoa'), findsOneWidget);
    expect(find.text('Aminata Njoya'), findsNothing);
    await tester.enterText(find.byType(TextField), 'samuel');
    await settle(tester);
    expect(find.text('Personne ne correspond à cette recherche.'), findsOneWidget);
    await tap(tester, find.byTooltip('Effacer la recherche'));
    expect(find.text('Aminata Njoya'), findsOneWidget);
    expect(find.text('Paul Etoa'), findsOneWidget);
  });

  testWidgets('chaque document : résultat en mot et en icône, ses dates ; les filtres ; un contenu effacé garde sa ligne', (tester) async {
    size(tester, const Size(390, 3600));
    final (server, _) = await openPaul(tester, [
      doc(label: 'Permis de conduire, recto', validUntil: '2027-03-01'),
      doc(label: 'Permis de conduire, verso', state: 'refused', current: false),
      doc(kind: 'photo', code: 'PH01', label: 'Photo avant', state: 'waiting'),
      doc(kind: 'photo', code: 'PH02', label: 'Photo arrière', state: 'replaced', current: false),
      doc(kind: 'video', code: 'IDENTITY_VIDEO', label: 'Vidéo d’identité', available: false),
    ]);
    Finder card(String title) => find.ancestor(of: find.text(title), matching: find.byType(AdminPanel)).first;
    Finder inside(String title, Finder what) => find.descendant(of: card(title), matching: what);
    for (final (title, word, icon) in const [
      ('Permis de conduire, recto', 'Validé', Icons.check_circle_outline), ('Permis de conduire, verso', 'Refusé', Icons.cancel_outlined),
      ('Photo avant', 'En attente', Icons.hourglass_empty), ('Photo arrière', 'Remplacé', Icons.history),
    ]) {
      expect(inside(title, find.text(word)), findsOneWidget, reason: title);
      expect(inside(title, find.byIcon(icon)), findsOneWidget, reason: title);
      expect(inside(title, find.text('Voir')), findsOneWidget, reason: title);
      expect(inside(title, find.text('Télécharger')), findsOneWidget, reason: title);
      expect(inside(title, find.textContaining('Envoyé le 26/12/2026 à 19:00')), findsOneWidget, reason: title);
    }
    expect(inside('Permis de conduire, recto', find.textContaining('Validé le 27/12/2026 à 09:10')), findsOneWidget);
    expect(inside('Permis de conduire, recto', find.textContaining('Date de fin : 01/03/2027')), findsOneWidget);
    expect(inside('Permis de conduire, verso', find.textContaining('Refusé le 27/12/2026 à 09:10')), findsOneWidget);
    expect(inside('Permis de conduire, verso', find.textContaining('Date de fin')), findsNothing);
    expect(inside('Photo avant', find.textContaining('Pas encore examiné')), findsOneWidget);
    expect(inside('Vidéo d’identité', find.textContaining('30 jours après la décision')), findsOneWidget);
    expect(inside('Vidéo d’identité', find.text('Voir')), findsNothing);
    expect(inside('Vidéo d’identité', find.text('Télécharger')), findsNothing);
    expect(find.byType(Image), findsNothing);
    expect(contents(server), isEmpty, reason: 'aucune vignette : chaque lecture est au journal');

    Future<void> filter(String label) => tap(tester, find.widgetWithText(ChoiceChip, label));
    await filter('Refusés (1)');
    expect(find.text('Permis de conduire, verso'), findsOneWidget);
    expect(find.text('Permis de conduire, recto'), findsNothing);
    await filter('En attente (1)');
    expect(find.text('Photo avant'), findsOneWidget);
    expect(find.text('Permis de conduire, verso'), findsNothing);
    await filter('Validés (2)');
    expect(find.text('Vidéo d’identité'), findsOneWidget);
    expect(find.text('Photo arrière'), findsNothing);
    await filter('Tous (5)');
    expect(find.text('Photo arrière'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('« Voir » puis « Télécharger » : une seule lecture, le fichier bien nommé ; la vidéo et la photo par leur route', (tester) async {
    size(tester, const Size(390, 3600));
    final permis = g.id(), avant = g.id(), film = g.id();
    final (server, saved) = await openPaul(tester, [
      doc(id: permis),
      doc(id: avant, kind: 'photo', code: 'PH01', label: 'Photo avant', state: 'refused'),
      doc(id: film, kind: 'video', code: 'IDENTITY_VIDEO', label: 'Vidéo d’identité', state: 'waiting', sentAt: '2026-12-26T23:30:00Z'),
    ], answers: (server) {
      server.on('GET /api/v1/admin/driver-documents/$permis/content', picture);
      server.on('GET /api/v1/admin/private-files/$avant/content', picture);
      server.on('GET /api/v1/admin/identity-videos/$film/content', (_) => video(mp4));
    });
    await tap(tester, find.text('Voir').at(0));
    expect(contents(server), ['/api/v1/admin/driver-documents/$permis/content']);
    expect(find.byType(Image), findsOneWidget);
    await tap(tester, find.text('Agrandir'));
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(saved, isEmpty, reason: 'voir n’enregistre rien');
    await tap(tester, find.text('Télécharger').at(0));
    expect(contents(server), hasLength(1), reason: 'déjà en mémoire : pas une deuxième lecture');
    expect(saved.single.$1, 'Douala - Paul Etoa - Permis de conduire recto - 2026-12-26 - validé.jpg');
    expect(saved.single.$2, jpeg);
    await tap(tester, find.text('Masquer'));
    expect(find.byType(Image), findsNothing);
    await tap(tester, find.text('Télécharger').at(1));
    expect(saved.last.$1, 'Douala - Paul Etoa - Photo avant - 2026-12-26 - refusé.jpg');
    expect(contents(server).last, '/api/v1/admin/private-files/$avant/content');
    expect(find.byType(Image), findsNothing, reason: 'télécharger n’affiche rien');
    await tap(tester, find.text('Voir').at(2));
    expect(find.textContaining('Vidéo chargée (video/mp4'), findsOneWidget);
    await tap(tester, find.text('Télécharger').at(2));
    expect(saved.last.$1, 'Douala - Paul Etoa - Vidéo d’identité - 2026-12-27 - en attente.mp4');
    expect(contents(server), hasLength(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('un refus se voit sur le document touché, et « Réessayer » refait la même action', (tester) async {
    size(tester, const Size(390, 2400));
    final permis = g.id(), route = 'GET /api/v1/admin/driver-documents/$permis/content';
    final (server, saved) = await openPaul(tester, [doc(id: permis), doc(label: 'Carte grise', code: 'REGISTRATION_CERTIFICATE')], answers: (server) {
      server.on(route, (_) => g.problem(404, 'RESOURCE_NOT_FOUND'));
      server.on(route, (_) => g.problem(429, 'TOO_MANY_REQUESTS'));
      server.on(route, picture);
    });
    await tap(tester, find.text('Télécharger').first);
    final card = find.ancestor(of: find.text('Permis de conduire, recto'), matching: find.byType(AdminPanel)).first;
    expect(find.descendant(of: card, matching: find.textContaining('n’est plus disponible')), findsOneWidget);
    await tap(tester, find.text('Réessayer'));
    expect(find.textContaining('Trop de lectures'), findsOneWidget);
    expect(find.textContaining('codes'), findsNothing);
    await tap(tester, find.text('Réessayer'));
    expect(saved, hasLength(1));
    expect(find.text('Réessayer'), findsNothing);
    expect(contents(server), hasLength(3));
  });

  testWidgets('une liste en échec le dit et se relit ; une liste vide dit quoi attendre', (tester) async {
    size(tester, const Size(390, 1200));
    final paul = g.id();
    await open(tester, (server) {
      server.on('GET $root', (_) => g.problem(503, 'SERVICE_UNAVAILABLE'));
      server.on('GET $root', (_) => g.json(200, {'folders': []}));
      server.on('GET $root', (_) => g.json(200, {'folders': [folder('drivers', 'DOUALA', 'Douala', 1, 1)]}));
      server.on('GET $root/drivers/DOUALA', (_) => g.json(200, {'people': [], 'more': false}));
      server.on('GET $root/drivers/DOUALA', (_) => g.json(200, {'people': [person(account: paul)], 'more': false}));
      server.on('GET /api/v1/admin/people/$paul/filed-documents', (_) => g.problem(404, 'RESOURCE_NOT_FOUND'));
      server.on('GET /api/v1/admin/people/$paul/filed-documents', (_) => g.problem(429, 'TOO_MANY_REQUESTS'));
      server.on('GET /api/v1/admin/people/$paul/filed-documents', (_) => g.json(200, papers(paul, [])));
    });
    expect(find.text('Service momentanément indisponible.'), findsOneWidget);
    await tap(tester, find.text('Réessayer'));
    expect(find.textContaining('Aucun document de chauffeur pour l’instant'), findsOneWidget);
    expect(find.textContaining('Aucun document de client pour l’instant'), findsOneWidget);
    await tap(tester, find.byTooltip('Actualiser'));
    await tap(tester, find.text('Douala'));
    expect(find.text('Personne dans cette ville pour l’instant.'), findsOneWidget);
    await tap(tester, find.byTooltip('Actualiser'));
    await tap(tester, find.text('Paul Etoa'));
    expect(find.textContaining('Aucun document accessible'), findsOneWidget);
    await tap(tester, find.text('Réessayer'));
    expect(find.textContaining('100 personnes en 24 heures'), findsOneWidget);
    await tap(tester, find.text('Réessayer'));
    expect(find.text('Aucun document pour cette personne.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sans la fonction ADMISSION, rien n’est demandé', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: FiledDocumentsPage(session: s)));
    await settle(tester);
    expect(server.requests.where((r) => r.url.path.contains('filed-documents')), isEmpty);
    expect(find.textContaining('ADMISSION'), findsOneWidget);
  });

  for (final (format, scale, dark) in const [(Size(280, 653), 1.0, true), (Size(320, 568), 1.0, false), (Size(320, 568), 2.0, true),
    (Size(375, 812), 1.0, true), (Size(800, 360), 1.0, false), (Size(1440, 900), 1.0, true)]) {
    testWidgets('${format.width.toInt()}×${format.height.toInt()}, texte ×$scale : les trois niveaux tiennent, cibles de 44 px', (tester) async {
      size(tester, format);
      final paul = g.id();
      const long = 'Aminata Marie-Thérèse Njoya épouse Mbarga Tchakounté';
      final permis = g.id();
      await open(tester, dark: dark, scale: scale, (server) {
        server.on('GET $root', (_) => g.json(200, {'folders': [folder('drivers', 'NKONGSAMBA', 'Nkongsamba', 1200, 14000), folder('clients', 'INCONNUE', 'Ville inconnue', 9, 9)]}));
        server.on('GET $root/drivers/NKONGSAMBA', (_) => g.json(200, {'people': [person(account: paul, name: long, waiting: 3, refused: 4)], 'more': true}));
        server.on('GET /api/v1/admin/people/$paul/filed-documents', (_) => g.json(200, papers(paul, name: long, city: 'NKONGSAMBA', cityLabel: 'Nkongsamba', [
          doc(id: permis, code: 'NEW_PAPER', label: 'Autorisation applicable au transport rémunéré de passagers avec un véhicule personnel', validUntil: '2027-03-01'),
          doc(kind: 'video', code: 'IDENTITY_VIDEO', label: 'Vidéo d’identité', available: false)])));
        server.on('GET /api/v1/admin/driver-documents/$permis/content', picture);
      });
      expect(tester.takeException(), isNull);
      await tap(tester, find.text('Nkongsamba'));
      expect(tester.takeException(), isNull);
      await tap(tester, find.text(long));
      expect(tester.takeException(), isNull);
      for (final step in [find.widgetWithText(TextButton, 'Chauffeurs'), find.widgetWithText(TextButton, 'Nkongsamba')]) {
        final box = tester.getSize(step);
        expect(box.height >= 44 && box.width >= 44, isTrue, reason: '$box');
      }
      await tap(tester, find.text('Voir'));
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.widgetWithText(OutlinedButton, 'Télécharger'));
      expect(tester.getSize(find.widgetWithText(OutlinedButton, 'Télécharger')).height, greaterThanOrEqualTo(44));
      expect(tester.takeException(), isNull);
    });
  }
}

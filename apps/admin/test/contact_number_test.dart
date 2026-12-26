import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/contact_number.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/pages.dart';
import 'package:waka_admin/src/people_page.dart';

import 'admin_test.dart' show detailJson;
import 'driver_pieces_test.dart' show size;
import 'governance_test.dart' as g;
import 'people_page_test.dart' show driverJson, sheet;
import 'vehicle_conditions_test.dart' show settle;

/// Founder, 26 December 2026 (« demande le numero actuel de préférence le numero whatsapp actif pour une eventuel relance »).
/// Who may read a number, how many a day and the journal are the server's; here, what the administration asks, shows and opens.
Map<String, Object?> number({String? value = '+237650000000', bool? whatsapp = true, String? givenAt = '2026-12-26T18:00:00Z'}) =>
    {'number': value, 'whatsapp': whatsapp, 'givenAt': givenAt};

const noNumber = {'number': null, 'whatsapp': null, 'givenAt': null};
const _hello = 'Bonjour, ici l’équipe Ouimoon.';
const _draft = '$_hello Il te reste quelques éléments à envoyer pour terminer ton dossier chauffeur. As-tu besoin d’aide ?';
const _toCorrect = '$_hello Un élément de ton dossier chauffeur est à reprendre : ouvre Ouimoon pour voir lequel. As-tu besoin d’aide ?';

typedef Opened = List<(String, bool)>;

Future<(g.Server, AgentSession, Opened)> card(WidgetTester tester, String application, {String? state = 'submitted',
    List<String> functions = const ['ADMISSION'], double scale = 1, bool dark = true}) async {
  final (server, s, _) = (await tester.runAsync(() => g.ready(functions)))!;
  final opened = <(String, bool)>[];
  await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(dark: dark), home: MediaQuery(
    data: MediaQueryData(size: tester.view.physicalSize, textScaler: TextScaler.linear(scale)),
    child: Scaffold(body: SingleChildScrollView(child: ContactNumberCard(session: s, applicationId: application, fileState: state,
        opener: (url, {required newTab}) => opened.add((url, newTab))))),
  )));
  await settle(tester);
  return (server, s, opened);
}

Iterable<String> asked(g.Server server) => server.requests.map((r) => r.url.path).where((path) => path.endsWith('/contact-number'));

void main() {
  test('lecture stricte : trois champs, un numéro international entier, rien d’autre', () {
    final read = ContactNumber.parse(number());
    expect((read.number, read.whatsapp, read.givenAt), ('+237650000000', true, DateTime.utc(2026, 12, 26, 18)));
    expect(ContactNumber.parse(number(whatsapp: false)).whatsapp, isFalse);
    expect(ContactNumber.parse(noNumber).number, isNull);
    expect('$read', isNot(contains('650')), reason: 'jamais dans une trace');
    for (final bad in <Object?>[
      null, [], {...number(), 'email': 'paul.etoa@gmail.com'}, Map.of(number())..remove('givenAt'),
      number(value: '650000000'), number(value: '+237 650000000'), number(value: '+2376500000001234'), number(value: '+0650000000'),
      number(value: 'javascript:alert(1)'), number(whatsapp: null), {...number(), 'whatsapp': 'oui'}, number(givenAt: null),
      number(givenAt: '26/12/2026'), {...number(), 'number': 237650000000},
    ]) {
      expect(() => ContactNumber.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  test('numéro lisible, lien WhatsApp en chiffres seulement avec le texte encodé, lien d’appel', () {
    expect(spacedNumber('+237650000000'), '+237 6 50 00 00 00');
    expect(spacedNumber('+33612345678'), '+33 6 12 34 56 78');
    expect(spacedNumber('+14155550100'), '+14155550100', reason: 'un autre pays : tel quel, jamais découpé au hasard');
    final link = whatsappLink('+237650000000', 'Bonjour, ici l’équipe & co ? #1');
    expect(link, startsWith('https://wa.me/237650000000?text=Bonjour%2C%20ici%20l%E2%80%99%C3%A9quipe%20%26%20co%20%3F%20%231'));
    expect(Uri.parse(link).queryParameters, {'text': 'Bonjour, ici l’équipe & co ? #1'});
    expect(callLink('+237650000000'), 'tel:+237650000000');
  });

  test('le message suit l’état du dossier, sans aucune donnée de la personne', () {
    expect(contactMessage('draft'), _draft);
    expect(contactMessage('correction_requested'), _toCorrect);
    for (final other in [null, 'submitted', 'approved', 'refused', 'withdrawn', 'replaced', 'un état nouveau']) {
      expect(contactMessage(other), _hello, reason: '$other');
    }
  });

  test('client : les deux routes, une seule personne à la fois', () async {
    final (server, s, _) = await g.ready(['ADMISSION']);
    final file = g.id(), account = g.id();
    server.on('GET /api/v1/admin/driver-applications/$file/contact-number', (_) => g.json(200, number()));
    server.on('GET /api/v1/admin/people/$account/contact-number', (_) => g.json(200, noNumber));
    expect((await s.api.contactNumber(s.client!, s.clientRef, s.admin!, applicationId: file)).number, '+237650000000');
    expect(server.requests.last.headers['X-Waka-Admin-Session'], g.adminToken);
    expect((await s.api.contactNumber(s.client!, s.clientRef, s.admin!, accountId: account)).number, isNull);
    final sent = server.requests.length;
    await expectLater(s.api.contactNumber(s.client!, s.clientRef, s.admin!), throwsA(isA<ApiProblem>()));
    await expectLater(s.api.contactNumber(s.client!, s.clientRef, s.admin!, applicationId: file, accountId: account), throwsA(isA<ApiProblem>()));
    await expectLater(s.api.contactNumber(s.client!, s.clientRef, s.admin!, accountId: '../1'), throwsA(isA<ResponseShapeError>()));
    expect(server.requests.length, sent);
  });

  testWidgets('rien n’est lu sans appui ; puis le numéro, WhatsApp en premier et « Copier »', (tester) async {
    size(tester, const Size(390, 900));
    final application = g.id();
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final (server, _, opened) = await card(tester, application, state: 'draft');
    server.on('GET /api/v1/admin/driver-applications/$application/contact-number', (_) => g.json(200, number()));
    expect(find.text('Le joindre'), findsOneWidget);
    expect(find.textContaining('journal'), findsOneWidget);
    expect(asked(server), isEmpty);
    await tester.tap(find.text('Voir son numéro'));
    await settle(tester);
    expect(asked(server), ['/api/v1/admin/driver-applications/$application/contact-number']);
    expect(find.text('+237 6 50 00 00 00'), findsOneWidget);
    expect(find.textContaining('26/12/2026'), findsOneWidget);
    expect(find.text('Voir son numéro'), findsNothing);
    expect(find.text('Appeler'), findsNothing);
    expect(find.textContaining(_draft), findsOneWidget, reason: 'l’agent sait ce qui sera écrit');
    final write = find.widgetWithText(FilledButton, 'Écrire sur WhatsApp');
    expect(write, findsOneWidget);
    await tester.tap(write);
    await tester.tap(find.text('Copier'));
    await settle(tester);
    expect(opened, [(whatsappLink('+237650000000', _draft), true)]);
    expect(copied, ['+237650000000']);
    expect(find.text('Copié'), findsOneWidget);
    expect(asked(server), hasLength(1), reason: 'une seule lecture au journal');
    expect(tester.takeException(), isNull);
  });

  testWidgets('sans WhatsApp : « Appeler » en premier, dans la même page', (tester) async {
    size(tester, const Size(390, 900));
    final application = g.id();
    final (server, _, opened) = await card(tester, application);
    server.on('GET /api/v1/admin/driver-applications/$application/contact-number', (_) => g.json(200, number(whatsapp: false)));
    await tester.tap(find.text('Voir son numéro'));
    await settle(tester);
    expect(find.text('Écrire sur WhatsApp'), findsNothing);
    expect(find.textContaining(_hello), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Appeler'));
    expect(opened, [('tel:+237650000000', false)]);
  });

  testWidgets('pas encore donné : c’est dit, sans aucun bouton pour écrire', (tester) async {
    size(tester, const Size(390, 900));
    final application = g.id();
    final (server, _, _) = await card(tester, application);
    server.on('GET /api/v1/admin/driver-applications/$application/contact-number', (_) => g.json(200, noNumber));
    await tester.tap(find.text('Voir son numéro'));
    await settle(tester);
    expect(find.text('Pas encore donné : cette personne le verra demandé à sa prochaine ouverture.'), findsOneWidget);
    for (final button in ['Écrire sur WhatsApp', 'Appeler', 'Copier', 'Voir son numéro']) {
      expect(find.text(button), findsNothing, reason: button);
    }
  });

  testWidgets('404 et 429 : chaque refus se voit ici, avec « Réessayer »', (tester) async {
    size(tester, const Size(390, 900));
    final application = g.id(), route = 'GET /api/v1/admin/driver-applications/$application/contact-number';
    final (server, _, _) = await card(tester, application);
    server.on(route, (_) => g.problem(404, 'RESOURCE_NOT_FOUND'));
    server.on(route, (_) => g.problem(429, 'TOO_MANY_REQUESTS'));
    server.on(route, (_) => g.json(200, number()));
    await tester.tap(find.text('Voir son numéro'));
    await settle(tester);
    expect(find.text('Ce numéro n’est pas accessible avec ton compte. Demande au chef examinateur ou au fondateur.'), findsOneWidget);
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.textContaining('trop de numéros aujourd’hui'), findsOneWidget);
    expect(find.textContaining('codes'), findsNothing, reason: 'jamais le message d’un autre refus');
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('+237 6 50 00 00 00'), findsOneWidget);
    expect(find.text('Réessayer'), findsNothing);
  });

  testWidgets('sans la fonction ADMISSION : aucune carte', (tester) async {
    final (server, _, _) = await card(tester, g.id(), functions: ['ASSISTANCE']);
    expect(find.text('Le joindre'), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(asked(server), isEmpty);
  });

  testWidgets('dans le dossier d’un chauffeur : la carte suit l’état ; jamais dans son propre dossier', (tester) async {
    size(tester, const Size(390, 6000));
    final application = g.id(), mine = g.id();
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION', 'HABILITATIONS'])))!;
    final detail = detailJson(application);
    (detail['application']! as Map)['state'] = 'correction_requested';
    server.on('GET /api/v1/admin/driver-applications/$application', (_) => g.json(200, detail));
    server.on('GET /api/v1/admin/driver-applications/$mine', (_) => g.json(200, {...detailJson(mine), 'own': true}));
    server.on('GET /api/v1/admin/driver-applications/$application/contact-number', (_) => g.json(200, number()));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: ReviewPage(session: s, applicationId: application)));
    await settle(tester);
    expect(asked(server), isEmpty, reason: 'ouvrir un dossier ne lit aucun numéro');
    await tester.tap(find.text('Voir son numéro'));
    await settle(tester);
    expect(find.textContaining(_toCorrect), findsOneWidget);
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: ReviewPage(key: const Key('mine'), session: s, applicationId: mine)));
    await settle(tester);
    expect(find.byKey(const Key('own-file')), findsOneWidget);
    expect(find.text('Le joindre'), findsNothing);
    expect(asked(server), hasLength(1));
  });

  testWidgets('dans la fiche d’une personne : seulement avec ADMISSION en plus, par le compte', (tester) async {
    size(tester, const Size(1200, 4200));
    final driver = g.id(), client = g.id();
    for (final (functions, account, shown, message) in [
      (['ASSISTANCE'], driver, false, ''),
      (['ASSISTANCE', 'ADMISSION'], driver, true, _draft),
      (['ASSISTANCE', 'ADMISSION'], client, true, _hello),
    ]) {
      final (server, s, _) = (await tester.runAsync(() => g.ready(functions)))!;
      server.on('GET /api/v1/admin/people/$driver', (_) => g.json(200, sheet(driver, kind: 'application', driver: driverJson(state: 'draft'))));
      server.on('GET /api/v1/admin/people/$client', (_) => g.json(200, sheet(client)));
      server.on('GET /api/v1/admin/people/$account/contact-number', (_) => g.json(200, number()));
      await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(),
          home: Scaffold(body: PersonSheetView(key: UniqueKey(), session: s, accountId: account))));
      await settle(tester);
      expect(find.text('Le joindre'), shown ? findsOneWidget : findsNothing, reason: '$functions');
      expect(asked(server), isEmpty);
      if (!shown) continue;
      await tester.tap(find.text('Voir son numéro'));
      await settle(tester);
      expect(asked(server), ['/api/v1/admin/people/$account/contact-number']);
      expect(find.text('Message proposé : « $message »'), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  for (final (width, scale, dark) in const [(280.0, 1.0, true), (320.0, 1.0, false), (320.0, 2.0, true), (800.0, 1.0, false)]) {
    testWidgets('${width.toInt()} px, texte ×$scale, ${dark ? 'sombre' : 'clair'} : rien ne déborde, cibles de 44 px', (tester) async {
      size(tester, Size(width, 1400));
      final application = g.id();
      final (server, _, _) = await card(tester, application, state: 'correction_requested', scale: scale, dark: dark);
      server.on('GET /api/v1/admin/driver-applications/$application/contact-number', (_) => g.json(200, number()));
      expect(tester.getSize(find.byType(FilledButton)).height, greaterThanOrEqualTo(44));
      await tester.tap(find.text('Voir son numéro'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      for (final button in [find.widgetWithText(FilledButton, 'Écrire sur WhatsApp'), find.widgetWithText(OutlinedButton, 'Copier')]) {
        expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
      }
    });
  }
}

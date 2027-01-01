import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/core/presentation/preference_store.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/home/application/new_version.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/contact_number_models.dart';
import 'package:waka_mobile/features/identity/data/driver_application_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_models.dart';
import 'package:waka_mobile/features/identity/presentation/contact_number_offer.dart';
import 'package:waka_mobile/features/identity/presentation/contact_number_page.dart';
import 'package:waka_mobile/features/identity/presentation/welcome_page.dart';

import 'city_ride_test.dart' show RideFixture;
import 'driver_document_test.dart' as fixture;
import 'login_flow_test.dart' show MemoryStore, paulEmail, paulPassword;
import 'voyages_page_test.dart' show settle;
import 'welcome_question_test.dart' show WelcomeServer;

/// Mirrors K100: one number per account, « required » only for a new account that gave none.
mixin NumberServer implements ContactNumberGateway {
  String? number;
  bool? whatsapp;
  bool fresh = false;
  PhotoProblem? unread, refusal;
  Duration readingTime = Duration.zero;
  int numberReads = 0;
  /// Every number received, with « oui » or « non » for WhatsApp.
  final given = <(String, bool)>[];

  @override
  Future<ContactNumber> contactNumber(LoginSession session, String client) async {
    numberReads++;
    if (readingTime > Duration.zero) await Future<void>.delayed(readingTime);
    if (unread case final problem?) throw problem;
    return ContactNumber(number, whatsapp, required: fresh && number == null);
  }

  @override
  Future<ContactNumber> giveContactNumber(LoginSession session, String client, String value, {required bool whatsapp}) async {
    given.add((value, whatsapp));
    if (refusal case final problem?) throw problem;
    number = value;
    this.whatsapp = whatsapp;
    return ContactNumber(value, whatsapp);
  }
}

/// A new account: the number, then « Comment as-tu connu Ouimoon ? ».
class NewAccountServer extends WelcomeServer with NumberServer implements GoogleSignInGateway {
  NewAccountServer() { fresh = true; }
  @override
  Future<LoginSession> googleSession(String idToken, String client) async => session;
  @override
  Future<SignInMethods> signInMethods(LoginSession session, String client) async =>
      const SignInMethods(phone: false, google: true, googleAvailable: true, email: true, password: false);
  @override
  Future<void> linkGoogle(LoginSession session, String client, String idToken, {String? password}) async {}
}

class HomeServer extends RideFixture with NumberServer {
  HomeServer(super.session);
  List<ReservationView> seats = [];
  @override
  Future<List<ReservationView>> myVoyageReservations(LoginSession s, String client) async => seats;
}

final _title = find.text('Ton numéro WhatsApp');
final _field = find.byKey(const Key('contact-number'));
final _question = find.text('Comment as-tu connu Ouimoon\u00a0?');
final _home = find.text('carte de Paul Etoa');
const _reason = 'Pour te joindre si ton inscription est bloquée, si tu as besoin d’aide ou pour savoir si tu es bien arrivé après une course. Seule l’équipe Ouimoon peut le voir.';
const _wrong = 'Vérifie ce numéro. Au Cameroun\u00a0: 9 chiffres, le premier est 6. Ailleurs\u00a0: + puis l’indicatif du pays.';

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.tap(what);
  await tester.pumpAndSettle();
}

void _screen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget _app(LoginFlow flow) => MaterialApp(theme: buildWakaTheme(), home: WelcomePage(key: UniqueKey(), flow: flow,
    home: (context, f) => Scaffold(body: Text('carte de ${f.profile!.displayName}'))));

/// A new account, up to its name, by e-mail or with Google.
Future<(NewAccountServer, MemoryStore)> _signUp(WidgetTester tester, {void Function(NewAccountServer s)? before, bool google = false,
    bool wait = true}) async {
  _screen(tester, const Size(390, 844));
  final server = NewAccountServer(), store = MemoryStore();
  before?.call(server);
  final flow = LoginFlow(server, store);
  addTearDown(flow.dispose);
  await tester.pumpWidget(_app(flow));
  await tester.pumpAndSettle();
  if (google) {
    await flow.signInWithGoogle('aaaa.bbbb.cccc');
    await flow.checkAccount();
    await tester.pumpAndSettle();
  } else {
    await _tap(tester, find.text('Créer un compte'));
    await tester.enterText(find.byKey(const ValueKey('email')), paulEmail);
    await tester.enterText(find.byKey(const ValueKey('Mot de passe')), paulPassword);
    await _tap(tester, find.text('Créer mon compte'));
  }
  await tester.enterText(find.byType(TextField), 'Paul Etoa');
  await tester.ensureVisible(find.text('C’est parti'));
  await tester.tap(find.text('C’est parti'));
  if (wait) await tester.pumpAndSettle();
  return (server, store);
}

/// The app closed, then opened again on the same phone and the same account.
Future<void> _reopen(WidgetTester tester, NewAccountServer server, MemoryStore store) async {
  await tester.pumpWidget(const SizedBox());
  final flow = LoginFlow(server, store);
  addTearDown(flow.dispose);
  await tester.pumpWidget(_app(flow));
  await tester.pumpAndSettle();
}

Future<(LoginFlow, HomeServer)> _openHome(WidgetTester tester, {void Function(HomeServer s)? before, LoginSession? as}) async {
  _screen(tester, const Size(390, 844));
  final (login, server) = (await tester.runAsync(() async {
    final session = as ?? fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final server = HomeServer(session)..access = 'none';
    before?.call(server);
    final login = LoginFlow(server, store);
    await login.initialize();
    return (login, server);
  }))!;
  await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: HomeShell(key: UniqueKey(), login: login,
      course: const Text('carte des courses'), voyages: const Text('voyages'), readPosition: () async => null)));
  await settle(tester);
  return (login, server);
}

ReservationView _seat(String state, DateTime boardingAt) =>
    ReservationView(randomLoginId(), randomLoginId(), 0, 1, 1, 5000, state, boardingAt, null, null, null);

/// The real HTTP client against a server on this computer; each request is kept with its body.
Future<(LoginClient, List<String>)> _serve(int status, Object? body, {Map<String, String> headers = const {}}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final seen = <String>[];
  server.listen((request) async {
    final sent = await utf8.decodeStream(request);
    seen.add('${request.method} ${request.uri.path} $sent'.trim());
    request.response.statusCode = status;
    request.response.headers.set('Cache-Control', 'no-store');
    headers.forEach(request.response.headers.set);
    request.response.headers.set('Content-Type', status < 300 ? 'application/json' : 'application/problem+json');
    request.response.write(jsonEncode(body));
    await request.response.close();
  });
  addTearDown(() => server.close(force: true));
  final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}', releaseMode: false));
  addTearDown(client.dispose);
  return (client, seen);
}

class _RealHttp extends HttpOverrides {}
Future<void> _real(Future<void> Function() body) => HttpOverrides.runWithHttpOverrides(body, _RealHttp());
Matcher _photo(PhotoFailure failure) => throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', failure));

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  group('le numéro', () {
    test('un numéro du Cameroun s’écrit de toutes les façons courantes', () {
      for (final typed in ['650000000', '6 50 00 00 00', '6.50.00.00.00', '6-50-00-00-00', '(650) 000 000', '237650000000', '237 6 50 00 00 00',
        '+237650000000', '+237 (6) 50-00.00 00', '00237650000000', '00 237 650 000 000', ' 650000000\n', '6\u00a050\u202f00\u200900\u201100',
        '\u200e+237650000000\u200f']) {
        expect(normalizeContactNumber(typed), '+237650000000', reason: typed);
      }
    });

    test('un numéro d’un autre pays commence par + ou 00', () {
      expect(normalizeContactNumber('+33 6 12 34 56 78'), '+33612345678');
      expect(normalizeContactNumber('0033612345678'), '+33612345678');
      expect(normalizeContactNumber('+33 (0)6 12 34 56 78'), '+33612345678', reason: 'the zero in brackets is not dialled from abroad');
      expect(normalizeContactNumber('+1 (202) 555-0143'), '+12025550143');
      expect(normalizeContactNumber('+235 66 00 00 00'), '+23566000000');
    });

    test('le reste est refusé', () {
      for (final typed in ['', ' ', '6', '65000000', '6500000000', '222000000', '+237222000000', '+2376500000001', '237222000000', '0650000000',
        '0612345678', '33612345678', '+0612345678', '+1234567', '+1234567890123456', '++237650000000', '650000000+', 'six cent', '6500000a0',
        '+', '00', '٦٥٠٠٠٠٠٠٠']) {
        expect(normalizeContactNumber(typed), isNull, reason: typed);
      }
    });

    test('il se relit comme on le dit', () {
      expect(shownContactNumber('+237650123456'), '+237 6 50 12 34 56');
      expect(shownContactNumber('+33612345678'), '+33612345678');
    });

    test('lecture stricte de la réponse du serveur', () {
      const good = {'number': '+237650000000', 'whatsapp': true, 'required': false};
      final read = ContactNumber.parse(good);
      expect((read.number, read.whatsapp, read.required), ('+237650000000', true, false));
      expect('$read', isNot(contains('650000000')), reason: 'never in a log');
      final none = ContactNumber.parse(const {'number': null, 'whatsapp': null, 'required': true});
      expect((none.number, none.whatsapp, none.required), (null, null, true));
      for (final bad in [{...good, 'whatsapp': null}, {...good, 'whatsapp': 'yes'}, {...good, 'number': null}, {...good, 'number': '650000000'},
        {...good, 'number': '+237222000000'}, {...good, 'required': true}, {...good, 'required': null}, {...good, 'name': 'Paul Etoa'},
        {'number': '+237650000000', 'whatsapp': true}, const <String, Object?>{}, null, 'non']) {
        expect(() => ContactNumber.parse(bad), _photo(PhotoFailure.invalidResponse), reason: '$bad');
      }
    });
  });

  group('la demande au serveur', () {
    final session = fixture.grant();
    const phone = '41111111-2222-4333-8444-555555555555';

    test('lire et donner son numéro', () => _real(() async {
      final (client, seen) = await _serve(200, {'number': '+237650000000', 'whatsapp': false, 'required': false});
      expect((await client.contactNumber(session, phone)).number, '+237650000000');
      expect((await client.giveContactNumber(session, phone, '+237650000000', whatsapp: false)).whatsapp, isFalse);
      await client.giveContactNumber(session, phone, '+33612345678', whatsapp: true);
      expect(seen, ['GET /api/v1/me/contact-number', 'PUT /api/v1/me/contact-number {"number":"+237650000000","whatsapp":"no"}',
        'PUT /api/v1/me/contact-number {"number":"+33612345678","whatsapp":"yes"}']);
      await expectLater(client.giveContactNumber(session, phone, '650000000', whatsapp: true), _photo(PhotoFailure.invalid));
      expect(seen, hasLength(3), reason: 'a number that is not whole never leaves the phone');
    }));

    for (final (status, code, failure) in [(400, 'INVALID_REQUEST', PhotoFailure.invalid), (429, 'TOO_MANY_REQUESTS', PhotoFailure.tooManyAttempts),
      (503, 'SERVICE_UNAVAILABLE', PhotoFailure.unavailable), (401, 'UNAUTHORIZED', PhotoFailure.denied), (404, 'NOT_FOUND', PhotoFailure.notFound)]) {
      test('donner son numéro, refus $status', () => _real(() async {
        final (client, _) = await _serve(status, {'code': code}, headers: {if (status == 429) 'Retry-After': '3600'});
        await expectLater(client.giveContactNumber(session, phone, '+237650000000', whatsapp: true), _photo(failure));
      }));
    }

    test('un ancien serveur répond 404 à la lecture', () => _real(() async {
      final (client, _) = await _serve(404, {'code': 'NOT_FOUND'});
      await expectLater(client.contactNumber(session, phone), _photo(PhotoFailure.notFound));
      await expectLater(client.orderAlerts(session, phone), _photo(PhotoFailure.notFound));
    }));

    test('l’interrupteur des courses commandées', () => _real(() async {
      final (client, seen) = await _serve(200, {'orderAlerts': true});
      expect(await client.orderAlerts(session, phone), isTrue);
      await client.changeOrderAlerts(session, phone, true);
      await client.changeOrderAlerts(session, phone, false);
      expect(seen, ['GET /api/v1/driver/order-alert-settings', 'PUT /api/v1/driver/order-alert-settings {"orderAlerts":"on"}',
        'PUT /api/v1/driver/order-alert-settings {"orderAlerts":"off"}']);
      final (other, _) = await _serve(200, {'orderAlerts': 'on'});
      await expectLater(other.orderAlerts(session, phone), _photo(PhotoFailure.invalidResponse));
    }));

    test('un dossier refusé parce que le numéro manque se reconnaît', () => _real(() async {
      final (client, _) = await _serve(409, {'code': 'CONTACT_NUMBER_REQUIRED'});
      await expectLater(client.sendApplication(session, phone, SubmitApplicationCommand(randomLoginId(), session.accountId, randomLoginId(), 2)),
          throwsA(isA<ApplicationProblem>().having((p) => p.failure, 'failure', ApplicationFailure.contactNumberRequired)));
    }));
  });

  group('un nouveau compte', () {
    for (final google in [false, true]) {
      testWidgets('${google ? 'avec Google' : 'par e-mail'} : le numéro vient après le nom, avant « Comment as-tu connu Ouimoon ? »', (tester) async {
        final (server, _) = await _signUp(tester, google: google);
        expect(_title, findsOneWidget);
        expect(find.text(_reason), findsOneWidget);
        expect(_question, findsNothing);
        expect(find.text('Plus tard'), findsNothing, reason: 'required for a new account');
        expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue, reason: 'WhatsApp for preference');

        await tester.enterText(_field, '6 50 00 00 00');
        await _tap(tester, find.text('Continuer'));
        expect(server.given, [('+237650000000', true)]);
        expect(_title, findsNothing);
        expect(google ? _home : _question, findsOneWidget);
      });
    }

    testWidgets('sans WhatsApp sur ce numéro : c’est dit au serveur', (tester) async {
      final (server, _) = await _signUp(tester);
      await tester.enterText(_field, '+33 6 12 34 56 78');
      await _tap(tester, find.text('J’utilise WhatsApp sur ce numéro'));
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse, reason: 'the whole line is the button');
      await _tap(tester, find.text('Continuer'));
      expect(server.given, [('+33612345678', false)]);
    });

    testWidgets('un numéro mal écrit : dit sous le champ, lu à voix haute, rien n’est envoyé', (tester) async {
      final semantics = tester.ensureSemantics();
      final (server, _) = await _signUp(tester);
      await _tap(tester, find.text('Continuer'));
      expect(find.text(_wrong), findsOneWidget);
      expect(tester.getSemantics(find.text(_wrong)), isSemantics(isLiveRegion: true));
      final colors = buildWakaTheme().colorScheme;
      expect(tester.widget<Text>(find.text(_wrong)).style?.color, colors.error);
      await tester.enterText(_field, '0612345678');
      await tester.pumpAndSettle();
      expect(find.text(_wrong), findsNothing, reason: 'gone as soon as the number is corrected');
      await _tap(tester, find.text('Continuer'));
      expect(find.text(_wrong), findsOneWidget);
      expect(server.given, isEmpty);
      expect(find.text('Plus tard'), findsNothing);

      server.refusal = const PhotoProblem(PhotoFailure.invalid);
      await tester.enterText(_field, '650000000');
      await _tap(tester, find.text('Continuer'));
      expect(find.text(_wrong), findsOneWidget, reason: 'refused by the server');
      expect(find.text('Plus tard'), findsNothing, reason: 'a wrong number is corrected, not put off');
      semantics.dispose();
    });

    for (final (failure, says) in [(PhotoFailure.uncertain, 'Pas de réponse. Réessaie.'), (PhotoFailure.unavailable, 'Service indisponible. Réessaie plus tard.'),
      (PhotoFailure.tooManyAttempts, 'Trop de changements aujourd’hui. Réessaie demain.')]) {
      testWidgets('une panne ($failure) n’empêche jamais d’entrer : « Plus tard » apparaît, et c’est redemandé', (tester) async {
        final (server, store) = await _signUp(tester, before: (s) => s.refusal = PhotoProblem(failure));
        await tester.enterText(_field, '650000000');
        await _tap(tester, find.text('Continuer'));
        expect(find.text(says), findsOneWidget);
        expect(find.widgetWithText(TextField, '650000000'), findsOneWidget, reason: 'nothing to type again');
        await _tap(tester, find.text('Plus tard'));
        expect(_title, findsNothing);
        expect(_question, findsOneWidget);
        await _tap(tester, find.text('Passer'));
        // Then the referrer's code (K109), which can wait too.
        await _tap(tester, find.text('Plus tard'));
        expect(_home, findsOneWidget);

        server.refusal = null;
        await _reopen(tester, server, store);
        expect(_title, findsOneWidget, reason: 'asked again at the next opening');
        expect(find.text('Plus tard'), findsNothing);
      });
    }

    testWidgets('le serveur ne dit rien pendant 5 secondes : l’application s’ouvre, et le numéro est demandé la fois suivante', (tester) async {
      final (server, store) = await _signUp(tester, before: (s) { s.readingTime = const Duration(seconds: 30); s.ask = false; }, wait: false);
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(_home, findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(_home, findsOneWidget);
      await tester.pump(const Duration(seconds: 30));

      server.readingTime = Duration.zero;
      await _reopen(tester, server, store);
      expect(_title, findsOneWidget);
      await tester.enterText(_field, '650000000');
      await _tap(tester, find.text('Continuer'));
      expect(_home, findsOneWidget);
      final reads = server.numberReads;
      await _reopen(tester, server, store);
      expect(_home, findsOneWidget);
      expect(server.numberReads, reads, reason: 'given: the first screen waits for nothing any more');
    });

    testWidgets('un ancien serveur ne connaît pas la question : on passe, sans la redemander', (tester) async {
      final (server, store) = await _signUp(tester, before: (s) => s.unread = const PhotoProblem(PhotoFailure.notFound));
      expect(_title, findsNothing);
      expect(_question, findsOneWidget);
      final reads = server.numberReads;
      await _reopen(tester, server, store);
      expect(server.numberReads, reads);
    });

    testWidgets('l’application fermée pendant la question : elle revient à l’ouverture', (tester) async {
      final (server, store) = await _signUp(tester);
      expect(_title, findsOneWidget);
      await _reopen(tester, server, store);
      expect(_title, findsOneWidget);
    });
  });

  group('un compte existant sans numéro', () {
    testWidgets('invité à l’ouverture, « Plus tard » toujours là, puis rien pendant 7 jours', (tester) async {
      final (login, server) = await _openHome(tester);
      expect(_title, findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse, reason: 'the keyboard waits until the field is touched');
      await _tap(tester, find.text('Plus tard'));
      expect(find.text('carte des courses'), findsOneWidget);
      expect(server.given, isEmpty);
      final session = login.session!;

      await _openHome(tester, as: session);
      expect(_title, findsNothing);

      final key = contactNumberAskedKey(session.accountId);
      final asked = DateTime.fromMillisecondsSinceEpoch(int.parse((await readPreference(key))!));
      await writePreference(key, '${asked.subtract(const Duration(days: 6, hours: 23)).millisecondsSinceEpoch}');
      final (_, soon) = await _openHome(tester, as: session);
      expect(_title, findsNothing);
      expect(soon.numberReads, 0, reason: 'the server is not even asked');
      await writePreference(key, '${asked.subtract(const Duration(days: 7, minutes: 1)).millisecondsSinceEpoch}');
      await _openHome(tester, as: session);
      expect(_title, findsOneWidget);
    });

    testWidgets('deux comptes sur le même téléphone : chacun sa semaine', (tester) async {
      final (first, _) = await _openHome(tester);
      final session = first.session!;
      await _tap(tester, find.text('Plus tard'));
      await _openHome(tester);
      expect(_title, findsOneWidget, reason: 'the other account was never asked');
      await _tap(tester, find.text('Plus tard'));
      await _openHome(tester, as: session);
      expect(_title, findsNothing);
    });

    testWidgets('donné tout de suite : enregistré, et l’accueil revient', (tester) async {
      final (_, server) = await _openHome(tester);
      await tester.enterText(_field, '237650000000');
      await _tap(tester, find.text('Continuer'));
      expect(server.given, [('+237650000000', true)]);
      expect(_title, findsNothing);
      expect(find.text('Merci, ton numéro est enregistré.'), findsOneWidget);
    });

    testWidgets('le retour du téléphone vaut « Plus tard »', (tester) async {
      await _openHome(tester);
      expect(_title, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_title, findsNothing);
      expect(find.text('carte des courses'), findsOneWidget);
    });

    testWidgets('l’accueil n’attend jamais la réponse', (tester) async {
      final (_, server) = await _openHome(tester, before: (s) => s.readingTime = const Duration(seconds: 3));
      expect(find.text('carte des courses'), findsOneWidget);
      expect(server.numberReads, 1);
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
      expect(_title, findsOneWidget);
    });

    testWidgets('numéro déjà donné : aucun écran', (tester) async {
      final (login, _) = await _openHome(tester, before: (s) { s.number = '+237650000000'; s.whatsapp = true; });
      expect(_title, findsNothing);
      final (_, again) = await _openHome(tester, as: login.session, before: (s) { s.number = '+237650000000'; s.whatsapp = true; });
      expect(again.numberReads, 0, reason: 'known on this phone for a week');
    });

    for (final failure in [PhotoFailure.notFound, PhotoFailure.uncertain, PhotoFailure.unavailable]) {
      testWidgets('pas de réponse du serveur ($failure) : aucun écran, demandé une autre fois', (tester) async {
        final (login, _) = await _openHome(tester, before: (s) => s.unread = PhotoProblem(failure));
        expect(_title, findsNothing);
        await _openHome(tester, as: login.session);
        expect(_title, findsOneWidget);
      });
    }

    final now = DateTime.now().toUtc();
    for (final (what, before) in <(String, void Function(HomeServer))>[
      ('une course', (s) { s.inProgress = true; s.rideState = 'confirmed'; }),
      ('une recherche', (s) => s.searchRunning = true),
      ('une course que le serveur ne peut pas dire', (s) => s.activeRideProblem = const PhotoProblem(PhotoFailure.uncertain)),
      ('un voyage à bord', (s) => s.seats = [_seat('boarded', now.subtract(const Duration(hours: 1)))]),
      ('un voyage qui part bientôt', (s) => s.seats = [_seat('confirmed', now.add(const Duration(minutes: 20)))]),
      ('une place à payer', (s) => s.seats = [_seat('awaiting_payment', now.add(const Duration(days: 3)))]),
    ]) {
      testWidgets('jamais pendant $what ; demandé une fois que c’est fini', (tester) async {
        final (login, server) = await _openHome(tester, before: before);
        expect(server.numberReads, 1);
        expect(_title, findsNothing);
        await _openHome(tester, as: login.session);
        expect(_title, findsOneWidget);
      });
    }

    testWidgets('un voyage payé pour la semaine prochaine n’empêche rien', (tester) async {
      await _openHome(tester, before: (s) => s.seats = [_seat('confirmed', now.add(const Duration(days: 7)))]);
      expect(_title, findsOneWidget);
    });

    testWidgets('jamais pendant qu’un chauffeur est en ligne ou qu’un trajet est suivi sur cet écran', (tester) async {
      final ride = Object();
      newVersion.busy(ride, true);
      addTearDown(() => newVersion.busy(ride, false));
      await _openHome(tester);
      expect(_title, findsNothing);
    });

    testWidgets('le nouveau compte qui n’a pas pu le donner : demandé ici, sans « Plus tard » ni retour', (tester) async {
      await _openHome(tester, before: (s) => s.fresh = true);
      expect(_title, findsOneWidget);
      expect(find.text('Plus tard'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_title, findsOneWidget);
    });

    testWidgets('déjà demandé à l’inscription pendant cette ouverture : pas deux fois', (tester) async {
      _screen(tester, const Size(390, 844));
      final (login, server) = await _openHome(tester, before: (s) => s.number = '+237650000000');
      server.number = null;
      FlutterSecureStorage.setMockInitialValues({});
      final reads = server.numberReads;
      await tester.pumpWidget(MaterialApp(home: HomeShell(key: UniqueKey(), login: login, askNumber: false, course: const Text('carte des courses'),
          voyages: const Text('voyages'), readPosition: () async => null)));
      await settle(tester);
      expect(server.numberReads, reads);
      expect(_title, findsNothing);
    });
  });

  group('Compte', () {
    Future<HomeServer> account(WidgetTester tester, void Function(HomeServer s) before) async {
      final (login, server) = await _openHome(tester, before: (s) { s.unread = const PhotoProblem(PhotoFailure.uncertain); before(s); });
      if (server.unread?.failure == PhotoFailure.uncertain) server.unread = null;
      expect(_title, findsNothing);
      await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: AccountTab(login: login)));
      await settle(tester);
      return server;
    }

    testWidgets('« Numéro WhatsApp » montre le numéro donné et ouvre l’écran pour le changer', (tester) async {
      final server = await account(tester, (s) { s.number = '+237650000000'; s.whatsapp = true; });
      expect(find.text('Numéro WhatsApp'), findsOneWidget);
      expect(find.text('+237 6 50 00 00 00'), findsOneWidget);
      await _tap(tester, find.text('Numéro WhatsApp'));
      expect(_title, findsOneWidget);
      expect(find.widgetWithText(TextField, '6 50 00 00 00'), findsOneWidget, reason: 'the number to correct, already there');
      expect(find.byTooltip('Retour'), findsOneWidget);
      expect(find.text('Plus tard'), findsNothing, reason: 'the arrow is enough');

      await tester.enterText(_field, '690123456');
      await _tap(tester, find.text('J’utilise WhatsApp sur ce numéro'));
      await tester.tap(find.text('Enregistrer'));
      await settle(tester);
      expect(server.given, [('+237690123456', false)]);
      expect(find.text('+237 6 90 12 34 56 (sans WhatsApp)'), findsOneWidget);
    });

    testWidgets('pas encore donné : dit, et proposé', (tester) async {
      await account(tester, (_) {});
      expect(find.text('Pas encore donné'), findsOneWidget);
      await _tap(tester, find.text('Numéro WhatsApp'));
      expect(_title, findsOneWidget);
      await _tap(tester, find.byTooltip('Retour'));
      expect(find.text('Pas encore donné'), findsOneWidget);
    });

    testWidgets('un ancien serveur : pas de ligne', (tester) async {
      await account(tester, (s) => s.unread = const PhotoProblem(PhotoFailure.notFound));
      expect(find.text('Numéro WhatsApp'), findsNothing);
    });
  });

  group('l’écran', () {
    Future<void> show(WidgetTester tester, {required Size size, double text = 1, double keyboard = 0, WakaThemeChoice theme = WakaThemeChoice.light}) async {
      _screen(tester, size);
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      final flow = LoginFlow(NewAccountServer()..refusal = const PhotoProblem(PhotoFailure.uncertain), MemoryStore());
      addTearDown(flow.dispose);
      await flow.initialize();
      await flow.register(paulEmail, paulPassword);
      await flow.checkAccount();
      await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(theme), builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)), child: child!),
          home: ContactNumberPage(key: UniqueKey(), login: flow, later: true, onDone: (_) {}, onBack: () {})));
      await tester.pumpAndSettle();
    }

    for (final theme in WakaThemeChoice.values) {
      for (final (size, text, keyboard) in [(const Size(280, 653), 1.0, 0.0), (const Size(280, 653), 2.0, 300.0), (const Size(320, 568), 1.0, 260.0),
        (const Size(320, 568), 2.0, 0.0), (const Size(360, 640), 1.3, 280.0), (const Size(844, 390), 1.0, 200.0)]) {
        testWidgets('rien ne déborde : ${theme.name}, ${size.width.toInt()} px, texte x$text, clavier ${keyboard.toInt()}', (tester) async {
          await show(tester, size: size, text: text, keyboard: keyboard, theme: theme);
          await tester.enterText(_field, '12');
          await _tap(tester, find.text('Continuer'));
          expect(find.text(_wrong), findsOneWidget);
          await tester.enterText(_field, '650000000');
          await _tap(tester, find.text('Continuer'));
          expect(find.text('Pas de réponse. Réessaie.'), findsOneWidget);
          for (final what in [find.text(_reason), find.text('Plus tard'), find.byType(Switch)]) {
            await tester.ensureVisible(what);
            final box = tester.getRect(what);
            expect(box.left, greaterThanOrEqualTo(0));
            expect(box.right, lessThanOrEqualTo(size.width));
          }
          for (final button in [find.byKey(const Key('contact-whatsapp')), find.widgetWithText(TextButton, 'Plus tard'),
            find.widgetWithText(FilledButton, 'Continuer'), find.widgetWithIcon(IconButton, Icons.arrow_back)]) {
            expect(tester.getSize(button).height, greaterThanOrEqualTo(48), reason: '$button');
          }
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('+237 reste devant tant que le numéro n’a pas d’indicatif', (tester) async {
      await show(tester, size: const Size(390, 844));
      Finder prefix() => find.text('+237 ');
      expect(prefix(), findsOneWidget);
      await tester.enterText(_field, '6 50');
      await tester.pumpAndSettle();
      expect(prefix(), findsOneWidget);
      for (final typed in ['+33 6', '0033', '237 6']) {
        await tester.enterText(_field, typed);
        await tester.pumpAndSettle();
        expect(prefix(), findsNothing, reason: typed);
      }
      final field = tester.widget<TextField>(_field);
      expect(field.keyboardType, TextInputType.phone);
      expect(field.autofillHints, [AutofillHints.telephoneNumber]);
    });
  });
}

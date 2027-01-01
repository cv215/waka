import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/core/presentation/preference_store.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/home/application/app_controls.dart';
import 'package:waka_mobile/features/home/application/new_version.dart';
import 'package:waka_mobile/features/home/presentation/control_bar.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/commercial_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/offer_models.dart';
import 'package:waka_mobile/features/identity/data/referral_models.dart';
import 'package:waka_mobile/features/identity/data/return_models.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/presentation/welcome_question.dart';
import 'package:waka_mobile/features/referrals/presentation/referral_advantage.dart';
import 'package:waka_mobile/features/referrals/presentation/referral_page.dart';
import 'package:waka_mobile/features/referrals/presentation/sponsor_code.dart';
import 'package:waka_mobile/features/referrals/presentation/your_turn_bar.dart';
import 'package:waka_mobile/features/returns/application/object_returns.dart';
import 'package:waka_mobile/features/returns/presentation/return_bar.dart';
import 'package:waka_mobile/features/rides/application/after_rides.dart';
import 'package:waka_mobile/features/rides/presentation/after_ride_bar.dart';
import 'package:waka_mobile/features/rides/presentation/arrival_question.dart';

import 'app_controls_test.dart' show controls;
import 'arrival_question_test.dart' show ArrivalFixture;
import 'city_ride_test.dart' show fakeRideMap;
import 'driver_document_test.dart' as fixture;
import 'login_flow_test.dart' show MemoryStore, paulEmail, paulPassword;
import 'sponsor_code_test.dart' show SponsorServer;

final _ends = DateTime.utc(2027, 4, 1, 12);

/// Mirrors K117: nothing while the offer is off, which is how it arrives.
class AdvantageServer extends SponsorServer implements ReferralAdvantageGateway, WelcomeGateway {
  ReferralAdvantage answer = const ReferralAdvantage();
  bool mute = false;
  int asked = 0;
  @override
  Future<ReferralAdvantage> referralAdvantage(LoginSession s, String client) async {
    asked++;
    if (mute) await Future<void>.delayed(const Duration(minutes: 1));
    return answer;
  }
  @override
  Future<WelcomeView> welcome(LoginSession s, String client) async => const WelcomeView(ask: true, codeOpen: true);
  @override
  Future<void> answerWelcome(LoginSession s, String client, String source) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

/// A ride whose arrival waits for its client's answer.
class ArrivedServer extends AdvantageServer implements ArrivalGateway {
  @override
  Future<List<ArrivalQuestionView>> arrivals(LoginSession s, String client) async => [ArrivalQuestionView('33333333-3333-4333-8333-333333333333',
      DateTime.utc(2027, 1, 2, 9), 'client', 'asked', DateTime.utc(2027, 1, 2, 10), 40, 0, null)];
  @override
  Future<ArrivalQuestionView> answerArrival(LoginSession s, String client, String rideId, bool arrived) => throw UnimplementedError();
}

/// A driver writes about something left in the car.
class CalledServer extends AdvantageServer implements AfterRideGateway {
  @override
  Future<List<AfterRideView>> afterRides(LoginSession s, String client) async {
    final ended = DateTime.now().toUtc().subtract(const Duration(minutes: 5));
    return AfterRideView.parseList([{'reservationId': '33333333-3333-4333-8333-333333333333', 'viewerRole': 'client', 'otherFirstName': 'Samuel',
      'endedAt': ended.toIso8601String(), 'openUntil': ended.add(const Duration(minutes: 30)).toIso8601String(), 'waitingMessages': 1,
      'ringsLeft': 0, 'nextRingAt': null, 'lastRingAt': null}]);
  }
  @override
  Future<RingView> ringDriver(LoginSession s, String client, String rideId, String key) => throw UnimplementedError();
}

/// Something left in the car comes back (K116).
class ReturnedServer extends AdvantageServer implements ReturnGateway {
  bool over = false;
  @override
  Future<List<ReturnView>> myReturns(LoginSession s, String client) async => ReturnView.parseList([{
    'returnId': '51111111-2222-4333-8444-555555555555', 'incidentId': '61111111-2222-4333-8444-555555555555', 'reservationKind': 'ride',
    'reservationId': '33333333-3333-4333-8333-333333333333', 'viewerRole': 'client', 'state': over ? 'delivered' : 'on_way', 'object': 'bag',
    'askedAt': '2027-01-01T05:00:00Z', 'changedAt': '2027-01-01T05:10:00Z', 'distanceKm': 5, 'minutes': 15, 'priceXaf': 900,
    if (over) ...{'endedBy': 'code', 'endedAt': '2027-01-01T05:30:00Z'} else ...{'place': {'latitude': 3.89, 'longitude': 11.5}, 'code': '048213'},
  }]);
}

/// The home of a client whose first ride ends on the screen.
class HomeServer extends ArrivalFixture implements ReferralAdvantageGateway, ReferralGateway {
  HomeServer(super.session);
  @override
  Future<ReferralAdvantage> referralAdvantage(LoginSession s, String client) async => _on(invite: !inProgress);
  @override
  Future<ReferralView> referral(LoginSession s, String client) async => const ReferralView('WAKA2345', false, null);
  @override
  Future<LinkageView> attachReferrer(LoginSession s, String client, String code) => throw UnimplementedError();
}

class _Team implements ControlsGateway {
  @override
  Future<Object?> publicControls() async => controls(announcements: [{'id': '22222222-2222-4222-8222-222222222222', 'fr': 'Ouimoon revient à 15 h.',
      'en': 'Ouimoon is back at 3 pm.', 'audience': 'everyone', 'tone': 'info'}]);
}

class _RealHttp extends HttpOverrides {}

/// The application's own typeface: the tests' one is twice as wide, and the sizes measured here must be the real ones.
Future<void> _realTypeface() async {
  final font = FontLoader('Manrope');
  for (final file in Directory('assets/fonts').listSync().whereType<File>().where((f) => f.path.contains('Manrope') && f.path.endsWith('.ttf'))) {
    font.addFont(file.readAsBytes().then((bytes) => bytes.buffer.asByteData()));
  }
  await font.load();
}

ReferralAdvantage _on({int discount = 50, int rides = 5, bool invite = false}) =>
    ReferralAdvantage(discountXaf: discount, rides: rides, endsAt: _ends, invite: invite);

Future<LoginFlow> _signedIn(AdvantageServer server) async {
  server.name = 'Paul Etoa';
  final flow = LoginFlow(server, MemoryStore());
  addTearDown(flow.dispose);
  await flow.initialize();
  await flow.signInWithEmail(paulEmail, paulPassword);
  await flow.checkAccount();
  return flow;
}

Future<void> _show(WidgetTester tester, Widget child, {Size size = const Size(390, 844), double text = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(MaterialApp(key: UniqueKey(), theme: buildWakaTheme(), home: child));
  await tester.pumpAndSettle();
}

final _note = find.byKey(const Key('avantage-filleul')), _turn = find.byKey(const Key('a-ton-tour'));

void main() {
  setUpAll(_realTypeface);
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() { appVariant = AppVariant.combined; appLanguage.value = AppLanguage.fr; });

  test('lecture stricte : tout est vide quand l’offre est éteinte, rien d’incomplet ni d’inconnu', () {
    const off = {'discountXaf': null, 'rides': null, 'endsAt': null, 'invite': false};
    const on = {'discountXaf': 50, 'rides': 5, 'endsAt': '2027-04-01T12:00:00Z', 'invite': true};
    expect(ReferralAdvantage.parse(off).running, isFalse);
    final view = ReferralAdvantage.parse(on);
    expect((view.discountXaf, view.rides, view.endsAt, view.invite), (50, 5, _ends, true));
    for (final bad in <Object?>[null, {...off, 'invite': true}, {...on, 'rides': null}, {...on, 'endsAt': null}, {...on, 'discountXaf': null},
      {...on, 'discountXaf': 0}, {...on, 'discountXaf': 60000}, {...on, 'rides': 11}, {...on, 'rides': '5'}, {...on, 'invite': 1},
      {...on, 'budgetXaf': 50000}, {...on}..remove('invite')]) {
      expect(() => ReferralAdvantage.parse(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
  });

  test('« Offres et codes promo » connaît l’offre des filleuls', () {
    final offer = OfferView.parse({'id': '11111111-1111-4111-8111-111111111111', 'kind': 'referred', 'label': 'Offre des filleuls',
      'discountKind': 'amount', 'discountValue': 50, 'maxDiscountXaf': 50, 'ridesLeft': 5, 'endsAt': '2027-04-01T12:00:00Z'});
    expect((offer.kind, offer.amountText), ('referred', '−50\u00a0F'));
    expect(offer.townRidesText, 'Sur tes 5 prochaines courses en ville');
  });

  test('les phrases, au singulier et au pluriel, dans les deux langues', () {
    expect(advantageForMe(_on()), '50\u00a0F de moins sur tes 5 premières courses en ville');
    expect(advantageForMe(_on(rides: 1)), '50\u00a0F de moins sur ta première course en ville');
    expect(advantageForThem(_on(rides: 1)), contains('sur sa première course en ville'));
    expect(advantageUntil(_on()), 'Offre limitée, jusqu’au 01/04/2027 au plus tard.');
    appLanguage.value = AppLanguage.en;
    expect(advantageForMe(_on()), '50\u00a0F off each of your first 5 rides in town');
    expect(advantageForThem(_on()), startsWith('Right now, whoever signs up with your code'));
    expect(advantageUntil(_on()), 'Limited offer, until 01/04/2027 at the latest.');
  });

  test('un serveur revenu à une version plus ancienne refuse « ?filleuls » : les autres offres se montrent quand même', () async {
    Future<(LoginClient, List<String>)> serve(int refusal) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0), seen = <String>[];
      server.listen((request) async {
        seen.add('${request.uri}');
        final refused = request.uri.hasQuery;
        request.response.statusCode = refused ? refusal : 200;
        request.response.headers.set('Cache-Control', 'no-store');
        request.response.headers.set('Content-Type', refused ? 'application/problem+json' : 'application/json');
        request.response.write(jsonEncode(refused ? {'code': 'INVALID_REQUEST'} : [
          {'id': '11111111-1111-4111-8111-111111111111', 'kind': 'code', 'label': 'Lancement', 'discountKind': 'amount', 'discountValue': 300,
            'maxDiscountXaf': 300, 'ridesLeft': 2, 'endsAt': '2027-04-01T12:00:00Z'}]));
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));
      final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}', releaseMode: false));
      addTearDown(client.dispose);
      return (client, seen);
    }

    final session = (await _signedIn(AdvantageServer())).session!;
    await HttpOverrides.runWithHttpOverrides(() async {
      final (older, seen) = await serve(400);
      expect((await older.offers(session, randomLoginId())).single.label, 'Lancement');
      expect(seen, ['/api/v1/me/offers?filleuls', '/api/v1/me/offers']);
      // A closed session is not a question to ask again.
      final (closed, once) = await serve(401);
      await expectLater(closed.offers(session, randomLoginId()), throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', PhotoFailure.denied)));
      expect(once, ['/api/v1/me/offers?filleuls']);
    }, _RealHttp());
  });

  test('un serveur d’avant les prospecteurs refuse « ?prospecteurs » : le parrainage et la question se lisent quand même', () async {
    final session = (await _signedIn(AdvantageServer())).session!;
    await HttpOverrides.runWithHttpOverrides(() async {
      for (final known in [false, true]) {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0), seen = <String>[];
        server.listen((request) async {
          final body = await utf8.decodeStream(request);
          seen.add('${request.uri}${body.isEmpty ? '' : ' $body'}');
          final refused = request.uri.hasQuery && !known, welcome = request.uri.path.endsWith('welcome');
          request.response.statusCode = refused ? 400 : 200;
          request.response.headers.set('Cache-Control', 'no-store');
          request.response.headers.set('Content-Type', refused ? 'application/problem+json' : 'application/json');
          request.response.write(jsonEncode(refused ? {'code': 'INVALID_REQUEST'}
              : request.method == 'POST' ? {'name': 'Serge N.', 'attachedAt': '2027-01-01T18:00:00Z', 'created': true}
              : welcome ? {'ask': true, 'source': null, 'commercial': null, 'codeOpen': true, if (known) 'clientOpen': false}
              : {'referralCode': 'WAKA2345', 'referrerAttached': false, 'attachedAt': null, if (known) 'replaced': true}));
          await request.response.close();
        });
        addTearDown(() => server.close(force: true));
        final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}', releaseMode: false));
        addTearDown(client.dispose);
        final id = randomLoginId();
        expect((await client.referral(session, id)).replaced, known);
        expect((await client.welcome(session, id)).clientOpen, !known);
        // « named »: the person has read what the prospector sees of them.
        expect(await client.attachCommercial(session, id, 'KRTWPQ', CodeSide.client), 'Serge N.');
        expect(seen, [
          '/api/v1/me/referral?prospecteurs', if (!known) '/api/v1/me/referral',
          '/api/v1/me/welcome?prospecteurs', if (!known) '/api/v1/me/welcome',
          '/api/v1/me/commercial {"code":"KRTWPQ","side":"CLIENT","named":"true"}']);
      }
    }, _RealHttp());
  });

  testWidgets('offre éteinte : ni le parrainage, ni le code, ni l’inscription n’en parlent', (tester) async {
    final server = AdvantageServer(), flow = await _signedIn(server);
    Uri? opened;
    await _show(tester, ReferralPage(login: flow, openLink: (link) async { opened = link; return true; }));
    expect(_note, findsNothing);
    await tester.ensureVisible(find.text('Partager sur WhatsApp'));
    await tester.tap(find.text('Partager sur WhatsApp'));
    await tester.pumpAndSettle();
    expect(opened!.queryParameters['text'], allOf(contains('WAKA2345'), isNot(contains('de moins'))));
    await _show(tester, SponsorCodePage(login: flow));
    expect(_note, findsNothing);
    expect(find.textContaining('tu ne paies rien de plus'), findsOneWidget);
    await _show(tester, WelcomeQuestion(login: flow, waiting: const SizedBox(), onDone: () {}));
    await tester.tap(find.text('Passer'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('invitation-code')), findsOneWidget);
    expect(_note, findsNothing);
  });

  testWidgets('offre allumée : l’avantage est dit au parrain, dans son message, et à qui met un code', (tester) async {
    final server = AdvantageServer()..answer = _on(), flow = await _signedIn(server);
    Uri? opened;
    await _show(tester, ReferralPage(login: flow, openLink: (link) async { opened = link; return true; }));
    expect(find.textContaining('qui s’inscrit avec ton code paie 50\u00a0F de moins sur ses 5 premières courses'), findsOneWidget);
    await tester.ensureVisible(find.text('Partager sur WhatsApp'));
    await tester.tap(find.text('Partager sur WhatsApp'));
    await tester.pumpAndSettle();
    final message = opened!.queryParameters['text']!;
    expect(message, contains('Tu paies 50\u00a0F de moins sur tes 5 premières courses en ville.'));
    expect(message, contains('jusqu’au 01/04/2027 au plus tard'), reason: 'un message reste longtemps dans une conversation');
    expect(message, endsWith('https://ouimoon.com/inscription?c=WAKA2345'));

    await _show(tester, WelcomeQuestion(login: flow, waiting: const SizedBox(), onDone: () {}));
    await tester.tap(find.text('Passer'));
    await tester.pumpAndSettle();
    expect(find.text('Avec un code de parrain\u00a0: 50\u00a0F de moins sur tes 5 premières courses en ville.'), findsOneWidget);
    expect(find.textContaining('Seul celui d’un parrain donne la réduction.'), findsOneWidget);

    // Sent by a prospector: that code brings no reduction, none is promised.
    await _show(tester, WelcomeQuestion(login: flow, waiting: const SizedBox(), onDone: () {}));
    await tester.ensureVisible(find.text('Un prospecteur Ouimoon'));
    await tester.tap(find.text('Un prospecteur Ouimoon'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Continuer'));
    await tester.tap(find.text('Continuer'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('invitation-code')), findsOneWidget);
    expect(_note, findsNothing);
    expect(find.textContaining('la réduction'), findsNothing);

    await _show(tester, SponsorCodePage(login: flow));
    expect(_note, findsOneWidget);
    expect(find.textContaining('tu ne paies rien de plus'), findsNothing);
    await tester.enterText(find.byKey(const Key('sponsor-code')), SponsorServer.sponsor);
    await tester.ensureVisible(find.text('Enregistrer ce code'));
    await tester.tap(find.text('Enregistrer ce code'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(server.calls, contains('sponsor:${SponsorServer.sponsor}'));
  });

  testWidgets('première course : l’avantage est dit avec le code, puis redit une fois enregistré', (tester) async {
    final server = AdvantageServer()..answer = _on(), flow = await _signedIn(server), orders = <bool>[];
    Future<void> order() async {
      await _show(tester, Scaffold(body: Builder(builder: (context) => TextButton(
          onPressed: () async => orders.add(await sponsorCodeFirst(context, flow, next: 'Ta commande continue juste après.')), child: const Text('Commander')))));
      await tester.tap(find.text('Commander'));
    }
    await order();
    await tester.pumpAndSettle();
    expect(_note, findsOneWidget);
    await tester.enterText(find.byKey(const Key('sponsor-code')), SponsorServer.sponsor);
    await tester.ensureVisible(find.text('Enregistrer et continuer'));
    await tester.tap(find.text('Enregistrer et continuer'));
    await tester.pumpAndSettle();
    expect(orders, [true]);
    expect(find.text('Parrain enregistré. Tu paies 50\u00a0F de moins sur tes 5 premières courses en ville. Offre limitée, jusqu’au 01/04/2027 au plus tard.'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));

  });

  testWidgets('serveur muet sur l’avantage : le code se demande quand même, rien n’est promis', (tester) async {
    final server = AdvantageServer()..answer = _on()..mute = true, flow = await _signedIn(server);
    await _show(tester, Scaffold(body: Builder(builder: (context) => TextButton(
        onPressed: () => sponsorCodeFirst(context, flow, next: 'Ta commande continue juste après.'), child: const Text('Commander')))));
    await tester.tap(find.text('Commander'));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sponsor-code')), findsOneWidget);
    expect(_note, findsNothing);
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('application chauffeur : rien n’est demandé ni promis, la remise est pour les clients', (tester) async {
    appVariant = AppVariant.driver;
    final server = AdvantageServer()..answer = _on(invite: true), flow = await _signedIn(server);
    await _show(tester, Scaffold(body: Column(children: [YourTurnBar(login: flow), Expanded(child: SponsorCodePage(login: flow))])));
    expect(_note, findsNothing);
    expect(_turn, findsNothing);
    expect(server.asked, 0);
  });

  group('« À ton tour »', () {
    Future<(AdvantageServer, LoginFlow, List<Uri>)> turn(WidgetTester tester, {bool opens = true, bool invite = true, bool here = true,
        Size size = const Size(390, 844), double text = 1, int rides = 5}) async {
      final server = AdvantageServer()..answer = _on(invite: invite, rides: rides), flow = await _signedIn(server), links = <Uri>[];
      await _show(tester, Scaffold(body: const SizedBox.expand(), bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        YourTurnBar(login: flow, here: here, room: size.height - 290, openLink: (link) async { links.add(link); return opens; }),
      ])), size: size, text: text);
      return (server, flow, links);
    }

    testWidgets('une fois par compte : partagée sur WhatsApp, elle s’en va et ne revient plus', (tester) async {
      final (server, flow, links) = await turn(tester);
      expect(find.text('À ton tour'), findsOneWidget);
      expect(find.textContaining('gagne un bonus sur chaque course en ville de tes proches, pendant 12 mois. Eux paient 50\u00a0F de moins sur leurs 5 premières courses en ville.'), findsOneWidget);
      expect(find.descendant(of: _turn, matching: find.text('Leur réduction est limitée\u00a0: jusqu’au 01/04/2027 au plus tard.')), findsOneWidget,
          reason: 'la limite n’est pas celle du bonus de 12 mois');
      await tester.tap(find.text('Partager sur WhatsApp'));
      await tester.pumpAndSettle();
      expect(links.single.host, 'wa.me');
      expect(links.single.queryParameters['text'], endsWith('https://ouimoon.com/inscription?c=WAKA2345'));
      expect(_turn, findsNothing);
      final asked = server.asked;
      await _show(tester, Scaffold(body: YourTurnBar(login: flow)));
      expect(_turn, findsNothing);
      expect(server.asked, asked, reason: 'plus rien n’est demandé au serveur');
    });

    testWidgets('fermée, elle ne revient plus ; elle ne se montre ni sans première course ni sans l’offre', (tester) async {
      final (_, flow, links) = await turn(tester);
      await tester.tap(find.byTooltip('Fermer'));
      await tester.pumpAndSettle();
      expect(_turn, findsNothing);
      await _show(tester, Scaffold(body: YourTurnBar(login: flow)));
      expect(_turn, findsNothing);
      expect(links, isEmpty);
      FlutterSecureStorage.setMockInitialValues({});
      final (_, other, _) = await turn(tester, invite: false);
      expect(_turn, findsNothing);
      expect(await readPreference(yourTurnKey(other.session!.accountId)), isNull, reason: 'elle pourra encore venir après la première course');
    });

    testWidgets('pendant une course elle attend, et n’est pas comptée comme vue', (tester) async {
      final ride = Object();
      newVersion.busy(ride, true);
      addTearDown(() => newVersion.busy(ride, false));
      final (_, flow, _) = await turn(tester);
      expect(_turn, findsNothing);
      expect(await readPreference(yourTurnKey(flow.session!.accountId)), isNull);
      newVersion.busy(ride, false);
      await tester.pumpAndSettle();
      expect(_turn, findsOneWidget);
      expect(await readPreference(yourTurnKey(flow.session!.accountId)), '1');
    });

    testWidgets('arrivée sous une autre page, elle n’est comptée comme vue qu’au retour', (tester) async {
      final server = AdvantageServer()..answer = _on(invite: true), flow = await _signedIn(server), nav = GlobalKey<NavigatorState>();
      final ride = Object();
      newVersion.busy(ride, true);
      addTearDown(() => newVersion.busy(ride, false));
      await tester.pumpWidget(MaterialApp(navigatorKey: nav, theme: buildWakaTheme(), home: Scaffold(body: YourTurnBar(login: flow))));
      await tester.pumpAndSettle();
      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Portefeuille'))));
      await tester.pumpAndSettle();
      newVersion.busy(ride, false);
      await tester.pumpAndSettle();
      expect(await readPreference(yourTurnKey(flow.session!.accountId)), isNull);
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(_turn, findsOneWidget);
      expect(await readPreference(yourTurnKey(flow.session!.accountId)), '1');
    });

    testWidgets('téléphone qui n’enregistre rien : fermée, elle ne revient pas au retour dans l’application', (tester) async {
      var now = DateTime.utc(2027, 1, 2, 10);
      final server = AdvantageServer()..answer = _on(invite: true), flow = await _signedIn(server);
      await _show(tester, Scaffold(body: YourTurnBar(login: flow, clock: () => now)));
      await tester.tap(find.byTooltip('Fermer'));
      await tester.pumpAndSettle();
      FlutterSecureStorage.setMockInitialValues({});
      now = now.add(const Duration(hours: 1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(_turn, findsNothing);
    });

    testWidgets('sur la question d’arrivée, elle attend ; la question partie, elle se montre', (tester) async {
      final server = ArrivedServer()..answer = _on(invite: true), flow = await _signedIn(server);
      late BuildContext page;
      await _show(tester, Scaffold(body: Builder(builder: (context) { page = context; return const SizedBox.expand(); })));
      unawaited(askArrival(page, flow));
      await tester.pumpAndSettle();
      expect(arrivalQuestionOpen, isTrue);
      // Opened while the question is on the screen, as at the return in the app.
      final entry = OverlayEntry(builder: (_) => Align(alignment: Alignment.topCenter, child: Material(child: YourTurnBar(login: flow))));
      Overlay.of(page).insert(entry);
      addTearDown(entry.remove);
      await tester.pumpAndSettle();
      expect(_turn, findsNothing);
      Navigator.of(page).pop();
      await tester.pumpAndSettle();
      expect(arrivalQuestionOpen, isFalse);
      expect(_turn, findsOneWidget);
    });

    testWidgets('le message d’un chauffeur pour un objet oublié passe d’abord ; lu, la carte se montre', (tester) async {
      final server = CalledServer()..answer = _on(invite: true), flow = await _signedIn(server);
      await _show(tester, Scaffold(body: const SizedBox.expand(), bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        AfterRideBar(login: flow), YourTurnBar(login: flow),
      ])), size: const Size(360, 640));
      expect(find.byKey(const Key('appel-apres-course')), findsOneWidget);
      expect(_turn, findsNothing);
      expect(await readPreference(yourTurnKey(flow.session!.accountId)), isNull, reason: 'pas encore vue');
      final rides = AfterRides.of(flow);
      rides.seen(rides.waiting!.reservationId);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('appel-apres-course')), findsNothing);
      expect(_turn, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('un objet qui revient passe d’abord, jamais deux cartes l’une sur l’autre ; fini, la carte se montre', (tester) async {
      final server = ReturnedServer()..answer = _on(invite: true), flow = await _signedIn(server);
      await _show(tester, Scaffold(body: const SizedBox.expand(), bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        ReturnBar(login: flow), YourTurnBar(login: flow),
      ])), size: const Size(360, 640));
      expect(find.byKey(const Key('retour-objet')), findsOneWidget);
      expect(_turn, findsNothing);
      expect(await readPreference(yourTurnKey(flow.session!.accountId)), isNull, reason: 'pas encore vue');
      server.over = true;
      await ObjectReturns.of(flow).read();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('retour-objet')), findsNothing);
      expect(_turn, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('sur un autre onglet elle se retire, sans être comptée comme vue ; revenue à l’accueil, elle se montre', (tester) async {
      final (_, flow, _) = await turn(tester, here: false);
      expect(_turn, findsNothing);
      expect(await readPreference(yourTurnKey(flow.session!.accountId)), isNull);
      await _show(tester, Scaffold(body: YourTurnBar(login: flow)));
      expect(_turn, findsOneWidget);
    });

    testWidgets('vue entre-temps dans une autre page du navigateur : elle ne se montre pas une seconde fois', (tester) async {
      var now = DateTime.utc(2027, 1, 2, 10);
      final server = AdvantageServer()..answer = _on(invite: true), flow = await _signedIn(server), ride = Object();
      newVersion.busy(ride, true);
      addTearDown(() => newVersion.busy(ride, false));
      await _show(tester, Scaffold(body: YourTurnBar(login: flow, clock: () => now)));
      await writePreference(yourTurnKey(flow.session!.accountId), '1');
      now = now.add(const Duration(minutes: 25));
      newVersion.busy(ride, false);
      await tester.pumpAndSettle();
      expect(_turn, findsNothing);
    });

    testWidgets('sans assez de place elle attend, sans être comptée comme vue', (tester) async {
      final (_, flow, _) = await turn(tester, size: const Size(740, 360));
      expect(_turn, findsNothing);
      expect(await readPreference(yourTurnKey(flow.session!.accountId)), isNull);
    });

    testWidgets('WhatsApp absent : c’est dit, avec l’endroit où retrouver le lien', (tester) async {
      await turn(tester, opens: false);
      await tester.tap(find.text('Partager sur WhatsApp'));
      await tester.pumpAndSettle();
      expect(find.text('WhatsApp n’a pas pu s’ouvrir. Ton lien est dans Compte, Parrainage.'), findsOneWidget);
    });

    testWidgets('petits écrans et gros caractères : la limite, le bouton et « Fermer » restent entiers, sans rien faire défiler', (tester) async {
      for (final (size, text) in [(const Size(280, 653), 1.0), (const Size(320, 568), 1.0), (const Size(320, 568), 1.15), (const Size(320, 568), 2.0), (const Size(360, 640), 1.15), (const Size(360, 640), 1.3), (const Size(360, 800), 1.3),
          (const Size(390, 844), 1.0), (const Size(412, 915), 2.0), (const Size(600, 540), 1.0), (const Size(768, 1024), 1.0)]) {
        FlutterSecureStorage.setMockInitialValues({});
        await turn(tester, size: size, text: text);
        expect(_turn, findsOneWidget, reason: '$size');
        final card = tester.getRect(_turn);
        for (final whole in [find.byKey(const Key('a-ton-tour-limite')), find.ancestor(of: find.text('Partager sur WhatsApp'), matching: find.byWidgetPredicate((w) => w is FilledButton)), find.byTooltip('Fermer')]) {
          final box = tester.getRect(whole);
          expect(card.contains(box.topLeft) && box.right <= card.right && box.bottom <= card.bottom, isTrue, reason: '$size $text $box $card');
        }
        await tester.tap(find.text('Partager sur WhatsApp'));
        await tester.pumpAndSettle();
        expect(_turn, findsNothing, reason: '$size');
        expect(tester.takeException(), isNull, reason: '$size');
      }
    });

    testWidgets('l’offre arrêtée pendant qu’elle attendait : elle ne se montre pas, et pourra encore venir', (tester) async {
      var now = DateTime.utc(2027, 1, 2, 10);
      final server = AdvantageServer()..answer = _on(invite: true), flow = await _signedIn(server), ride = Object();
      newVersion.busy(ride, true);
      addTearDown(() => newVersion.busy(ride, false));
      await _show(tester, Scaffold(body: YourTurnBar(login: flow, clock: () => now)));
      expect(server.asked, 1);
      server.answer = const ReferralAdvantage();
      now = now.add(const Duration(minutes: 25));
      newVersion.busy(ride, false);
      await tester.pumpAndSettle();
      expect(_turn, findsNothing);
      expect(server.asked, 2, reason: 'revérifiée avant d’être montrée, une seule fois');
      expect(await readPreference(yourTurnKey(flow.session!.accountId)), isNull);
    });

    testWidgets('le message de l’équipe passe d’abord ; fermé, la carte se montre', (tester) async {
      final former = appControls;
      addTearDown(() => appControls = former);
      appControls = AppControls(_Team(), read: (_) async => null, write: (_, _) async {});
      await appControls.refresh();
      expect(appControls.notice, isNotNull);
      final server = AdvantageServer()..answer = _on(invite: true), flow = await _signedIn(server);
      await _show(tester, Scaffold(body: const SizedBox.expand(), bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        YourTurnBar(login: flow), const ControlBar(),
      ])), size: const Size(360, 640));
      expect(_turn, findsNothing);
      expect(await readPreference(yourTurnKey(flow.session!.accountId)), isNull);
      await tester.tap(find.byTooltip('Fermer'));
      await tester.pumpAndSettle();
      expect(_turn, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    // The real home and ride pages: the card must never cover the end of a ride, above all on the smallest screens.
    for (final (size, text) in [(const Size(320, 568), 1.0), (const Size(360, 640), 1.3), (const Size(390, 844), 1.0)]) {
      testWidgets('accueil réel ${size.width.toInt()}x${size.height.toInt()} : jamais sur une course ni sur sa fin, seulement sur « Où vas-tu ? »', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = text;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final former = newVersion;
        newVersion = NewVersion(read: () async => null, reload: () {});
        addTearDown(() => newVersion = former);
        final (login, server) = (await tester.runAsync(() async {
          final session = fixture.grant(), store = fixture.MemoryStore();
          await store.write(LoginSnapshot(randomLoginId(), session: session));
          final server = HomeServer(session)..rideState = 'boarded'..inProgress = true..asClient = true;
          final login = LoginFlow(server, store);
          await login.initialize();
          return (login, server);
        }))!;
        Future<void> moments() async {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          for (var i = 0; i < 12; i++) { await tester.pump(const Duration(milliseconds: 100)); }
        }
        await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: HomeShell(login: login, askNumber: false, voyages: const Text('voyages'),
            mapBuilder: fakeRideMap, readPosition: () async => null)));
        await moments();
        expect(_turn, findsNothing, reason: 'une course est en cours');
        final until = DateTime.now().toUtc().add(const Duration(minutes: 10));
        server..rideState = 'finished'..inProgress = false..rows = [{'reservationId': '11111111-2222-4333-8444-555555555555', 'viewerRole': 'client', 'state': 'asked',
            'createdAt': '2026-12-16T17:02:00Z', 'answerBefore': '${until.toIso8601String().split('.').first}Z', 'metres': 40, 'driverXaf': 0, 'incidentId': null}];
        await tester.pump(const Duration(seconds: 5));
        await moments();
        expect(find.text('Es-tu bien arrivé\u00a0?'), findsOneWidget);
        expect(_turn, findsNothing, reason: 'la question d’abord');
        await tester.tap(find.text('Oui, je suis arrivé'));
        await moments();
        final end = find.text('Nouvelle course');
        expect(end, findsOneWidget);
        expect(_turn, findsNothing, reason: 'l’écran de fin de course reste entier');
        expect(await readPreference(yourTurnKey(login.session!.accountId)), isNull);
        await tester.ensureVisible(end);
        await tester.tap(end);
        await moments();
        expect(_turn, findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(tester.getRect(_turn).top, greaterThan(tester.getRect(find.ancestor(of: find.text('Où vas-tu\u00a0?'), matching: find.byType(Material)).first).bottom),
            reason: 'le premier champ de l’application reste libre');

        // Lying down there is no room under the field: the card waits, and comes back with the phone upright.
        tester.view.physicalSize = const Size(740, 360);
        await moments();
        expect(_turn, findsNothing);
        tester.view.physicalSize = size;
        await moments();
        expect(_turn, findsOneWidget);

        // Another tab, then back: the same card.
        await tester.tap(find.descendant(of: find.byType(FloatingTabs), matching: find.text('Compte')));
        await moments();
        expect(_turn, findsNothing);
        await tester.tap(find.descendant(of: find.byType(FloatingTabs), matching: find.text('Course')));
        await moments();
        expect(_turn, findsOneWidget);

        // A search hides the tabs and the card; given up, the card is still there. Closed, it never comes back.
        await tester.tap(find.text('Où vas-tu\u00a0?'));
        await moments();
        expect(_turn, findsNothing);
        await tester.binding.handlePopRoute();
        await moments();
        expect(_turn, findsOneWidget);
        await tester.tap(find.byTooltip('Fermer'));
        await moments();
        expect(_turn, findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  });
}

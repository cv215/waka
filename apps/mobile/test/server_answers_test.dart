import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/driver_application_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/incidents/presentation/incident_forms.dart' show incidentRefusalText;
import 'package:waka_mobile/features/privacy/presentation/delete_account_page.dart' show blockerText;
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart' show rideMessage;

import 'driver_application_test.dart' show grant, MemoryStore;

/// One answer of the local server: status, JSON body (a problem when the status is not 2xx), extra headers.
typedef Answer = (int, Object?, Map<String, String>);

/// A local HTTP server answering each path with [answers], as the real server does (no-store, problem+json).
Future<(LoginClient, List<String>)> _serve(Map<String, Answer> answers) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final seen = <String>[];
  server.listen((request) async {
    await request.drain<void>();
    seen.add('${request.method} ${request.uri.path} ${request.headers.value('Authorization') ?? '-'}');
    final (status, body, headers) = answers[request.uri.path] ?? (404, {'code': 'NOT_FOUND'}, const <String, String>{});
    request.response.statusCode = status;
    request.response.headers.set('Cache-Control', 'no-store');
    headers.forEach(request.response.headers.set);
    if (status != 204) {
      request.response.headers.set('Content-Type', status < 300 ? 'application/json' : 'application/problem+json');
      request.response.write(jsonEncode(body));
    }
    await request.response.close();
  });
  addTearDown(() => server.close(force: true));
  final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}',
      releaseMode: false));
  addTearDown(client.dispose);
  return (client, seen);
}

const _searchId = '31111111-2222-4333-8444-555555555555';
const _yaounde = RidePoint(3.8667, 11.5167), _soa = RidePoint(3.9781, 11.5947);

/// The refusal body the real server sends (SafeApiProblem, RFC 9457): fixed words, the code, a request reference.
Map<String, Object?> _problem(int status, String code) => {
  'type': 'about:blank', 'title': 'Demande refusee', 'status': status,
  'detail': 'La demande ne peut pas etre traitee dans ce format ou ce contexte.', 'code': code,
  'requestId': _requestId, 'serverTime': '2026-12-06T09:30:00.123456Z',
};
const _requestId = '51111111-2222-4333-8444-555555555555';
const _traced = {'X-Request-Id': _requestId};

Matcher _photo(PhotoFailure failure, {Duration? wait}) => throwsA(isA<PhotoProblem>()
    .having((p) => p.failure, 'failure', failure)
    .having((p) => p.retryAfter, 'retryAfter', wait));
Matcher _login(LoginFailure failure, {Duration? wait}) => throwsA(isA<LoginProblem>()
    .having((p) => p.failure, 'failure', failure)
    .having((p) => p.retryAfter, 'retryAfter', wait));

void main() {
  final session = grant();
  const context = '41111111-2222-4333-8444-555555555555';

  test('retraits en maintenance : reconnus en 503 (et en 409, l’ancienne réponse) ; un autre 503 reste un serveur indisponible', () async {
    const path = '/api/v1/withdrawals', key = '61111111-2222-4333-8444-555555555555';
    Future<Object?> ask(Answer answer) async {
      final (client, seen) = await _serve({path: answer});
      try {
        return await client.withdraw(session, context, key, 'credit', 2000, 'cm.orange', '+237600000000');
      } finally {
        expect(seen.single, startsWith('POST $path '));
      }
    }
    await expectLater(ask((503, _problem(503, 'WITHDRAWALS_SOON'), _traced)), _photo(PhotoFailure.withdrawalsSoon));
    await expectLater(ask((409, _problem(409, 'WITHDRAWALS_SOON'), _traced)), _photo(PhotoFailure.withdrawalsSoon));
    await expectLater(ask((503, _problem(503, 'SERVICE_UNAVAILABLE'), _traced)), _photo(PhotoFailure.unavailable));
    await expectLater(ask((502, _problem(502, 'WITHDRAWALS_SOON'), _traced)), _photo(PhotoFailure.unavailable));
    await expectLater(ask((503, 'WITHDRAWALS_SOON', const {'Content-Type': 'text/html'})), _photo(PhotoFailure.unavailable));
  });

  test('minimum de retrait (K104) : lu à part, et un refus sous le minimum est reconnu', () async {
    final (client, seen) = await _serve({
      '/api/v1/wallet/withdrawal-minimum': (200, {'minimumXaf': 1000}, _traced),
      '/api/v1/withdrawals': (422, _problem(422, 'WITHDRAWAL_TOO_SMALL'), _traced),
    });
    expect(await client.withdrawalMinimum(session, context), 1000);
    expect(seen.single, startsWith('GET /api/v1/wallet/withdrawal-minimum '));
    await expectLater(client.withdraw(session, context, randomLoginId(), 'credit', 900, 'cm.orange', '+237600000000'),
        _photo(PhotoFailure.withdrawalTooSmall));
  });

  test('frais de retrait (K108) : lus à part, ceux de l’écran partent avec le retrait, et un refus est reconnu', () async {
    const fee = {'perMille': 37, 'fixedXaf': 100}, networks = {'cm.mtn': fee, 'cm.orange': fee};
    final (client, seen) = await _serve({
      '/api/v1/wallet/withdrawal-fees': (200, {'pockets': {'earnings': networks, 'credit': networks}}, _traced),
      '/api/v1/withdrawals': (409, _problem(409, 'WITHDRAWAL_FEE_CHANGED'), _traced),
    });
    expect((await client.withdrawalFees(session, context))['credit']!['cm.orange'], (perMille: 37, fixed: 100));
    await expectLater(client.withdraw(session, context, randomLoginId(), 'credit', 2000, 'cm.orange', '+237600000000', feeXaf: 328),
        _photo(PhotoFailure.withdrawalFeeChanged));
    expect(seen.last, startsWith('POST /api/v1/withdrawals '));
  });

  test('en pause (fondateur, 21 décembre 2026) : un refus « SERVICE_PAUSED » n’est jamais pris pour une adresse déjà prise', () async {
    final (client, _) = await _serve({
      '/api/v1/auth/email-accounts': (409, _problem(409, 'SERVICE_PAUSED'), _traced),
      '/api/v1/quotes': (409, _problem(409, 'SERVICE_PAUSED'), _traced),
      '/api/v1/subscription-purchases': (409, _problem(409, 'NOT_ON_SALE'), _traced),
      '/api/v1/payments': (429, _problem(429, 'TOO_MANY_PAYMENT_REQUESTS'), {..._traced, 'Retry-After': '600'}),
    });
    await expectLater(client.emailRegister('amina.nkoulou@gmail.com', 'Mvog-Mbi-2026-soir', context), _login(LoginFailure.paused));
    await expectLater(client.quoteRide(session, context, randomLoginId(), 'vip', 1, _yaounde, _soa), _photo(PhotoFailure.servicePaused));
    await expectLater(client.buySubscription(session, context, randomLoginId()), _photo(PhotoFailure.notOnSale));
    await expectLater(client.pay(session, context, randomLoginId(), 'topup', null, 'cm.mtn', '+237670000000', 2000),
        _photo(PhotoFailure.tooManyAttempts, wait: const Duration(minutes: 10)));
    // The other 409 of this route keeps its own words.
    final (taken, _) = await _serve({'/api/v1/auth/email-accounts': (409, _problem(409, 'EMAIL_TAKEN'), _traced)});
    await expectLater(taken.emailRegister('amina.nkoulou@gmail.com', 'Mvog-Mbi-2026-soir', context), _login(LoginFailure.conflict));
  });

  test('argent gardé : lu à sa place ; un serveur qui n’a pas encore cette lecture n’affiche rien de faux', () async {
    const path = '/api/v1/wallet/held';
    final (client, seen) = await _serve({path: (200, {'totalXaf': 280, 'items': [{'kind': 'ride', 'reservationId': _searchId,
        'createdAt': '2026-12-16T20:52:00Z', 'amountXaf': 280, 'state': 'paid'}]}, const {})});
    expect((await client.heldMoney(session, context)).totalXaf, 280);
    expect(seen.single, startsWith('GET $path '));
    final (older, _) = await _serve({path: (404, _problem(404, 'NOT_FOUND'), _traced)});
    expect((await older.heldMoney(session, context)).items, isEmpty);
    final (down, _) = await _serve({path: (503, _problem(503, 'UNAVAILABLE'), _traced)});
    await expectLater(down.heldMoney(session, context), throwsA(isA<PhotoProblem>()));
  });

  // Measured on the demo, 15 December 2026: from Douala, the direction « Yaoundé » draws 8,610 characters of road. Over
  // the 8 KB once read, the phone refused the answer: « Hors ligne » on screen, while the server held the driver online.
  test('présence du chauffeur et course : une longue route dessinée passe, jusqu’aux 240 km de Douala à Yaoundé', () async {
    final road = '_}~q@_}~q@${'_ibE_ibE' * 1200}';
    final ride = {'reservationId': _searchId, 'mode': 'shared', 'seats': 1, 'priceXaf': 0, 'driverXaf': 325, 'state': 'confirmed',
      'holdExpiresAt': null, 'arrivedAt': null, 'viewerRole': 'driver', 'boardingCode': null, 'refundXaf': null,
      'pickup': _yaounde.toJson(), 'dropoff': _soa.toJson(), 'driverPosition': null, 'driverPositionAt': null, 'route': road,
      'driver': null, 'clientFirstName': null, 'discountXaf': 0, 'etaSeconds': null};
    final (client, _) = await _serve({
      '/api/v1/driver/presence': (200, {'online': true, 'positionAt': '2026-12-15T14:24:04Z', 'destination': _soa.toJson(),
        'route': road, 'plan': road, 'stops': const []}, const {}),
      '/api/v1/rides/$_searchId': (200, ride, const {}),
    });
    final presence = await client.setPresence(session, context, true, _yaounde, destination: _soa);
    expect((presence.online, presence.destination != null), (true, true));
    expect((await client.cityRide(session, context, _searchId)).state, 'confirmed');
  });

  test('devis : DISTANCE_OUT_OF_RANGE a sa propre réponse, NO_ROUTE et OUTSIDE_SERVICE_AREA gardent la leur', () async {
    for (final (code, failure) in [
      ('DISTANCE_OUT_OF_RANGE', PhotoFailure.distanceOutOfRange),
      ('NO_ROUTE', PhotoFailure.noRoute),
      ('OUTSIDE_SERVICE_AREA', PhotoFailure.outsideServiceArea),
    ]) {
      final (client, _) = await _serve({'/api/v1/quotes': (422, {'code': code}, const {})});
      await expectLater(client.quoteRide(session, context, randomLoginId(), 'shared', 1, _yaounde, _soa), _photo(failure),
          reason: code);
    }
  });

  test('prix sans compte : chaque 422 a les mots du devis connecté, un code inconnu reste « hors zone »', () async {
    for (final (status, body, failure) in <(int, Object?, PhotoFailure)>[
      (422, {'code': 'DISTANCE_OUT_OF_RANGE'}, PhotoFailure.distanceOutOfRange),
      (422, {'code': 'NO_ROUTE'}, PhotoFailure.noRoute),
      (422, {'code': 'OUTSIDE_SERVICE_AREA'}, PhotoFailure.outsideServiceArea),
      (422, {'code': 'SOMETHING_NEW'}, PhotoFailure.outsideServiceArea),
      (422, {'title': 'Unprocessable'}, PhotoFailure.outsideServiceArea),
      (422, 'NO_ROUTE', PhotoFailure.outsideServiceArea),
      (400, {'code': 'DISTANCE_OUT_OF_RANGE'}, PhotoFailure.invalid),
    ]) {
      final (client, seen) = await _serve({'/api/v1/public/quote-previews': (status, body, const {})});
      await expectLater(client.previewPrices(2, _yaounde, _soa), _photo(failure), reason: '$status $body');
      expect(seen.single, 'POST /api/v1/public/quote-previews -', reason: 'without any session');
    }
    expect(rideMessage(PhotoFailure.distanceOutOfRange), startsWith('Trop loin pour une course en ville'));
    expect(rideMessage(PhotoFailure.noRoute), 'Aucune route praticable entre ces deux points. Choisis-en d’autres.');
    expect(rideMessage(PhotoFailure.outsideServiceArea), startsWith('Ouimoon roule partout au Cameroun et dans le Nord de la France'));
    expect(LoginClient.nearText(const RidePoint(4.0511, 9.7679)), '4.051100,9.767900', reason: 'the point the place search is biased to');
    expect(LoginClient.nearText(null), isNull);
    expect(LoginClient.nearText(const RidePoint(double.nan, 9.7)), isNull);
  });

  test('recherche en cours : 200 la rend, 204 et 404 (serveur plus ancien) ne rendent rien, avec la session', () async {
    final search = {'searchId': _searchId, 'state': 'searching', 'expiresAt': '2026-12-05T10:05:00Z',
      'proposalPending': true, 'ride': null, 'idempotentReplay': false};
    final (running, seen) = await _serve({'/api/v1/me/current-search': (200, search, const {})});
    final found = await running.currentSearch(session, context);
    expect(found?.searchId, _searchId);
    expect(found?.state, 'searching');
    expect(seen.single, 'GET /api/v1/me/current-search Bearer ${session.token}');
    final (none, _) = await _serve({'/api/v1/me/current-search': (204, null, const {})});
    expect(await none.currentSearch(session, context), isNull);
    final (older, _) = await _serve(const {});
    expect(await older.currentSearch(session, context), isNull, reason: 'a server without this call answers 404');
    final (broken, _) = await _serve({'/api/v1/me/current-search': (200, {'searchId': 'x'}, const {})});
    await expectLater(broken.currentSearch(session, context), _photo(PhotoFailure.invalidResponse));
  });

  test('429 : le délai Retry-After accompagne le refus (inscription, mot de passe, numéro de retrait, suppression)',
      () async {
    const wait = {'Retry-After': '840'};
    final (client, _) = await _serve({
      '/api/v1/auth/email-accounts': (429, {'code': 'TOO_MANY_REQUESTS'}, wait),
      '/api/v1/auth/password-resets': (429, {'code': 'TOO_MANY_REQUESTS'}, wait),
      '/api/v1/me/payout-number-codes': (429, {'code': 'TOO_MANY_REQUESTS'}, wait),
      '/api/v1/me/account-deletion-codes': (429, {'code': 'TOO_MANY_ATTEMPTS'}, wait),
    });
    const fourteen = Duration(seconds: 840);
    await expectLater(client.emailRegister('amina.nkoulou@gmail.com', 'Mvog-Mbi-2026-soir', context),
        _login(LoginFailure.limited, wait: fourteen));
    await expectLater(client.passwordReset('amina.nkoulou@gmail.com', context), _login(LoginFailure.limited, wait: fourteen));
    await expectLater(client.requestPayoutNumberCode(session, context, '+237699123456'),
        _login(LoginFailure.limited, wait: fourteen));
    await expectLater(client.requestDeletionCode(session, context), _photo(PhotoFailure.tooManyAttempts, wait: fourteen));
  });

  test('mot de passe oublié limité : l’écran reçoit le délai, et l’oublie à la demande suivante', () async {
    final (client, _) = await _serve({
      '/api/v1/auth/password-resets': (429, {'code': 'TOO_MANY_REQUESTS'}, const {'Retry-After': '300'}),
    });
    final flow = LoginFlow(client, MemoryStore());
    addTearDown(flow.dispose);
    await flow.initialize();
    await flow.requestPasswordReset('amina.nkoulou@gmail.com');
    expect(flow.failure, LoginFailure.limited);
    expect(flow.failureRetryAfter, const Duration(minutes: 5));
    expect(tooManyRequestsText(flow.failureRetryAfter, 'Trop d’essais. Réessaie dans 15 minutes.'),
        'Trop de demandes. Réessaie dans 5 minutes.');
    await flow.requestPasswordReset('pas-une-adresse');
    expect(flow.failure, LoginFailure.invalid);
    expect(flow.failureRetryAfter, isNull);
  });

  test('429 sans Retry-After, ou illisible : le refus reste, sans délai (les mots habituels de l’écran)', () async {
    final (client, _) = await _serve({
      '/api/v1/auth/password-resets': (429, {'code': 'TOO_MANY_REQUESTS'}, const {}),
      '/api/v1/me/account-deletion-codes': (429, {'code': 'SLOW_DOWN'}, const {'Retry-After': 'Fri, 05 Dec 2026 10:00:00 GMT'}),
    });
    await expectLater(client.passwordReset('paul.etoa@gmail.com', context), _login(LoginFailure.limited));
    await expectLater(client.requestDeletionCode(session, context), _photo(PhotoFailure.tooManyAttempts),
        reason: 'any 429 is a limit, never an app out of date');
  });

  test('Retry-After : secondes seulement, au plus une semaine', () {
    expect(parseRetryAfter('60'), const Duration(minutes: 1));
    expect(parseRetryAfter(' 900 '), const Duration(minutes: 15));
    expect(parseRetryAfter('0'), Duration.zero);
    expect(parseRetryAfter(null), isNull);
    expect(parseRetryAfter('-5'), isNull);
    expect(parseRetryAfter('1.5'), isNull);
    expect(parseRetryAfter('Fri, 05 Dec 2026 10:00:00 GMT'), isNull);
    expect(parseRetryAfter('604801'), isNull);
  });

  test('« Trop de demandes » : minutes arrondies au-dessus, au moins une ; sans délai, les mots habituels', () {
    const usual = 'Trop d’essais. Réessaie dans 15 minutes.';
    expect(tooManyRequestsText(null, usual), usual);
    expect(tooManyRequestsText(Duration.zero, usual), 'Trop de demandes. Réessaie dans une minute.');
    expect(tooManyRequestsText(const Duration(seconds: 1), usual), 'Trop de demandes. Réessaie dans une minute.');
    expect(tooManyRequestsText(const Duration(seconds: 60), usual), 'Trop de demandes. Réessaie dans une minute.');
    expect(tooManyRequestsText(const Duration(seconds: 61), usual), 'Trop de demandes. Réessaie dans 2 minutes.');
    expect(tooManyRequestsText(const Duration(seconds: 840), usual), 'Trop de demandes. Réessaie dans 14 minutes.');
    expect(tooManyRequestsText(const Duration(minutes: 60), usual), 'Trop de demandes. Réessaie dans 60 minutes.');
    expect(tooManyRequestsText(const Duration(minutes: 61), usual), 'Trop de demandes. Réessaie dans 2 heures.',
        reason: 'beyond an hour, in hours, never sooner than the server allows');
    expect(tooManyRequestsText(const Duration(hours: 24), usual), 'Trop de demandes. Réessaie dans 24 heures.');
  });

  test('véhicule vide refusé par le serveur (422 VEHICLE_EMPTY) : sa propre réponse', () async {
    final applicationId = randomLoginId();
    final (client, _) = await _serve({
      '/api/v1/driver-applications/$applicationId': (422, {'code': 'VEHICLE_EMPTY'}, const {}),
    });
    await expectLater(
      client.sendApplication(session, context,
          VehicleApplicationCommand(randomLoginId(), session.accountId, applicationId, 3, VehicleData.empty)),
      throwsA(isA<ApplicationProblem>().having((p) => p.failure, 'failure', ApplicationFailure.vehicleEmpty)),
    );
  });

  test('immatriculation effacée refusée par le serveur (422 REGISTRATION_CLEARED) : sa propre réponse', () async {
    final applicationId = randomLoginId();
    final (client, _) = await _serve({
      '/api/v1/driver-applications/$applicationId': (422, {'code': 'REGISTRATION_CLEARED'}, const {}),
    });
    await expectLater(
      client.sendApplication(session, context,
          VehicleApplicationCommand(randomLoginId(), session.accountId, applicationId, 3, const VehicleData(brand: 'Toyota'))),
      throwsA(isA<ApplicationProblem>().having((p) => p.failure, 'failure', ApplicationFailure.registrationCleared)),
    );
  });

  // Review of 6 December 2026: the e-mail sign-in and both code confirmations are limited per phone and per network.
  test('429 RATE_LIMITED (corps réel du serveur) : connexion, code d’inscription et nouveau mot de passe rendent le délai',
      () async {
    final signup = randomLoginId(), reset = randomLoginId();
    for (final (headers, wait) in [
      ({..._traced, 'Retry-After': '600'}, const Duration(minutes: 10)),
      ({..._traced, 'Retry-After': '86400'}, const Duration(days: 1)),
      (_traced, null),
    ]) {
      final (client, seen) = await _serve({
        '/api/v1/auth/email-sessions': (429, _problem(429, 'RATE_LIMITED'), headers),
        '/api/v1/auth/email-signups/$signup/verifications': (429, _problem(429, 'RATE_LIMITED'), headers),
        '/api/v1/auth/password-resets/$reset/verifications': (429, _problem(429, 'RATE_LIMITED'), headers),
      });
      await expectLater(client.emailSession('amina.nkoulou@gmail.com', 'Mvog-Mbi-2026-soir', context),
          _login(LoginFailure.limited, wait: wait), reason: '$headers');
      await expectLater(client.confirmEmailSignUp(signup, '135790', context), _login(LoginFailure.limited, wait: wait),
          reason: '$headers');
      await expectLater(client.confirmPasswordReset(reset, '135790', 'Mvog-Mbi-2026-soir', context),
          _login(LoginFailure.limited, wait: wait), reason: '$headers');
      expect(seen, hasLength(3), reason: 'one request each, no retry behind the person');
    }
  });

  // Founder, 19 December 2026 (« Les 4 corrections »): a suspended account is told so, with the right password or Google;
  // any other 403 stays a plain refusal.
  test('403 ACCOUNT_SUSPENDED (corps réel du serveur) : connexion par e-mail et par Google disent la suspension', () async {
    final (client, seen) = await _serve({
      '/api/v1/auth/email-sessions': (403, _problem(403, 'ACCOUNT_SUSPENDED'), _traced),
      '/api/v1/auth/google-sessions': (403, _problem(403, 'ACCOUNT_SUSPENDED'), _traced),
    });
    Matcher suspended = throwsA(isA<LoginProblem>()
        .having((p) => p.failure, 'failure', LoginFailure.denied)
        .having((p) => p.code, 'code', 'ACCOUNT_SUSPENDED'));
    await expectLater(client.emailSession('paul.etoa@gmail.com', 'Soleil-de-Kribi-2026', context), suspended);
    await expectLater(client.googleSession('eyJhbGciOi.eyJzdWIiOi.c2lnbmF0dXJl', context), suspended);
    expect(seen, hasLength(2), reason: 'one request each, no retry behind the person');
    final (other, _) = await _serve({'/api/v1/auth/email-sessions': (403, _problem(403, 'ACTION_NOT_ALLOWED'), _traced)});
    await expectLater(other.emailSession('paul.etoa@gmail.com', 'Soleil-de-Kribi-2026', context), throwsA(isA<LoginProblem>()
        .having((p) => p.failure, 'failure', LoginFailure.denied).having((p) => p.code, 'code', 'ACTION_NOT_ALLOWED')));
  });

  test('suppression du compte : DEBT_TO_SETTLE est lu (vérification et refus du code), jamais une réponse illisible', () async {
    final (client, _) = await _serve({
      '/api/v1/me/account-deletion': (200, {'creditXaf': 0, 'earningsXaf': 0, 'blocker': 'DEBT_TO_SETTLE',
        'renounceNeeded': false, 'delayDays': 30, 'withdrawFirstXaf': 2000}, const {}),
      '/api/v1/me/account-deletion-codes': (409, _problem(409, 'DEBT_TO_SETTLE'), _traced),
    });
    final check = await client.deletionCheck(session, context);
    expect(check.blocker, 'DEBT_TO_SETTLE');
    expect(check.renounceNeeded, isFalse);
    await expectLater(client.requestDeletionCode(session, context), throwsA(isA<PhotoProblem>()
        .having((p) => p.failure, 'failure', PhotoFailure.notEditable)
        .having((p) => p.code, 'code', 'DEBT_TO_SETTLE')));
  });

  // Second review of 6 December 2026 (M-2): a driver whose ride or voyage has an open payment dispute keeps his account.
  test('suppression du compte : PAYMENT_DISPUTE_OPEN est lu (vérification, demande et confirmation du code)', () async {
    final codeId = randomLoginId();
    final (client, seen) = await _serve({
      '/api/v1/me/account-deletion': (200, {'creditXaf': 0, 'earningsXaf': 3500, 'blocker': 'PAYMENT_DISPUTE_OPEN',
        'renounceNeeded': false, 'delayDays': 30, 'withdrawFirstXaf': 2000}, const {}),
      '/api/v1/me/account-deletion-codes': (409, _problem(409, 'PAYMENT_DISPUTE_OPEN'), _traced),
      '/api/v1/me/account-deletion-codes/$codeId/verifications': (409, _problem(409, 'PAYMENT_DISPUTE_OPEN'), _traced),
    });
    final check = await client.deletionCheck(session, context);
    expect(check.blocker, 'PAYMENT_DISPUTE_OPEN');
    expect(check.earningsXaf, 3500);
    expect(check.renounceNeeded, isFalse);
    final refused = throwsA(isA<PhotoProblem>()
        .having((p) => p.failure, 'failure', PhotoFailure.notEditable)
        .having((p) => p.code, 'code', 'PAYMENT_DISPUTE_OPEN'));
    await expectLater(client.requestDeletionCode(session, context), refused);
    await expectLater(client.confirmDeletion(session, context, codeId, '135790', 0), refused);
    expect(seen, hasLength(3), reason: 'one request each, no retry behind the person');
    expect(blockerText('PAYMENT_DISPUTE_OPEN', check),
        'Un client conteste le paiement d’un de tes trajets\u00a0: attends la décision de l’assistance Ouimoon, puis reviens ici.');
  });

  test('suppression du compte : un empêchement inconnu est gardé (vérification et 409), une valeur mal formée est refusée',
      () async {
    final codeId = randomLoginId();
    Map<String, Object?> check(Object? blocker) => {'creditXaf': 0, 'earningsXaf': 0, 'blocker': blocker,
      'renounceNeeded': false, 'delayDays': 30, 'withdrawFirstXaf': 2000};
    final (client, _) = await _serve({
      '/api/v1/me/account-deletion': (200, check('ACCOUNT_UNDER_REVIEW'), const {}),
      '/api/v1/me/account-deletion-codes': (409, _problem(409, 'ACCOUNT_UNDER_REVIEW'), _traced),
      '/api/v1/me/account-deletion-codes/$codeId/verifications': (409, _problem(409, 'ACCOUNT_UNDER_REVIEW'), _traced),
    });
    final read = await client.deletionCheck(session, context);
    expect(read.blocker, 'ACCOUNT_UNDER_REVIEW');
    expect(blockerText('ACCOUNT_UNDER_REVIEW', read), 'Une opération en cours sur ton compte empêche encore sa suppression. '
        'Réessaie plus tard ou écris à l’assistance Ouimoon.');
    final kept = throwsA(isA<PhotoProblem>()
        .having((p) => p.failure, 'failure', PhotoFailure.notEditable)
        .having((p) => p.code, 'code', 'ACCOUNT_UNDER_REVIEW'));
    await expectLater(client.requestDeletionCode(session, context), kept);
    await expectLater(client.confirmDeletion(session, context, codeId, '135790', 0), kept);

    // Malformed names stay unreadable answers, never a blocker shown (accented letters: delete_account_page_test, this
    // local server does not write UTF-8).
    for (final bad in <Object?>['account_under_review', 'Account_Under_Review', 'ACCOUNT-UNDER-REVIEW', 'ACCOUNT UNDER REVIEW',
        'ACCOUNT_2', '<b>STAFF</b>', 'STAFF\n', 'AB', '', 'A' * 49, 42, true, ['STAFF'], {'code': 'STAFF'}]) {
      final (broken, _) = await _serve({'/api/v1/me/account-deletion': (200, check(bad), const {})});
      await expectLater(broken.deletionCheck(session, context), throwsFormatException, reason: '$bad');
    }
    // A 409 of the code route with a malformed name, or the plain conflict code, is not a blocker.
    for (final (code, failure) in [
      ('account_under_review', PhotoFailure.invalidResponse),
      ('ACCOUNT-UNDER-REVIEW', PhotoFailure.invalidResponse),
      ('IDEMPOTENCY_KEY_REUSED', PhotoFailure.keyReused),
    ]) {
      final (refusing, _) = await _serve({'/api/v1/me/account-deletion-codes': (409, _problem(409, code), _traced)});
      await expectLater(refusing.requestDeletionCode(session, context), _photo(failure), reason: code);
    }
    // Elsewhere, an unknown 409 keeps its usual meaning: a newer blocker is a deletion matter only.
    final (other, _) = await _serve({'/api/v1/driver/alert-settings': (409, _problem(409, 'ACCOUNT_UNDER_REVIEW'), _traced)});
    await expectLater(other.changeNearbyAlerts(session, context, false), _photo(PhotoFailure.invalidResponse));
  });

  // Second review of 6 December 2026 (L-5): 20 messages per person and incident, then 422 MESSAGE_LIMIT_REACHED.
  test('signalement : 422 MESSAGE_LIMIT_REACHED (corps réel du serveur) a ses mots, pour une réponse comme une contestation',
      () async {
    final incidentId = randomLoginId();
    for (final kind in ['reply', 'contest']) {
      final (client, seen) = await _serve({
        '/api/v1/incidents/$incidentId/messages': (422, _problem(422, 'MESSAGE_LIMIT_REACHED'), _traced),
      });
      PhotoProblem? problem;
      try {
        await client.incidentMessage(session, context, randomLoginId(), incidentId, kind, 'Le chauffeur ne m’a toujours pas rappelé.');
      } on PhotoProblem catch (refused) {
        problem = refused;
      }
      expect(problem?.code, 'MESSAGE_LIMIT_REACHED', reason: kind);
      expect(incidentRefusalText(problem!),
          'Tu as atteint la limite de 20 messages pour ce signalement. L’assistance Ouimoon te répondra ici.', reason: kind);
      expect(incidentRefusalText(problem, payment: true),
          'Tu as atteint la limite de 20 messages pour ce signalement. L’assistance Ouimoon te répondra ici.', reason: kind);
      expect(seen.single, 'POST /api/v1/incidents/$incidentId/messages Bearer ${session.token}', reason: 'sent once');
    }
  });

  test('prix sans compte : 422 DISTANCE_OUT_OF_RANGE avec le corps réel du serveur, sans session', () async {
    final (client, seen) = await _serve({
      '/api/v1/public/quote-previews': (422, _problem(422, 'DISTANCE_OUT_OF_RANGE'), _traced),
    });
    await expectLater(client.previewPrices(2, _yaounde, _soa), _photo(PhotoFailure.distanceOutOfRange));
    expect(seen.single, 'POST /api/v1/public/quote-previews -');
  });

  test('véhicule : 422 REGISTRATION_CLEARED avec le corps réel du serveur garde sa propre réponse', () async {
    final applicationId = randomLoginId();
    final (client, _) = await _serve({
      '/api/v1/driver-applications/$applicationId': (422, _problem(422, 'REGISTRATION_CLEARED'), _traced),
    });
    await expectLater(
      client.sendApplication(session, context,
          VehicleApplicationCommand(randomLoginId(), session.accountId, applicationId, 3, const VehicleData(brand: 'Toyota'))),
      throwsA(isA<ApplicationProblem>().having((p) => p.failure, 'failure', ApplicationFailure.registrationCleared)),
    );
  });
}

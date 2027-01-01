import 'dart:async';
import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;
import '../../../core/config/local_api_configuration.dart';
import '../../../core/net/net.dart';
import 'account_deletion_models.dart';
import 'account_email_models.dart';
import 'driver_access_models.dart';
import 'driver_application_models.dart';
import 'driver_document_models.dart';
import 'driver_file_steps.dart';
import 'driver_pieces_models.dart';
import 'identity_video_models.dart';
import 'login_models.dart';
import 'monthly_offer_models.dart';
import 'offer_models.dart';
import '../../notifications/data/notification_models.dart';
import '../../home/data/connection_zone.dart' show connectionCities, otherCity;
import 'commercial_models.dart';
import 'contact_number_models.dart';
import 'payment_models.dart';
import 'privacy_models.dart';
import 'profile_models.dart';
import 'referral_models.dart';
import 'return_models.dart';
import 'ride_models.dart';
import 'vehicle_condition_models.dart';
import 'vehicle_photo_models.dart';
import 'voyage_arrival_models.dart';
import 'voyage_live_models.dart';
import 'voyage_models.dart';
import 'voyage_request_models.dart';
import 'voyage_search_models.dart';

// The interfaces stay reachable from here: every screen that imports the client sees them.
export 'login_gateways.dart';
import 'login_gateways.dart';
import '../../home/application/app_controls.dart';
import '../../rides/application/maps_setting.dart';

class LoginClient
    implements LoginGateway, EmailSignInGateway, GoogleSignInGateway, PayoutNumberGateway, ProfileGateway, DriverApplicationGateway, VehiclePhotoGateway, DriverDocumentGateway,
        PrivacyGateway, ReferralGateway, SponsorInvitationGateway, ReferralAdvantageGateway, DriverAccessGateway, VoyageGateway, PaymentGateway, RideGateway, DriverRideGateway, OfferGateway,
        PreviewGateway, NotificationGateway, DriverAlertGateway, VoyageRequestGateway, AccountDeletionGateway, IdentityVideoGateway,
        ConnectionZoneGateway, DeviceKindGateway, MeetingPointGateway, RideChatGateway, AfterRideGateway, ReturnGateway, CallGateway, RoadReportGateway, VehicleConditionGateway, DriverPiecesGateway, NicknameGateway,
        ActivityGateway, VoyageLiveGateway, VoyageDisputeGateway, ArrivalGateway, HeldMoneyGateway, ChangesGateway,
        DriverWayGateway, MapsGateway, ControlsGateway, VoyageTimesGateway, VoyageSearchGateway, VoyageArrivalGateway, AccountEmailGateway,
        EmergencyAlertGateway, DriverRefusalGateway, DriverFileStepsGateway, DrivenRidesGateway, MonthlyOfferGateway, WelcomeGateway,
        ContactNumberGateway, OrderAlertGateway, NearbyCarsGateway {
  LoginClient(this.configuration);

  /// Review 7, H1 (6 December 2026): the largest answers the server can write for one party, measured by its
  /// IncidentJsonSizeTest (bilan-H1-tailles.md). One incident: 40 party messages filling the 32 000 bytes of text with
  /// quotes (doubled when escaped), 20 decisions, 20 refund sentences, 20 contests of 1 000 code points, 19-digit numbers
  /// and times to the microsecond. The list: 50 of them.
  static const incidentViewWorstBytes = 132492, incidentListWorstBytes = 6624651;
  /// Each cap is that worst case × 1.25, rounded up: one incident (a report, a message, an item of the list), the list.
  static const incidentViewMaxBytes = (incidentViewWorstBytes * 5 + 3) ~/ 4,
      incidentListMaxBytes = (incidentListWorstBytes * 5 + 3) ~/ 4;
  /// The incident list's overall time, its own: the 8 s every small answer gets, plus its cap read at 256 KiB/s (about
  /// 2 Mbit/s, a modest mobile link), so 40 s. A full list legitimately takes longer than 8 s on a phone. Every other
  /// route keeps its time.
  static const incidentListTimeout = Duration(seconds: 8 + (incidentListMaxBytes + 262143) ~/ 262144);

  @override
  Future<AccountDeletionCheck> deletionCheck(LoginSession session, String client) async =>
      AccountDeletionCheck.parse(await _photoSend(session, client, 'GET', '/api/v1/me/account-deletion', 200));

  @override
  Future<String> requestDeletionCode(LoginSession session, String client) async =>
      parseStartedId(await _photoSend(session, client, 'POST', '/api/v1/me/account-deletion-codes', 202,
          contentType: 'application/json', bytes: utf8.encode('{}'), deletion: true), 'codeId');

  @override
  Future<DateTime> confirmDeletion(LoginSession session, String client, String codeId, String code, int renounceXaf) async {
    if (!isLoginUuid(codeId) || !isEmailCode(code) || renounceXaf < 0 || renounceXaf > 999999) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return parseDeletionDue(await _photoSend(session, client, 'POST', '/api/v1/me/account-deletion-codes/$codeId/verifications', 200,
        contentType: 'application/json', bytes: utf8.encode(jsonEncode({'code': code, 'renounceXaf': '$renounceXaf'})),
        deletion: true));
  }

  @override
  Future<NotificationPreferences> notificationPreferences(LoginSession session, String client) async =>
      NotificationPreferences.parse(await _photoSend(session, client, 'GET', '/api/v1/me/notification-preferences', 200));

  @override
  Future<NotificationPreferences> changeNotifications(LoginSession session, String client, {bool? push, bool? email}) async {
    if (push == null && email == null) throw const PhotoProblem(PhotoFailure.invalid);
    return NotificationPreferences.parse(await _photoSend(session, client, 'POST', '/api/v1/me/notification-preferences', 200,
        contentType: 'application/json', bytes: _json({'pushReminders': push?.toString() ?? '', 'emailReminders': email?.toString() ?? ''})));
  }

  @override
  Future<void> reportConnectionCity(LoginSession session, String client, String city) async {
    if (city != otherCity && !connectionCities.any((c) => c.$1 == city)) throw const PhotoProblem(PhotoFailure.invalid);
    await _photoSend(session, client, 'PUT', '/api/v1/me/connection-zone', 204, contentType: 'application/json',
        bytes: _json({'city': city}));
  }

  /// The words the server knows (AccountDevices.KINDS); anything else stays on the phone.
  static const deviceKinds = {'iphone_home', 'iphone_browser', 'android_store', 'android_home', 'android_browser', 'computer'};

  @override
  Future<void> reportDeviceKind(LoginSession session, String client, String kind) async {
    if (!deviceKinds.contains(kind)) throw const PhotoProblem(PhotoFailure.invalid);
    await _photoSend(session, client, 'PUT', '/api/v1/me/device', 204, contentType: 'application/json', bytes: _json({'kind': kind}));
  }

  @override
  Future<NicknameView> nickname(LoginSession session, String client) async =>
      _nicknameView(await _photoSend(session, client, 'GET', '/api/v1/me/nickname', 200));

  @override
  Future<NicknameView> setNickname(LoginSession session, String client, String? nickname) async {
    final value = nickname == null ? null : normalizeNickname(nickname);
    if (nickname != null && value == null) throw const PhotoProblem(PhotoFailure.invalid);
    return _nicknameView(await _photoSend(session, client, 'PUT', '/api/v1/me/nickname', 200, contentType: 'application/json',
        bytes: _json({'nickname': value})));
  }

  static NicknameView _nicknameView(Object? body) {
    try { return NicknameView.parse(body); } on FormatException { throw const PhotoProblem(PhotoFailure.invalidResponse); }
  }

  @override
  Future<bool> nearbyAlerts(LoginSession session, String client) async =>
      _nearby(await _photoSend(session, client, 'GET', '/api/v1/driver/alert-settings', 200));

  @override
  Future<bool> changeNearbyAlerts(LoginSession session, String client, bool on) async =>
      _nearby(await _photoSend(session, client, 'PUT', '/api/v1/driver/alert-settings', 200, contentType: 'application/json',
          bytes: _json({'nearbyAlerts': on ? 'on' : 'off'})));

  static bool _nearby(Object? value) => _switch(value, 'nearbyAlerts');
  static bool _switch(Object? value, String name) {
    if (value is! Map || value.length != 1 || value[name] is! bool) throw const PhotoProblem(PhotoFailure.invalidResponse);
    return value[name] as bool;
  }

  @override
  Future<bool> orderAlerts(LoginSession session, String client) async =>
      _switch(await _photoSend(session, client, 'GET', '/api/v1/driver/order-alert-settings', 200), 'orderAlerts');

  @override
  Future<bool> changeOrderAlerts(LoginSession session, String client, bool on) async =>
      _switch(await _photoSend(session, client, 'PUT', '/api/v1/driver/order-alert-settings', 200, contentType: 'application/json',
          bytes: _json({'orderAlerts': on ? 'on' : 'off'})), 'orderAlerts');

  @override
  Future<ContactNumber> contactNumber(LoginSession session, String client) async =>
      ContactNumber.parse(await _photoSend(session, client, 'GET', '/api/v1/me/contact-number', 200));

  /// Answered or given up as fast as a reading: a new account waits on this screen.
  @override
  Future<ContactNumber> giveContactNumber(LoginSession session, String client, String number, {required bool whatsapp}) async {
    if (!isContactNumber(number)) throw const PhotoProblem(PhotoFailure.invalid);
    return ContactNumber.parse(await _photoSend(session, client, 'PUT', '/api/v1/me/contact-number', 200, contentType: 'application/json',
        bytes: _json({'number': number, 'whatsapp': whatsapp ? 'yes' : 'no'}), badRequest: PhotoFailure.invalid,
        timeout: const Duration(seconds: 8)));
  }

  @override
  Future<VoyageRequestView> requestVoyage(LoginSession session, String client, String key, String fromPlace, String toPlace,
      DateTime day, int seats) async {
    if (!validTown(fromPlace) || !validTown(toPlace) || seats < 1 || seats > maxRequestSeats) throw const PhotoProblem(PhotoFailure.invalid);
    return _request(() async => VoyageRequestView.parse(await _photoSend(session, client, 'POST', '/api/v1/voyage-requests', 201,
        alsoExpected: 200, key: key, contentType: 'application/json',
        bytes: _json({'fromPlace': fromPlace.trim(), 'toPlace': toPlace.trim(), 'travelDay': requestDay(day), 'seats': '$seats'}))));
  }

  @override
  Future<List<VoyageRequestView>> myVoyageRequests(LoginSession session, String client) =>
      _request(() async => VoyageRequestView.parseList(await _photoSend(session, client, 'GET', '/api/v1/me/voyage-requests', 200,
          maxBytes: 65536)));

  @override
  Future<VoyageRequestView> cancelVoyageRequest(LoginSession session, String client, String requestId) {
    if (!RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$').hasMatch(requestId)) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return _request(() async => VoyageRequestView.parse(await _photoSend(session, client, 'POST',
        '/api/v1/voyage-requests/$requestId/cancellations', 200)));
  }

  /// An answer that does not read as expected is a wrong answer, never a crash; the server's ceilings say so.
  static Future<T> _request<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  /// The Android app's Firebase token, or this browser's Web Push subscription (founder, 13 December 2026).
  @override
  Future<void> registerPushDevice(LoginSession session, String client, String token) async {
    if (!pushTokenPattern.hasMatch(token)) throw const PhotoProblem(PhotoFailure.invalid);
    await _photoSend(session, client, 'POST', '/api/v1/me/push-devices', 204, contentType: 'application/json',
        bytes: _json({'token': token, 'platform': token.startsWith(webPushTokenPrefix) ? 'web' : 'android'}));
  }

  @override
  Future<String> webPushKey(LoginSession session, String client) async {
    final body = await _photoSend(session, client, 'GET', '/api/v1/public/web-push-key', 200, maxBytes: 1024);
    final key = body is Map && body.length == 1 ? body['publicKey'] : null;
    if (key is! String || !RegExp(r'^[A-Za-z0-9_-]{87}$').hasMatch(key)) throw const PhotoProblem(PhotoFailure.invalidResponse);
    return key;
  }

  @override
  Future<void> notificationLanguage(LoginSession session, String client, String language) async {
    if (language != 'fr' && language != 'en') throw const PhotoProblem(PhotoFailure.invalid);
    await _photoSend(session, client, 'PUT', '/api/v1/me/notification-language', 204, contentType: 'application/json',
        bytes: _json({'language': language}));
  }

  @override
  Future<void> voyageInterest(LoginSession session, String client, String fromCity, String toCity) async {
    bool known(String code) => connectionCities.any((c) => c.$1 == code);
    if (!known(fromCity) || !known(toCity) || fromCity == toCity) throw const PhotoProblem(PhotoFailure.invalid);
    await _photoSend(session, client, 'POST', '/api/v1/me/voyage-interests', 204, contentType: 'application/json',
        bytes: _json({'from': fromCity, 'to': toCity}));
  }

  @override
  Future<void> notificationOpened(LoginSession session, String client, String id) async {
    if (!isLoginUuid(id)) throw const PhotoProblem(PhotoFailure.invalid);
    await _photoSend(session, client, 'POST', '/api/v1/me/activity-notifications/opened', 204, contentType: 'application/json',
        bytes: _json({'id': id}));
  }

  @override
  Future<void> sendTrialNotification(LoginSession session, String client, String token) async {
    if (!pushTokenPattern.hasMatch(token)) throw const PhotoProblem(PhotoFailure.invalid);
    await _photoSend(session, client, 'POST', '/api/v1/me/activity-notifications/trial', 204, contentType: 'application/json',
        bytes: _json({'token': token}));
  }

  @override
  Future<void> forgetPushDevice(LoginSession session, String client, String token) async {
    if (!pushTokenPattern.hasMatch(token)) throw const PhotoProblem(PhotoFailure.invalid);
    await _photoSend(session, client, 'POST', '/api/v1/me/push-devices/forget', 204, contentType: 'application/json',
        bytes: _json({'token': token}));
  }

  @override
  Future<ChangesView> changes(LoginSession session, String client, String? since) async =>
      ChangesView.parse(await _photoSend(session, client, 'POST', '/api/v1/me/changes', 200, contentType: 'application/json',
          bytes: _json({'since': since ?? ''}), maxBytes: 1024, timeout: const Duration(seconds: 33)));

  @override
  Future<DriverPresenceView> setPresence(LoginSession session, String client, bool online, RidePoint? position,
      {RidePoint? destination}) async {
    final towards = destination?.toJson();
    return DriverPresenceView.parse(await _photoSend(session, client, 'PUT', '/api/v1/driver/presence', 200,
        contentType: 'application/json', bytes: _json({'online': online, ...?position?.toJson(),
          if (towards != null) ...{'destinationLatitude': towards['latitude'], 'destinationLongitude': towards['longitude']}}),
        maxBytes: _roadMaxBytes)); // two roads drawn, as far as his direction: 9 KB from Douala to Yaoundé
  }

  @override
  Future<List<CityRideView>> driverRides(LoginSession session, String client) async {
    final body = await _photoSend(session, client, 'GET', '/api/v1/driver/rides?identite=1', 200, maxBytes: 65536);
    if (body is! List || body.length > 10) throw const PhotoProblem(PhotoFailure.invalidResponse);
    return List.unmodifiable(body.map(CityRideView.parse));
  }

  @override
  Future<List<DrivenRideView>> drivenRides(LoginSession session, String client) async =>
      DrivenRideView.parseList(await _photoSend(session, client, 'GET', '/api/v1/driver/past-rides', 200, maxBytes: 65536));

  @override
  Future<List<DriverProposalView>> driverProposals(LoginSession session, String client) async =>
      DriverProposalView.parseList(await _photoSend(session, client, 'GET', '/api/v1/driver/proposals', 200, maxBytes: 16384));

  @override
  Future<CityRideView?> answerProposal(LoginSession session, String client, String proposalId, bool accept) async {
    if (!isLoginUuid(proposalId)) throw const PhotoProblem(PhotoFailure.invalid);
    final body = await _photoSend(session, client, 'POST', '/api/v1/proposals/$proposalId/responses', accept ? 201 : 204,
        contentType: 'application/json', bytes: _json({'action': accept ? 'accept' : 'refuse'}));
    return accept ? CityRideView.parse(body) : null;
  }

  @override
  Future<List<NearbyClientView>> nearbyClients(LoginSession session, String client) async =>
      NearbyClientView.parseList(await _photoSend(session, client, 'GET', '/api/v1/driver/nearby', 200, maxBytes: 16384));

  @override
  Future<CityRideView> takeNearby(LoginSession session, String client, String searchId) async {
    if (!isLoginUuid(searchId)) throw const PhotoProblem(PhotoFailure.invalid);
    return CityRideView.parse(await _photoSend(session, client, 'POST', '/api/v1/driver/nearby/$searchId/takes', 201));
  }

  @override
  Future<CityRideView> driverRideAction(LoginSession session, String client, String rideId, String action, String? boardingCode) async {
    if (!isLoginUuid(rideId) || !{'arrive', 'board', 'finish', 'client_absent', 'cancel'}.contains(action) ||
        (boardingCode != null && !RegExp(r'^[0-9]{6}$').hasMatch(boardingCode))) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return CityRideView.parse(await _photoSend(session, client, 'POST', '/api/v1/rides/$rideId/driver-actions', 200,
        contentType: 'application/json', bytes: _json({'action': action, 'boardingCode': ?boardingCode})));
  }

  List<int> _json(Object? body) => utf8.encode(jsonEncode(body));

  @override
  Future<List<PlaceSuggestion>> placeSuggestions(LoginSession session, String client, String query, String sessionToken,
          {RidePoint? near}) async =>
      PlaceSuggestion.parseList(await _photoSend(session, client, 'POST', '/api/v1/places/suggestions', 200,
          contentType: 'application/json', bytes: _json({'query': query, 'sessionToken': sessionToken, 'near': ?nearText(near)}),
          maxBytes: 16384));

  /// « latitude,longitude », six decimals at most, as the server reads it.
  static String? nearText(RidePoint? point) => point == null || !point.latitude.isFinite || !point.longitude.isFinite
      ? null
      : '${point.latitude.toStringAsFixed(6)},${point.longitude.toStringAsFixed(6)}';

  @override
  Future<RidePoint> placeLocation(LoginSession session, String client, String placeId, String sessionToken) async =>
      parsePlaceLocation(await _photoSend(session, client, 'POST', '/api/v1/places/locations', 200,
          contentType: 'application/json', bytes: _json({'placeId': placeId, 'sessionToken': sessionToken})), placeId);

  /// Same calls without a session; a refusal is told with the same words as for a signed-in ride.
  Future<Object?> _preview(String path, Map<String, Object> body) async {
    try {
      return await _send(path, null, 200, body);
    } on LoginProblem catch (problem) {
      throw PhotoProblem(switch (problem.failure) {
        LoginFailure.invalid => PhotoFailure.invalid,
        // 422: each refusal with the words of the signed-in quote; a code this app does not know stays « hors zone ».
        LoginFailure.alreadyLinked => switch (problem.code) {
          'DISTANCE_OUT_OF_RANGE' => PhotoFailure.distanceOutOfRange,
          'NO_ROUTE' => PhotoFailure.noRoute,
          _ => PhotoFailure.outsideServiceArea,
        },
        LoginFailure.limited => PhotoFailure.tooManyAttempts,
        LoginFailure.uncertain => PhotoFailure.uncertain,
        LoginFailure.invalidResponse => PhotoFailure.invalidResponse,
        _ => PhotoFailure.unavailable,
      });
    }
  }

  @override
  Future<List<PlaceSuggestion>> previewSuggestions(String query, String sessionToken, {RidePoint? near}) async =>
      PlaceSuggestion.parseList(await _preview('/api/v1/public/places/suggestions',
          {'query': query, 'sessionToken': sessionToken, 'near': ?nearText(near)}));

  @override
  Future<RidePoint> previewLocation(String placeId, String sessionToken) async =>
      parsePlaceLocation(await _preview('/api/v1/public/places/locations', {'placeId': placeId, 'sessionToken': sessionToken}), placeId);

  @override
  Future<PricePreview> previewPrices(int passengerCount, RidePoint origin, RidePoint destination) async {
    if (passengerCount < 1 || passengerCount > cityPeopleMax || origin == destination) throw const PhotoProblem(PhotoFailure.invalid);
    return PricePreview.parse(await _preview('/api/v1/public/quote-previews', {'passengerCount': passengerCount,
      'origin': Map<String, Object>.from(origin.toJson()), 'destination': Map<String, Object>.from(destination.toJson())}), passengerCount);
  }

  @override
  Future<RideQuoteView> quoteRide(LoginSession session, String client, String key, String mode, int passengerCount,
      RidePoint origin, RidePoint destination) async {
    if (!isLoginUuid(key) || !{'shared', 'vip'}.contains(mode) || passengerCount < 1
        || passengerCount > (mode == 'shared' ? citySharedMax : cityPeopleMax)) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return RideQuoteView.parse(await _photoSend(session, client, 'POST', '/api/v1/quotes', 201, alsoExpected: 200, key: key,
        contentType: 'application/json', bytes: _json({'mode': mode, 'passengerCount': passengerCount,
          'origin': origin.toJson(), 'destination': destination.toJson()})));
  }

  @override
  Future<List<RidePoint>> nearbyCars(LoginSession session, String client, String reference, {required bool searching}) async {
    if (!isLoginUuid(reference)) throw const PhotoProblem(PhotoFailure.invalid);
    final scope = searching ? 'searches' : 'quotes';
    return parseNearbyCars(await _photoSend(session, client, 'GET', '/api/v1/$scope/$reference/nearby-cars', 200, maxBytes: 2048));
  }

  @override
  Future<RideSearchView> startRideSearch(LoginSession session, String client, String key, String quoteId) async {
    if (!isLoginUuid(key) || !isLoginUuid(quoteId)) throw const PhotoProblem(PhotoFailure.invalid);
    return RideSearchView.parse(await _photoSend(session, client, 'POST', '/api/v1/searches', 201, alsoExpected: 200, key: key,
        contentType: 'application/json', bytes: _json({'quoteId': quoteId})));
  }

  @override
  Future<RideSearchView> rideSearch(LoginSession session, String client, String searchId) async {
    if (!isLoginUuid(searchId)) throw const PhotoProblem(PhotoFailure.invalid);
    return RideSearchView.parse(await _photoSend(session, client, 'GET', '/api/v1/searches/$searchId', 200));
  }

  @override
  Future<RideSearchView> cancelRideSearch(LoginSession session, String client, String searchId) async {
    if (!isLoginUuid(searchId)) throw const PhotoProblem(PhotoFailure.invalid);
    return RideSearchView.parse(await _photoSend(session, client, 'POST', '/api/v1/searches/$searchId/cancellations', 200));
  }

  @override
  Future<RideSearchView?> currentSearch(LoginSession session, String client) async {
    try {
      final body = await _photoSend(session, client, 'GET', '/api/v1/me/current-search', 200, alsoExpected: 204);
      return body == null ? null : RideSearchView.parse(body); // 204: no search running
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.notFound) return null; // a server without this call yet
      rethrow;
    }
  }

  @override
  Future<CityRideView> cityRide(LoginSession session, String client, String rideId) async {
    if (!isLoginUuid(rideId)) throw const PhotoProblem(PhotoFailure.invalid);
    return CityRideView.parse(await _photoSend(session, client, 'GET', '/api/v1/rides/$rideId', 200));
  }

  @override
  Future<List<PastRideView>> pastRides(LoginSession session, String client) async =>
      PastRideView.parseList(await _photoSend(session, client, 'GET', '/api/v1/me/rides', 200, maxBytes: 65536));

  @override
  Future<CityRideView?> activeRide(LoginSession session, String client) async {
    try {
      return CityRideView.parse(await _photoSend(session, client, 'GET', '/api/v1/me/active-ride', 200));
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.notFound) return null; // nothing in progress
      rethrow;
    }
  }

  @override
  Future<List<ArrivalQuestionView>> arrivals(LoginSession session, String client) async {
    try {
      return ArrivalQuestionView.parseList(await _photoSend(session, client, 'GET', '/api/v1/me/arrivals', 200));
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.notFound) return const []; // a server without this call yet
      rethrow;
    }
  }

  @override
  Future<ArrivalQuestionView> answerArrival(LoginSession session, String client, String rideId, bool arrived) async {
    if (!isLoginUuid(rideId)) throw const PhotoProblem(PhotoFailure.invalid);
    return ArrivalQuestionView.parse(await _photoSend(session, client, 'POST', '/api/v1/rides/$rideId/arrival-answer', 200,
        contentType: 'application/json', bytes: _json({'arrived': arrived})));
  }

  @override
  Future<void> arrivalPosition(LoginSession session, String client, String rideId, RidePoint here) async {
    if (!isLoginUuid(rideId)) throw const PhotoProblem(PhotoFailure.invalid);
    await _photoSend(session, client, 'POST', '/api/v1/rides/$rideId/arrival-position', 204,
        contentType: 'application/json', bytes: _json(here.toJson()));
  }

  @override
  Future<List<RidePoint>?> driverWay(LoginSession session, String client, String rideId) async {
    if (!isLoginUuid(rideId)) throw const PhotoProblem(PhotoFailure.invalid);
    return parseDriverWay(await _photoSend(session, client, 'GET', '/api/v1/rides/$rideId/driver-way', 200, maxBytes: 32768));
  }

  @override
  Future<CityRideView> proposeMeetingPoint(LoginSession session, String client, String rideId, RidePoint point) async {
    if (!isLoginUuid(rideId)) throw const PhotoProblem(PhotoFailure.invalid);
    return CityRideView.parse(await _photoSend(session, client, 'POST', '/api/v1/rides/$rideId/meeting-point', 200,
        contentType: 'application/json', bytes: _json(point.toJson())));
  }

  @override
  Future<CityRideView> answerMeetingPoint(LoginSession session, String client, String rideId, bool accept, RidePoint point) async {
    if (!isLoginUuid(rideId)) throw const PhotoProblem(PhotoFailure.invalid);
    return CityRideView.parse(await _photoSend(session, client, 'POST', '/api/v1/rides/$rideId/meeting-point/answer', 200,
        contentType: 'application/json', bytes: _json({'accept': accept, ...point.toJson()})));
  }

  @override
  Future<List<RoadReportView>> roadReports(LoginSession session, String client, RidePoint near) async {
    final at = near.toJson();
    final body = await _photoSend(session, client, 'GET',
        '/api/v1/driver/road-reports?latitude=${at['latitude']}&longitude=${at['longitude']}', 200, maxBytes: 65536);
    if (body is! List || body.length > 100) throw const PhotoProblem(PhotoFailure.invalidResponse);
    try {
      return List.unmodifiable(body.map(RoadReportView.parse));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  @override
  Future<RoadReportView> reportRoad(LoginSession session, String client, String kind, RidePoint where) async {
    if (!roadReportKinds.contains(kind)) throw const PhotoProblem(PhotoFailure.invalid);
    final body = await _photoSend(session, client, 'POST', '/api/v1/driver/road-reports', 201,
        contentType: 'application/json', bytes: _json({'kind': kind, ...where.toJson()}), maxBytes: 4096, alsoExpected: 200);
    try {
      return RoadReportView.parse(body);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  @override
  Future<void> roadReportGone(LoginSession session, String client, String reportId) async {
    if (!isLoginUuid(reportId)) throw const PhotoProblem(PhotoFailure.invalid);
    await _photoSend(session, client, 'POST', '/api/v1/driver/road-reports/$reportId/gone', 204,
        contentType: 'application/json', bytes: _json(const {}));
  }

  @override
  Future<DriverPieces> driverPieces(LoginSession session, String client, String applicationId) async {
    if (!isLoginUuid(applicationId)) throw const PhotoProblem(PhotoFailure.invalid);
    return DriverPieces.parse(await _photoSend(session, client, 'GET', '/api/v1/driver-applications/$applicationId/pieces', 200,
        maxBytes: 32768), applicationId);
  }

  @override
  Future<VehicleConditionView> vehicleCondition(LoginSession session, String client) async =>
      _vehicleCondition(await _photoSend(session, client, 'GET', '/api/v1/driver/vehicle-condition', 200, maxBytes: 4096));

  @override
  Future<VehicleConditionView> declareVehicleCondition(LoginSession session, String client, int level) async {
    if (!vehicleConditionLevels.contains(level)) throw const PhotoProblem(PhotoFailure.invalid);
    return _vehicleCondition(await _photoSend(session, client, 'POST', '/api/v1/driver/vehicle-condition', 200,
        contentType: 'application/json', bytes: _json({'level': level}), maxBytes: 4096));
  }

  static VehicleConditionView _vehicleCondition(Object? body) {
    try {
      return VehicleConditionView.parse(body);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  @override
  Future<List<RideMessageView>> rideMessages(LoginSession session, String client, String rideId) async {
    if (!isLoginUuid(rideId)) throw const PhotoProblem(PhotoFailure.invalid);
    return RideMessageView.parseList(await _photoSend(session, client, 'GET', '/api/v1/rides/$rideId/messages', 200, maxBytes: 262144));
  }

  @override
  Future<RideMessageView> sendRideMessage(LoginSession session, String client, String rideId, String key, String text) async {
    final clean = text.trim();
    if (!isLoginUuid(rideId) || !isLoginUuid(key) || clean.isEmpty || clean.length > maxRideMessage) throw const PhotoProblem(PhotoFailure.invalid);
    return RideMessageView.parse(await _photoSend(session, client, 'POST', '/api/v1/rides/$rideId/messages', 201,
        key: key, contentType: 'application/json', bytes: _json({'text': clean})));
  }

  @override
  Future<RideMessageView> sendRidePhoto(LoginSession session, String client, String rideId, String key, List<int> bytes, String contentType) async {
    if (!isLoginUuid(rideId) || !isLoginUuid(key) || photoContentType(bytes) != contentType || bytes.length > maxPhotoBytes) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return RideMessageView.parse(await _photoSend(session, client, 'POST', '/api/v1/rides/$rideId/photos', 201,
        key: key, bytes: bytes, contentType: contentType));
  }

  @override
  Future<List<int>> ridePhoto(LoginSession session, String client, String rideId, String messageId) async {
    if (!isLoginUuid(rideId) || !isLoginUuid(messageId)) throw const PhotoProblem(PhotoFailure.invalid);
    return (await _photoSend(session, client, 'GET', '/api/v1/rides/$rideId/messages/$messageId/photo', 200,
        maxBytes: 12 * 1024 * 1024, image: true))! as List<int>;
  }

  @override
  Future<List<AfterRideView>> afterRides(LoginSession session, String client) async {
    try {
      return AfterRideView.parseList(await _photoSend(session, client, 'GET', '/api/v1/me/after-rides', 200));
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.notFound) return const []; // a server without this
      rethrow;
    }
  }

  @override
  Future<RingView> ringDriver(LoginSession session, String client, String rideId, String key) async {
    if (!isLoginUuid(rideId) || !isLoginUuid(key)) throw const PhotoProblem(PhotoFailure.invalid);
    return RingView.parse(await _photoSend(session, client, 'POST', '/api/v1/rides/$rideId/rings', 201, extra: {'Idempotency-Key': key}));
  }

  @override
  Future<List<ReturnView>> myReturns(LoginSession session, String client) async {
    try {
      return ReturnView.parseList(await _photoSend(session, client, 'GET', '/api/v1/me/returns', 200));
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.notFound) return const []; // a server without this
      rethrow;
    }
  }

  Future<ReturnView> _returnSend(LoginSession session, String client, String returnId, String what, Map<String, Object?> body) async {
    if (!isLoginUuid(returnId)) throw const PhotoProblem(PhotoFailure.invalid);
    return ReturnView.parse(await _photoSend(session, client, 'POST', '/api/v1/returns/$returnId/$what', 200,
        contentType: 'application/json', bytes: _json(body)));
  }

  @override
  Future<ReturnView> returnView(LoginSession session, String client, String returnId) async {
    if (!isLoginUuid(returnId)) throw const PhotoProblem(PhotoFailure.invalid);
    return ReturnView.parse(await _photoSend(session, client, 'GET', '/api/v1/returns/$returnId', 200));
  }

  @override
  Future<ReturnView> answerReturn(LoginSession session, String client, String returnId, bool found, RidePoint? at) =>
      _returnSend(session, client, returnId, 'driver-answers', {'found': found, ...?at?.toJson()});

  @override
  Future<ReturnView> priceReturn(LoginSession session, String client, String returnId, RidePoint place) =>
      _returnSend(session, client, returnId, 'prices', place.toJson());

  @override
  Future<List<RidePoint>?> returnWay(LoginSession session, String client, String returnId) async {
    if (!isLoginUuid(returnId)) throw const PhotoProblem(PhotoFailure.invalid);
    return parseDriverWay(await _photoSend(session, client, 'GET', '/api/v1/returns/$returnId/driver-way', 200, maxBytes: 32768));
  }

  @override
  Future<ReturnView> driverReturnAction(LoginSession session, String client, String returnId, String action, [String? code]) =>
      _returnSend(session, client, returnId, 'driver-actions', {'action': action, 'code': ?code});

  @override
  Future<ReturnView> clientReturnAction(LoginSession session, String client, String returnId, String action) =>
      _returnSend(session, client, returnId, 'client-actions', {'action': action});

  @override
  Future<CallNowView> callNow(LoginSession session, String client) async {
    try {
      return CallNowView.parse(await _photoSend(session, client, 'GET', '/api/v1/me/call', 200));
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.notFound) return const CallNowView(false, null); // a server without this
      rethrow;
    }
  }

  @override
  Future<VoiceCallView> placeCall(LoginSession session, String client, String rideId, String key) async {
    if (!isLoginUuid(rideId) || !isLoginUuid(key)) throw const PhotoProblem(PhotoFailure.invalid);
    return VoiceCallView.parse(await _photoSend(session, client, 'POST', '/api/v1/rides/$rideId/calls', 201, extra: {'Idempotency-Key': key}));
  }

  @override
  Future<VoiceCallView> readCall(LoginSession session, String client, String callId) => _callStep(session, client, 'GET', callId, '');
  @override
  Future<VoiceCallView> answerCall(LoginSession session, String client, String callId) => _callStep(session, client, 'POST', callId, '/answers');
  @override
  Future<VoiceCallView> endCall(LoginSession session, String client, String callId) => _callStep(session, client, 'POST', callId, '/ends');

  Future<VoiceCallView> _callStep(LoginSession session, String client, String method, String callId, String step) async {
    if (!isLoginUuid(callId)) throw const PhotoProblem(PhotoFailure.invalid);
    return VoiceCallView.parse(await _photoSend(session, client, method, '/api/v1/calls/$callId$step', 200));
  }

  @override
  Future<VoiceCallView> describeCall(LoginSession session, String client, String callId, String description) async {
    if (!isLoginUuid(callId)) throw const PhotoProblem(PhotoFailure.invalid);
    return VoiceCallView.parse(await _photoSend(session, client, 'POST', '/api/v1/calls/$callId/descriptions', 200,
        contentType: 'application/json', bytes: _json({'description': description})));
  }

  @override
  Future<List<PastCallView>> pastCalls(LoginSession session, String client, String rideId) async {
    if (!isLoginUuid(rideId)) throw const PhotoProblem(PhotoFailure.invalid);
    return PastCallView.parseList(await _photoSend(session, client, 'GET', '/api/v1/rides/$rideId/calls', 200));
  }

  @override
  Future<CityRideView> cancelCityRide(LoginSession session, String client, String rideId) async {
    if (!isLoginUuid(rideId)) throw const PhotoProblem(PhotoFailure.invalid);
    return CityRideView.parse(await _photoSend(session, client, 'POST', '/api/v1/rides/$rideId/cancellations', 200));
  }
  final LocalApiConfiguration configuration;
  final Set<HttpClient> _active = {};
  bool _closed = false;

  @override
  Future<List<PhotoViewStatus>> listPhotos(LoginSession session, String client, String applicationId) async =>
      PhotoViewStatus.parseList(await _photoSend(session, client, 'GET', '/api/v1/driver-applications/$applicationId/photos', 200));

  /// A photo of the file on a slow mobile network: one minute cut some off before they had arrived (K94).
  static const _pieceTimeout = Duration(minutes: 3);

  @override
  Future<PhotoUpload> uploadPhoto(LoginSession session, String client, String applicationId, String view,
      String key, List<int> bytes, String contentType) async {
    if (!vehiclePhotoViews.contains(view) || photoContentType(bytes) != contentType || bytes.length > maxPhotoBytes) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return PhotoUpload.parse(
      await _photoSend(session, client, 'POST', '/api/v1/driver-applications/$applicationId/photos/$view', 201,
          key: key, bytes: bytes, contentType: contentType, timeout: _pieceTimeout),
      applicationId,
      view,
    );
  }

  @override
  Future<IdentityVideoStatus> identityVideo(LoginSession session, String client) async =>
      IdentityVideoStatus.parse(await _photoSend(session, client, 'GET', '/api/v1/identity-video', 200));

  /// Up to 10 MB on a slow mobile network: three minutes before giving up. The same key sends the same video again
  /// without counting it twice.
  @override
  Future<IdentityVideoStatus> sendIdentityVideo(LoginSession session, String client, String key, List<int> bytes,
      String contentType) async {
    if (!isLoginUuid(key) || videoContentType(bytes) != contentType || bytes.length > maxIdentityVideoBytes) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return IdentityVideoStatus.parse(await _photoSend(session, client, 'POST', '/api/v1/identity-video', 201,
        alsoExpected: 200, key: key, bytes: bytes, contentType: contentType,
        extra: const {'X-Waka-Consent': identityVideoConsentVersion}, timeout: const Duration(minutes: 3)));
  }

  @override
  Future<List<RequirementView>> requirements(LoginSession session, String client, String applicationId) async =>
      RequirementView.parseList(await _photoSend(session, client, 'GET',
          '/api/v1/driver-applications/$applicationId/requirements', 200, maxBytes: 32768));

  @override
  Future<List<DecisionView>> decisions(LoginSession session, String client, String applicationId) async =>
      DecisionView.parseList(await _photoSend(session, client, 'GET',
          '/api/v1/driver-applications/$applicationId/decisions', 200, maxBytes: 65536));

  @override
  Future<List<String>> beforeSending(LoginSession session, String client) async =>
      parseBeforeSending(await _photoSend(session, client, 'GET', '/api/v1/me/driver-application/steps', 200));

  @override
  Future<DriverRefusal?> driverRefusal(LoginSession session, String client) async =>
      DriverRefusal.parse(await _photoSend(session, client, 'GET', '/api/v1/me/driver-application/refusal', 200));

  @override
  Future<DocumentUpload> uploadDocument(LoginSession session, String client, String applicationId, String code,
      String key, List<int> bytes, String contentType, DateTime? validUntil) async {
    if (!RegExp(r'^[A-Z][A-Z0-9_]{2,47}$').hasMatch(code) || photoContentType(bytes) != contentType ||
        bytes.length > maxPhotoBytes) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return DocumentUpload.parse(
      await _photoSend(session, client, 'POST', '/api/v1/driver-applications/$applicationId/documents/$code', 201,
          key: key, bytes: bytes, contentType: contentType, timeout: _pieceTimeout,
          extra: {if (validUntil != null) 'X-Waka-Valid-Until': dayText(validUntil)}),
      code,
    );
  }

  @override
  Future<PrivacyRequestView> requestPrivacy(LoginSession session, String client, String key, String kind,
      String? details) async {
    if (!privacyKinds.contains(kind) || !isLoginUuid(key)) throw const PhotoProblem(PhotoFailure.invalid);
    return PrivacyRequestView.parse(await _photoSend(session, client, 'POST', '/api/v1/me/privacy-requests', 201,
        alsoExpected: 200, key: key, contentType: 'application/json',
        bytes: utf8.encode(jsonEncode({'kind': kind, 'details': details}))));
  }

  @override
  Future<ActivityPage> activity(LoginSession session, String client, String? cursor) async {
    if (cursor != null && !RegExp(r'^[0-9a-f_-]{1,64}$').hasMatch(cursor)) throw const PhotoProblem(PhotoFailure.invalid);
    return ActivityPage.parse(await _photoSend(session, client, 'GET',
        '/api/v1/me/activity?limit=20${cursor == null ? '' : '&cursor=$cursor'}', 200, maxBytes: 32768));
  }

  @override
  Future<ReferralView> referral(LoginSession session, String client) async =>
      ReferralView.parse(await _prospectorsKnown((path) => _photoSend(session, client, 'GET', path, 200, badRequest: PhotoFailure.invalid), '/api/v1/me/referral'));

  /// `?prospecteurs` (K119): this app knows the prospectors. A server put back to an older version refuses any parameter
  /// (400): it still answers what it knew.
  Future<Object?> _prospectorsKnown(Future<Object?> Function(String path) ask, String path) async {
    try {
      return await ask('$path?prospecteurs');
    } on PhotoProblem catch (e) {
      if (e.failure != PhotoFailure.invalid) rethrow;
      return ask(path);
    }
  }

  /// Naturally idempotent on the server: resending the same code finds the same attachment.
  @override
  Future<LinkageView> attachReferrer(LoginSession session, String client, String code) async {
    if (!referralCodePattern.hasMatch(code)) throw const PhotoProblem(PhotoFailure.invalid);
    return LinkageView.parse(await _photoSend(session, client, 'POST', '/api/v1/me/referral-linkages', 201,
        alsoExpected: 200, contentType: 'application/json', bytes: utf8.encode(jsonEncode({'referralCode': code}))));
  }

  @override
  Future<SponsorInvitation> sponsorInvitation(LoginSession session, String client) async =>
      SponsorInvitation.parse(await _photoSend(session, client, 'GET', '/api/v1/me/referral-invitation', 200, maxBytes: 1024));

  @override
  Future<void> answerSponsorInvitation(LoginSession session, String client, String answer) async {
    if (answer != 'NONE' && answer != 'LATER') throw const PhotoProblem(PhotoFailure.invalid);
    SponsorInvitation.parse(await _photoSend(session, client, 'POST', '/api/v1/me/referral-invitation', 200, maxBytes: 1024,
        contentType: 'application/json', bytes: _json({'answer': answer})));
  }

  @override
  Future<ReferralAdvantage> referralAdvantage(LoginSession session, String client) async =>
      ReferralAdvantage.parse(await _photoSend(session, client, 'GET', '/api/v1/me/referral-advantage', 200, maxBytes: 1024));

  @override
  Future<WelcomeView> welcome(LoginSession session, String client) async =>
      WelcomeView.parse(await _prospectorsKnown((path) => _photoSend(session, client, 'GET', path, 200, maxBytes: 4096, badRequest: PhotoFailure.invalid), '/api/v1/me/welcome'));

  @override
  Future<void> answerWelcome(LoginSession session, String client, String source) async {
    if (!welcomeSources.contains(source)) throw const PhotoProblem(PhotoFailure.invalid);
    WelcomeView.parse(await _photoSend(session, client, 'POST', '/api/v1/me/welcome', 200, maxBytes: 4096,
        contentType: 'application/json', bytes: _json({'source': source})));
  }

  @override
  Future<CommercialName> lookCommercial(LoginSession session, String client, String code) async {
    if (!commercialCodePattern.hasMatch(code)) throw const PhotoProblem(PhotoFailure.invalid);
    return CommercialName.parse(await _photoSend(session, client, 'POST', '/api/v1/me/commercial/lookups', 200, maxBytes: 4096,
        contentType: 'application/json', bytes: _json({'code': code})));
  }

  @override
  Future<String> attachCommercial(LoginSession session, String client, String code, CodeSide side) async {
    if (!commercialCodePattern.hasMatch(code)) throw const PhotoProblem(PhotoFailure.invalid);
    return parseCommercialLink(await _photoSend(session, client, 'POST', '/api/v1/me/commercial', 200, maxBytes: 4096,
        contentType: 'application/json', bytes: _json({'code': code, 'side': side.wire, 'named': 'true'})));
  }

  /// `?filleuls` (K117): this app knows the offer of those who gave their sponsor's code. A server put back to an older
  /// version refuses any parameter (400): its other offers still show.
  @override
  Future<List<OfferView>> offers(LoginSession session, String client) async {
    Future<Object?> ask(String path) => _photoSend(session, client, 'GET', path, 200, maxBytes: 32768, badRequest: PhotoFailure.invalid);
    try {
      return OfferView.parseList(await ask('/api/v1/me/offers?filleuls'));
    } on PhotoProblem catch (e) {
      if (e.failure != PhotoFailure.invalid) rethrow;
      return OfferView.parseList(await ask('/api/v1/me/offers'));
    }
  }

  @override
  Future<MonthlyOfferView> monthlyOffer(LoginSession session, String client) async =>
      MonthlyOfferView.parse(await _photoSend(session, client, 'GET', '/api/v1/me/monthly-offer', 200, maxBytes: 4096));

  @override
  Future<MonthlyOfferView> agreeToMonthlyOffer(LoginSession session, String client, bool on) async =>
      MonthlyOfferView.parse(await _photoSend(session, client, 'PUT', '/api/v1/me/monthly-offer', 200, maxBytes: 4096,
          contentType: 'application/json', bytes: _json({'consent': on ? 'on' : 'off'})));

  /// The same code again changes nothing on the server (200 instead of 201).
  @override
  Future<OfferView> claimOfferCode(LoginSession session, String client, String code) async {
    if (!offerCodePattern.hasMatch(code)) throw const PhotoProblem(PhotoFailure.invalid);
    return OfferView.parse(await _photoSend(session, client, 'POST', '/api/v1/me/offer-codes', 201,
        alsoExpected: 200, contentType: 'application/json', bytes: utf8.encode(jsonEncode({'code': code}))));
  }

  @override
  Future<PaymentView> pay(LoginSession session, String client, String key, String purpose, String? targetId, String method,
      String? phone, int? amountXaf, {String? replaces}) async {
    if (!isLoginUuid(key) || !paymentPurposes.contains(purpose) || !paymentMethods.contains(method)
        || (targetId != null && !isLoginUuid(targetId)) || (replaces != null && (!isLoginUuid(replaces) || targetId == null))) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return PaymentView.parse(await _photoSend(session, client, 'POST', '/api/v1/payments', 201, alsoExpected: 200, key: key,
        contentType: 'application/json', bytes: utf8.encode(jsonEncode({
          'purpose': purpose, 'method': method,
          'targetId': ?targetId,
          'phone': ?phone,
          'amountXaf': ?amountXaf,
          'replacesPaymentId': ?replaces,
        }))));
  }

  @override
  Future<PaymentView> payment(LoginSession session, String client, String paymentId) async {
    if (!isLoginUuid(paymentId)) throw const PhotoProblem(PhotoFailure.invalid);
    return PaymentView.parse(await _photoSend(session, client, 'GET', '/api/v1/payments/$paymentId', 200));
  }

  @override
  Future<WalletView> wallet(LoginSession session, String client) async =>
      WalletView.parse(await _photoSend(session, client, 'GET', '/api/v1/wallet', 200, maxBytes: 65536));

  @override
  Future<HeldMoneyView> heldMoney(LoginSession session, String client) async {
    try {
      return HeldMoneyView.parse(await _photoSend(session, client, 'GET', '/api/v1/wallet/held', 200));
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.notFound) return const HeldMoneyView(0, []); // a server without this call yet
      rethrow;
    }
  }

  @override
  Future<bool> withdrawalsSoon(LoginSession session, String client) async =>
      withdrawalOpeningSoon(await _photoSend(session, client, 'GET', '/api/v1/wallet/withdrawal-opening', 200));

  @override
  Future<int> withdrawalMinimum(LoginSession session, String client) async =>
      withdrawalMinimumXaf(await _photoSend(session, client, 'GET', '/api/v1/wallet/withdrawal-minimum', 200));

  @override
  Future<WithdrawalFees> withdrawalFees(LoginSession session, String client) async =>
      withdrawalFeesOf(await _photoSend(session, client, 'GET', '/api/v1/wallet/withdrawal-fees', 200));

  @override
  Future<WithdrawalView> withdraw(LoginSession session, String client, String key, String pocket, int totalXaf, String method,
      String phone, {int? feeXaf}) async {
    if (!isLoginUuid(key) || !pockets.contains(pocket) || !{'cm.mtn', 'cm.orange'}.contains(method)) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return WithdrawalView.parse(await _photoSend(session, client, 'POST', '/api/v1/withdrawals', 201, alsoExpected: 200, key: key,
        contentType: 'application/json',
        bytes: utf8.encode(jsonEncode({'pocket': pocket, 'totalXaf': totalXaf, 'feeXaf': ?feeXaf, 'method': method, 'phone': phone}))));
  }

  @override
  Future<WithdrawalView> withdrawal(LoginSession session, String client, String withdrawalId) async {
    if (!isLoginUuid(withdrawalId)) throw const PhotoProblem(PhotoFailure.invalid);
    return WithdrawalView.parse(await _photoSend(session, client, 'GET', '/api/v1/withdrawals/$withdrawalId', 200));
  }

  @override
  Future<SubscriptionPeriodView> buySubscription(LoginSession session, String client, String key) async {
    if (!isLoginUuid(key)) throw const PhotoProblem(PhotoFailure.invalid);
    return SubscriptionPeriodView.parse(await _photoSend(session, client, 'POST', '/api/v1/subscription-purchases', 201,
        alsoExpected: 200, key: key, bytes: const [], contentType: 'application/json'));
  }

  @override
  Future<DriverAccessView> driverAccess(LoginSession session, String client) async =>
      DriverAccessView.parse(await _photoSend(session, client, 'GET', '/api/v1/driver/access', 200));

  @override
  Future<List<VoyageView>> upcomingVoyages(LoginSession session, String client) async =>
      VoyageView.parseList(await _photoSend(session, client, 'GET', '/api/v1/voyages?heures=1', 200, maxBytes: 262144));

  @override
  Future<List<VoyageView>> myVoyages(LoginSession session, String client) async =>
      VoyageView.parseList(await _photoSend(session, client, 'GET', '/api/v1/driver/voyages?heures=1', 200, maxBytes: 262144));

  // ---- Founder, 22 December 2026: places of the list, times calculated by the server, stopovers on the road (K78) ----

  @override
  Future<List<VoyagePlace>> voyagePlaces(LoginSession session, String client, String query) async {
    final text = query.trim();
    if (text.length < 2 || text.length > 100) return const [];
    return VoyagePlace.parseList(await _photoSend(session, client, 'POST', '/api/v1/voyage-places/search', 200,
        contentType: 'application/json', maxBytes: 16384, timeout: const Duration(seconds: 8),
        bytes: utf8.encode(jsonEncode({'query': text}))));
  }

  Map<String, Object?> _planned(DateTime departure, List<StopChoice> stops, int shortBreaks, int mealBreaks) => {
    'departureAt': voyageInstant(departure),
    'stops': [for (final s in stops) s.toJson()],
    if (shortBreaks + mealBreaks > 0) ...{'shortBreaks': shortBreaks, 'mealBreaks': mealBreaks},
  };

  @override
  Future<List<PlannedStop>> voyageTimes(LoginSession session, String client, DateTime departure, List<StopChoice> stops, int shortBreaks,
      int mealBreaks) async =>
      PlannedStop.parseList(await _photoSend(session, client, 'POST', '/api/v1/voyage-times', 200, contentType: 'application/json',
          maxBytes: 16384, timeout: const Duration(seconds: 20),
          bytes: utf8.encode(jsonEncode(_planned(departure, stops, shortBreaks, mealBreaks)))));

  @override
  Future<VoyageView> publishPlannedVoyage(LoginSession session, String client, String key, DateTime departure, List<StopChoice> stops,
      int seats, Map<String, int> prices, int shortBreaks, int mealBreaks) async {
    if (!isLoginUuid(key)) throw const PhotoProblem(PhotoFailure.invalid);
    final body = _planned(departure, stops, shortBreaks, mealBreaks);
    return VoyageView.parse(await _photoSend(session, client, 'POST', '/api/v1/voyages', 201, alsoExpected: 200, key: key,
        contentType: 'application/json', maxBytes: 16384,
        bytes: utf8.encode(jsonEncode({'departureAt': body['departureAt'], 'stops': body['stops'], 'seats': seats, 'prices': prices,
          if (body.containsKey('shortBreaks')) ...{'shortBreaks': shortBreaks, 'mealBreaks': mealBreaks}}))));
  }

  Future<VoyageLive> _stopover(LoginSession session, String client, String voyageId, int index, String what) async {
    if (index < 1 || index > 4) throw const PhotoProblem(PhotoFailure.invalid);
    return _live(session, client, 'POST', voyageId, '/api/v1/voyages/$voyageId/stops/$index/$what', body: const []);
  }

  @override
  Future<VoyageLive> voyageStopArrived(LoginSession session, String client, String voyageId, int index) =>
      _stopover(session, client, voyageId, index, 'arrival');

  @override
  Future<VoyageLive> voyageStopLeft(LoginSession session, String client, String voyageId, int index) =>
      _stopover(session, client, voyageId, index, 'departure');

  // ---- Audit of 21 December 2026: the search by the server, and the car of a paid seat (K80) ----

  @override
  Future<VoyageSearchPage> searchVoyages(LoginSession session, String client, {String from = '', String to = '', DateTime? day,
      String? cursor}) async {
    // One letter searches nothing yet; the server reads sixty characters at most.
    String? words(String text) {
      final typed = String.fromCharCodes(text.trim().runes.take(60)).trim();
      return typed.runes.length < 2 ? null : typed;
    }
    String two(int n) => n.toString().padLeft(2, '0');
    return VoyageSearchPage.parse(await _photoSend(session, client, 'POST', '/api/v1/voyages/search', 200, contentType: 'application/json',
        maxBytes: 262144, bytes: utf8.encode(jsonEncode({'from': ?words(from), 'to': ?words(to),
          if (day != null) 'day': '${day.year}-${two(day.month)}-${two(day.day)}', 'cursor': ?cursor}))));
  }

  @override
  Future<VoyageCar?> voyageCar(LoginSession session, String client, String reservationId) async {
    if (!isLoginUuid(reservationId)) throw const PhotoProblem(PhotoFailure.invalid);
    try {
      return VoyageCar.parse(await _photoSend(session, client, 'GET', '/api/v1/voyage-reservations/$reservationId/car', 200, maxBytes: 4096));
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.notFound) return null;
      rethrow;
    }
  }

  Future<Object?> _meeting(LoginSession session, String client, String method, List<String> ids, String path, [Map<String, String>? body]) {
    if (!ids.every(isLoginUuid)) throw const PhotoProblem(PhotoFailure.invalid);
    return _photoSend(session, client, method, path, 200, maxBytes: 131072, contentType: 'application/json',
        bytes: method == 'GET' ? null : body == null ? const [] : utf8.encode(jsonEncode(body)));
  }

  @override
  Future<ReservationView> confirmVoyageArrival(LoginSession session, String client, String reservationId) async => ReservationView.parse(
      await _meeting(session, client, 'POST', [reservationId], '/api/v1/voyage-reservations/$reservationId/arrival'));

  @override
  Future<VoyageMoney> voyageMoney(LoginSession session, String client) async =>
      VoyageMoney.parse(await _photoSend(session, client, 'GET', '/api/v1/driver/voyage-money', 200, maxBytes: 1024));

  @override
  Future<SeatMeeting> seatMeeting(LoginSession session, String client, String reservationId) async => SeatMeeting.parse(
      await _meeting(session, client, 'GET', [reservationId], '/api/v1/voyage-reservations/$reservationId/meeting'));

  @override
  Future<SeatMeeting> askPickup(LoginSession session, String client, String reservationId, String place) async => SeatMeeting.parse(
      await _meeting(session, client, 'POST', [reservationId], '/api/v1/voyage-reservations/$reservationId/pickup', {'place': place}));

  @override
  Future<SeatMeeting> withdrawPickup(LoginSession session, String client, String reservationId) async => SeatMeeting.parse(
      await _meeting(session, client, 'POST', [reservationId], '/api/v1/voyage-reservations/$reservationId/pickup/withdrawal'));

  @override
  Future<DriverMeetings> driverMeetings(LoginSession session, String client, String voyageId) async =>
      DriverMeetings.parse(await _meeting(session, client, 'GET', [voyageId], '/api/v1/driver/voyages/$voyageId/meetings'));

  @override
  Future<DriverMeetings> setMeeting(LoginSession session, String client, String voyageId, int index, String place) async =>
      DriverMeetings.parse(await _meeting(session, client, 'PUT', [voyageId], '/api/v1/driver/voyages/$voyageId/meetings/$index', {'place': place}));

  @override
  Future<DriverMeetings> answerPickup(LoginSession session, String client, String voyageId, String reservationId, DateTime? at) async =>
      DriverMeetings.parse(await _meeting(session, client, 'POST', [voyageId, reservationId], '/api/v1/driver/voyages/$voyageId/pickups/$reservationId',
          {'answer': at == null ? 'refuse' : 'accept', if (at != null) 'pickupAt': at.toUtc().toIso8601String()}));

  /// A drawn road is a few kilobytes; five legs at most.
  /// A road drawn across the country: about 36 characters per kilometre.
  static const _roadMaxBytes = 262144;

  @override
  Future<VoyageRoad> voyageRoad(LoginSession session, String client, String voyageId) async {
    if (!isLoginUuid(voyageId)) throw const PhotoProblem(PhotoFailure.invalid);
    return VoyageRoad.parse(await _photoSend(session, client, 'GET', '/api/v1/voyages/$voyageId/road', 200, maxBytes: _roadMaxBytes));
  }

  @override
  Future<RoadLeg?> townRoad(LoginSession session, String client, String fromCity, String toCity) async {
    try {
      return RoadLeg.parseTowns(await _photoSend(session, client, 'GET', '/api/v1/town-roads/$fromCity/$toCity', 200, maxBytes: _roadMaxBytes));
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.notFound) return null;
      rethrow;
    }
  }

  Future<VoyageLive> _live(LoginSession session, String client, String method, String id, String path, {List<int>? body}) async {
    if (!isLoginUuid(id)) throw const PhotoProblem(PhotoFailure.invalid);
    return VoyageLive.parse(await _photoSend(session, client, method, path, 200, bytes: body, contentType: 'application/json'));
  }

  @override
  Future<VoyageLive> departVoyage(LoginSession session, String client, String voyageId) =>
      _live(session, client, 'POST', voyageId, '/api/v1/voyages/$voyageId/departures', body: const []);

  @override
  Future<VoyageLive> moveVoyage(LoginSession session, String client, String voyageId, RidePoint at) =>
      _live(session, client, 'PUT', voyageId, '/api/v1/voyages/$voyageId/position', body: utf8.encode(jsonEncode(at.toJson())));

  @override
  Future<VoyageLive> arriveVoyage(LoginSession session, String client, String voyageId) =>
      _live(session, client, 'POST', voyageId, '/api/v1/voyages/$voyageId/arrivals', body: const []);

  @override
  Future<VoyageLive> drivenVoyage(LoginSession session, String client, String voyageId) =>
      _live(session, client, 'GET', voyageId, '/api/v1/driver/voyages/$voyageId/live');

  @override
  Future<VoyageLive> followVoyage(LoginSession session, String client, String reservationId) =>
      _live(session, client, 'GET', reservationId, '/api/v1/voyage-reservations/$reservationId/live');

  @override
  Future<int> driverVoyageSeats(LoginSession session, String client) async {
    final body = await _photoSend(session, client, 'GET', '/api/v1/driver/voyage-seats', 200, maxBytes: 1024);
    if (body is! Map || body.length != 2 || body['setByExaminer'] is! bool) throw const PhotoProblem(PhotoFailure.invalidResponse);
    final max = body['maxSeats'];
    if (max is! int || max < 1 || max > maxVoyageSeats) throw const PhotoProblem(PhotoFailure.invalidResponse);
    return max;
  }

  @override
  Future<VoyageView> cancelVoyage(LoginSession session, String client, String voyageId, String reasonCode) async {
    if (!isLoginUuid(voyageId)) throw const PhotoProblem(PhotoFailure.invalid);
    return VoyageView.parse(await _photoSend(session, client, 'POST', '/api/v1/voyages/$voyageId/cancellations', 200,
        contentType: 'application/json', maxBytes: 16384, bytes: utf8.encode(jsonEncode({'reasonCode': reasonCode}))));
  }

  @override
  Future<ReservationView> reserveVoyage(LoginSession session, String client, String key, String voyageId, int from, int to,
      int seats) async {
    if (!isLoginUuid(key) || !isLoginUuid(voyageId)) throw const PhotoProblem(PhotoFailure.invalid);
    return ReservationView.parse(await _photoSend(session, client, 'POST', '/api/v1/voyages/$voyageId/reservations', 201,
        alsoExpected: 200, key: key, contentType: 'application/json',
        bytes: utf8.encode(jsonEncode({'fromIndex': from, 'toIndex': to, 'seats': seats}))));
  }

  @override
  Future<DateTime?> voyageDisputeDeadline(LoginSession session, String client, String reservationId) async {
    if (!isLoginUuid(reservationId)) throw const PhotoProblem(PhotoFailure.invalid);
    final body = await _photoSend(session, client, 'GET', '/api/v1/voyage-reservations/$reservationId/dispute-deadline', 200, maxBytes: 1024);
    if (body is! Map || body.length != 1 || !body.containsKey('disputeUntil')) throw const PhotoProblem(PhotoFailure.invalidResponse);
    final until = body['disputeUntil'];
    if (until == null) return null;
    final at = until is String && until.endsWith('Z') ? DateTime.tryParse(until) : null;
    return at ?? (throw const PhotoProblem(PhotoFailure.invalidResponse));
  }

  @override
  Future<List<ReservationView>> myVoyageReservations(LoginSession session, String client) async =>
      ReservationView.parseList(await _photoSend(session, client, 'GET', '/api/v1/me/voyage-reservations?villes=1&arrivee=1', 200, maxBytes: 131072));

  @override
  Future<ReservationView> cancelVoyageReservation(LoginSession session, String client, String reservationId) async {
    if (!isLoginUuid(reservationId)) throw const PhotoProblem(PhotoFailure.invalid);
    return ReservationView.parse(await _photoSend(session, client, 'POST', '/api/v1/voyage-reservations/$reservationId/cancellations',
        200, bytes: const [], contentType: 'application/json'));
  }

  @override
  Future<List<PassengerView>> voyagePassengers(LoginSession session, String client, String voyageId) async {
    if (!isLoginUuid(voyageId)) throw const PhotoProblem(PhotoFailure.invalid);
    return PassengerView.parseList(await _photoSend(session, client, 'GET', '/api/v1/voyages/$voyageId/passengers?arrivee=1', 200, maxBytes: 65536));
  }

  @override
  Future<PassengerView> boardPassenger(LoginSession session, String client, String voyageId, String code) async {
    if (!isLoginUuid(voyageId) || !RegExp(r'^[0-9]{6}$').hasMatch(code)) throw const PhotoProblem(PhotoFailure.invalid);
    return PassengerView.parse(await _photoSend(session, client, 'POST', '/api/v1/voyages/$voyageId/boardings', 200,
        contentType: 'application/json', bytes: utf8.encode(jsonEncode({'boardingCode': code}))));
  }

  @override
  Future<PassengerView> markNoShow(LoginSession session, String client, String voyageId, String reservationId) async {
    if (!isLoginUuid(voyageId) || !isLoginUuid(reservationId)) throw const PhotoProblem(PhotoFailure.invalid);
    return PassengerView.parse(await _photoSend(session, client, 'POST', '/api/v1/voyages/$voyageId/no-shows', 200,
        contentType: 'application/json', bytes: utf8.encode(jsonEncode({'reservationId': reservationId}))));
  }

  @override
  Future<IncidentView> reportIncident(LoginSession session, String client, String key, String reservationId, String category,
      String text, {String reservationKind = 'voyage', bool acknowledged = false, String? object}) async {
    if (!isLoginUuid(key) || !isLoginUuid(reservationId) || !incidentCategories.containsKey(category) ||
        (object != null && (category != 'lost_item' || !lostObjects.contains(object))) ||
        !incidentReservationKinds.contains(reservationKind) || (acknowledged && category != 'payment')) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return IncidentView.parse(await _photoSend(session, client, 'POST', '/api/v1/incidents', 201, alsoExpected: 200, key: key,
        contentType: 'application/json', maxBytes: incidentViewMaxBytes,
        bytes: utf8.encode(jsonEncode({'reservationId': reservationId, 'category': category, 'description': text,
          // A voyage is the server's default: older servers keep receiving exactly the body they know.
          if (reservationKind == 'ride') 'reservationKind': 'ride',
          'object': ?object,
          if (category == 'payment') 'acknowledged': acknowledged}))));
  }

  @override
  Future<List<IncidentView>> myIncidents(LoginSession session, String client) async =>
      IncidentView.parseList(await _photoSend(session, client, 'GET', '/api/v1/me/incidents', 200, maxBytes: incidentListMaxBytes,
          timeout: incidentListTimeout));

  @override
  Future<IncidentView> incidentMessage(LoginSession session, String client, String key, String incidentId, String kind,
      String text) async {
    if (!isLoginUuid(key) || !isLoginUuid(incidentId) || !{'reply', 'contest'}.contains(kind)) throw const PhotoProblem(PhotoFailure.invalid);
    return IncidentView.parse(await _photoSend(session, client, 'POST', '/api/v1/incidents/$incidentId/messages', 201, alsoExpected: 200,
        key: key, contentType: 'application/json', maxBytes: incidentViewMaxBytes,
        bytes: utf8.encode(jsonEncode({'kind': kind, 'text': text}))));
  }

  /// Short: a phone in a hole of the network tries again, it does not wait a minute for an answer that is lost.
  static const emergencyTimeout = Duration(seconds: 12);

  @override
  Future<EmergencyReceipt> alertEmergency(LoginSession session, String client, String key, String reservationKind, String reservationId,
      {String? called, RidePoint? at}) async {
    if (!isLoginUuid(key) || !isLoginUuid(reservationId) || !incidentReservationKinds.contains(reservationKind)) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return EmergencyReceipt.parse(await _photoSend(session, client, 'POST', '/api/v1/emergency-alerts', 201, alsoExpected: 200, key: key,
        contentType: 'application/json', timeout: emergencyTimeout,
        bytes: utf8.encode(jsonEncode({'reservationKind': reservationKind, 'reservationId': reservationId, 'called': ?called, ...?at?.toJson()}))));
  }

  @override
  Future<EmergencyReceipt> locateEmergency(LoginSession session, String client, String alertId, RidePoint at) async {
    if (!isLoginUuid(alertId)) throw const PhotoProblem(PhotoFailure.invalid);
    return EmergencyReceipt.parse(await _photoSend(session, client, 'PUT', '/api/v1/emergency-alerts/$alertId/position', 200,
        contentType: 'application/json', timeout: emergencyTimeout, bytes: utf8.encode(jsonEncode(at.toJson()))));
  }

  /// « Retraits en maintenance » comes as a 503 with its own code: a page opened before it existed then says « momentanément
  /// indisponible » by itself (17 December 2026). Any other 503, or one without our own body, stays a server that is down.
  /// A 503 of our own server that says why: the withdrawals not open yet, or a road our engine cannot read now (22 December
  /// 2026). Any other 5xx, a gateway's included, is simply unavailable.
  /// Only a voyage says that its road cannot be read: a ride in town keeps « momentanément indisponible » and its
  /// « Réessayer » (final review, 22 December 2026).
  static PhotoFailure _unavailable(int status, String? type, List<int> body, String path) {
    if (status != 503 || type != 'application/problem+json') return PhotoFailure.unavailable;
    try {
      final problem = jsonDecode(utf8.decode(body));
      return switch (problem is Map ? problem['code'] : null) {
        'WITHDRAWALS_SOON' => PhotoFailure.withdrawalsSoon,
        'ROUTE_UNAVAILABLE' when path.startsWith('/api/v1/voyage') => PhotoFailure.routeUnavailable,
        _ => PhotoFailure.unavailable,
      };
    } on FormatException {
      return PhotoFailure.unavailable;
    }
  }

  /// [deletion]: a route of the account deletion, whose 409 names what to finish first; a blocker a newer server added
  /// stays a blocker there (second review of 6 December 2026), and only there. [timeout]: a route's own overall time
  /// (the incident list); otherwise 8 s, or 60 s for a request that sends a body.
  /// [maxBytes]: never more is read. 64 KB leaves room for the road of a ride (up to 200 km) that many answers carry.
  Future<Object?> _photoSend(LoginSession session, String client, String method, String path, int expected,
      {String? key, List<int>? bytes, String? contentType, Map<String, String> extra = const {},
      int maxBytes = 65536, int? alsoExpected, bool deletion = false, Duration? timeout, bool image = false,
      PhotoFailure badRequest = PhotoFailure.invalidResponse}) async {
    if (_closed || !configuration.isConfigured) throw const PhotoProblem(PhotoFailure.unavailable);
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    _active.add(http);
    try {
      // A photo upload may take longer on a slow mobile network than the small JSON calls.
      return await (() async {
        final request = await http.openUrl(method, configuration.baseUri!.resolve(path));
        request.followRedirects = false;
        request.headers.set(HttpHeaders.acceptHeader, image ? 'image/jpeg, application/problem+json' : 'application/json, application/problem+json');
        request.headers.set('Authorization', 'Bearer ${session.token}');
        request.headers.set('X-Waka-Client-Instance', client);
        // Founder, 20 December 2026: a line or a place from Google only goes to a screen that shows Google.
        request.headers.set(mapScreenHeader, mapsSetting.shown.name);
        extra.forEach(request.headers.set);
        if (bytes != null) {
          if (key != null) request.headers.set('Idempotency-Key', key);
          request.headers.set(HttpHeaders.contentTypeHeader, contentType!);
          request.contentLength = bytes.length;
          request.add(bytes);
        }
        final response = await request.close();
        // Bytes, not a list of numbers: the incident list may reach a few megabytes (H1).
        final collected = BytesBuilder(copy: false);
        await for (final chunk in response) {
          if (collected.length + chunk.length > maxBytes) throw const PhotoProblem(PhotoFailure.invalidResponse);
          collected.add(chunk);
        }
        final received = collected.takeBytes();
        // A gateway in front of a server that is down or restarting answers 5xx without our headers: unavailable, not an
        // out-of-date app.
        if (response.statusCode >= 500) throw PhotoProblem(_unavailable(response.statusCode, response.headers.contentType?.mimeType, received, path));
        if (response.headers.value(HttpHeaders.cacheControlHeader) != 'no-store') {
          throw const PhotoProblem(PhotoFailure.invalidResponse);
        }
        final status = response.statusCode;
        if (status == expected || status == alsoExpected) {
          if (status == 204) return null; // no content: the caller asked for it (a refused proposal)
          // A ride photo (9 December 2026): the JPEG itself, never anything else.
          if (image) {
            if (response.headers.contentType?.mimeType != 'image/jpeg' || photoContentType(received) != 'image/jpeg') {
              throw const PhotoProblem(PhotoFailure.invalidResponse);
            }
            return received;
          }
          if (response.headers.contentType?.mimeType != 'application/json') throw const PhotoProblem(PhotoFailure.invalidResponse);
          return jsonDecode(utf8.decode(received));
        }
        if (response.headers.contentType?.mimeType != 'application/problem+json') {
          throw const PhotoProblem(PhotoFailure.invalidResponse);
        }
        final problem = jsonDecode(utf8.decode(received));
        final code = problem is Map && problem['code'] is String ? problem['code'] as String : null;
        // Put on hold since the last look: the bar on top of the app says it at once.
        if (code == 'SERVICE_PAUSED') unawaited(appControls.refresh(force: true));
        throw PhotoProblem(switch ((status, code)) {
          (409, final String blocker) when accountDeletionBlockers.contains(blocker) => PhotoFailure.notEditable,
          (409, final String blocker) when deletion && blocker != 'IDEMPOTENCY_KEY_REUSED' && isDeletionBlocker(blocker) =>
            PhotoFailure.notEditable,
          (403, 'DRIVER_NOT_ALLOWED') => PhotoFailure.driverNotAllowed,
          (403, 'NOT_PRIVATE_DRIVER') => PhotoFailure.driverNotAllowed,
          (401 || 403, _) => PhotoFailure.denied,
          (404, _) => PhotoFailure.notFound,
          (400, 'FILE_REJECTED') => PhotoFailure.rejectedFile,
          (400, 'DOCUMENT_EXPIRED') => PhotoFailure.expired,
          (409, 'DOCUMENT_NOT_APPLICABLE') => PhotoFailure.notApplicable,
          (409, 'REGISTRATION_REQUIRED') => PhotoFailure.registrationRequired,
          (409, 'IDEMPOTENCY_KEY_REUSED') => PhotoFailure.keyReused,
          (409, 'NOT_EDITABLE') => PhotoFailure.notEditable,
          (409, 'PIECE_STILL_VALID' || 'PIECE_UNDER_REVIEW' || 'NOT_APPROVED') => PhotoFailure.notEditable,
          (409, 'NOT_ON_ROAD') => PhotoFailure.notEditable,
          (409, 'ALREADY_VERIFIED' || 'ALREADY_DECIDED') => PhotoFailure.notEditable,
          (422, 'SELF_REFERRAL') => PhotoFailure.selfReferral,
          (422, 'CODE_NOT_RECOGNIZED') => PhotoFailure.codeNotRecognized,
          (409, 'REFERRER_ALREADY_SET') => PhotoFailure.referrerAlreadySet,
          (409, 'NOT_ENOUGH_SEATS') => PhotoFailure.notEnoughSeats,
          (422, 'OWN_VOYAGE') => PhotoFailure.ownVoyage,
          (422, 'DEPARTED') => PhotoFailure.departed,
          (422, 'TOO_MANY_SEATS') => PhotoFailure.tooManySeats,
          (422, 'WRONG_CODE') => PhotoFailure.wrongCode,
          (409, 'NOT_PAID') => PhotoFailure.notPaid,
          (429, 'BOARDING_LOCKED') => PhotoFailure.boardingLocked,
          (422, 'MUTUAL_REFERRAL') => PhotoFailure.mutualReferral,
          (422, 'WINDOW_CLOSED') => PhotoFailure.referralWindowClosed,
          (429, 'TOO_MANY_ATTEMPTS') => PhotoFailure.tooManyAttempts,
          (429, 'TOO_MANY_REQUESTS') => PhotoFailure.tooManyAttempts,
          (429, _) => PhotoFailure.tooManyAttempts,
          (422, 'TOO_EARLY') => PhotoFailure.tooEarly,
          (409, 'SERVICE_PAUSED') => PhotoFailure.servicePaused,
          (409, 'NOT_ON_SALE') => PhotoFailure.notOnSale,
          (409, 'NOT_PAYABLE') => PhotoFailure.notPayable,
          (409, 'INSUFFICIENT_CREDIT') => PhotoFailure.insufficientCredit,
          (409, 'CREDIT_LIMIT') => PhotoFailure.creditLimit,
          (409, 'WITHDRAWALS_PAUSED') => PhotoFailure.withdrawalsPaused,
          (409, 'WITHDRAWALS_SOON') => PhotoFailure.withdrawalsSoon,
          (409, 'WITHDRAWAL_FEE_CHANGED') => PhotoFailure.withdrawalFeeChanged,
          (422, 'PHONE_NOT_ACCOUNT') => PhotoFailure.phoneNotAccount,
          (422, 'WITHDRAWAL_TOO_SMALL') => PhotoFailure.withdrawalTooSmall,
          (409, 'TRIAL_NOT_STARTED') => PhotoFailure.notPayable,
          (422, 'OUTSIDE_SERVICE_AREA') => PhotoFailure.outsideServiceArea,
          (422, 'NO_ROUTE') => PhotoFailure.noRoute,
          (422, 'DISTANCE_OUT_OF_RANGE') => PhotoFailure.distanceOutOfRange,
          (409, 'QUOTE_EXPIRED' || 'PROPOSAL_EXPIRED') => PhotoFailure.expired,
          (409, 'TOO_FAR') => PhotoFailure.tooFar,
          (422, 'MEETING_TOO_FAR') => PhotoFailure.tooFar,
          (422, 'TOO_FAR_FROM_REPORT') => PhotoFailure.tooFarFromReport,
          (422, 'CONTACT_BLOCKED') => PhotoFailure.invalid,
          (409, 'MEETING_CLOSED' || 'NO_PROPOSAL' || 'PROPOSAL_CHANGED') => PhotoFailure.notEditable,
          (409, 'ARRIVAL_NOT_ASKED' || 'ALREADY_ANSWERED' || 'ANSWER_CLOSED') => PhotoFailure.notEditable,
          (409, 'CAR_BUSY' || 'NOT_BOARDED' || 'NOT_ARRIVED' || 'ALREADY_BOARDED') => PhotoFailure.notEditable,
          (413, _) => PhotoFailure.tooLarge,
          (415, _) => PhotoFailure.unsupported,
          (400, 'UNKNOWN_PLACE') => PhotoFailure.unknownPlace,
          (400, _) => badRequest,
          (422, 'NO_ROAD') => PhotoFailure.noRoute,
          (>= 500, _) => PhotoFailure.unavailable,
          _ => PhotoFailure.invalidResponse,
        }, code, status == 429 ? parseRetryAfter(response.headers.value('retry-after')) : null);
      })().timeout(timeout ?? Duration(seconds: bytes == null ? 8 : 60));
    } on PhotoProblem {
      rethrow;
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    } on Exception {
      throw const PhotoProblem(PhotoFailure.uncertain);
    } finally {
      http.close(force: true);
      _active.remove(http);
    }
  }

  @override
  Future<DriverApplicationSnapshot?> currentApplication(LoginSession session, String client) async {
    final (status, body) = await _applicationSend(session, client, 'GET', '/api/v1/me/driver-application');
    return status == 404 ? null : DriverApplicationSnapshot.parse(body, session);
  }

  @override
  Future<DriverApplicationSnapshot> sendApplication(
    LoginSession session,
    String client,
    ApplicationCommand command,
  ) async {
    final (status, body) = switch (command) {
      CreateApplicationCommand c => await _applicationSend(session, client, 'POST', '/api/v1/driver-applications',
          command: c, body: {'requestedCategory': c.requestedCategory}),
      VehicleApplicationCommand c => await _applicationSend(session, client, 'PATCH',
          '/api/v1/driver-applications/${c.applicationId}',
          command: c, body: {'expectedVersion': c.expectedVersion, 'vehicleFields': c.vehicle.toJson()}),
      CategoryApplicationCommand c => await _applicationSend(session, client, 'POST',
          '/api/v1/driver-applications/${c.applicationId}/category',
          command: c, body: c.body()),
      SubmitApplicationCommand c => await _applicationSend(session, client, 'POST',
          '/api/v1/driver-applications/${c.applicationId}/submissions',
          command: c, body: c.body()),
    };
    if (status != (command is CreateApplicationCommand ? 201 : 200)) {
      throw const ApplicationProblem(ApplicationFailure.invalidResponse);
    }
    return DriverApplicationSnapshot.parse(body, session, command: command);
  }

  /// Returns (status, decoded JSON) for 200/201, or (404, null); every other answer is a problem.
  Future<(int, Object?)> _applicationSend(
    LoginSession session,
    String client,
    String method,
    String path, {
    ApplicationCommand? command,
    Map<String, Object?>? body,
  }) async {
    if (_closed || !configuration.isConfigured) throw const ApplicationProblem(ApplicationFailure.unavailable);
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    _active.add(http);
    try {
      return await (() async {
        final request = await http.openUrl(method, configuration.baseUri!.resolve(path));
        request.followRedirects = false;
        request.headers.set(HttpHeaders.acceptHeader, 'application/json, application/problem+json');
        request.headers.set('Authorization', 'Bearer ${session.token}');
        request.headers.set('X-Waka-Client-Instance', client);
        if (command != null) {
          request.headers.set('Idempotency-Key', command.key);
          request.headers.contentType = ContentType.json;
          request.add(utf8.encode(jsonEncode(body)));
        }
        final response = await request.close();
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > 8192) throw const ApplicationProblem(ApplicationFailure.invalidResponse);
          bytes.addAll(chunk);
        }
        if (response.statusCode >= 500) throw const ApplicationProblem(ApplicationFailure.unavailable);
        if (response.headers.value(HttpHeaders.cacheControlHeader) != 'no-store') {
          throw const ApplicationProblem(ApplicationFailure.invalidResponse);
        }
        final status = response.statusCode;
        if (status == 200 || status == 201) {
          if (response.headers.contentType?.mimeType != 'application/json') {
            throw const ApplicationProblem(ApplicationFailure.invalidResponse);
          }
          return (status, jsonDecode(utf8.decode(bytes)));
        }
        if (response.headers.contentType?.mimeType != 'application/problem+json') {
          throw const ApplicationProblem(ApplicationFailure.invalidResponse);
        }
        final problem = jsonDecode(utf8.decode(bytes));
        final code = problem is Map && problem['code'] is String ? problem['code'] as String : null;
        // For the read, 404 is the normal answer of an account without an open candidature.
        if (status == 404 && command == null) return (404, null);
        throw ApplicationProblem(switch ((status, code)) {
          // The demonstration keeps the file to itself: the session is fine (an app open while the account became an examiner's).
          (403, 'EXAMINER_ACCOUNT') => ApplicationFailure.rejected,
          (401 || 403, _) => ApplicationFailure.denied,
          (404, _) => ApplicationFailure.notFound,
          (400 || 413 || 415, _) => ApplicationFailure.rejected,
          (409, 'VERSION_CONFLICT') => ApplicationFailure.versionConflict,
          (409, 'IDEMPOTENCY_KEY_REUSED') => ApplicationFailure.keyReused,
          (409, 'APPLICATION_ALREADY_OPEN') => ApplicationFailure.alreadyOpen,
          (409, 'INCOMPLETE') => ApplicationFailure.incomplete,
          (409, 'CONTACT_NUMBER_REQUIRED') => ApplicationFailure.contactNumberRequired,
          (409, 'NOT_EDITABLE') => ApplicationFailure.notEditable,
          (422, 'VEHICLE_EMPTY') => ApplicationFailure.vehicleEmpty,
          (422, 'REGISTRATION_CLEARED') => ApplicationFailure.registrationCleared,
          (410, 'REPLAY_EXPIRED') => ApplicationFailure.replayExpired,
          (>= 500, _) => ApplicationFailure.unavailable,
          _ => ApplicationFailure.invalidResponse,
        });
      })().timeout(const Duration(seconds: 8));
    } on ApplicationProblem {
      rethrow;
    } on FormatException {
      throw const ApplicationProblem(ApplicationFailure.invalidResponse);
    } on Exception {
      throw const ApplicationProblem(ApplicationFailure.uncertain);
    } finally {
      http.close(force: true);
      _active.remove(http);
    }
  }

  @override
  Future<ProfileSnapshot> profile(LoginSession session, String client) async =>
      ProfileSnapshot.parse(await _profileSend(session, client), session);

  @override
  Future<ProfileSnapshot> updateProfile(LoginSession session, String client, ProfileCommand command) async =>
      ProfileSnapshot.parse(await _profileSend(session, client, command), session, expectedVersion: command.expectedVersion);

  Future<Object?> _profileSend(LoginSession session, String client, [ProfileCommand? command]) async {
    if (_closed || !configuration.isConfigured) throw const ProfileProblem(ProfileFailure.unavailable);
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    _active.add(http);
    try {
      return await (() async {
        final request = await http.openUrl(command == null ? 'GET' : 'PATCH', configuration.baseUri!.resolve(command == null ? '/api/v1/me/profile' : '/api/v1/me'));
        request.followRedirects = false;
        request.headers.set(HttpHeaders.acceptHeader, 'application/json, application/problem+json');
        request.headers.set('Authorization', 'Bearer ${session.token}');
        request.headers.set('X-Waka-Client-Instance', client);
        if (command != null) {
          request.headers.set('Idempotency-Key', command.key);
          request.headers.contentType = ContentType.json;
          request.add(utf8.encode(jsonEncode({'expectedVersion': command.expectedVersion, 'displayName': command.displayName})));
        }
        final response = await request.close();
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > 8192) throw const ProfileProblem(ProfileFailure.invalidResponse);
          bytes.addAll(chunk);
        }
        if (response.statusCode >= 500) throw const ProfileProblem(ProfileFailure.unavailable);
        if (response.headers.value(HttpHeaders.cacheControlHeader) != 'no-store') throw const ProfileProblem(ProfileFailure.invalidResponse);
        if (response.statusCode != 200) {
          String? code;
          if (response.headers.contentType?.mimeType != 'application/problem+json') throw const ProfileProblem(ProfileFailure.invalidResponse);
          try { final body = jsonDecode(utf8.decode(bytes)); if (body is Map && body['code'] is String) code = body['code'] as String; } on Exception { throw const ProfileProblem(ProfileFailure.invalidResponse); }
          if (response.statusCode == 401 || response.statusCode == 403) throw const ProfileProblem(ProfileFailure.denied);
          if (response.statusCode == 400 || response.statusCode == 413 || response.statusCode == 415) throw const ProfileProblem(ProfileFailure.rejected);
          if (response.statusCode == 409) throw ProfileProblem(code == 'VERSION_CONFLICT' ? ProfileFailure.versionConflict : code == 'IDEMPOTENCY_KEY_REUSED' ? ProfileFailure.keyReused : ProfileFailure.invalidResponse);
          if (response.statusCode == 410 && code == 'REPLAY_EXPIRED') throw const ProfileProblem(ProfileFailure.replayExpired);
          if (response.statusCode >= 500) throw const ProfileProblem(ProfileFailure.unavailable);
          throw const ProfileProblem(ProfileFailure.invalidResponse);
        }
        if (response.headers.contentType?.mimeType != 'application/json') throw const ProfileProblem(ProfileFailure.invalidResponse);
        return jsonDecode(utf8.decode(bytes));
      })().timeout(const Duration(seconds: 8));
    } on ProfileProblem { rethrow; }
    on FormatException { throw const ProfileProblem(ProfileFailure.invalidResponse); }
    on Exception { throw const ProfileProblem(ProfileFailure.uncertain); }
    finally { http.close(force: true); _active.remove(http); }
  }

  /// The answers of the e-mail routes: 422 is a refused password, 503 a closed e-mail service on the routes that send a
  /// code (the others keep the plain unavailable answer).
  static const _passwordRefused = {422: LoginFailure.passwordRefused};
  static const _codeSending = {422: LoginFailure.passwordRefused, 503: LoginFailure.emailUnavailable};

  @override
  Future<LoginSession> emailRegister(String email, String password, String client) async {
    if (!isEmailAddress(email) || password.isEmpty || password.length > 128) throw const LoginProblem(LoginFailure.invalid);
    return LoginSession.parse(await _send('/api/v1/auth/email-accounts', null, 200,
        {'email': email.trim(), 'password': password, 'clientInstanceRef': client}, const {}, 'POST', _passwordRefused));
  }

  @override
  Future<String> emailSignUp(String email, String password, String client) async {
    if (!isEmailAddress(email) || password.isEmpty || password.length > 128) throw const LoginProblem(LoginFailure.invalid);
    return parseStartedId(await _send('/api/v1/auth/email-signups', null, 202,
        {'email': email.trim(), 'password': password, 'clientInstanceRef': client}, const {}, 'POST', _codeSending), 'signupId');
  }

  @override
  Future<LoginSession> confirmEmailSignUp(String signupId, String code, String client) async {
    if (!isLoginUuid(signupId) || !isEmailCode(code)) throw const LoginProblem(LoginFailure.invalid);
    return LoginSession.parse(await _send('/api/v1/auth/email-signups/$signupId/verifications', null, 200,
        {'code': code, 'clientInstanceRef': client}));
  }

  @override
  Future<LoginSession> emailSession(String email, String password, String client) async {
    if (!isEmailAddress(email) || password.isEmpty || password.length > 128) throw const LoginProblem(LoginFailure.invalid);
    return LoginSession.parse(await _send('/api/v1/auth/email-sessions', null, 200,
        {'email': email.trim(), 'password': password, 'clientInstanceRef': client}, const {}, 'POST', _passwordRefused));
  }

  @override
  Future<String> passwordReset(String email, String client) async {
    if (!isEmailAddress(email)) throw const LoginProblem(LoginFailure.invalid);
    return parseStartedId(await _send('/api/v1/auth/password-resets', null, 202,
        {'email': email.trim(), 'clientInstanceRef': client}, const {}, 'POST', _codeSending), 'resetId');
  }

  @override
  Future<LoginSession> confirmPasswordReset(String resetId, String code, String password, String client) async {
    if (!isLoginUuid(resetId) || !isEmailCode(code) || password.isEmpty || password.length > 128) {
      throw const LoginProblem(LoginFailure.invalid);
    }
    return LoginSession.parse(await _send('/api/v1/auth/password-resets/$resetId/verifications', null, 200,
        {'code': code, 'password': password, 'clientInstanceRef': client}, const {}, 'POST', _passwordRefused));
  }

  @override
  Future<String> requestPayoutNumberCode(LoginSession session, String client, String phoneNumber) async =>
      parseStartedId(await _send('/api/v1/me/payout-number-codes', null, 202,
          {'phoneNumber': normalizeLoginPhone(phoneNumber)}, _bearer(session, client), 'POST', _codeSending), 'codeId');

  @override
  Future<void> confirmPayoutNumber(LoginSession session, String client, String codeId, String code) async {
    if (!isLoginUuid(codeId) || !isEmailCode(code)) throw const LoginProblem(LoginFailure.invalid);
    await _send('/api/v1/me/payout-number-codes/$codeId/verifications', null, 204, {'code': code}, _bearer(session, client));
  }

  @override
  Future<void> revoke(LoginSession session, String client, String key) async {
    await _send(
      '/api/v1/auth/sessions/${session.id}/revocations',
      key,
      204,
      null,
      {
        'Authorization': 'Bearer ${session.token}',
        'X-Waka-Client-Instance': client,
      },
    );
  }

  @override
  Future<LoginSession> googleSession(String idToken, String client) async {
    if (!isGoogleIdToken(idToken)) throw const LoginProblem(LoginFailure.invalid);
    return LoginSession.parse(await _send('/api/v1/auth/google-sessions', null, 200, {'idToken': idToken, 'clientInstanceRef': client}));
  }

  @override
  Future<SignInMethods> signInMethods(LoginSession session, String client) async => SignInMethods.parse(
    await _send('/api/v1/me/sign-in-methods', null, 200, null, _bearer(session, client), 'GET'),
  );

  @override
  Future<void> linkGoogle(LoginSession session, String client, String idToken, {String? password}) async {
    if (!isGoogleIdToken(idToken) || (password != null && (password.isEmpty || password.length > 128))) {
      throw const LoginProblem(LoginFailure.invalid);
    }
    await _send('/api/v1/me/google-links', null, 204, {'idToken': idToken, 'password': ?password}, _bearer(session, client));
  }

  static const _ownEmail = '/api/v1/me/email', _noEmailService = {503: LoginFailure.emailUnavailable};

  @override
  Future<AccountEmail> accountEmail(LoginSession session, String client) async =>
      AccountEmail.parse(await _send(_ownEmail, null, 200, null, _bearer(session, client), 'GET'));

  @override
  Future<String> requestEmailConfirmation(LoginSession session, String client) async => parseStartedId(
      await _send('$_ownEmail-confirmations', null, 202, const {}, _bearer(session, client), 'POST', _noEmailService), 'codeId');

  @override
  Future<void> confirmEmail(LoginSession session, String client, String codeId, String code) =>
      _confirmEmailCode('$_ownEmail-confirmations', session, client, codeId, code);

  @override
  Future<String> requestEmailChange(LoginSession session, String client, String email, {String? password, String? idToken}) async {
    if (!isEmailAddress(email) || (password == null) == (idToken == null) || (password != null && (password.isEmpty || password.length > 128)) ||
        (idToken != null && !isGoogleIdToken(idToken))) {
      throw const LoginProblem(LoginFailure.invalid);
    }
    return parseStartedId(await _send('$_ownEmail-changes', null, 202, {'email': email.trim(), 'password': ?password, 'idToken': ?idToken},
        _bearer(session, client), 'POST', _noEmailService), 'codeId');
  }

  @override
  Future<void> confirmEmailChange(LoginSession session, String client, String codeId, String code) =>
      _confirmEmailCode('$_ownEmail-changes', session, client, codeId, code);

  Future<void> _confirmEmailCode(String path, LoginSession session, String client, String codeId, String code) async {
    if (!isLoginUuid(codeId) || !isEmailCode(code)) throw const LoginProblem(LoginFailure.invalid);
    await _send('$path/$codeId/verifications', null, 204, {'code': code}, _bearer(session, client));
  }

  static Map<String, String> _bearer(LoginSession session, String client) => {
    'Authorization': 'Bearer ${session.token}',
    'X-Waka-Client-Instance': client,
  };

  @override
  Future<LoginAccount> me(LoginSession session, String client) async =>
      LoginAccount.parse(
        await _send('/api/v1/me', null, 200, null, {
          'Authorization': 'Bearer ${session.token}',
          'X-Waka-Client-Instance': client,
        }, 'GET'),
        session,
      );

  /// Founder, 20 December 2026: the map of each public, without a key or an account. A word this app does not know is an
  /// answer it cannot read: the map shown stays.
  @override
  Future<({MapChoice passengers, MapChoice drivers})> maps() async {
    final body = await _send(_publicMaps, null, 200, null, const {}, 'GET');
    final passengers = body is Map ? MapChoice.parse(body['passengers']) : null;
    final drivers = body is Map ? MapChoice.parse(body['drivers']) : null;
    if (passengers == null || drivers == null) throw const LoginProblem(LoginFailure.invalidResponse);
    return (passengers: passengers, drivers: drivers);
  }

  static const _publicMaps = '/api/v1/public/maps';
  static const _publicPaths = {_publicMaps, '/api/v1/public/app'};

  /// Founder, 21 December 2026: what he set for everybody in the administration, without a key or an account.
  @override
  Future<Object?> publicControls() => _send('/api/v1/public/app', null, 200, null, const {}, 'GET');

  /// The header that tells the server which map this screen shows.
  static const mapScreenHeader = 'X-Ouimoon-Carte';

  Future<Object?> _send(
    String path,
    String? key,
    int expected,
    Map<String, Object>? body, [
    Map<String, String> extra = const {},
    String method = 'POST',
    Map<int, LoginFailure> failures = const {},
  ]) async {
    if (_closed || !configuration.isConfigured) {
      throw const LoginProblem(LoginFailure.unavailable);
    }
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    _active.add(http);
    try {
      return await (() async {
        final request = await http.openUrl(
          method,
          configuration.baseUri!.resolve(path),
        );
        request.followRedirects = false;
        if (key != null) request.headers.set('Idempotency-Key', key);
        request.headers.set(
          HttpHeaders.acceptHeader,
          'application/json, application/problem+json',
        );
        // The previews too (prices and places before signing in): the map of this screen.
        request.headers.set(mapScreenHeader, mapsSetting.shown.name);
        extra.forEach(request.headers.set);
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.add(utf8.encode(jsonEncode(body)));
        }
        final response = await request.close();
        if (response.statusCode != expected) {
          final code = const {403, 409, 422}.contains(response.statusCode)
              ? await _problemCode(response.headers.contentType?.mimeType, response) : null;
          // Founder, 21 December 2026: on hold, whatever this route makes of its other 409s (« this address has an account »).
          if (code == 'SERVICE_PAUSED') throw const LoginProblem(LoginFailure.paused);
          throw LoginProblem(failures[response.statusCode] ?? switch (response.statusCode) {
            400 || 413 || 415 => LoginFailure.invalid,
            401 || 403 => LoginFailure.denied,
            409 => LoginFailure.conflict,
            422 => LoginFailure.alreadyLinked,
            429 => LoginFailure.limited,
            >= 500 => LoginFailure.unavailable,
            _ => LoginFailure.invalidResponse,
          }, retryAfter: response.statusCode == 429 ? parseRetryAfter(response.headers.value('retry-after')) : null,
              // Founder, 19 December 2026: a 403 tells a suspended account (ACCOUNT_SUSPENDED) from any other refusal.
              code: response.statusCode == 409 && !path.startsWith(_ownEmail) ? null : code);
        }
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > 8192) {
            throw const LoginProblem(LoginFailure.invalidResponse);
          }
          bytes.addAll(chunk);
        }
        // The maps' choice and the app's settings are the same for everybody and may be kept 30 s; every other answer is personal.
        if (response.headers.value(HttpHeaders.cacheControlHeader) !=
                'no-store' &&
            !_publicPaths.contains(path)) {
          throw const LoginProblem(LoginFailure.invalidResponse);
        }
        if (expected == 204) {
          if (bytes.isNotEmpty) {
            throw const LoginProblem(LoginFailure.invalidResponse);
          }
          return null;
        }
        if (response.headers.contentType?.mimeType != 'application/json') {
          throw const LoginProblem(LoginFailure.invalidResponse);
        }
        return jsonDecode(utf8.decode(bytes));
      })().timeout(const Duration(seconds: 8));
    } on LoginProblem {
      rethrow;
    } on FormatException {
      throw const LoginProblem(LoginFailure.invalidResponse);
    } on Exception {
      throw const LoginProblem(LoginFailure.uncertain);
    } finally {
      http.close(force: true);
      _active.remove(http);
    }
  }

  /// The `code` of a problem answer (application/problem+json, 8 KB at most), or null when it cannot be read: the
  /// refusal itself stands either way.
  static Future<String?> _problemCode(String? mimeType, Stream<List<int>> body) async {
    try {
      if (mimeType != 'application/problem+json') return null;
      final bytes = <int>[];
      await for (final chunk in body) {
        if (bytes.length + chunk.length > 8192) return null;
        bytes.addAll(chunk);
      }
      final problem = jsonDecode(utf8.decode(bytes));
      final code = problem is Map ? problem['code'] : null;
      return code is String && RegExp(r'^[A-Z][A-Z0-9_]{0,63}$').hasMatch(code) ? code : null;
    } on Exception {
      return null;
    }
  }

  @override
  void dispose() {
    _closed = true;
    for (final client in _active) {
      client.close(force: true);
    }
    _active.clear();
  }
}

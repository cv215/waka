import 'dart:async';
import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;
import '../../../core/config/local_api_configuration.dart';
import '../../../core/net/net.dart';
import 'account_deletion_models.dart';
import 'driver_access_models.dart';
import 'driver_application_models.dart';
import 'driver_document_models.dart';
import 'identity_video_models.dart';
import 'login_models.dart';
import 'offer_models.dart';
import '../../notifications/data/notification_models.dart';
import '../../home/data/connection_zone.dart' show connectionCities, otherCity;
import 'payment_models.dart';
import 'privacy_models.dart';
import 'profile_models.dart';
import 'referral_models.dart';
import 'ride_models.dart';
import 'vehicle_condition_models.dart';
import 'vehicle_photo_models.dart';
import 'voyage_models.dart';
import 'voyage_request_models.dart';

abstract interface class LoginGateway {
  Future<LoginAccount> me(LoginSession session, String client);
  Future<void> revoke(LoginSession session, String client, String key);
  void dispose();
}

/// Accounts by e-mail address and password (K41, founder, 4 December 2026). A 6-digit code sent to the address confirms
/// it at sign-up and replaces a forgotten password. The password is sent once, in the body, and never kept.
abstract interface class EmailSignInGateway {
  /// Founder, 4 December 2026: the account opens at once, without a code; its address is verified later (a
  /// forgotten-password or withdrawal-number code). 409 [LoginFailure.conflict]: the address already has an account;
  /// 422 [LoginFailure.passwordRefused]; 429 [LoginFailure.limited].
  Future<LoginSession> emailRegister(String email, String password, String client);
  /// 202 {signupId}. 422 [LoginFailure.passwordRefused]; 503 [LoginFailure.emailUnavailable].
  Future<String> emailSignUp(String email, String password, String client);
  /// The account is created. 401 [LoginFailure.denied]: wrong or expired code; 409 [LoginFailure.conflict]: address taken.
  Future<LoginSession> confirmEmailSignUp(String signupId, String code, String client);
  /// 401 [LoginFailure.denied]: wrong address or password, never which one; 429 after 10 failures in 15 minutes.
  Future<LoginSession> emailSession(String email, String password, String client);
  /// 202 {resetId}, the same answer for an unknown address.
  Future<String> passwordReset(String email, String client);
  /// Every other session of the account ends. 422: password refused, the code stays valid.
  Future<LoginSession> confirmPasswordReset(String resetId, String code, String password, String client);
  void dispose();
}

/// Google sign-in, and the ways into one account (founder, 3 December 2026). The ID token comes from Google's own
/// sign-in on this device; the server checks it and keeps only Google's account number.
abstract interface class GoogleSignInGateway {
  Future<LoginSession> googleSession(String idToken, String client);
  Future<SignInMethods> signInMethods(LoginSession session, String client);
  /// 409 [LoginFailure.conflict]: this Google account opens another Ouimoon account. 422: this one already has one.
  Future<void> linkGoogle(LoginSession session, String client, String idToken);
  void dispose();
}

/// The withdrawal number (Mobile Money payouts), confirmed by a code sent to the account's e-mail address (K41).
abstract interface class PayoutNumberGateway {
  /// 202 {codeId}. 409 [LoginFailure.conflict]: the number belongs to another account, or this one has no address.
  Future<String> requestPayoutNumberCode(LoginSession session, String client, String phoneNumber);
  /// 204: withdrawals now go to this number. 401 [LoginFailure.denied]: wrong or expired code.
  Future<void> confirmPayoutNumber(LoginSession session, String client, String codeId, String code);
  void dispose();
}

abstract interface class ProfileGateway {
  Future<ProfileSnapshot> profile(LoginSession session, String client);
  Future<ProfileSnapshot> updateProfile(LoginSession session, String client, ProfileCommand command);
  void dispose();
}

/// Draft candidature routes (A26-A28 limited to the vehicle). No admission is ever read here.
abstract interface class DriverApplicationGateway {
  /// Null when the account has no open candidature (404).
  Future<DriverApplicationSnapshot?> currentApplication(LoginSession session, String client);
  Future<DriverApplicationSnapshot> sendApplication(LoginSession session, String client, ApplicationCommand command);
  void dispose();
}

/// The six vehicle views of the owner's draft (K16). Upload is a raw JPEG or PNG body.
abstract interface class VehiclePhotoGateway {
  Future<List<PhotoViewStatus>> listPhotos(LoginSession session, String client, String applicationId);
  Future<PhotoUpload> uploadPhoto(LoginSession session, String client, String applicationId, String view,
      String key, List<int> bytes, String contentType);
  void dispose();
}

/// Identity video (founder, 6 December 2026): the caller's own state, and a new recording sent with the consent.
abstract interface class IdentityVideoGateway {
  Future<IdentityVideoStatus> identityVideo(LoginSession session, String client);
  Future<IdentityVideoStatus> sendIdentityVideo(LoginSession session, String client, String key, List<int> bytes, String contentType);
  void dispose();
}

/// Connections by zone (founder, 7 December 2026): the square of about 1 km where the app opens, never the point.
abstract interface class ConnectionZoneGateway {
  /// [city]: a code of [connectionCities], or [otherCity].
  Future<void> reportConnectionCity(LoginSession session, String client, String city);
}

/// Founder, 12 December 2026: the first name or nickname a driver calls the client by, never his full name.
abstract interface class NicknameGateway {
  Future<NicknameView> nickname(LoginSession session, String client);
  /// [nickname] null clears it: the driver then sees the first word of the name again.
  Future<NicknameView> setNickname(LoginSession session, String client, String? nickname);
}

/// The driver's own effective access (K23), read only.
abstract interface class DriverAccessGateway {
  Future<DriverAccessView> driverAccess(LoginSession session, String client);
  void dispose();
}

/// Problems with a voyage seat or a city ride (K30, contract E1/E5 of 5 December 2026), seen by one of the two parties.
abstract interface class IncidentGateway {
  /// [reservationKind] 'voyage' (left out of the body, as older apps send it) or 'ride'. [acknowledged] is sent only with
  /// the category 'payment': the person read that a false report can lead to a review of the account.
  Future<IncidentView> reportIncident(LoginSession session, String client, String key, String reservationId, String category,
      String text, {String reservationKind = 'voyage', bool acknowledged = false});
  /// The account's incidents, voyages and city rides together.
  Future<List<IncidentView>> myIncidents(LoginSession session, String client);
  Future<IncidentView> incidentMessage(LoginSession session, String client, String key, String incidentId, String kind, String text);
}

/// Intercity voyages (K25): listings, seat reservations and cancellations. No payment here yet.
abstract interface class VoyageGateway implements IncidentGateway {
  Future<List<VoyageView>> upcomingVoyages(LoginSession session, String client);
  Future<List<VoyageView>> myVoyages(LoginSession session, String client);
  Future<VoyageView> publishVoyage(LoginSession session, String client, String key, List<VoyageStop> stops, int seats,
      Map<String, int> prices);
  /// The most seats the approved driver's next voyage may offer: the number an examiner set for his car (up to 30),
  /// otherwise the seats of his approved file.
  Future<int> driverVoyageSeats(LoginSession session, String client);
  Future<VoyageView> cancelVoyage(LoginSession session, String client, String voyageId, String reasonCode);
  Future<ReservationView> reserveVoyage(LoginSession session, String client, String key, String voyageId, int from, int to,
      int seats);
  Future<List<ReservationView>> myVoyageReservations(LoginSession session, String client);
  Future<ReservationView> cancelVoyageReservation(LoginSession session, String client, String reservationId);
  Future<List<PassengerView>> voyagePassengers(LoginSession session, String client, String voyageId);
  Future<PassengerView> boardPassenger(LoginSession session, String client, String voyageId, String code);
  Future<PassengerView> markNoShow(LoginSession session, String client, String voyageId, String reservationId);
  void dispose();
}

/// Money (K33): pay a service or top up, the two pockets, withdrawals; a private driver's subscription (K32).
abstract interface class PaymentGateway {
  Future<PaymentView> pay(LoginSession session, String client, String key, String purpose, String? targetId, String method,
      String? phone, int? amountXaf);
  Future<PaymentView> payment(LoginSession session, String client, String paymentId);
  Future<WalletView> wallet(LoginSession session, String client);
  Future<WithdrawalView> withdraw(LoginSession session, String client, String key, String pocket, int amountXaf, String method,
      String phone);
  Future<WithdrawalView> withdrawal(LoginSession session, String client, String withdrawalId);
  Future<SubscriptionPeriodView> buySubscription(LoginSession session, String client, String key);
  Future<List<SubscriptionPeriodView>> subscriptions(LoginSession session, String client);
  void dispose();
}

/// City rides (K31) and the address search behind them (K35). Prices and distances are the server's.
abstract interface class RideGateway {
  /// [near]: the point the phone knows (founder, 11 December 2026: every city of Cameroon); its places come first.
  Future<List<PlaceSuggestion>> placeSuggestions(LoginSession session, String client, String query, String sessionToken,
      {RidePoint? near});
  Future<RidePoint> placeLocation(LoginSession session, String client, String placeId, String sessionToken);
  Future<RideQuoteView> quoteRide(LoginSession session, String client, String key, String mode, int passengerCount,
      RidePoint origin, RidePoint destination);
  Future<RideSearchView> startRideSearch(LoginSession session, String client, String key, String quoteId);
  Future<RideSearchView> rideSearch(LoginSession session, String client, String searchId);
  Future<RideSearchView> cancelRideSearch(LoginSession session, String client, String searchId);
  /// The client's search still running (the screen was reloaded or the phone closed), or null: none (204), or a server
  /// older than this call (404).
  Future<RideSearchView?> currentSearch(LoginSession session, String client);
  Future<CityRideView> cityRide(LoginSession session, String client, String rideId);
  Future<CityRideView> cancelCityRide(LoginSession session, String client, String rideId);
  /// The account's ride in progress (as client or driver), or null.
  Future<CityRideView?> activeRide(LoginSession session, String client);
  /// The client's latest ended rides, newest first (history).
  Future<List<PastRideView>> pastRides(LoginSession session, String client);
  void dispose();
}

/// Driver side of city rides (K31): presence with position, proposals, and the ride's steps.
abstract interface class DriverRideGateway {
  /// R15: with a [destination], only shared clients on the way are proposed.
  Future<DriverPresenceView> setPresence(LoginSession session, String client, bool online, RidePoint? position,
      {RidePoint? destination});
  /// Every ride the driver carries now (several shared clients with a direction).
  Future<List<CityRideView>> driverRides(LoginSession session, String client);
  /// The route shapes of one of his proposals (the server asks the maps provider once per proposal).
  Future<ProposalPathsView> proposalPaths(LoginSession session, String client, String proposalId);
  Future<List<DriverProposalView>> driverProposals(LoginSession session, String client);
  /// The ride on acceptance; null on refusal.
  Future<CityRideView?> answerProposal(LoginSession session, String client, String proposalId, bool accept);
  /// R15: nearby clients off his way (approximate, faint red), and taking one of them.
  Future<List<NearbyClientView>> nearbyClients(LoginSession session, String client);
  Future<CityRideView> takeNearby(LoginSession session, String client, String searchId);
  Future<CityRideView> driverRideAction(LoginSession session, String client, String rideId, String action, String? boardingCode);
  Future<CityRideView> cityRide(LoginSession session, String client, String rideId);
  Future<CityRideView?> activeRide(LoginSession session, String client);
  void dispose();
}

/// Founder, 9 December 2026: the client or the driver of a ride proposes another meeting point; the other answers.
abstract interface class MeetingPointGateway {
  Future<CityRideView> proposeMeetingPoint(LoginSession session, String client, String rideId, RidePoint point);
  /// [point] is the proposal the person saw: if the other changed it meanwhile, the server answers PROPOSAL_CHANGED.
  Future<CityRideView> answerMeetingPoint(LoginSession session, String client, String rideId, bool accept, RidePoint point);
}

/// Founder, 9 December 2026: messages between a ride's client and driver (no phone number circulates), with photos.
abstract interface class RideChatGateway {
  Future<List<RideMessageView>> rideMessages(LoginSession session, String client, String rideId);
  /// [key]: the same for a resend of the same message, so the server records it once.
  Future<RideMessageView> sendRideMessage(LoginSession session, String client, String rideId, String key, String text);
  Future<RideMessageView> sendRidePhoto(LoginSession session, String client, String rideId, String key, List<int> bytes, String contentType);
  Future<List<int>> ridePhoto(LoginSession session, String client, String rideId, String messageId);
}

/// Founder, 10 December 2026: drivers report traffic, accidents, road checks and speed cameras; drivers only.
abstract interface class RoadReportGateway {
  /// The active reports within about 15 km of [near], nearest first.
  Future<List<RoadReportView>> roadReports(LoginSession session, String client, RidePoint near);
  /// A new report, or the confirmation of the same kind reported within 500 m.
  Future<RoadReportView> reportRoad(LoginSession session, String client, String kind, RidePoint where);
  /// « Plus là »: two drivers saying so remove it.
  Future<void> roadReportGone(LoginSession session, String client, String reportId);
}

/// Own referral code and the single referrer attachment (K22).
abstract interface class ReferralGateway {
  Future<ReferralView> referral(LoginSession session, String client);
  Future<LinkageView> attachReferrer(LoginSession session, String client, String code);
  void dispose();
}

/// Launch offers (K43): those this account may use, and a code to type.
abstract interface class OfferGateway {
  Future<List<OfferView>> offers(LoginSession session, String client);
  Future<OfferView> claimOfferCode(LoginSession session, String client, String code);
}

/// K45: the account's reminder switches, and the phones that accepted notifications.
abstract interface class NotificationGateway {
  Future<NotificationPreferences> notificationPreferences(LoginSession session, String client);
  /// null leaves a switch as it is.
  Future<NotificationPreferences> changeNotifications(LoginSession session, String client, {bool? push, bool? email});
  Future<void> registerPushDevice(LoginSession session, String client, String token);
  Future<void> forgetPushDevice(LoginSession session, String client, String token);
}

/// Founder, 4 and 5 December 2026: the driver's switch for the rides around him (on unless he turns it off). Off, the
/// place where he went offline is not kept and nothing calls him while he is offline.
abstract interface class DriverAlertGateway {
  Future<bool> nearbyAlerts(LoginSession session, String client);
  Future<bool> changeNearbyAlerts(LoginSession session, String client, bool on);
}

/// Founder, 4 and 5 December 2026: a client's intercity request (towns, day, seats) reaches the drivers who make that
/// trip; a voyage that answers it tells the client. Only the caller's own requests.
abstract interface class VoyageRequestGateway {
  Future<VoyageRequestView> requestVoyage(LoginSession session, String client, String key, String fromPlace, String toPlace,
      DateTime day, int seats);
  Future<List<VoyageRequestView>> myVoyageRequests(LoginSession session, String client);
  Future<VoyageRequestView> cancelVoyageRequest(LoginSession session, String client, String requestId);
}

/// K44: an address and the two prices of a trip without an account. Limited per address and for the whole service by
/// the server (429 then: the person is invited to create an account).
abstract interface class PreviewGateway {
  Future<List<PlaceSuggestion>> previewSuggestions(String query, String sessionToken, {RidePoint? near});
  Future<RidePoint> previewLocation(String placeId, String sessionToken);
  Future<PricePreview> previewPrices(int passengerCount, RidePoint origin, RidePoint destination);
}

/// Deleting one's own account (simulation of 5 December 2026, blocker B2): a code sent to the account's address
/// confirms it; the account is closed at once and erased after the delay, unless the person signs in again before.
abstract interface class AccountDeletionGateway {
  Future<AccountDeletionCheck> deletionCheck(LoginSession session, String client);
  /// 202 {codeId}. [PhotoProblem.code] says what to finish first (409), or NO_EMAIL.
  Future<String> requestDeletionCode(LoginSession session, String client);
  /// 200 {dueAt}: every session of the account has ended. [PhotoFailure.wrongCode]: wrong or expired code;
  /// [PhotoProblem.code] RENOUNCE_REQUIRED: [renounceXaf] is not the balance left now (0 when nothing is left), so the
  /// person never gives up more than the amount shown.
  Future<DateTime> confirmDeletion(LoginSession session, String client, String codeId, String code, int renounceXaf);
  void dispose();
}

/// Requests about one's own data and the account's own activity (K21).
abstract interface class PrivacyGateway {
  Future<PrivacyRequestView> requestPrivacy(LoginSession session, String client, String key, String kind, String? details);
  Future<ActivityPage> activity(LoginSession session, String client, String? cursor);
  void dispose();
}

/// Catalogue documents of the owner's file, and the decisions about it (K17, K18).
abstract interface class DriverDocumentGateway {
  Future<List<RequirementView>> requirements(LoginSession session, String client, String applicationId);
  Future<List<DecisionView>> decisions(LoginSession session, String client, String applicationId);
  Future<DocumentUpload> uploadDocument(LoginSession session, String client, String applicationId, String code,
      String key, List<int> bytes, String contentType, DateTime? validUntil);
  void dispose();
}

/// Founder, 11 December 2026: the approved driver classes the condition of his car on three levels; an examiner checks it
/// on the car's photos. Whose car it is comes from the session alone.
abstract interface class VehicleConditionGateway {
  /// The driver's own state: the validated level, the one waiting, the latest refusal.
  Future<VehicleConditionView> vehicleCondition(LoginSession session, String client);
  /// Declares [level] (1 Correct, 2 Bon, 3 Excellent); the answer is the state afterwards.
  Future<VehicleConditionView> declareVehicleCondition(LoginSession session, String client, int level);
}

class LoginClient
    implements LoginGateway, EmailSignInGateway, GoogleSignInGateway, PayoutNumberGateway, ProfileGateway, DriverApplicationGateway, VehiclePhotoGateway, DriverDocumentGateway,
        PrivacyGateway, ReferralGateway, DriverAccessGateway, VoyageGateway, PaymentGateway, RideGateway, DriverRideGateway, OfferGateway,
        PreviewGateway, NotificationGateway, DriverAlertGateway, VoyageRequestGateway, AccountDeletionGateway, IdentityVideoGateway,
        ConnectionZoneGateway, MeetingPointGateway, RideChatGateway, RoadReportGateway, VehicleConditionGateway, NicknameGateway {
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

  static bool _nearby(Object? value) {
    if (value is! Map || value.length != 1 || value['nearbyAlerts'] is! bool) throw const PhotoProblem(PhotoFailure.invalidResponse);
    return value['nearbyAlerts'] as bool;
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

  /// Android only for now: the web receives e-mail reminders.
  @override
  Future<void> registerPushDevice(LoginSession session, String client, String token) async {
    if (!pushTokenPattern.hasMatch(token)) throw const PhotoProblem(PhotoFailure.invalid);
    await _photoSend(session, client, 'POST', '/api/v1/me/push-devices', 204, contentType: 'application/json',
        bytes: _json({'token': token, 'platform': 'android'}));
  }

  @override
  Future<void> forgetPushDevice(LoginSession session, String client, String token) async {
    if (!pushTokenPattern.hasMatch(token)) throw const PhotoProblem(PhotoFailure.invalid);
    await _photoSend(session, client, 'POST', '/api/v1/me/push-devices/forget', 204, contentType: 'application/json',
        bytes: _json({'token': token}));
  }

  @override
  Future<DriverPresenceView> setPresence(LoginSession session, String client, bool online, RidePoint? position,
      {RidePoint? destination}) async {
    final towards = destination?.toJson();
    return DriverPresenceView.parse(await _photoSend(session, client, 'PUT', '/api/v1/driver/presence', 200,
        contentType: 'application/json', bytes: _json({'online': online, ...?position?.toJson(),
          if (towards != null) ...{'destinationLatitude': towards['latitude'], 'destinationLongitude': towards['longitude']}})));
  }

  @override
  Future<ProposalPathsView> proposalPaths(LoginSession session, String client, String proposalId) async {
    if (!isLoginUuid(proposalId)) throw const PhotoProblem(PhotoFailure.invalid);
    return ProposalPathsView.parse(await _photoSend(session, client, 'GET', '/api/v1/proposals/$proposalId/paths', 200, maxBytes: 65536));
  }

  @override
  Future<List<CityRideView>> driverRides(LoginSession session, String client) async {
    final body = await _photoSend(session, client, 'GET', '/api/v1/driver/rides', 200, maxBytes: 65536);
    if (body is! List || body.length > 10) throw const PhotoProblem(PhotoFailure.invalidResponse);
    return List.unmodifiable(body.map(CityRideView.parse));
  }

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
    if (passengerCount < 1 || passengerCount > 5 || origin == destination) throw const PhotoProblem(PhotoFailure.invalid);
    return PricePreview.parse(await _preview('/api/v1/public/quote-previews', {'passengerCount': passengerCount,
      'origin': Map<String, Object>.from(origin.toJson()), 'destination': Map<String, Object>.from(destination.toJson())}), passengerCount);
  }

  @override
  Future<RideQuoteView> quoteRide(LoginSession session, String client, String key, String mode, int passengerCount,
      RidePoint origin, RidePoint destination) async {
    if (!isLoginUuid(key) || !{'shared', 'vip'}.contains(mode) || passengerCount < 1 || passengerCount > 5) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return RideQuoteView.parse(await _photoSend(session, client, 'POST', '/api/v1/quotes', 201, alsoExpected: 200, key: key,
        contentType: 'application/json', bytes: _json({'mode': mode, 'passengerCount': passengerCount,
          'origin': origin.toJson(), 'destination': destination.toJson()})));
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

  @override
  Future<PhotoUpload> uploadPhoto(LoginSession session, String client, String applicationId, String view,
      String key, List<int> bytes, String contentType) async {
    if (!vehiclePhotoViews.contains(view) || photoContentType(bytes) != contentType || bytes.length > maxPhotoBytes) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return PhotoUpload.parse(
      await _photoSend(session, client, 'POST', '/api/v1/driver-applications/$applicationId/photos/$view', 201,
          key: key, bytes: bytes, contentType: contentType),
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
  Future<DocumentUpload> uploadDocument(LoginSession session, String client, String applicationId, String code,
      String key, List<int> bytes, String contentType, DateTime? validUntil) async {
    if (!RegExp(r'^[A-Z][A-Z0-9_]{2,47}$').hasMatch(code) || photoContentType(bytes) != contentType ||
        bytes.length > maxPhotoBytes) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return DocumentUpload.parse(
      await _photoSend(session, client, 'POST', '/api/v1/driver-applications/$applicationId/documents/$code', 201,
          key: key, bytes: bytes, contentType: contentType,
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
      ReferralView.parse(await _photoSend(session, client, 'GET', '/api/v1/me/referral', 200));

  /// Naturally idempotent on the server: resending the same code finds the same attachment.
  @override
  Future<LinkageView> attachReferrer(LoginSession session, String client, String code) async {
    if (!referralCodePattern.hasMatch(code)) throw const PhotoProblem(PhotoFailure.invalid);
    return LinkageView.parse(await _photoSend(session, client, 'POST', '/api/v1/me/referral-linkages', 201,
        alsoExpected: 200, contentType: 'application/json', bytes: utf8.encode(jsonEncode({'referralCode': code}))));
  }

  @override
  Future<List<OfferView>> offers(LoginSession session, String client) async =>
      OfferView.parseList(await _photoSend(session, client, 'GET', '/api/v1/me/offers', 200, maxBytes: 32768));

  /// The same code again changes nothing on the server (200 instead of 201).
  @override
  Future<OfferView> claimOfferCode(LoginSession session, String client, String code) async {
    if (!offerCodePattern.hasMatch(code)) throw const PhotoProblem(PhotoFailure.invalid);
    return OfferView.parse(await _photoSend(session, client, 'POST', '/api/v1/me/offer-codes', 201,
        alsoExpected: 200, contentType: 'application/json', bytes: utf8.encode(jsonEncode({'code': code}))));
  }

  @override
  Future<PaymentView> pay(LoginSession session, String client, String key, String purpose, String? targetId, String method,
      String? phone, int? amountXaf) async {
    if (!isLoginUuid(key) || !paymentPurposes.contains(purpose) || !paymentMethods.contains(method)
        || (targetId != null && !isLoginUuid(targetId))) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return PaymentView.parse(await _photoSend(session, client, 'POST', '/api/v1/payments', 201, alsoExpected: 200, key: key,
        contentType: 'application/json', bytes: utf8.encode(jsonEncode({
          'purpose': purpose, 'method': method,
          'targetId': ?targetId,
          'phone': ?phone,
          'amountXaf': ?amountXaf,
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
  Future<WithdrawalView> withdraw(LoginSession session, String client, String key, String pocket, int amountXaf, String method,
      String phone) async {
    if (!isLoginUuid(key) || !pockets.contains(pocket) || !{'cm.mtn', 'cm.orange'}.contains(method)) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return WithdrawalView.parse(await _photoSend(session, client, 'POST', '/api/v1/withdrawals', 201, alsoExpected: 200, key: key,
        contentType: 'application/json',
        bytes: utf8.encode(jsonEncode({'pocket': pocket, 'amountXaf': amountXaf, 'method': method, 'phone': phone}))));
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
  Future<List<SubscriptionPeriodView>> subscriptions(LoginSession session, String client) async =>
      SubscriptionPeriodView.parseList(await _photoSend(session, client, 'GET', '/api/v1/driver/subscriptions', 200, maxBytes: 32768));

  @override
  Future<DriverAccessView> driverAccess(LoginSession session, String client) async =>
      DriverAccessView.parse(await _photoSend(session, client, 'GET', '/api/v1/driver/access', 200));

  @override
  Future<List<VoyageView>> upcomingVoyages(LoginSession session, String client) async =>
      VoyageView.parseList(await _photoSend(session, client, 'GET', '/api/v1/voyages', 200, maxBytes: 262144));

  @override
  Future<List<VoyageView>> myVoyages(LoginSession session, String client) async =>
      VoyageView.parseList(await _photoSend(session, client, 'GET', '/api/v1/driver/voyages', 200, maxBytes: 262144));

  @override
  Future<VoyageView> publishVoyage(LoginSession session, String client, String key, List<VoyageStop> stops, int seats,
      Map<String, int> prices) async {
    if (!isLoginUuid(key)) throw const PhotoProblem(PhotoFailure.invalid);
    return VoyageView.parse(await _photoSend(session, client, 'POST', '/api/v1/voyages', 201, alsoExpected: 200, key: key,
        contentType: 'application/json', maxBytes: 16384,
        bytes: utf8.encode(jsonEncode({'stops': [for (final s in stops) s.toJson()], 'seats': seats, 'prices': prices}))));
  }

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
  Future<List<ReservationView>> myVoyageReservations(LoginSession session, String client) async =>
      ReservationView.parseList(await _photoSend(session, client, 'GET', '/api/v1/me/voyage-reservations', 200, maxBytes: 131072));

  @override
  Future<ReservationView> cancelVoyageReservation(LoginSession session, String client, String reservationId) async {
    if (!isLoginUuid(reservationId)) throw const PhotoProblem(PhotoFailure.invalid);
    return ReservationView.parse(await _photoSend(session, client, 'POST', '/api/v1/voyage-reservations/$reservationId/cancellations',
        200, bytes: const [], contentType: 'application/json'));
  }

  @override
  Future<List<PassengerView>> voyagePassengers(LoginSession session, String client, String voyageId) async {
    if (!isLoginUuid(voyageId)) throw const PhotoProblem(PhotoFailure.invalid);
    return PassengerView.parseList(await _photoSend(session, client, 'GET', '/api/v1/voyages/$voyageId/passengers', 200, maxBytes: 65536));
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
      String text, {String reservationKind = 'voyage', bool acknowledged = false}) async {
    if (!isLoginUuid(key) || !isLoginUuid(reservationId) || !incidentCategories.containsKey(category) ||
        !incidentReservationKinds.contains(reservationKind) || (acknowledged && category != 'payment')) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return IncidentView.parse(await _photoSend(session, client, 'POST', '/api/v1/incidents', 201, alsoExpected: 200, key: key,
        contentType: 'application/json', maxBytes: incidentViewMaxBytes,
        bytes: utf8.encode(jsonEncode({'reservationId': reservationId, 'category': category, 'description': text,
          // A voyage is the server's default: older servers keep receiving exactly the body they know.
          if (reservationKind == 'ride') 'reservationKind': 'ride',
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

  /// [deletion]: a route of the account deletion, whose 409 names what to finish first; a blocker a newer server added
  /// stays a blocker there (second review of 6 December 2026), and only there. [timeout]: a route's own overall time
  /// (the incident list); otherwise 8 s, or 60 s for a request that sends a body.
  Future<Object?> _photoSend(LoginSession session, String client, String method, String path, int expected,
      {String? key, List<int>? bytes, String? contentType, Map<String, String> extra = const {},
      int maxBytes = 8192, int? alsoExpected, bool deletion = false, Duration? timeout, bool image = false}) async {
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
        if (response.statusCode >= 500) throw const PhotoProblem(PhotoFailure.unavailable);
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
          (409, 'NOT_PAYABLE') => PhotoFailure.notPayable,
          (409, 'INSUFFICIENT_CREDIT') => PhotoFailure.insufficientCredit,
          (409, 'CREDIT_LIMIT') => PhotoFailure.creditLimit,
          (422, 'PHONE_NOT_ACCOUNT') => PhotoFailure.phoneNotAccount,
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
          (409, 'CAR_BUSY' || 'NOT_BOARDED' || 'NOT_ARRIVED' || 'ALREADY_BOARDED') => PhotoFailure.notEditable,
          (413, _) => PhotoFailure.tooLarge,
          (415, _) => PhotoFailure.unsupported,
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
          (401 || 403, _) => ApplicationFailure.denied,
          (404, _) => ApplicationFailure.notFound,
          (400 || 413 || 415, _) => ApplicationFailure.rejected,
          (409, 'VERSION_CONFLICT') => ApplicationFailure.versionConflict,
          (409, 'IDEMPOTENCY_KEY_REUSED') => ApplicationFailure.keyReused,
          (409, 'APPLICATION_ALREADY_OPEN') => ApplicationFailure.alreadyOpen,
          (409, 'INCOMPLETE') => ApplicationFailure.incomplete,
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
  Future<void> linkGoogle(LoginSession session, String client, String idToken) async {
    if (!isGoogleIdToken(idToken)) throw const LoginProblem(LoginFailure.invalid);
    await _send('/api/v1/me/google-links', null, 204, {'idToken': idToken}, _bearer(session, client));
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
        extra.forEach(request.headers.set);
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.add(utf8.encode(jsonEncode(body)));
        }
        final response = await request.close();
        if (response.statusCode != expected) {
          throw LoginProblem(failures[response.statusCode] ?? switch (response.statusCode) {
            400 || 413 || 415 => LoginFailure.invalid,
            401 || 403 => LoginFailure.denied,
            409 => LoginFailure.conflict,
            422 => LoginFailure.alreadyLinked,
            429 => LoginFailure.limited,
            >= 500 => LoginFailure.unavailable,
            _ => LoginFailure.invalidResponse,
          }, retryAfter: response.statusCode == 429 ? parseRetryAfter(response.headers.value('retry-after')) : null,
              code: response.statusCode == 422 ? await _problemCode(response.headers.contentType?.mimeType, response) : null);
        }
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > 8192) {
            throw const LoginProblem(LoginFailure.invalidResponse);
          }
          bytes.addAll(chunk);
        }
        if (response.headers.value(HttpHeaders.cacheControlHeader) !=
            'no-store') {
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

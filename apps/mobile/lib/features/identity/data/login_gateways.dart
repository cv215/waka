/// What the app asks the server, one interface per subject (sign-in, rides, trips, payments…). [LoginClient] answers
/// them all over HTTP; the tests give their own answers. A screen checks which interface the gateway offers before
/// showing what depends on it.
library;

import 'account_deletion_models.dart';
import 'account_email_models.dart';
import 'commercial_models.dart';
import 'contact_number_models.dart';
import 'driver_access_models.dart';
import 'driver_application_models.dart';
import 'driver_document_models.dart';
import 'driver_pieces_models.dart';
import 'identity_video_models.dart';
import 'login_models.dart';
import 'monthly_offer_models.dart';
import 'offer_models.dart';
import '../../notifications/data/notification_models.dart';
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
  /// K81: an account that has a password gives it; 422 with the code WRONG_PROOF when it is wrong.
  Future<void> linkGoogle(LoginSession session, String client, String idToken, {String? password});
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

/// Founder, 18 December 2026 (« Oui, le type seulement »): the kind of device the app opens on, never its model.
abstract interface class DeviceKindGateway {
  /// [kind]: one word of [deviceKindOf].
  Future<void> reportDeviceKind(LoginSession session, String client, String kind);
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
  /// [reservationKind] 'voyage' (left out of the body, as older apps send it) or 'ride'. [object]: with 'lost_item' only,
  /// one of [lostObjects]. [acknowledged] is sent only with
  /// the category 'payment': the person read that a false report can lead to a review of the account.
  Future<IncidentView> reportIncident(LoginSession session, String client, String key, String reservationId, String category,
      String text, {String reservationKind = 'voyage', bool acknowledged = false, String? object});
  /// The account's incidents, voyages and city rides together.
  Future<List<IncidentView>> myIncidents(LoginSession session, String client);
  Future<IncidentView> incidentMessage(LoginSession session, String client, String key, String incidentId, String kind, String text);
}

/// « Urgence » (K82, audit of 21 December 2026): the team is told at the moment of the call; the other party never knows.
abstract interface class EmergencyAlertGateway {
  /// [reservationKind] 'voyage' or 'ride'. [called]: the number being dialled, null for the team alone. [at]: where this
  /// phone is, if a page knows it already. The same [key] again never makes a second touch.
  Future<EmergencyReceipt> alertEmergency(LoginSession session, String client, String key, String reservationKind, String reservationId,
      {String? called, RidePoint? at});
  /// The position found a moment after the touch.
  Future<EmergencyReceipt> locateEmergency(LoginSession session, String client, String alertId, RidePoint at);
}

/// K94: what a driver gives before sending his file, chosen by the founder; nothing about anybody's own file.
abstract interface class DriverFileStepsGateway {
  Future<List<String>> beforeSending(LoginSession session, String client);
}

/// The decision on the candidate's last file when it was refused (K82), null when there is nothing to tell.
abstract interface class DriverRefusalGateway {
  Future<DriverRefusal?> driverRefusal(LoginSession session, String client);
}

/// Intercity voyages (K25): listings, seat reservations and cancellations. No payment here yet.
abstract interface class VoyageGateway implements IncidentGateway {
  Future<List<VoyageView>> upcomingVoyages(LoginSession session, String client);
  Future<List<VoyageView>> myVoyages(LoginSession session, String client);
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
  /// [replaces] (K73): the payment of this service still waiting that the payer gives up with « Payer autrement ».
  Future<PaymentView> pay(LoginSession session, String client, String key, String purpose, String? targetId, String method,
      String? phone, int? amountXaf, {String? replaces});
  Future<PaymentView> payment(LoginSession session, String client, String paymentId);
  Future<WalletView> wallet(LoginSession session, String client);
  /// True while the payment provider has not activated the withdrawals of Ouimoon.
  Future<bool> withdrawalsSoon(LoginSession session, String client);
  /// The smallest sum that can leave a pocket now, set by the founder.
  Future<int> withdrawalMinimum(LoginSession session, String client);
  /// What a withdrawal costs now, by pocket and network.
  Future<WithdrawalFees> withdrawalFees(LoginSession session, String client);
  /// [totalXaf] leaves the pocket, fee included. [feeXaf], the fee read on the screen: never more is taken.
  Future<WithdrawalView> withdraw(LoginSession session, String client, String key, String pocket, int totalXaf, String method,
      String phone, {int? feeXaf});
  Future<WithdrawalView> withdrawal(LoginSession session, String client, String withdrawalId);
  Future<SubscriptionPeriodView> buySubscription(LoginSession session, String client, String key);
  void dispose();
}

/// Optional passenger map hints. A session can request only its own quote or active search.
abstract interface class NearbyCarsGateway {
  Future<List<RidePoint>> nearbyCars(LoginSession session, String client, String reference, {required bool searching});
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

/// The rides the account drove (contract K84), newest first.
abstract interface class DrivenRidesGateway {
  Future<List<DrivenRideView>> drivenRides(LoginSession session, String client);
}

/// Driver side of city rides (K31): presence with position, proposals, and the ride's steps.
abstract interface class DriverRideGateway {
  /// R15: with a [destination], only shared clients on the way are proposed.
  Future<DriverPresenceView> setPresence(LoginSession session, String client, bool online, RidePoint? position,
      {RidePoint? destination});
  /// Every ride the driver carries now (several shared clients with a direction).
  Future<List<CityRideView>> driverRides(LoginSession session, String client);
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

/// Founder, 17 December 2026: the road of the driver on his way to the client of a paid ride, drawn in yellow.
abstract interface class DriverWayGateway {
  /// Null when there is none to show (not on his way, no recent position, no road).
  Future<List<RidePoint>?> driverWay(LoginSession session, String client, String rideId);
}

/// Founder, 16 December 2026 (« un espace visible par le client mais pas sur son solde »).
abstract interface class HeldMoneyGateway {
  Future<HeldMoneyView> heldMoney(LoginSession session, String client);
}

/// Founder, 16 December 2026 (« Demander au client »): a ride ended far from its arrival waits for the client's answer.
abstract interface class ArrivalGateway {
  /// The finished rides of this account whose money still waits, as client or as driver.
  Future<List<ArrivalQuestionView>> arrivals(LoginSession session, String client);
  /// The client's answer, once; the same answer sent again changes nothing.
  Future<ArrivalQuestionView> answerArrival(LoginSession session, String client, String rideId, bool arrived);
  /// Founder, 31 December 2026 (« GPS du client s'il est au bon endroit »): where the client's phone is, near the arrival or
  /// just after the end. The server keeps its distance from the arrival only.
  Future<void> arrivalPosition(LoginSession session, String client, String rideId, RidePoint here);
}

/// Founder, 9 December 2026: messages between a ride's client and driver (no phone number circulates), with photos.
abstract interface class RideChatGateway {
  Future<List<RideMessageView>> rideMessages(LoginSession session, String client, String rideId);
  /// [key]: the same for a resend of the same message, so the server records it once.
  Future<RideMessageView> sendRideMessage(LoginSession session, String client, String rideId, String key, String text);
  Future<RideMessageView> sendRidePhoto(LoginSession session, String client, String rideId, String key, List<int> bytes, String contentType);
  Future<List<int>> ridePhoto(LoginSession session, String client, String rideId, String messageId);
}

/// Founder, 30 December 2026: something left in the car, up to 30 minutes after the ride.
abstract interface class AfterRideGateway {
  /// The rides of this account that ended less than 30 minutes ago, the latest first.
  Future<List<AfterRideView>> afterRides(LoginSession session, String client);
  /// The driver's phone rings (the client only, three times at most). [key]: the same for a resend, so it rings once.
  Future<RingView> ringDriver(LoginSession session, String client, String rideId, String key);
}

/// K116 (founder, 31 December 2026): what was left in the car comes back, and the client pays the driver's way.
abstract interface class ReturnGateway {
  /// Those under way, and those that ended this week, newest first; nothing from a server without this.
  Future<List<ReturnView>> myReturns(LoginSession session, String client);
  Future<ReturnView> returnView(LoginSession session, String client, String returnId);
  /// The driver looked in his car. [at]: where this phone is, the start of the way back when no ride is under way.
  Future<ReturnView> answerReturn(LoginSession session, String client, String returnId, bool found, RidePoint? at);
  /// The client chose where; the answer carries the server's price.
  Future<ReturnView> priceReturn(LoginSession session, String client, String returnId, RidePoint place);
  /// The road still to drive to the client; null when there is none to show.
  Future<List<RidePoint>?> returnWay(LoginSession session, String client, String returnId);
  /// 'leave', 'arrive', 'hand_over' (with [code]), 'give_up', 'client_absent' or 'problem'.
  Future<ReturnView> driverReturnAction(LoginSession session, String client, String returnId, String action, [String? code]);
  /// 'cancel' or 'problem'.
  Future<ReturnView> clientReturnAction(LoginSession session, String client, String returnId, String action);
}

/// Founder, 31 December 2026 (« Oui, construis-le »): the voice call of a ride, over the internet, without any number shown. The
/// server puts the two phones in touch; the voice goes from one to the other, encrypted, and is never recorded.
abstract interface class CallGateway {
  /// What rings or goes on for this phone, and whether voice calls exist on this server.
  Future<CallNowView> callNow(LoginSession session, String client);
  /// The other phone rings. [key]: the same for a resend, so it rings once.
  Future<VoiceCallView> placeCall(LoginSession session, String client, String rideId, String key);
  /// Asked every few seconds during a call: that is how the server knows that this phone is still there.
  Future<VoiceCallView> readCall(LoginSession session, String client, String callId);
  Future<VoiceCallView> answerCall(LoginSession session, String client, String callId);
  /// What this phone tells the other one to connect.
  Future<VoiceCallView> describeCall(LoginSession session, String client, String callId, String description);
  /// Cancels, refuses or hangs up.
  Future<VoiceCallView> endCall(LoginSession session, String client, String callId);
  /// The calls of a ride that are over, oldest first.
  Future<List<PastCallView>> pastCalls(LoginSession session, String client, String rideId);
}

/// Founder, 15 December 2026: one question kept open, answered when something of this account changes.
abstract interface class ChangesGateway {
  /// [since]: the mark of the answer before, null the first time. Answered within 25 seconds, changed or not.
  Future<ChangesView> changes(LoginSession session, String client, String? since);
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

/// K109 (founder, 30 December 2026): the sponsor's code asked at the sign-up, then at the first ride.
abstract interface class SponsorInvitationGateway {
  Future<SponsorInvitation> sponsorInvitation(LoginSession session, String client);
  /// « NONE », no code; « LATER », later, said at the first ride. The first answer stays.
  Future<void> answerSponsorInvitation(LoginSession session, String client, String answer);
}

/// K117 (founder, 31 December 2026): what a sponsor's code brings to who gives it, while the team runs that offer.
abstract interface class ReferralAdvantageGateway {
  Future<ReferralAdvantage> referralAdvantage(LoginSession session, String client);
}

/// K92 (founder, 24 December 2026): « Comment as-tu connu Ouimoon ? » for a new account, and the commercial who signed a
/// driver up, before his file is first sent.
abstract interface class WelcomeGateway {
  Future<WelcomeView> welcome(LoginSession session, String client);
  /// One of [welcomeSources]; the first answer stays.
  Future<void> answerWelcome(LoginSession session, String client, String source);
  /// Whose code it is, before it is kept: changes nothing.
  Future<CommercialName> lookCommercial(LoginSession session, String client, String code);
  /// Keeps the prospector, once for all; their short name. Only once the person has read what the prospector sees of them.
  Future<String> attachCommercial(LoginSession session, String client, String code, CodeSide side);
}

/// Launch offers (K43): those this account may use, and a code to type.
abstract interface class OfferGateway {
  Future<List<OfferView>> offers(LoginSession session, String client);
  Future<OfferView> claimOfferCode(LoginSession session, String client, String code);
}

/// K88 (founder, 22 December 2026): « Mes offres sur mesure », the person's own month and discount, on or off.
abstract interface class MonthlyOfferGateway {
  Future<MonthlyOfferView> monthlyOffer(LoginSession session, String client);
  Future<MonthlyOfferView> agreeToMonthlyOffer(LoginSession session, String client, bool on);
}

/// K45: the account's reminder switches, and the phones that accepted notifications.
abstract interface class NotificationGateway {
  Future<NotificationPreferences> notificationPreferences(LoginSession session, String client);
  /// null leaves a switch as it is.
  Future<NotificationPreferences> changeNotifications(LoginSession session, String client, {bool? push, bool? email});
  Future<void> registerPushDevice(LoginSession session, String client, String token);
  Future<void> forgetPushDevice(LoginSession session, String client, String token);
  /// Founder, 14 December 2026 (« fais un test réel pour que je puisse vérifier »): « M’envoyer une notification
  /// maintenant », one real notification to this phone or browser only, right away. PhotoFailure.notFound when it is no
  /// longer signed up, tooManyAttempts after three in an hour, unavailable when the push service failed.
  Future<void> sendTrialNotification(LoginSession session, String client, String token);
}

/// Founder, 13 December 2026 (notifications that make clients open Ouimoon): what the app tells the server for them.
abstract interface class ActivityGateway {
  /// The website's public Web Push key (public by design).
  Future<String> webPushKey(LoginSession session, String client);
  /// The language of the notification texts: « fr » or « en ».
  Future<void> notificationLanguage(LoginSession session, String client, String language);
  /// An intercity route looked for, as two town codes of Ouimoon's list (never the typed text).
  Future<void> voyageInterest(LoginSession session, String client, String fromCity, String toCity);
  /// An activity notification was opened (its id, as the notification carried it).
  Future<void> notificationOpened(LoginSession session, String client, String id);
}

/// Founder, 4 and 5 December 2026: the driver's switch for the rides around him (on unless he turns it off). Off, the
/// place where he went offline is not kept and nothing calls him while he is offline.
abstract interface class DriverAlertGateway {
  Future<bool> nearbyAlerts(LoginSession session, String client);
  Future<bool> changeNearbyAlerts(LoginSession session, String client, bool on);
}

/// K102 (founder, 26 December 2026: « une notification qui signale à tout les chauffeur qu'une course + lieu(ville) a été
/// commandé »): the driver's switch for it, on unless he turns it off.
abstract interface class OrderAlertGateway {
  Future<bool> orderAlerts(LoginSession session, String client);
  Future<bool> changeOrderAlerts(LoginSession session, String client, bool on);
}

/// K100 (founder, 26 December 2026): the number the team can call this person back on, WhatsApp for preference. The
/// account's own only.
abstract interface class ContactNumberGateway {
  Future<ContactNumber> contactNumber(LoginSession session, String client);
  /// [number] whole, as [normalizeContactNumber] gives it.
  Future<ContactNumber> giveContactNumber(LoginSession session, String client, String number, {required bool whatsapp});
}

/// Founder, 4 and 5 December 2026: a client's intercity request (towns, day, seats) reaches the drivers who make that
/// trip; a voyage that answers it tells the client. Only the caller's own requests.
abstract interface class VoyageRequestGateway {
  Future<VoyageRequestView> requestVoyage(LoginSession session, String client, String key, String fromPlace, String toPlace,
      DateTime day, int seats);
  Future<List<VoyageRequestView>> myVoyageRequests(LoginSession session, String client);
  Future<VoyageRequestView> cancelVoyageRequest(LoginSession session, String client, String requestId);
}

/// Founder, 15 December 2026: a paid seat nobody settled counts as travelled a day after the arrival, and its passenger has
/// 48 hours from then: only the server knows the moment. Null when the payment of this seat cannot be contested.
abstract interface class VoyageDisputeGateway {
  Future<DateTime?> voyageDisputeDeadline(LoginSession session, String client, String reservationId);
}

/// Founder, 15 December 2026: the road time of the voyages (with the driver's breaks), and the arrival in real time for the
/// passengers who paid. The car is moved by its driver alone.
abstract interface class VoyageLiveGateway {
  Future<VoyageRoad> voyageRoad(LoginSession session, String client, String voyageId);
  /// The road between two towns of the list (their codes); null when it is not known now.
  Future<RoadLeg?> townRoad(LoginSession session, String client, String fromCity, String toCity);
  /// The driver: he leaves, where he is, he has arrived, and his voyage read again.
  Future<VoyageLive> departVoyage(LoginSession session, String client, String voyageId);
  Future<VoyageLive> moveVoyage(LoginSession session, String client, String voyageId, RidePoint at);
  Future<VoyageLive> arriveVoyage(LoginSession session, String client, String voyageId);
  Future<VoyageLive> drivenVoyage(LoginSession session, String client, String voyageId);
  /// The passenger, by his own paid reservation.
  Future<VoyageLive> followVoyage(LoginSession session, String client, String reservationId);
}

/// Founder, 22 December 2026 (« l'heure d'arrivée devrait être calculée par l'app directement »): the places of Ouimoon's list,
/// the times the server calculates from them, the publication with them, and the stopovers said on the road (K78).
abstract interface class VoyageTimesGateway {
  /// Ten places at most; nothing is asked under two characters.
  Future<List<VoyagePlace>> voyagePlaces(LoginSession session, String client, String query);
  Future<List<PlannedStop>> voyageTimes(LoginSession session, String client, DateTime departure, List<StopChoice> stops, int shortBreaks,
      int mealBreaks);
  Future<VoyageView> publishPlannedVoyage(LoginSession session, String client, String key, DateTime departure, List<StopChoice> stops,
      int seats, Map<String, int> prices, int shortBreaks, int mealBreaks);
  /// The driver has reached, then leaves, the stopover [index] (neither the departure nor the arrival).
  Future<VoyageLive> voyageStopArrived(LoginSession session, String client, String voyageId, int index);
  Future<VoyageLive> voyageStopLeft(LoginSession session, String client, String voyageId, int index);
}

/// Founder, 22 December 2026: the arrival both confirm, the driver's money that waits for it, and where the passengers join
/// the car, together at a stop or at home. Each reads and changes his own voyage or his own paid seat only.
abstract interface class VoyageArrivalGateway {
  Future<ReservationView> confirmVoyageArrival(LoginSession session, String client, String reservationId);
  Future<VoyageMoney> voyageMoney(LoginSession session, String client);
  Future<SeatMeeting> seatMeeting(LoginSession session, String client, String reservationId);
  Future<SeatMeeting> askPickup(LoginSession session, String client, String reservationId, String place);
  Future<SeatMeeting> withdrawPickup(LoginSession session, String client, String reservationId);
  Future<DriverMeetings> driverMeetings(LoginSession session, String client, String voyageId);
  Future<DriverMeetings> setMeeting(LoginSession session, String client, String voyageId, int index, String place);
  /// Accepted when [at] says when he passes, refused when it is null.
  Future<DriverMeetings> answerPickup(LoginSession session, String client, String voyageId, String reservationId, DateTime? at);
}

/// Audit of 21 December 2026 (K80): every published voyage can be found, and the passenger who paid knows his car.
abstract interface class VoyageSearchGateway {
  /// The voyages from [from] to [to] (a part of a stop's name, or its town; empty: any) boarded on [day] (null: any).
  Future<VoyageSearchPage> searchVoyages(LoginSession session, String client, {String from = '', String to = '', DateTime? day, String? cursor});
  /// Null when the seat is not (or no longer) a paid one of this account.
  Future<VoyageCar?> voyageCar(LoginSession session, String client, String reservationId);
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

/// K58 (founder, 16 December 2026): the pieces of a driver already approved. They are sent with [DriverDocumentGateway]
/// and [VehiclePhotoGateway]; the server says which may be sent.
abstract interface class DriverPiecesGateway {
  Future<DriverPieces> driverPieces(LoginSession session, String client, String applicationId);
}

/// Founder, 11 December 2026: the approved driver classes the condition of his car on three levels; an examiner checks it
/// on the car's photos. Whose car it is comes from the session alone.
abstract interface class VehicleConditionGateway {
  /// The driver's own state: the validated level, the one waiting, the latest refusal.
  Future<VehicleConditionView> vehicleCondition(LoginSession session, String client);
  /// Declares [level] (1 Correct, 2 Bon, 3 Excellent); the answer is the state afterwards.
  Future<VehicleConditionView> declareVehicleCondition(LoginSession session, String client, int level);
}

/// K81: the address of the signed-in account, confirmed and changed by its owner. The refusals carry the server's own code
/// ([LoginProblem.code]): WRONG_CODE, WRONG_PROOF, PROOF_NEEDED, EMAIL_UNCHANGED, EMAIL_ALREADY_CONFIRMED,
/// EMAIL_ALREADY_USED, TEAM_ACCOUNT, NO_EMAIL.
abstract interface class AccountEmailGateway {
  Future<AccountEmail> accountEmail(LoginSession session, String client);
  /// 202 {codeId}: a code leaves to the account's own address.
  Future<String> requestEmailConfirmation(LoginSession session, String client);
  Future<void> confirmEmail(LoginSession session, String client, String codeId, String code);
  /// 202 {codeId}: with the proof the server asks, one of the two, a code leaves to the new address. The same answer when
  /// that address already has an account: only its owner is told.
  Future<String> requestEmailChange(LoginSession session, String client, String email, {String? password, String? idToken});
  /// 204: the address is changed and confirmed, and every other session has ended.
  Future<void> confirmEmailChange(LoginSession session, String client, String codeId, String code);
}

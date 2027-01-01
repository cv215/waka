import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../core/presentation/language_choice.dart';
import 'driver_access_models.dart';
import 'driver_application_models.dart';
import 'driver_document_models.dart';
import 'driver_pieces_models.dart';
import 'login_client.dart';
import 'login_models.dart';
import 'payment_models.dart';
import 'ride_models.dart';
import 'vehicle_condition_models.dart';
import 'vehicle_photo_models.dart';
import 'voyage_arrival_models.dart';
import 'voyage_live_models.dart';
import 'voyage_models.dart';

/// What is said over every screen while an examiner's account is signed in; [code]: the simulated client's six digits.
class ExaminerNotice {
  const ExaminerNotice([this.code]);
  final String? code;
}

/// Null for everybody else: nothing is shown.
final examinerNotice = ValueNotifier<ExaminerNotice?>(null);

enum _Trip { awaitingPayment, confirmed, driverArrived, boarded, finished, cancelled, absent }

/// Founder, 25 December 2026 (« Compte d'examen isolé »): Ouimoon Chauffeur for the examiner of Google Play, who cannot be
/// a driver approved on real papers nor wait for a real client. The rides, the messages, the money and the voyages below
/// are made up in this phone and forgotten when the app closes. Whatever is not here goes to the server, which refuses an
/// examiner's account everything real (ExaminerWall): this class shows, it protects nothing.
/// What a refused session says; an examiner's account is refused all that its demonstration does not cover, and stays signed in.
String refusedSession([String? otherwise]) => examinerNotice.value == null ? otherwise ?? tr('La session est refusée. Reconnecte-toi.')
    : tr('Compte d’examen : ici, seule la course simulée du chauffeur fonctionne.');

class ExaminerClient extends LoginClient {
  ExaminerClient(super.configuration, {DateTime Function()? now}) : _clock = now ?? DateTime.now;
  final DateTime Function() _clock;
  DateTime get _now => _clock().toUtc();
  final _random = math.Random();

  /// No voice call for Google's examiner: nobody is at the other end, and the server would refuse it.
  @override
  Future<CallNowView> callNow(LoginSession session, String client) async => const CallNowView(false, null);

  // The driver.

  @override
  Future<DriverAccessView> driverAccess(LoginSession session, String client) async =>
      const DriverAccessView('active', 'taxi_no_subscription', 'taxi', [], [], null);

  @override
  Future<DriverApplicationSnapshot?> currentApplication(LoginSession session, String client) async => DriverApplicationSnapshot(
      applicationId: _application, accountId: session.accountId, requestedCategory: 'taxi', version: 1, missing: const [], updatedAt: _now,
      replay: false, state: 'approved', vehicle: const VehicleData(brand: 'Toyota', model: 'Corolla', year: 2018, color: 'Jaune',
          registration: 'LT 000 XX', authorizedTotalCapacity: 5, offeredPassengerSeats: 4));
  final _application = randomLoginId();

  /// Refused in the phone: the server's 403 on a file means « signed out » to the rest of the app.
  @override
  Future<DriverApplicationSnapshot> sendApplication(LoginSession session, String client, ApplicationCommand command) async =>
      throw const ApplicationProblem(ApplicationFailure.rejected);

  @override
  Future<DriverRefusal?> driverRefusal(LoginSession session, String client) async => null;
  @override
  Future<DriverPieces> driverPieces(LoginSession session, String client, String applicationId) async => DriverPieces(applicationId, const []);

  bool _alerts = true;
  @override
  Future<bool> nearbyAlerts(LoginSession session, String client) async => _alerts;
  @override
  Future<bool> changeNearbyAlerts(LoginSession session, String client, bool on) async => _alerts = on;
  bool _orders = true;
  @override
  Future<bool> orderAlerts(LoginSession session, String client) async => _orders;
  @override
  Future<bool> changeOrderAlerts(LoginSession session, String client, bool on) async => _orders = on;

  VehicleConditionView? _condition;
  @override
  Future<VehicleConditionView> vehicleCondition(LoginSession session, String client) async =>
      _condition ??= VehicleConditionView(validatedLevel: 2, validatedAt: _now, declarationsLeft: 3);
  @override
  Future<VehicleConditionView> declareVehicleCondition(LoginSession session, String client, int level) async => _condition =
      VehicleConditionView(validatedLevel: 2, validatedAt: _now, pendingLevel: level, pendingSince: _now, declarationsLeft: 2);

  // One ride at a time, asked for a few seconds after he goes online, near the phone, in any country.

  static const _firstWait = Duration(seconds: 6), _nextWait = Duration(seconds: 20), _answerTime = Duration(seconds: 30),
      _payTime = Duration(seconds: 4), _absence = Duration(minutes: 5);
  /// The driver's part (85 %) of the 300 F of a short ride, as in town today.
  static const _share = 255;

  bool _online = false;
  RidePoint? _position, _destination;
  DateTime? _proposeAt;
  DriverProposalView? _proposal;

  String? _ride;
  _Trip _trip = _Trip.finished;
  late RidePoint _pickup, _dropoff;
  late DateTime _createdAt, _paidAt;
  DateTime? _arrivedAt;
  String _code = '';
  int _badCodes = 0;
  final _driven = <DrivenRideView>[];
  final _messages = <RideMessageView>[];
  final _photos = <String, List<int>>{};

  static const _over = {_Trip.finished, _Trip.cancelled, _Trip.absent};
  bool get _riding => _ride != null && !_over.contains(_trip);

  static RidePoint _away(RidePoint from, double north, double east) => RidePoint((from.latitude + north / 111320).clamp(-89.9, 89.9),
      from.longitude + east / (111320 * math.max(0.02, math.cos(from.latitude * math.pi / 180))));

  @override
  Future<DriverPresenceView> setPresence(LoginSession session, String client, bool online, RidePoint? position,
      {RidePoint? destination}) async {
    if (online && !_online) _proposeAt = _now.add(_firstWait);
    _online = online;
    _position = online ? position ?? _position : _position;
    _destination = online ? destination : null;
    if (!online) _proposal = _proposeAt = null;
    _follow();
    final here = _position;
    final stops = [
      if (online && _riding) ...[
        if (_trip != _Trip.boarded) RideStop('pickup', _ride!, _pickup),
        RideStop('dropoff', _ride!, _dropoff),
      ],
    ];
    return DriverPresenceView(online, online ? _now : null, _destination, here == null || _destination == null ? null : [here, _destination!],
        here == null || stops.isEmpty ? null : [here, for (final s in stops) s.point], stops);
  }

  /// The client pays by himself a few seconds after the driver's yes; his code is then said over the screen.
  void _follow() {
    if (_ride != null && _trip == _Trip.awaitingPayment && !_now.isBefore(_paidAt)) {
      _trip = _Trip.confirmed;
      _code = '${100000 + _random.nextInt(900000)}';
      _badCodes = 0;
      examinerNotice.value = ExaminerNotice(_code);
    }
  }

  void _next() {
    _proposal = null;
    _proposeAt = _online ? _now.add(_nextWait) : null;
  }

  @override
  Future<List<DriverProposalView>> driverProposals(LoginSession session, String client) async {
    _follow();
    final here = _position, waiting = _proposal;
    if (waiting != null && !_now.isBefore(waiting.expiresAt)) _next();
    if (_online && !_riding && here != null && _proposal == null && _proposeAt != null && !_now.isBefore(_proposeAt!)) {
      final pickup = _away(here, 120, 90), dropoff = _away(pickup, 260, 190);
      _proposal = DriverProposalView(randomLoginId(), 'shared', 1, _share, 120, _now.add(_answerTime), pickup, dropoff, route: [pickup, dropoff]);
    }
    return [?_proposal];
  }

  @override
  Future<CityRideView?> answerProposal(LoginSession session, String client, String proposalId, bool accept) async {
    final asked = _proposal;
    if (asked == null || asked.proposalId != proposalId || !_now.isBefore(asked.expiresAt)) {
      _next();
      throw const PhotoProblem(PhotoFailure.notFound);
    }
    if (!accept) {
      _next();
      return null;
    }
    _proposal = _proposeAt = null;
    _ride = randomLoginId();
    _trip = _Trip.awaitingPayment;
    _pickup = asked.pickup;
    _dropoff = asked.dropoff;
    _createdAt = _now;
    _paidAt = _now.add(_payTime);
    _arrivedAt = null;
    _messages.clear();
    _photos.clear();
    return _view();
  }

  static const _states = {_Trip.awaitingPayment: 'awaiting_payment', _Trip.confirmed: 'confirmed', _Trip.driverArrived: 'driver_arrived',
    _Trip.boarded: 'boarded', _Trip.finished: 'finished', _Trip.cancelled: 'cancelled_by_driver', _Trip.absent: 'client_absent'};

  CityRideView _view() {
    _follow();
    return CityRideView(_ride!, 'shared', 1, 0, _states[_trip]!, _trip == _Trip.awaitingPayment ? _createdAt.add(const Duration(minutes: 3)) : null,
        _arrivedAt, null, null, _pickup, _dropoff, driverXaf: _share, viewerRole: 'driver', route: [_pickup, _dropoff],
        clientFirstName: _trip == _Trip.awaitingPayment ? null : 'Aminata', messagesFromOther: _messages.where((m) => !m.mine).length);
  }

  CityRideView _mine(String rideId) => _ride == rideId ? _view() : throw const PhotoProblem(PhotoFailure.notFound);

  @override
  Future<List<CityRideView>> driverRides(LoginSession session, String client) async => [if (_riding) _view()];
  @override
  Future<CityRideView> cityRide(LoginSession session, String client, String rideId) async => _mine(rideId);
  @override
  Future<CityRideView?> activeRide(LoginSession session, String client) async => _riding ? _view() : null;

  @override
  Future<CityRideView> driverRideAction(LoginSession session, String client, String rideId, String action, String? boardingCode) async {
    _mine(rideId);
    switch ((action, _trip)) {
      case ('arrive', _Trip.confirmed):
        _trip = _Trip.driverArrived;
        _arrivedAt = _now;
      case ('board', _Trip.confirmed || _Trip.driverArrived):
        if (_badCodes >= 10) throw const PhotoProblem(PhotoFailure.boardingLocked);
        if (boardingCode != _code) {
          _badCodes++;
          throw const PhotoProblem(PhotoFailure.wrongCode);
        }
        _trip = _Trip.boarded;
      case ('finish', _Trip.boarded):
        _end(_Trip.finished);
        _earnings += _share;
        _lines.insert(0, WalletLine(_now, 'earnings', _share, 'settlement'));
      case ('cancel', _Trip.awaitingPayment || _Trip.confirmed || _Trip.driverArrived):
        _end(_Trip.cancelled);
      case ('client_absent', _Trip.driverArrived):
        if (_now.difference(_arrivedAt!) < _absence) throw const PhotoProblem(PhotoFailure.tooEarly);
        _end(_Trip.absent);
      default:
        throw const PhotoProblem(PhotoFailure.notFound);
    }
    if (_trip != _Trip.driverArrived) examinerNotice.value = const ExaminerNotice();
    return _view();
  }

  void _end(_Trip how) {
    final paid = _trip != _Trip.awaitingPayment;
    _trip = how;
    _driven.insert(0, DrivenRideView(_ride!, 'shared', 1, how == _Trip.finished ? _share : 0, _states[how]!, _createdAt, _now,
        paid ? 'Aminata' : null, paid, false));
    _next();
  }

  @override
  Future<List<NearbyClientView>> nearbyClients(LoginSession session, String client) async => const [];
  @override
  Future<CityRideView> takeNearby(LoginSession session, String client, String searchId) async => throw const PhotoProblem(PhotoFailure.notFound);
  @override
  Future<List<DrivenRideView>> drivenRides(LoginSession session, String client) async => List.unmodifiable(_driven);
  @override
  Future<List<ArrivalQuestionView>> arrivals(LoginSession session, String client) async => const [];
  @override
  Future<void> arrivalPosition(LoginSession session, String client, String rideId, RidePoint here) async {}
  @override
  Future<List<RidePoint>?> driverWay(LoginSession session, String client, String rideId) async => null;

  /// No line kept open: the screens read by themselves every few seconds.
  @override
  Future<ChangesView> changes(LoginSession session, String client, String? since) async => throw const PhotoProblem(PhotoFailure.notFound);

  @override
  Future<CityRideView> proposeMeetingPoint(LoginSession session, String client, String rideId, RidePoint point) async {
    _mine(rideId);
    if (_trip != _Trip.confirmed && _trip != _Trip.driverArrived) throw const PhotoProblem(PhotoFailure.notFound);
    // The simulated client says yes at once.
    _pickup = point;
    return _view();
  }
  @override
  Future<CityRideView> answerMeetingPoint(LoginSession session, String client, String rideId, bool accept, RidePoint point) async => _mine(rideId);

  @override
  Future<List<RideMessageView>> rideMessages(LoginSession session, String client, String rideId) async {
    _mine(rideId);
    return List.unmodifiable(_messages);
  }
  @override
  Future<RideMessageView> sendRideMessage(LoginSession session, String client, String rideId, String key, String text) async =>
      _said(rideId, key, 'text', text);
  @override
  Future<RideMessageView> sendRidePhoto(LoginSession session, String client, String rideId, String key, List<int> bytes, String contentType) async {
    _photos[key] = List.of(bytes);
    return _said(rideId, key, 'photo', null);
  }
  RideMessageView _said(String rideId, String key, String kind, String? text) {
    _mine(rideId);
    final before = _messages.where((m) => m.messageId == key).firstOrNull;
    if (before != null) return before;
    final sent = RideMessageView(key, 'driver', kind, text, _now, true);
    _messages.add(sent);
    if (_messages.length == 1) _messages.add(RideMessageView(randomLoginId(), 'client', 'text', tr('Merci, je t’attends.'), _now, false));
    return sent;
  }
  @override
  Future<List<int>> ridePhoto(LoginSession session, String client, String rideId, String messageId) async =>
      _photos[messageId] ?? (throw const PhotoProblem(PhotoFailure.notFound));

  // On the road. The team is never told of an examiner's « Urgence ».

  final _reports = <RoadReportView>[];
  @override
  Future<List<RoadReportView>> roadReports(LoginSession session, String client, RidePoint near) async =>
      List.unmodifiable(_reports.where((r) => _now.isBefore(r.expiresAt)));
  @override
  Future<RoadReportView> reportRoad(LoginSession session, String client, String kind, RidePoint where) async {
    final report = RoadReportView(randomLoginId(), kind, where, false, 1, _now.add(const Duration(minutes: 30)), true);
    _reports.insert(0, report);
    return report;
  }
  @override
  Future<void> roadReportGone(LoginSession session, String client, String reportId) async => _reports.removeWhere((r) => r.reportId == reportId);

  @override
  Future<EmergencyReceipt> alertEmergency(LoginSession session, String client, String key, String reservationKind, String reservationId,
      {String? called, RidePoint? at}) async => EmergencyReceipt(key, _now, at != null);
  @override
  Future<EmergencyReceipt> locateEmergency(LoginSession session, String client, String alertId, RidePoint at) async =>
      EmergencyReceipt(alertId, _now, true);

  final _incidents = <IncidentView>[];
  @override
  Future<IncidentView> reportIncident(LoginSession session, String client, String key, String reservationId, String category, String text,
      {String reservationKind = 'voyage', bool acknowledged = false, String? object}) async {
    final said = IncidentView(randomLoginId(), reservationId, category, 'open', 1, 'driver',
        [IncidentMessage('report', 'driver', null, null, text, _now)], reservationKind: reservationKind);
    _incidents.insert(0, said);
    return said;
  }
  @override
  Future<List<IncidentView>> myIncidents(LoginSession session, String client) async => List.unmodifiable(_incidents);
  @override
  Future<IncidentView> incidentMessage(LoginSession session, String client, String key, String incidentId, String kind, String text) async {
    final i = _incidents.indexWhere((x) => x.incidentId == incidentId);
    if (i < 0) throw const PhotoProblem(PhotoFailure.notFound);
    final was = _incidents[i];
    return _incidents[i] = IncidentView(was.incidentId, was.reservationId, was.category, was.state, was.version + 1, was.viewerRole,
        [...was.messages, IncidentMessage(kind, 'driver', null, null, text, _now)], reservationKind: was.reservationKind);
  }

  // Money that does not exist: four rides of the days before, then what the examiner does.

  int _credit = 0;
  late int _earnings = _lines.fold(0, (sum, line) => sum + line.amountXaf);
  late final List<WalletLine> _lines = [
    for (final (hours, amount) in const [(20, 765), (23, 986), (44, 850), (47, 1479)])
      WalletLine(_now.subtract(Duration(hours: hours)), 'earnings', amount, 'settlement'),
  ];

  @override
  Future<WalletView> wallet(LoginSession session, String client) async => WalletView(_credit, _earnings, List.unmodifiable(_lines.take(50)));
  @override
  Future<HeldMoneyView> heldMoney(LoginSession session, String client) async => const HeldMoneyView(0, []);
  @override
  Future<VoyageMoney> voyageMoney(LoginSession session, String client) async => const VoyageMoney(0, 0);
  @override
  Future<bool> withdrawalsSoon(LoginSession session, String client) async => false;
  @override
  Future<int> withdrawalMinimum(LoginSession session, String client) async => withdrawMin;
  @override
  Future<WithdrawalFees> withdrawalFees(LoginSession session, String client) async => withdrawalPrice;

  final _withdrawals = <String, (DateTime, WithdrawalView)>{};
  @override
  Future<WithdrawalView> withdraw(LoginSession session, String client, String key, String pocket, int totalXaf, String method,
      String phone, {int? feeXaf}) async {
    final before = _withdrawals[key];
    if (before != null) return before.$2;
    if (totalXaf < withdrawMin || totalXaf > withdrawMax) throw const PhotoProblem(PhotoFailure.invalid);
    if (totalXaf > (pocket == 'credit' ? _credit : _earnings)) throw const PhotoProblem(PhotoFailure.insufficientCredit);
    pocket == 'credit' ? _credit -= totalXaf : _earnings -= totalXaf;
    _lines.insert(0, WalletLine(_now, pocket, -totalXaf, 'withdrawal'));
    final received = withdrawalReceived(pocket, method, totalXaf);
    final sent = WithdrawalView(key, pocket, method, received, totalXaf - received, 'pending');
    _withdrawals[key] = (_now, sent);
    return sent;
  }
  @override
  Future<WithdrawalView> withdrawal(LoginSession session, String client, String withdrawalId) async {
    final (at, w) = _withdrawals[withdrawalId] ?? (throw const PhotoProblem(PhotoFailure.notFound));
    return _now.difference(at) < const Duration(seconds: 3) ? w
        : WithdrawalView(w.withdrawalId, w.pocket, w.method, w.amountXaf, w.feeXaf, 'succeeded');
  }

  final _payments = <String, PaymentView>{};
  @override
  Future<PaymentView> pay(LoginSession session, String client, String key, String purpose, String? targetId, String method, String? phone,
      int? amountXaf, {String? replaces}) async {
    final before = _payments[key];
    if (before != null) return before;
    if (purpose != 'topup' || amountXaf == null || amountXaf < topupMin || amountXaf > topupMax) {
      throw const PhotoProblem(PhotoFailure.notPayable);
    }
    _credit += amountXaf;
    _lines.insert(0, WalletLine(_now, 'credit', amountXaf, 'deposit'));
    return _payments[key] = PaymentView(key, purpose, null, method, amountXaf, 'succeeded', true);
  }
  @override
  Future<PaymentView> payment(LoginSession session, String client, String paymentId) async =>
      _payments[paymentId] ?? (throw const PhotoProblem(PhotoFailure.notFound));
  @override
  Future<SubscriptionPeriodView> buySubscription(LoginSession session, String client, String key) async =>
      throw const PhotoProblem(PhotoFailure.notOnSale);

  // Voyages between towns: published here only, so no passenger ever finds them.

  final _voyages = <VoyageView>[];
  final _roads = <String, (DateTime departed, DateTime? ended, RidePoint? at)>{};
  final _meetings = <String, Map<int, String>>{};

  VoyageView _voyage(String id) => _voyages.where((v) => v.voyageId == id).firstOrNull ?? (throw const PhotoProblem(PhotoFailure.notFound));

  @override
  Future<int> driverVoyageSeats(LoginSession session, String client) async => 4;
  @override
  Future<List<VoyageView>> myVoyages(LoginSession session, String client) async => List.unmodifiable(_voyages);
  @override
  Future<VoyageView> publishPlannedVoyage(LoginSession session, String client, String key, DateTime departure, List<StopChoice> stops, int seats,
      Map<String, int> prices, int shortBreaks, int mealBreaks) async {
    final planned = await voyageTimes(session, client, departure, stops, shortBreaks, mealBreaks);
    return publishDemonstration([for (final s in planned) VoyageStop(s.place, s.leavesAt)], seats, prices,
        times: [for (final s in planned) VoyageStopTime(s.arrivesAt, s.waitMinutes)]);
  }

  @visibleForTesting
  Future<VoyageView> publishDemonstration(List<VoyageStop> stops, int seats, Map<String, int> prices, {List<VoyageStopTime>? times}) async {
    final free = {for (var i = 0; i < stops.length - 1; i++) for (var j = i + 1; j < stops.length; j++) '$i-$j': seats};
    final made = VoyageView(randomLoginId(), 'taxi', seats, 'published', stops, prices, free, times: times);
    _voyages.insert(0, made);
    return made;
  }

  @override
  Future<VoyageView> cancelVoyage(LoginSession session, String client, String voyageId, String reasonCode) async {
    final v = _voyage(voyageId), i = _voyages.indexOf(v);
    return _voyages[i] = VoyageView(v.voyageId, v.category, v.seats, 'cancelled', v.stops, v.prices, v.availableSeats, times: v.times);
  }
  @override
  Future<List<PassengerView>> voyagePassengers(LoginSession session, String client, String voyageId) async => const [];
  @override
  Future<PassengerView> boardPassenger(LoginSession session, String client, String voyageId, String code) async =>
      throw const PhotoProblem(PhotoFailure.wrongCode);
  @override
  Future<DriverMeetings> driverMeetings(LoginSession session, String client, String voyageId) async =>
      DriverMeetings(Map.of(_meetings[voyageId] ?? const {}), const []);
  @override
  Future<DriverMeetings> setMeeting(LoginSession session, String client, String voyageId, int index, String place) async {
    (_meetings[_voyage(voyageId).voyageId] ??= {})[index] = place;
    return driverMeetings(session, client, voyageId);
  }

  VoyageLive _live(String voyageId) {
    final v = _voyage(voyageId), road = _roads[voyageId];
    return VoyageLive(voyageId: voyageId, fromIndex: 0, toIndex: v.stops.length - 1, stops: v.stops, serverTime: _now, departedAt: road?.$1,
        endedAt: road?.$2, reachedIndex: road == null ? null : road.$2 == null ? 0 : v.stops.length - 1, position: road?.$3,
        positionAt: road?.$3 == null ? null : _now);
  }
  @override
  Future<VoyageRoad> voyageRoad(LoginSession session, String client, String voyageId) async => throw const PhotoProblem(PhotoFailure.notFound);
  @override
  Future<VoyageLive> drivenVoyage(LoginSession session, String client, String voyageId) async => _live(voyageId);
  @override
  Future<VoyageLive> departVoyage(LoginSession session, String client, String voyageId) async {
    _roads[_voyage(voyageId).voyageId] ??= (_now, null, null);
    return _live(voyageId);
  }
  @override
  Future<VoyageLive> moveVoyage(LoginSession session, String client, String voyageId, RidePoint at) async {
    final road = _roads[voyageId];
    if (road != null && road.$2 == null) _roads[voyageId] = (road.$1, null, at);
    return _live(voyageId);
  }
  @override
  Future<VoyageLive> arriveVoyage(LoginSession session, String client, String voyageId) async {
    final road = _roads[voyageId] ?? (throw const PhotoProblem(PhotoFailure.notFound));
    _roads[voyageId] = (road.$1, road.$2 ?? _now, null);
    return _live(voyageId);
  }
  @override
  Future<VoyageLive> voyageStopArrived(LoginSession session, String client, String voyageId, int index) async => _live(voyageId);
  @override
  Future<VoyageLive> voyageStopLeft(LoginSession session, String client, String voyageId, int index) async => _live(voyageId);
}

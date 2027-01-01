/// The Activité tab of [HomeShell]: the ride in progress, the trips to come, then past rides and trips.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/app_variant.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/outcome_line.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/data/voyage_models.dart';
import '../../incidents/presentation/incident_forms.dart';
import '../../returns/application/object_returns.dart';
import '../../returns/presentation/return_bar.dart';
import '../../rides/application/after_rides.dart';
import '../../rides/data/recent_places.dart';
import '../../rides/presentation/after_ride_bar.dart';
import '../../rides/presentation/city_ride_page.dart';
import 'activity_detail_page.dart';

String _outcome(String state, int? refund) => switch (state) {
  'finished' || 'boarded' => tr('Terminée'),
  'cancelled_by_client' => tr('Annulée'),
  'cancelled_by_driver' => tr('Annulée par le chauffeur'),
  'client_absent' || 'no_show' => tr('Absent au départ'),
  'expired' => tr('Non payée'),
  _ => state,
} + (refund != null && refund > 0 ? tr(' · remboursé {refund} F', {'refund': refund})
    // No refund at all on a cancelled ride or trip: it was never paid (server, K104 review).
    : refund == null && state.startsWith('cancelled') ? tr(' · rien payé') : '');

/// How it ended, by a sign: a cancelled ride looked like a finished one in the list.
Outcome _sign(String state) => switch (state) {
  'finished' || 'boarded' || 'confirmed' => Outcome.good,
  'expired' => Outcome.told,
  _ => Outcome.bad,
};

/// The assistance gave the client back all of it: nothing is left to the driver.
bool _shareGone(DrivenRideView r) => r.state == 'finished' && !r.shareHeld && r.driverXaf == 0;

String _drivenOutcome(DrivenRideView r) => switch (r.state) {
  'finished' => r.shareHeld ? tr('Terminée, part en attente') : _shareGone(r) ? tr('Part reprise') : tr('Terminée'),
  'cancelled_by_client' => tr('Annulée par le client'),
  'client_absent' => tr('Client absent'),
  _ => tr('Annulée'),
};

/// Activité: the ride in progress at the top (a touch opens it on the map), the trips to come (a touch opens them in
/// Voyages, with their code and their payment), then the past rides and trips. In the driver app, the rides he drove
/// (founder, 22 December 2026: this list stayed empty for him, while the help sends him here to report a client).
class ActivityTab extends StatefulWidget {
  const ActivityTab({super.key, required this.login, required this.openRide, this.openBookings, this.visit = 0});
  final LoginFlow login;
  final VoidCallback openRide;
  /// Shows « Mes réservations » of the Voyages tab.
  final VoidCallback? openBookings;
  /// A new value reads the server again, keeping what is shown until the answer arrives.
  final int visit;
  @override
  State<ActivityTab> createState() => _ActivityTabState();
}

class _ActivityTabState extends State<ActivityTab> {
  CityRideView? _current;
  List<PastRideView> _rides = const [];
  List<DrivenRideView> _driven = const [];
  List<ReservationView> _trips = const [];
  List<RecentPlace> _places = const [];
  bool _loading = true;
  String? _problem;

  @override
  void initState() {
    super.initState();
    // The names of recent places only decorate the list: never wait for them.
    loadRecentPlaces().then((places) { if (mounted) setState(() => _places = places); });
    _after.addListener(_afterChanged);
    _returns.addListener(_afterChanged);
    _load();
  }

  @override
  void dispose() {
    _after.removeListener(_afterChanged);
    _returns.removeListener(_afterChanged);
    super.dispose();
  }

  /// Founder, 30 December 2026: something left in the car, up to 30 minutes after the ride.
  late final _after = AfterRides.of(widget.login);
  /// K116: the driver comes back with it.
  late final _returns = ObjectReturns.of(widget.login);
  void _afterChanged() { if (mounted) setState(() {}); }

  @override
  void didUpdateWidget(ActivityTab old) {
    super.didUpdateWidget(old);
    if (old.visit != widget.visit) _load();
  }

  bool _read = false;

  /// The follow-ups only sign the lines of the list: never waited for, and an older reading stays when one fails.
  late final _incidents = IncidentSender(widget.login);
  List<IncidentView> _followUps = const [];
  Set<String> _answersRead = const {};
  Future<void> _readFollowUps() async {
    if (!_incidents.available) return;
    try {
      final all = await _incidents.mine(), read = await loadAnswersRead();
      if (mounted) setState(() { _followUps = all; _answersRead = read; });
    } on PhotoProblem { /* read again with the list */ }
  }

  /// Something left in the car has its own card once its return is asked for: never a second place to answer.
  bool _answeredOnItsCard(IncidentView i) => i.category == 'lost_item' && i.messages.every((m) => m.kind != 'decision') && _returns.all.any((r) => r.incidentId == i.incidentId);

  /// How the trip went, and what waits for this person about it.
  Widget _line(String kind, String reservationId, String text, Outcome outcome) {
    final sign = followUpSign([for (final i in _followUps)
      if (i.reservationId == reservationId && (i.reservationKind == null || i.reservationKind == kind) && !_answeredOnItsCard(i)) i], DateTime.now(), read: _answersRead);
    final line = OutcomeLine(text, outcome);
    if (sign == null) return line;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [line, const SizedBox(height: 2),
      OutcomeLine(sign, Outcome.toRead, style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700))]);
  }

  Future<void> _load() async {
    final session = widget.login.session, client = widget.login.clientInstance, gateway = widget.login.gateway;
    setState(() { _loading = true; _problem = null; });
    unawaited(_after.read());
    unawaited(_returns.read());
    unawaited(_readFollowUps());
    try {
      if (session == null || client == null || !widget.login.confirmedNow) throw const PhotoProblem(PhotoFailure.invalid);
      // The lists at once: one wait on a slow network instead of several in a row. Each app reads its own side only.
      final ridesGateway = appVariant.rides && gateway is RideGateway ? gateway as RideGateway : null;
      final currentRead = ridesGateway?.activeRide(session, client) ?? Future<CityRideView?>.value(),
          ridesRead = ridesGateway?.pastRides(session, client) ?? Future.value(const <PastRideView>[]),
          drivenRead = appVariant.drives && gateway is DrivenRidesGateway ? (gateway as DrivenRidesGateway).drivenRides(session, client)
              : Future.value(const <DrivenRideView>[]),
          tripsRead = appVariant.rides && gateway is VoyageGateway ? (gateway as VoyageGateway).myVoyageReservations(session, client)
              : Future.value(const <ReservationView>[]);
      await Future.wait<Object?>([currentRead, ridesRead, drivenRead, tripsRead]);
      var current = await currentRead;
      if (current?.viewerRole != 'client') current = null;
      final rides = await ridesRead, driven = await drivenRead, trips = await tripsRead;
      if (mounted) setState(() { _current = current; _rides = rides; _driven = driven; _trips = trips; _read = true; });
    } on PhotoProblem {
      if (mounted) setState(() => _problem = tr('L’activité n’a pas pu être lue. Tire vers le bas pour réessayer.'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _detail(ActivityItem item) async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => ActivityDetailPage(login: widget.login, item: item)));
    if (mounted) await _readFollowUps();
  }

  /// The 30 minutes after a ride. Once the object has its own card ([returning]), this one is only a way to write: another
  /// sign and other words, so that the two never look alike.
  Widget _contact(ThemeData theme, AfterRideView r, {required bool returning}) {
    final call = afterRideCall(_after, r), write = tr('Écris à {who} jusqu’à {time}', {'who': afterRideWho(r), 'time': clockTime(r.openUntil.toLocal())});
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OuimoonRadius.medium), side: BorderSide(color: theme.colorScheme.outlineVariant)),
      child: ListTile(
        key: ValueKey('apres-${r.reservationId}'),
        leading: Icon(returning ? Icons.chat_bubble_outline : lostItemIcon),
        title: Text(returning ? write : r.isClient ? tr('Objet oublié ?') : tr('Objet trouvé ?')),
        subtitle: returning && call == null ? null : Text(call ?? write),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => openAfterRide(context, widget.login, r),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = _current;
    // Founder, 22 December 2026: a trip to come or to pay is not « Avant ». The next one first.
    final now = DateTime.now();
    final ahead = [for (final t in _trips) if (t.ahead(now)) t]..sort((a, b) => a.boardingAt.compareTo(b.boardingAt));
    // On board until the arrival is confirmed: his answer pays the driver, so it is never under « Avant ».
    bool onBoard(ReservationView t) => t.arrival != null && t.arrival!.state != 'paid';
    String arrivalLabel(ReservationView t) => tr(t.arrival!.confirmable ? 'Arrivée à confirmer' : 'En route');
    final aboard = [for (final t in _trips) if (onBoard(t)) t];
    // Rides and trips together, newest first; a touch opens the detail (report a problem, contest the payment).
    final past = <(DateTime, Widget)>[
      for (final r in _rides)
        (r.createdAt, () {
          final title = nameNear(_places, r.dropoff) ?? tr('Course en ville'), outcome = _outcome(r.state, r.refundXaf);
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.local_taxi_outlined),
            title: Text(title),
            subtitle: _line('ride', r.reservationId, tr('{v1} · {priceXaf} F · {outcome}', {'v1': activityMoment(r.createdAt), 'priceXaf': r.priceXaf, 'outcome': outcome}), _sign(r.state)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _detail(ActivityItem.ride(r, title, outcome)),
          );
        }()),
      for (final r in _driven)
        (r.createdAt, () {
          final who = r.nameAt(now);
          final title = who == null ? tr('Course en ville') : tr('Course avec {who}', {'who': who}), outcome = _drivenOutcome(r);
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.local_taxi_outlined),
            title: Text(title),
            subtitle: _line('ride', r.reservationId, r.state == 'finished' && !_shareGone(r) ? tr('{day} · ta part {driverXaf} F · {outcome}', {'day': activityMoment(r.createdAt), 'driverXaf': r.driverXaf, 'outcome': outcome})
                : tr('{day} · aucun gain · {outcome}', {'day': activityMoment(r.createdAt), 'outcome': outcome}), r.state == 'finished' && r.shareHeld ? Outcome.waiting : _shareGone(r) ? Outcome.bad : _sign(r.state)),
            trailing: const Icon(Icons.chevron_right),
            // Without the name: that page may stay open long after the contact is over.
            onTap: () => _detail(ActivityItem.driven(r, tr('Course en ville'), outcome)),
          );
        }()),
      for (final t in _trips)
        if (!t.ahead(now) && !onBoard(t)) (t.boardingAt, () {
          final outcome = t.state == 'confirmed' ? tr('Payé')
              : _outcome(t.state, t.refundXaf);
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.route_outlined),
            title: Text(voyageTitle(t)),
            subtitle: _line('voyage', t.reservationId, tr('{v1} · {totalXaf} F · {outcome}', {'v1': activityMoment(t.boardingAt), 'totalXaf': t.totalXaf, 'outcome': outcome}), _sign(t.state)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _detail(ActivityItem.voyage(t, outcome)),
          );
        }()),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    // The server gives the last twenty or thirty rides, and something lost is reported for thirty days: what waits for an answer
    // about a trip that has no line below stays on top.
    final listed = {for (final r in _rides) r.reservationId, for (final r in _driven) r.reservationId,
      for (final t in _trips) if (!t.ahead(now) && !onBoard(t)) t.reservationId};
    final alone = [for (final i in _followUps) if (_read && !listed.contains(i.reservationId))
      if (!_answeredOnItsCard(i)) if (followUpSign([i], now, read: _answersRead) case final sign?) (i, sign)];
    final back = [for (final r in _returns.all) if (returnHere(r) && !r.over) r];
    return Scaffold(
      appBar: AppBar(title: Text(tr('Activité')), bottom: PreferredSize(preferredSize: const Size.fromHeight(2),
          child: _loading && _read ? const LinearProgressIndicator(minHeight: 2) : const SizedBox(height: 2))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
          if (current != null)
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OuimoonRadius.medium), side: BorderSide(color: theme.colorScheme.primary, width: 2)),
              child: ListTile(
                title: Text(tr('En cours'), style: theme.textTheme.bodySmall),
                subtitle: Text('${nameNear(_places, current.dropoff) ?? tr('Course en ville')} · ${rideStateLabel(current.state)}',
                    style: theme.textTheme.titleMedium),
                trailing: const Icon(Icons.chevron_right),
                onTap: widget.openRide,
              ),
            ),
          for (final t in aboard)
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OuimoonRadius.medium), side: BorderSide(color: theme.colorScheme.primary, width: 2)),
              child: ListTile(
                title: Text(tr('En cours'), style: theme.textTheme.bodySmall),
                subtitle: Text('${voyageTitle(t)} · ${arrivalLabel(t)}', style: theme.textTheme.titleMedium),
                trailing: const Icon(Icons.chevron_right),
                onTap: widget.openBookings ?? () => _detail(ActivityItem.voyage(t, arrivalLabel(t))),
              ),
            ),
          for (final r in back) ReturnCard(login: widget.login, view: r),
          for (final r in _after.open)
            if (r.isClient ? appVariant.rides : appVariant.drives) _contact(theme, r, returning: back.any((b) => b.reservationId == r.reservationId)),
          for (final (i, sign) in alone)
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OuimoonRadius.medium), side: BorderSide(color: theme.colorScheme.outlineVariant)),
              child: ListTile(
                key: ValueKey('suivi-${i.incidentId}'),
                leading: Icon(Icons.mark_chat_unread_outlined, color: theme.colorScheme.primary),
                title: Text(sign),
                subtitle: Text(reportedOn(i.messages.first.at)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _detail(ActivityItem.followUp(i)),
              ),
            ),
          if (ahead.isNotEmpty) ...[
            Padding(padding: const EdgeInsets.only(top: 16, bottom: 4), child: Text(tr('À venir'), style: theme.textTheme.titleSmall)),
            for (final t in ahead)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.route_outlined),
                title: Text(voyageTitle(t)),
                subtitle: Text(tr('{when} · {totalXaf} F · {outcome}', {'when': activityMoment(t.boardingAt), 'totalXaf': t.totalXaf,
                    'outcome': t.state == 'confirmed' ? tr('Payé') : tr('À payer')})),
                trailing: const Icon(Icons.chevron_right),
                onTap: widget.openBookings ?? () => _detail(ActivityItem.voyage(t, t.state == 'confirmed' ? tr('Payé') : tr('À payer'))),
              ),
          ],
          if (past.isNotEmpty) ...[
            Padding(padding: const EdgeInsets.only(top: 16, bottom: 4), child: Text(tr('Historique'), style: theme.textTheme.titleSmall)),
            for (final (_, tile) in past) tile,
          ],
          if (!_loading && back.isEmpty && _after.open.isEmpty && alone.isEmpty && current == null && aboard.isEmpty && ahead.isEmpty && past.isEmpty && _problem == null)
            Padding(padding: EdgeInsets.only(top: 48), child: Center(child: Text(
                appVariant.rides ? tr('Tes courses et tes voyages apparaîtront ici.') : tr('Les courses que tu as conduites apparaîtront ici. Tes voyages sont dans l’onglet Voyages.'),
                textAlign: TextAlign.center))),
          // The first reading shows the shape of the list; a later one keeps the list and only a thin line moves.
          if (_loading && !_read) const LoadingRows(),
          if (_problem != null) Padding(padding: const EdgeInsets.only(top: 24), child: Text(_problem!)),
        ]),
      ),
    );
  }
}

/// Three grey rows the size of the real ones, shown while a list is read for the first time, instead of an empty
/// screen or a spinning wheel.
class LoadingRows extends StatelessWidget {
  const LoadingRows({super.key, this.count = 3});
  final int count;

  @override
  Widget build(BuildContext context) {
    final shade = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.07);
    Widget bar(double width, double height) =>
        Container(width: width, height: height, decoration: BoxDecoration(color: shade, borderRadius: BorderRadius.circular(6)));
    return Semantics(label: tr('Chargement'), child: ExcludeSemantics(child: Column(children: [
      for (var i = 0; i < count; i++)
        Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Row(children: [
          bar(24, 24),
          const SizedBox(width: 16),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FractionallySizedBox(widthFactor: i.isEven ? 0.55 : 0.4, child: bar(double.infinity, 14)),
            const SizedBox(height: 8),
            FractionallySizedBox(widthFactor: 0.75, child: bar(double.infinity, 12)),
          ])),
        ])),
    ])));
  }
}

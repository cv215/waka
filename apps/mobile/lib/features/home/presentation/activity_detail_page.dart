import 'dart:async';

import 'package:flutter/material.dart';

import '../../identity/application/login_flow.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/data/voyage_models.dart';
import '../../incidents/presentation/incident_forms.dart';
import '../../returns/application/object_returns.dart';
import '../../returns/presentation/return_bar.dart';
import '../../rides/application/after_rides.dart';
import '../../rides/presentation/after_ride_bar.dart';
import '../../rides/presentation/arrival_question.dart';
import '../../../core/presentation/language_choice.dart';

/// « 5 déc. 2026 à 14:32 », on the phone's clock.
String activityMoment(DateTime at) {
  return momentText(at);
}

String reportedOn(DateTime at) => tr('Signalé le {moment}', {'moment': activityMoment(at)});

/// « Yaoundé – Douala », or « Voyage entre villes » when the server did not name the places.
String voyageTitle(ReservationView t) =>
    t.fromPlace == null || t.toPlace == null ? tr('Voyage entre villes') : '${t.fromPlace} – ${t.toPlace}';

/// One past ride or trip of Activité, as its detail shows it.
class ActivityItem {
  const ActivityItem({required this.kind, required this.reservationId, required this.title, required this.at,
      this.priceXaf, this.outcome = '', this.disputeUntil, this.reportFrom, this.driven = false, this.travelled = true, this.note});

  /// A city ride of the client. Its payment is contested until the deadline the server froze at its end (founder,
  /// 6 December 2026: 1 to 4 hours). A server that does not send that deadline yet keeps the old rule, 48 hours after the
  /// end, or after the creation time (earlier) when it does not send the end either: the app never offers a dispute the
  /// server would find too late.
  factory ActivityItem.ride(PastRideView r, String title, String outcome) {
    final end = r.endedAt ?? r.createdAt;
    final until = r.state != 'finished' ? null : r.disputeUntilSent ? r.disputeUntil : end.add(disputeWindow);
    return ActivityItem(kind: 'ride', reservationId: r.reservationId, title: title, at: r.createdAt, priceXaf: r.priceXaf,
        outcome: outcome, disputeUntil: until, reportFrom: r.paid ? end : null, travelled: const {'boarded', 'finished'}.contains(r.state));
  }

  /// A city ride of the driver (contract K84): his share, never the client's price, and no payment to contest.
  factory ActivityItem.driven(DrivenRideView r, String title, String outcome) => ActivityItem(kind: 'ride', reservationId: r.reservationId,
      title: title, at: r.createdAt, priceXaf: r.driverXaf, outcome: outcome, reportFrom: r.paid ? r.endedAt ?? r.createdAt : null, driven: true,
      travelled: const {'boarded', 'finished'}.contains(r.state),
      note: r.shareHeld ? tr('Ta part attend la réponse de ton client, ou celle de l’assistance. Elle arrive ensuite dans « Mon argent ».') : null);

  /// A voyage seat: its payment is contested once boarded, within 48 hours of the boarding time; and once its passenger was
  /// declared absent (audit of 21 December 2026), for 48 hours too: the server says from when.
  factory ActivityItem.voyage(ReservationView t, String outcome) => ActivityItem(kind: 'voyage', reservationId: t.reservationId,
      title: voyageTitle(t), at: t.boardingAt, priceXaf: t.totalXaf, outcome: outcome,
      disputeUntil: {'boarded', 'no_show'}.contains(t.state) ? t.boardingAt.add(disputeWindow) : null,
      reportFrom: t.paid ? t.boardingAt : null, travelled: t.state != 'no_show' && !t.state.startsWith('cancelled'));

  /// A trip that left the list: all that is known is its report (31 December 2026).
  factory ActivityItem.followUp(IncidentView i) => ActivityItem(kind: i.reservationKind ?? 'voyage', reservationId: i.reservationId,
      title: incidentCategories[i.category]!, at: i.messages.first.at, driven: i.viewerRole == 'driver');

  /// 'ride' or 'voyage'.
  final String kind, reservationId, title, outcome;
  final DateTime at;
  /// What the client pays, or the driver's share when [driven]; null when only the report is known.
  final int? priceXaf;
  final bool driven;
  /// Nobody on board: nothing can have been left in the car.
  final bool travelled;
  /// One more sentence under the amounts, or null.
  final String? note;
  /// The last moment to contest the payment; null when it cannot be contested (not finished, not boarded).
  final DateTime? disputeUntil;
  /// When the 30 days of a report start; null when nothing was paid.
  final DateTime? reportFrom;

  bool canReport(DateTime now) => reportFrom != null && now.isBefore(reportFrom!.add(reportWindow));
}

/// Contract E5 (founder, 5 December 2026): a ride or a trip of Activité, with « Signaler un problème » and, for a
/// finished ride before its deadline (or a voyage seat within 48 hours of boarding), « Contester le paiement ». Its
/// incidents follow underneath.
class ActivityDetailPage extends StatefulWidget {
  const ActivityDetailPage({super.key, required this.login, required this.item});
  final LoginFlow login;
  final ActivityItem item;
  @override
  State<ActivityDetailPage> createState() => _ActivityDetailPageState();
}

class _ActivityDetailPageState extends State<ActivityDetailPage> {
  late final _incidents = IncidentSender(widget.login);
  /// This trip's incidents; null until read.
  List<IncidentView>? _followUp;
  /// Until when the payment is contested: the item's own moment, then the server's for a voyage seat (one counted as
  /// travelled a day after the arrival has its 48 hours from then, not from the planned boarding time).
  late DateTime? _until = widget.item.disputeUntil;
  String? _message;
  bool _busy = false;

  /// While a report is still followed, its answer appears on the open page without leaving it (simulated ride, 11 December
  /// 2026: the service client's answer only showed after going back and opening the trip again).
  Timer? _watch;
  bool _deadlineRead = false;

  @override
  void initState() {
    super.initState();
    _after.addListener(_afterChanged);
    _returns.addListener(_afterChanged);
    unawaited(_returns.read());
    if (widget.item.kind == 'ride') unawaited(_after.read());
    _loadFollowUp();
    _loadDeadline();
    _loadArrival();
    _watch = Timer.periodic(const Duration(seconds: 30), (_) {
      final open = _followUp?.any((i) => !i.decisionFinal) ?? false;
      if (open && !_busy && mounted) _loadFollowUp();
      if (!_deadlineRead && mounted) _loadDeadline();
    });
  }

  @override
  void dispose() {
    _watch?.cancel();
    _after.removeListener(_afterChanged);
    _returns.removeListener(_afterChanged);
    super.dispose();
  }

  /// Founder, 30 December 2026: something left in the car. 30 minutes to reach the other person, then the assistance.
  late final _after = AfterRides.of(widget.login);
  late final _returns = ObjectReturns.of(widget.login);
  void _afterChanged() { if (mounted) setState(() {}); }

  Future<void> _lost() async {
    final item = widget.item, open = _after.ride(item.reservationId);
    if (open != null) return openAfterRide(context, widget.login, open);
    final sent = await reportLostItem(context, widget.login, item.kind, item.reservationId, driver: item.driven);
    if (sent == null || !mounted) return;
    setState(() => _message = sent);
    await _loadFollowUp();
  }

  Future<void> _loadFollowUp() async {
    if (!_incidents.available) return;
    final item = widget.item;
    try {
      final all = await _incidents.mine();
      if (mounted) {
        setState(() => _followUp = [
          for (final i in all)
            if (i.reservationId == item.reservationId && (i.reservationKind == null || i.reservationKind == item.kind)) i,
        ]);
        await markAnswersRead(_followUp!);
      }
    } on PhotoProblem {
      // The follow-up only completes the page; Voyages > Incidents keeps every incident.
    }
  }

  /// « Es-tu bien arrivé ? » still waits for an answer about this ride (founder, 16 December 2026): the question closed
  /// without answering is found again here.
  bool _asked = false;

  Future<void> _loadArrival() async {
    if (widget.item.kind != 'ride' || widget.item.disputeUntil == null) return;
    final waiting = await readArrivals(widget.login);
    if (mounted && waiting != null) {
      setState(() => _asked = waiting.any((a) => arrivalAsked(a) && a.reservationId == widget.item.reservationId));
    }
  }

  Future<void> _answerArrival() async {
    await askArrival(context, widget.login, rideId: widget.item.reservationId, touched: true);
    if (!mounted) return;
    await Future.wait([_loadArrival(), _loadFollowUp()]);
  }

  Future<void> _loadDeadline() async {
    final item = widget.item;
    if (item.kind != 'voyage' || item.disputeUntil == null || !_incidents.available) return;
    try {
      final until = await _incidents.voyageDeadline(item.reservationId);
      _deadlineRead = true;
      if (until != null && mounted) setState(() => _until = until);
    } on PhotoProblem catch (problem) {
      // An older server, or no network: the rule of before, 48 hours after the boarding time. Without network, asked again
      // by [_watch]: a seat counted a day after the arrival would otherwise show no « Contester le paiement ».
      _deadlineRead = problem.failure == PhotoFailure.notFound;
    }
  }

  Future<void> _report() async {
    final item = widget.item;
    final sent = await showQuickReport(context, categories: item.kind == 'ride' ? rideReportCategories : voyageReportCategories,
        driver: item.driven, send: (category, text, object) => _incidents.report(item.kind, item.reservationId, category, text, object: object));
    if (sent == null || !mounted) return;
    setState(() => _message = reportSentText(sent.$1, sent.$2));
    // K116: something forgotten is looked for at once, and followed on this page.
    if (sent.$2 == 'lost_item') unawaited(_returns.read());
    await _loadFollowUp();
  }

  Future<void> _dispute() async {
    final item = widget.item;
    final view = await Navigator.of(context).push<IncidentView>(MaterialPageRoute(builder: (_) => PaymentDisputePage(
        summary: tr('{title} · {v1} · {priceXaf} F', {'title': item.title, 'v1': activityMoment(item.at), 'priceXaf': item.priceXaf}),
        rideUntil: item.kind == 'ride' ? item.disputeUntil : null,
        send: (description) => _incidents.report(item.kind, item.reservationId, 'payment', description, acknowledged: true))));
    if (!mounted) return;
    if (view == null) {
      // Refused meanwhile (the payment may have been closed by a final decision): the follow-up read again says so.
      await _loadFollowUp();
      return;
    }
    setState(() => _message = disputeSentText(view));
    await _loadFollowUp();
  }

  Future<void> _answer(IncidentView incident, String kind) async {
    final text = await showDialog<String>(context: context, builder: (_) => IncidentTextDialog(
        title: kind == 'contest' ? tr('Contester la décision') : tr('Répondre')));
    if (text == null || !mounted) return;
    setState(() { _busy = true; _message = null; });
    try {
      await _incidents.answer(incident.incidentId, kind, text);
      if (mounted) setState(() => _message = kind == 'contest' ? tr('Contestation envoyée : l’examen est rouvert.') : tr('Réponse envoyée.'));
      await _loadFollowUp();
    } on PhotoProblem catch (problem) {
      if (problem.code == 'DECISION_FINAL') {
        // Review 8, M-1: closed since the page was read. Read again, the card shows it; the words say which closing.
        await _loadFollowUp();
        final fresh = _followUp?.where((i) => i.incidentId == incident.incidentId).firstOrNull;
        if (mounted) setState(() => _message = fresh != null && fresh.decisionFinal ? incidentFinalText(fresh) : incidentFinalAnyText);
        return;
      }
      if (mounted) setState(() => _message = incidentRefusalText(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _row(String label, String value) {
    final theme = Theme.of(context);
    return Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      const SizedBox(width: 12),
      Expanded(child: Text(value, textAlign: TextAlign.end, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600))),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final item = widget.item, now = DateTime.now(), until = _until;
    final canDispute = until != null && now.isBefore(until);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final followUp = _followUp ?? const <IncidentView>[];
    // Founder, 6 December 2026 (« Plus d’argent, le reste oui »): a payment dispute of this trip closed by a final decision.
    final back = _returns.ofTrip(item.kind, item.reservationId);
    final paymentClosed = followUp.any((i) => i.category == 'payment' && i.decisionFinal);
    return Scaffold(
      appBar: AppBar(title: Text(item.kind == 'ride' ? tr('Course en ville') : tr('Voyage entre villes'))),
      body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
        Text(item.title, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(item.priceXaf == null ? reportedOn(item.at) : activityMoment(item.at), style: muted),
        const SizedBox(height: 12),
        if (item.priceXaf case final price?) ...[
          _row(item.driven ? tr('Ta part') : tr('Prix'), francs(price)),
          _row(tr('État'), item.outcome),
        ],
        if (item.note case final note?) Padding(padding: const EdgeInsets.only(top: 6), child: Text(note, style: muted)),
        const SizedBox(height: 16),
        if (back != null) ...[ReturnCard(login: widget.login, view: back), const SizedBox(height: 10)],
        if (_asked && canDispute) ...[
          FilledButton.icon(onPressed: _busy ? null : _answerArrival, icon: const Icon(Icons.where_to_vote_outlined),
              label: Text(tr('Dire si je suis bien arrivé'))),
          const SizedBox(height: 10),
        ],
        // Asked once already: its follow-up is just below.
        if (_after.ride(item.reservationId) != null || _incidents.available && item.travelled && item.canReport(now) && !followUp.any((i) => i.category == 'lost_item')) ...[
          OutlinedButton.icon(onPressed: _busy ? null : _lost, icon: const Icon(lostItemIcon),
              label: Text(item.driven ? tr('Objet trouvé ?') : tr('Objet oublié ?'))),
          const SizedBox(height: 10),
        ],
        if (_incidents.available && item.canReport(now))
          OutlinedButton.icon(onPressed: _busy ? null : _report, icon: const Icon(Icons.report_outlined),
              label: Text(tr('Signaler un problème'))),
        if (_incidents.available && canDispute && paymentClosed)
          Padding(padding: const EdgeInsets.only(top: 10),
              child: Text(paymentFinalText, key: const Key('paiement-definitif'), style: muted)),
        if (_incidents.available && canDispute && !paymentClosed) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(onPressed: _busy ? null : _dispute, icon: const Icon(Icons.receipt_long_outlined),
              label: Text(tr('Contester le paiement'))),
          Padding(padding: const EdgeInsets.only(top: 4),
              child: Text(tr('Possible {v1}.', {'v1': disputeUntilText(until, now)}), key: const Key('delai-contestation'),
                  style: muted)),
        ],
        if (_message != null)
          Padding(padding: const EdgeInsets.only(top: 16), child: Semantics(liveRegion: true, child: Text(_message!))),
        if (followUp.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text(tr('Suivi'), style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          for (final i in followUp) IncidentCard(incident: i, busy: _busy, onAnswer: _answer),
        ],
      ])),
    );
  }
}

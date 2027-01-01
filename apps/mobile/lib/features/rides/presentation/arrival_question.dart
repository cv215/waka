import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../../core/platform/ringtone.dart';
import '../../../core/platform/stay_online.dart';
import '../../../core/presentation/language_choice.dart';
import '../../home/presentation/activity_detail_page.dart' show activityMoment;
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../incidents/data/permitted_position.dart';
import '../../incidents/presentation/incident_forms.dart';
import 'driving_bar.dart' show shortDistance;
import 'road_reports.dart' show metresBetween;

/// Founder, 16 December 2026 (« Demander au client »), then 29 December 2026 (« c'est uniquement à l'arrivé validé par les
/// deux parties que l'argent arrive »): a ride its driver ended is paid to him only once the client said they arrived, or
/// did not answer in time. « Non »: the assistance decides. 31 December 2026 (« GPS du client s'il est au bon endroit [...]
/// après 10min ca valide automatiquement »): ten minutes with the client's phone at the arrival. 1 January 2027 (« une alerte
/// insistante », « son argent arrive sous 1h max »): an hour otherwise, the question coming back with a sound meanwhile.

/// Up to this far from the arrival, the driver ended the ride where he should: its distance says nothing to the client.
const arrivalMetres = 500.0;

/// The rides of this account whose money waits: none from a server without the question, null when it could not be read.
Future<List<ArrivalQuestionView>?> readArrivals(LoginFlow login) async {
  final gateway = login.gateway, session = login.session, client = login.clientInstance;
  if (gateway is! ArrivalGateway || session == null || client == null) return const [];
  try {
    return await (gateway as ArrivalGateway).arrivals(session, client);
  } on PhotoProblem {
    return null;
  }
}

/// Counts the answers given on this phone: a screen opened before one, under the sheet or in another tab, reads again.
final arrivalAnswers = ValueNotifier<int>(0);

/// Left without an answer while Ouimoon stays on the screen, the question rings again this often, [askedAgainAtMost] times:
/// what the notifications do when it is closed (founder, 1 January 2027: « une alerte insistante »).
const askedAgainEvery = Duration(minutes: 5);
const askedAgainAtMost = 2;

/// The ringtone the client chose, heard when the question comes back. On Android the app in front shows no notification and
/// plays none of the five ringtones: the phone's own notification sound, and its vibration.
@visibleForTesting
void Function() ringForAnswer = () {
  playRingtone(ringtoneChoice.value);
  if (!kIsWeb) {
    const PhoneStayOnline().newRide(tr('Es-tu bien arrivé ?'), tr('Ouvre Ouimoon pour répondre.'), const Duration(seconds: 30));
  }
};

void _ring() {
  final life = WidgetsBinding.instance.lifecycleState;
  if (life != null && life != AppLifecycleState.resumed) return; // behind, the phone's own notification rings
  try { ringForAnswer(); } on Object { /* the question is on the screen */ }
}

/// Where this phone is, without ever asking the person for it: refused, the client simply has longer to answer. A place known
/// to a few streets only says nothing of the arrival: unknown too, or a phone at the door would be « elsewhere ».
const placeWithinMetres = 200.0;
@visibleForTesting
Future<RidePoint?> Function() clientPlace = () => permittedPosition(within: placeWithinMetres);

/// Tells the server where the client of this ride is; false when it was not said. [arrival]: still on board, only being near
/// it is worth saying.
Future<bool> sayClientPlace(LoginFlow login, String rideId, {RidePoint? arrival}) async {
  final here = await clientPlace();
  final gateway = login.gateway, session = login.session, client = login.clientInstance;
  if (here == null || gateway is! ArrivalGateway || session == null || client == null) return false;
  if (arrival != null && metresBetween(here, arrival) > arrivalMetres) return false;
  try {
    await (gateway as ArrivalGateway).arrivalPosition(session, client, rideId, here);
    return true;
  } on PhotoProblem {
    return false; // a server without this call yet, or a lost network: the time to answer stays the long one
  }
}

/// The question being read, or on the screen (until its sheet is gone, however it goes).
Completer<void>? _reading;
_ArrivalSheetState? _shown;
/// Opened, and not drawn yet: a hidden tab draws nothing until the person comes back.
bool _opening = false;

/// On the screen now: nothing else is asked over it.
bool get arrivalQuestionOpen => _opening || _shown != null;

/// Counts the questions that left the screen: what waited behind one may show.
final arrivalQuestionGone = ValueNotifier<int>(0);

/// Never a dead end: a problem can still be reported.
String _tooLate() => tr('Cette course n’attend plus ta réponse. Un problème ? Signale-le dans Activité.');

/// The client may still answer about this ride.
bool arrivalAsked(ArrivalQuestionView ride) => ride.viewerRole == 'client' && ride.state == 'asked';

/// The client orders or follows another ride; true too when the server cannot say.
Future<bool> _rideRunning(LoginFlow login) async {
  final gateway = login.gateway, session = login.session, client = login.clientInstance;
  if (gateway is! RideGateway || session == null || client == null) return false;
  try {
    final rides = gateway as RideGateway;
    final running = await Future.wait<Object?>([rides.activeRide(session, client), rides.currentSearch(session, client)]);
    return running.any((r) => r != null);
  } on PhotoProblem {
    return true;
  }
}

/// Asks the client about the ride that waits for their answer ([rideId]: that one only), if there is one; one question on
/// the screen at a time. Not read now, it is asked again at the next opening, and the notification says it too.
/// Without [rideId], it never covers a ride being ordered or under way (three minutes to pay, the code to show).
/// [again]: it is heard (it comes back after staying unanswered, or the ride ends under the client's eyes on Android).
/// [free]: false when it must not show now, looked at once it is read.
/// False when something may still be asked and was not: nothing could be read, another ride is under way, or not [free].
Future<bool> askArrival(BuildContext context, LoginFlow login, {String? rideId, bool touched = false, bool again = false,
    bool Function()? free}) async {
  while (_reading != null) {
    if (rideId == null) return false; // the reading under way may still be lost
    await _reading!.future; // a button touched, or the ride that has just ended: never forgotten
  }
  if (arrivalQuestionOpen || !context.mounted) return true;
  final reading = _reading = Completer<void>();
  ArrivalQuestionView? asked;
  var read = false, later = false;
  try {
    final waiting = await readArrivals(login);
    read = waiting != null;
    if (waiting == null && touched && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(tr('Le service est momentanément indisponible. Réessaie plus tard.'))));
    }
    asked = waiting?.where((a) => arrivalAsked(a) && (rideId == null || a.reservationId == rideId)).firstOrNull;
    if (asked != null && rideId == null && await _rideRunning(login)) { asked = null; later = true; }
  } finally {
    _reading = null;
    reading.complete();
  }
  final question = asked;
  if (!context.mounted || arrivalQuestionOpen) return true; // it came on the screen while this was read
  if (question == null) {
    // Touched too late (or answered on another phone): never a button that does nothing.
    if (touched && read) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(_tooLate())));
    }
    return read && !later;
  }
  if (free != null && !free()) return false;
  if (again) _ring();
  _opening = true;
  WidgetsBinding.instance.addPostFrameCallback((_) => _opening = false);
  final paid = await showModalBottomSheet<bool>(context: context, showDragHandle: true, isScrollControlled: true, useSafeArea: true,
      builder: (_) => _ArrivalSheet(login: login, asked: question));
  if (paid == true && context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('Merci. Ton chauffeur est payé.'))));
  }
  return true;
}

class _ArrivalSheet extends StatefulWidget {
  const _ArrivalSheet({required this.login, required this.asked});
  final LoginFlow login;
  final ArrivalQuestionView asked;
  @override
  State<_ArrivalSheet> createState() => _ArrivalSheetState();
}

class _ArrivalSheetState extends State<_ArrivalSheet> {
  late final _incidents = IncidentSender(widget.login);
  bool _busy = false, _closed = false;
  String? _message;
  /// The dispute the « Non » opened.
  ArrivalQuestionView? _refused;

  late ArrivalQuestionView _asked = widget.asked;
  Timer? _again, _limit;

  @override
  void initState() {
    super.initState();
    _shown = this;
    // Nobody is looking at it: heard again, as the notifications are on a phone in a pocket.
    _again = Timer.periodic(askedAgainEvery, (timer) async {
      if (timer.tick >= askedAgainAtMost) timer.cancel();
      if (await _stillAsked()) _ring();
    });
    _watchLimit();
    unawaited(_sayPlace());
  }

  Duration get _left => _asked.answerBefore!.difference(DateTime.now());

  /// Left open past the time to answer: a minute later the server has settled it, and the sheet says so.
  void _watchLimit() {
    _limit?.cancel();
    _limit = Timer((_left.isNegative ? Duration.zero : _left) + const Duration(seconds: 70), () => unawaited(_stillAsked()));
  }

  /// False once this answer is no longer waited for (given on another phone, or settled): it is said here, and nothing rings.
  Future<bool> _stillAsked() async {
    bool done() => !mounted || _refused != null || _closed || _busy;
    if (done()) return false;
    final waiting = await readArrivals(widget.login);
    if (done()) return false;
    if (waiting == null) return !_left.isNegative;
    final now = waiting.where((a) => a.reservationId == widget.asked.reservationId && arrivalAsked(a)).firstOrNull;
    setState(() {
      if (now == null) { _closed = true; _message = _tooLate(); } else { _asked = now; }
    });
    return now != null;
  }

  /// The ride has just ended: where the client is may leave ten minutes to answer, and the sheet says until when. Later the
  /// person has gone on, and where they are is nobody's business: the server would not listen to it either.
  Future<void> _sayPlace() async {
    if (_left < const Duration(minutes: 45) || !await sayClientPlace(widget.login, widget.asked.reservationId)) return;
    arrivalAnswers.value++;
    final now = (await readArrivals(widget.login))?.where((a) => a.reservationId == widget.asked.reservationId && arrivalAsked(a)).firstOrNull;
    if (mounted && now != null) setState(() { _asked = now; _watchLimit(); });
  }

  @override
  void dispose() {
    _again?.cancel();
    _limit?.cancel();
    if (_shown == this) {
      _shown = null;
      // Once this frame is over: nothing may rebuild while a page is being taken down.
      scheduleMicrotask(() => arrivalQuestionGone.value++);
    }
    super.dispose();
  }

  Future<void> _answer(bool arrived) => _run(() async {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.denied);
    final done = await (widget.login.gateway as ArrivalGateway).answerArrival(session, client, widget.asked.reservationId, arrived);
    arrivalAnswers.value++;
    if (!mounted) return;
    if (arrived) { Navigator.pop(context, true); } else { setState(() => _refused = done); }
  }, (problem) => switch (problem.code) {
    'ANSWER_CLOSED' => _tooLate(),
    'ALREADY_ANSWERED' || 'ARRIVAL_NOT_ASKED' => tr('Cette question a déjà sa réponse.'),
    _ => switch (problem.failure) {
      PhotoFailure.denied => tr('La session est refusée. Reconnecte-toi.'),
      PhotoFailure.unavailable => tr('Le service est momentanément indisponible. Réessaie plus tard.'),
      _ => tr('La réponse n’est pas arrivée. Réessaie.'),
    },
  });

  Future<void> _tell() async {
    final text = await showDialog<String>(context: context, builder: (_) => IncidentTextDialog(title: tr('Dire ce qui s’est passé')));
    if (text == null || !mounted) return;
    await _run(() async {
      await _incidents.answer(_refused!.incidentId!, 'reply', text);
      if (mounted) setState(() { _closed = true; _message = tr('Réponse envoyée.'); });
    }, incidentRefusalText);
  }

  Future<void> _run(Future<void> Function() action, String Function(PhotoProblem) words) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await action();
    } on PhotoProblem catch (problem) {
      if (mounted) {
        setState(() {
          _message = words(problem);
          _closed = const {'ANSWER_CLOSED', 'ALREADY_ANSWERED', 'ARRIVAL_NOT_ASKED'}.contains(problem.code);
        });
      }
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), asked = _asked, metres = asked.metres, said = _refused != null;
    return SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(header: true, child: Text(said ? tr('C’est noté') : tr('Es-tu bien arrivé ?').replaceFirst(' ?', ' ?'),
            style: theme.textTheme.titleLarge)),
        const SizedBox(height: 2),
        Text(tr('Course du {moment}', {'moment': activityMoment(asked.createdAt)}),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 8),
        Text(said
            ? tr('Ton argent reste bloqué. L’assistance te répond sous 24 h, dans Activité.')
            : [
                metres == null || metres <= arrivalMetres ? tr('Ton chauffeur a terminé la course.')
                    : tr('Ton chauffeur a terminé la course à {distance} de ton arrivée.', {'distance': shortDistance(metres.toDouble())}),
                tr('Si tu dis oui, il est payé. Si tu dis non, ton argent reste bloqué et l’assistance regarde.'),
              ].join(' ')),
        if (!said) ...[
          const SizedBox(height: 8),
          // Without the driver's distance, the server may have closed a forgotten ride: where this phone is then counts for
          // nothing, and someone who never arrived must not believe that silence protects them.
          Text(metres == null ? tr('Tu peux répondre {until}. Ensuite, il peut être payé sans ta réponse.', {'until': disputeUntilText(asked.answerBefore!, DateTime.now())})
              : tr('Tu peux répondre {until}. Ensuite, il est payé. Si ton téléphone est loin de l’arrivée, l’assistance décide.',
                  {'until': disputeUntilText(asked.answerBefore!, DateTime.now())}),
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true, child: Text(_message!,
            style: TextStyle(color: said && _closed ? null : theme.colorScheme.error, fontWeight: FontWeight.w600)))),
        const SizedBox(height: 20),
        if (!said && !_closed) ...[
          FilledButton(onPressed: _busy ? null : () => _answer(true), child: Text(tr('Oui, je suis arrivé'))),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _busy ? null : () => _answer(false), child: Text(tr('Non'))),
        ] else ...[
          if (said && !_closed && _incidents.available && _refused!.incidentId != null) ...[
            FilledButton(onPressed: _busy ? null : _tell, child: Text(tr('Dire ce qui s’est passé'))),
            const SizedBox(height: 8),
          ],
          OutlinedButton(onPressed: () => Navigator.pop(context), child: Text(tr('Fermer'))),
        ],
      ],
    )));
  }
}

/// On the driver's screen, the share of a ride its client has paid: seen, but not his yet (founder, 29 December 2026: « il
/// vois un paiement en cours de versement en attente »).
class ShareWaiting extends StatelessWidget {
  const ShareWaiting({super.key, required this.driverXaf, required this.detail, this.sign = true});
  final int driverXaf;
  final String detail;
  /// Its hourglass: not under a title that already shows one.
  final bool sign;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (sign) Padding(padding: const EdgeInsets.only(top: 1, right: 8),
          child: Icon(Icons.hourglass_empty, size: 18, color: theme.colorScheme.onSurface)),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('{driverXaf} F en attente de versement', {'driverXaf': driverXaf}),
            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
        Text(detail, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ])),
    ]);
  }
}

/// The shares of a driver that are not in his earnings yet, one line per reason: [riding] is paid and under way,
/// [waiting] ended ([ArrivalQuestionView]), [voyagesXaf] belongs to his voyages under way. A ride read in both lists, as it
/// ended between the two readings, counts once.
List<({String title, String detail, int xaf})> waitingShares(List<CityRideView> riding, List<ArrivalQuestionView> waiting, int voyagesXaf) {
  final ended = {for (final w in waiting) w.reservationId};
  final going = [for (final r in riding) if (r.active && r.state != 'awaiting_payment' && !ended.contains(r.reservationId)) r];
  List<ArrivalQuestionView> of(String state) => [for (final w in waiting) if (w.state == state) w];
  int sum(List<ArrivalQuestionView> shares) => shares.fold(0, (total, w) => total + w.driverXaf);
  final asked = of('asked'), disputed = of('disputed');
  // Nobody answered in time: the server settles it within the minute, paid or sent to the assistance.
  final soon = asked.isNotEmpty && asked.every(_answerOver);
  return [
    if (going.isNotEmpty) (
      title: going.length == 1 ? tr('Course en cours') : tr('{count} courses en cours', {'count': going.length}),
      detail: going.length == 1 ? tr('Versé dès que ton client confirme l’arrivée.') : tr('Versé dès que chaque client confirme son arrivée.'),
      xaf: going.fold(0, (total, r) => total + r.driverXaf)),
    if (asked.isNotEmpty) (
      title: asked.length == 1 ? tr('Course terminée') : tr('{count} courses terminées', {'count': asked.length}),
      detail: soon ? tr('Le délai est passé : la suite arrive dans un instant.') : asked.length == 1 && asked.first.answerBefore != null
          ? tr('Attend la réponse de ton client, {until} au plus tard.', {'until': disputeUntilText(asked.first.answerBefore!, DateTime.now())})
          : tr('Attendent la réponse de tes clients.'),
      xaf: sum(asked)),
    if (disputed.isNotEmpty) (
      // Opened by a « Non », or by a silence: nobody « reported » anything then.
      title: disputed.length == 1 ? tr('Course chez l’assistance') : tr('{count} courses chez l’assistance', {'count': disputed.length}),
      detail: disputed.length == 1 ? tr('Attend la décision de l’assistance.') : tr('Attendent la décision de l’assistance.'),
      xaf: sum(disputed)),
    if (voyagesXaf > 0) (title: tr('Voyages en cours'), detail: tr('Versé à l’arrivée des passagers.'), xaf: voyagesXaf),
  ];
}

bool _answerOver(ArrivalQuestionView waiting) => waiting.state == 'asked' && (waiting.answerBefore?.isBefore(DateTime.now()) ?? false);

/// The end of his ride, while the client has not answered.
String waitingRideText(ArrivalQuestionView waiting) => _answerOver(waiting) ? tr('Course terminée : le délai de réponse est passé, la suite arrive dans un instant.')
    : waiting.state == 'disputed' || waiting.answerBefore == null
    ? tr('Course terminée : ta part attend la décision de l’assistance.')
    : tr('Course terminée : ta part attend la réponse de ton client, {until} au plus tard.',
        {'until': disputeUntilText(waiting.answerBefore!, DateTime.now())});

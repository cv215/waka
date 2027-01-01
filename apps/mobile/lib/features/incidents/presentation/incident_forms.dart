import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/presentation/preference_store.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/return_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/data/voyage_models.dart';
import '../../returns/application/object_returns.dart';
import '../../returns/presentation/return_page.dart';
import '../../returns/presentation/return_words.dart' show lostObjectLabel;
import 'urgency_sheet.dart';
import '../../../core/presentation/language_choice.dart';
import '../../identity/data/examiner_client.dart' show refusedSession;

/// Contract E1/E5 (founder, 5 December 2026): a problem is reported fast and easily; the payment is contested on purpose
/// less easily (from Activité only, within the ride's own window or 48 h after boarding a voyage, a detailed account, a
/// warning to tick, at most 3 a month).

/// The quick form of a city ride, in this order.
const rideReportCategories = ['safety', 'behaviour', 'cash_request', 'vehicle', 'lost_item', 'delay', 'other'];
/// The quick form of a voyage seat: the same, plus a contested absence at boarding.
const voyageReportCategories = ['no_show_dispute', 'safety', 'behaviour', 'cash_request', 'vehicle', 'lost_item', 'delay', 'other'];
/// A city ride a party may report: paid (in progress), or ended in any way except unpaid.
const reportableRideStates = {'confirmed', 'driver_arrived', 'boarded', 'finished', 'client_absent', 'cancelled_by_client',
  'cancelled_by_driver'};
/// The same ride, unless it was cancelled before its payment: the server refuses that report.
bool reportableRide(CityRideView ride) =>
    reportableRideStates.contains(ride.state) && !(ride.state.startsWith('cancelled') && ride.refundXaf == null);
const maxReportLength = 1000, minDisputeLength = 30;
/// The person's own words in a dispute; the motive line goes in front, within the server's 1 000 characters.
const maxDisputeLength = 900;
/// [disputeWindow]: 48 hours after boarding a voyage seat, and after the end of a city ride from a server that does not
/// send the ride's own deadline yet (founder, 6 December 2026: 1 to 4 hours for a city ride, set by the server).
const disputeWindow = Duration(hours: 48), reportWindow = Duration(days: 30);


/// « 14:05 », on the clock of this phone: the hour the person compares it with, and the one of the ride above it. A phone
/// left on another zone read a deadline one hour away from its own clock (review of 29 December 2026).
String hourHere(DateTime at) => clockTime(at.toLocal());

/// « 7 décembre à 14:05 », « 1er décembre à 00:30 », on the clock of this phone.
String dayAndHourHere(DateTime at) {
  final d = at.toLocal();
  return tr('{day} {month} à {hour}', {'day': d.day == 1 ? tr('1er') : d.day, 'month': monthName(d.month), 'hour': hourHere(at)});
}

/// The last moment to contest a payment, as the person reads it at [now]: « jusqu’à 14:05 » the same day, « jusqu’à demain
/// 02:30 » the next one, otherwise « jusqu’au 8 décembre à 14:00 ».
String disputeUntilText(DateTime until, DateTime now) {
  final u = until.toLocal(), n = now.toLocal();
  final days = DateTime.utc(u.year, u.month, u.day).difference(DateTime.utc(n.year, n.month, n.day)).inDays;
  if (days == 0) return tr('jusqu’à {v1}', {'v1': hourHere(until)});
  if (days == 1) return tr('jusqu’à demain {v1}', {'v1': hourHere(until)});
  return tr('jusqu’au {v1}', {'v1': dayAndHourHere(until)});
}

/// Second review of 6 December 2026 (L-5): the messages a person (client or driver) may post on one incident.
const maxIncidentMessages = 20;
/// Why the payment is contested; written as the first line of the account sent to the service client.
List<String> get disputeMotives => [tr('Montant différent du prix affiché'), tr('Payé deux fois'), tr('Le chauffeur a demandé plus'),
  tr('Trajet non fait ou écourté'), tr('Autre')];
String get _warning => tr('Je sais qu’un faux signalement peut entraîner une revue de mon compte.');

/// The words for each refusal of a report or a dispute. [payment]: the refusal of « Contester le paiement ».
/// [ride]: the refusal of a city ride, whose window (1 to 4 h, set by Ouimoon) is its own.
String incidentRefusalText(PhotoProblem problem, {bool payment = false, bool ride = false}) => switch (problem.code) {
  'NOT_REPORTABLE' => payment
      ? tr('Ce trajet n’a pas été payé : il n’y a pas de paiement à contester.')
      : tr('Tu pourras signaler un problème une fois le trajet payé.'),
  'REPORT_WINDOW_CLOSED' => tr('Ce trajet date de plus de 30 jours : écris à l’assistance Ouimoon.'),
  'NOT_DISPUTABLE' => tr('Ce paiement ne peut pas être contesté : seule une course terminée, ou un voyage où tu es monté, peut l’être.'),
  'DISPUTE_WINDOW_CLOSED' => ride
      ? tr('Le délai pour contester le paiement de cette course est passé.')
      : tr('Le délai est passé : un paiement se conteste dans les 48\u202fh qui suivent la fin du trajet.'),
  'TEXT_TOO_SHORT' => tr('Explique ce qui s’est passé en {minDisputeLength} caractères au moins.', {'minDisputeLength': minDisputeLength}),
  // Review 7, H1: a message over 1 000 code points or 2 000 UTF-8 bytes (an emoji takes up to 4).
  'TEXT_TOO_LONG' => tr('Message trop long : 1\u202f000 caractères au plus (moins avec des émojis).'),
  'ACKNOWLEDGEMENT_REQUIRED' => tr('Coche la case pour confirmer que tu as lu l’avertissement.'),
  'TOO_MANY_DISPUTES' =>
    '${tr('Tu as déjà contesté 3 paiements en 30 jours.')} ${tooManyRequestsText(problem.retryAfter, tr('Réessaie plus tard.'))}',
  'TOO_MANY_REPORTS' =>
    '${tr('Tu as déjà envoyé 10 signalements en 24\u202fh.')} ${tooManyRequestsText(problem.retryAfter, tr('Réessaie plus tard.'))}',
  // A reply or a contest beyond the limit (422): the assistance still answers in the same follow-up.
  'MESSAGE_LIMIT_REACHED' =>
    tr('Tu as atteint la limite de {maxIncidentMessages} messages pour ce signalement. L’assistance Ouimoon te répondra ici.', {'maxIncidentMessages': maxIncidentMessages}),
  // Review 8, M-1: closed since the page was read. The pages reload it and say which closing it was (incidentFinalText).
  'DECISION_FINAL' => incidentFinalAnyText,
  // Founder, 6 December 2026 (« Plus d’argent, le reste oui »): the payment of this trip already has a final decision.
  'PAYMENT_DECISION_FINAL' => paymentFinalRefusalText,
  _ => switch (problem.failure) {
    PhotoFailure.tooManyAttempts => tooManyRequestsText(problem.retryAfter, tr('Trop de demandes. Réessaie plus tard.')),
    PhotoFailure.denied => refusedSession(),
    PhotoFailure.notFound => tr('Ce trajet est introuvable sur ton compte.'),
    PhotoFailure.keyReused => tr('Cette demande ne correspond plus au serveur. Recommence.'),
    PhotoFailure.unavailable => tr('Le service est momentanément indisponible. Réessaie plus tard.'),
    PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie : le même envoi sera repris, sans doublon.'),
    PhotoFailure.invalid => tr('Envoi refusé : vérifie le type de problème et le texte (1\u202f000 caractères au plus).'),
    // A refusal with a code this app does not know yet.
    PhotoFailure.invalidResponse when problem.code != null => payment
        ? tr('Ce paiement ne peut pas être contesté pour l’instant.')
        : tr('Ce trajet ne peut pas être signalé : il n’a pas été payé, ou il a pris fin il y a plus de 30 jours.'),
    PhotoFailure.invalidResponse => tr('L’application n’est plus à jour : recharge la page (ou mets l’application à jour), puis réessaie.'),
    _ => tr('Envoi refusé. Réessaie plus tard.'),
  },
};

/// ASSISTANCE's decisions in one incident; the last is final (review 8, M-1, founder, 6 December 2026).
const maxIncidentDecisions = 20;

/// Founder, 6 December 2026 (« Plus d’argent, le reste oui »): once a payment dispute of a trip is closed by a final
/// decision, nobody contests that payment again; every other report stays possible. [paymentFinalText] replaces
/// « Contester le paiement » in Activité; [paymentFinalRefusalText] answers a dispute sent meanwhile.
String get paymentFinalText => tr('Le paiement de ce trajet a reçu une décision définitive : il ne peut plus être contesté. Tu peux encore signaler un autre problème.');
String get paymentFinalRefusalText => tr('Le paiement de ce trajet a déjà reçu une décision définitive : il ne peut plus être contesté. Tu peux encore signaler un autre problème (objet oublié, comportement, sécurité), ou écrire au support par e-mail.');

/// A closed incident, when the app cannot tell how it was closed.
String get incidentFinalAnyText => tr('Cette décision est définitive : tu ne peux plus répondre ni la contester. Tu peux écrire à l’assistance Ouimoon par e-mail.');

/// Review 8, M-1 (founder, 6 December 2026, « 20e décision définitive »): after twenty decisions, the founder's own words;
/// closed earlier by the agent in charge, the same sentence for that case.
String incidentFinalText(IncidentView incident) =>
    incident.messages.where((m) => m.kind == 'decision').length >= maxIncidentDecisions
        ? tr('Cette décision est définitive : l’assistance a déjà répondu {maxIncidentDecisions} fois. Tu peux écrire à l’assistance Ouimoon par e-mail.', {'maxIncidentDecisions': maxIncidentDecisions})
        : tr('Cette décision est définitive : l’assistance a clos ce signalement. Tu peux écrire à l’assistance Ouimoon par e-mail.');

/// The classes of incident (V52, V128): a payment dispute, a danger, something lost, and a problem of any other type. A
/// person holds at most one of each on a trip, so one never stands in the way of the other.
String incidentClass(String category) => const {'payment', 'safety', 'lost_item'}.contains(category) ? category : 'other';

/// What waits for this person about a trip, on its line in Activité: the notification says to open that list, where the
/// trips look alike (31 December 2026). Something lost or found, on which they wrote nothing yet; or what the assistance
/// answered, for two days or until it is read ([read], as [answerRead] names it). Null otherwise.
String? followUpSign(Iterable<IncidentView> incidents, DateTime now, {Set<String> read = const {}}) {
  for (final i in incidents) {
    if (i.category == 'lost_item' && i.state == 'open' && i.messages.every((m) => m.authorRole != i.viewerRole && m.kind != 'decision')) {
      return i.viewerRole == 'driver' ? tr('Objet oublié : l’as-tu trouvé ?') : tr('Objet trouvé : réponds à l’assistance');
    }
  }
  final news = [for (final i in incidents)
    if (i.messages.last.kind == 'decision' && now.difference(i.messages.last.at) < const Duration(days: 2) && !read.contains(answerRead(i))) i];
  if (news.isEmpty) return null;
  // The other person of the trip reads the decision too: nobody answers somebody who wrote nothing.
  return news.any((i) => i.messages.any((m) => m.authorRole == i.viewerRole)) ? tr('L’assistance t’a répondu') : tr('L’assistance a pris une décision');
}

/// An answer of the assistance as it was read: the next one has another version.
String answerRead(IncidentView i) => '${i.incidentId}:${i.version}';
const _answersRead = 'ouimoon_answers_read';
Future<Set<String>> loadAnswersRead() async {
  try {
    return {for (final e in jsonDecode(await readPreference(_answersRead) ?? '[]') as List) e as String};
  } catch (_) {
    return const {};
  }
}

/// The page that shows these incidents was opened; kept on this phone only, the last fifty.
Future<void> markAnswersRead(Iterable<IncidentView> shown) async {
  final kept = await loadAnswersRead(), all = {...kept, for (final i in shown) if (i.messages.last.kind == 'decision') answerRead(i)};
  if (all.length > kept.length) await writePreference(_answersRead, jsonEncode(all.skip(math.max(0, all.length - 50)).toList()));
}

/// The person already reported a problem on that trip ([IncidentView.existing]): the server answered with that report
/// and recorded nothing new, so the new words go in its follow-up.
String get reportCompletedText => tr('Tu as déjà signalé un problème sur ce trajet : ce nouveau message n’a pas été envoyé. Pour compléter ton signalement, réponds dans son suivi.');

/// The person already contested the payment of that trip: one dispute per trip, found again by the server.
String get disputeCompletedText => tr('Tu as déjà contesté le paiement de ce trajet : cette nouvelle contestation n’a pas été envoyée. Retrouve la première dans le suivi ci-dessous.');

/// A server from before V52 answered with the person's incident of the other class: nothing new was recorded.
String get _otherIncidentText =>
    tr('Tu as déjà un signalement en cours pour ce trajet : l’assistance Ouimoon le suit. Écris-lui dans son suivi.');

/// What the person reads once the server took a problem report ([category] is not 'payment'). `existing` now means
/// « already there in the same class »: a payment dispute on the trip never answers a problem report.
String reportSentText(IncidentView view, String category) {
  if (!view.existing && view.category == category) return tr('Signalement envoyé à l’assistance Ouimoon.');
  if (view.existing && incidentClass(view.category) == incidentClass(category)) return reportCompletedText;
  return _otherIncidentText;
}

/// What the person reads once the server took a payment dispute: sent, already there, or (a server from before V52)
/// answered with their problem report instead.
String disputeSentText(IncidentView view) {
  if (view.category != 'payment') return _otherIncidentText;
  return view.existing
      ? disputeCompletedText
      : tr('Contestation envoyée à l’assistance Ouimoon. Sa réponse s’affichera dans le suivi ci-dessous.');
}

/// Sends reports, disputes and answers with one key per request: the same request after a lost answer reuses its key,
/// so the server never records it twice.
class IncidentSender {
  IncidentSender(this.login);
  final LoginFlow login;
  final Map<String, String> _keys = {};

  bool get available => login.gateway is IncidentGateway;

  (LoginSession, String, IncidentGateway) _context() {
    final session = login.session, client = login.clientInstance, gateway = login.gateway;
    if (!login.confirmedNow || session == null || client == null || gateway is! IncidentGateway) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return (session, client, gateway as IncidentGateway);
  }

  Future<T> _keyed<T>(String request, Future<T> Function(String key) call) async {
    final result = await call(_keys.putIfAbsent(request, randomLoginId));
    _keys.remove(request);
    return result;
  }

  Future<IncidentView> report(String reservationKind, String reservationId, String category, String text,
      {bool acknowledged = false, String? object}) {
    final (session, client, gateway) = _context();
    return _keyed('report:$reservationKind:$reservationId:$category:$acknowledged:$object:$text', (key) => gateway.reportIncident(
        session, client, key, reservationId, category, text, reservationKind: reservationKind, acknowledged: acknowledged, object: object));
  }

  Future<IncidentView> answer(String incidentId, String kind, String text) {
    final (session, client, gateway) = _context();
    return _keyed('message:$incidentId:$kind:$text', (key) => gateway.incidentMessage(session, client, key, incidentId, kind, text));
  }

  /// The last moment to contest the payment of a voyage seat, as the server keeps it; null when it does not say (older server).
  Future<DateTime?> voyageDeadline(String reservationId) async {
    final (session, client, gateway) = _context();
    return gateway is VoyageDisputeGateway ? (gateway as VoyageDisputeGateway).voyageDisputeDeadline(session, client, reservationId) : null;
  }

  Future<List<IncidentView>> mine() {
    final (session, client, gateway) = _context();
    return gateway.myIncidents(session, client);
  }
}

/// « Signaler un problème »: the type in one touch, then what happened (1 to 1 000 characters). No delay, no minimum,
/// no warning. Returns the incident and the type chosen once the server took it; null when the person closed the form.
///
/// [lost]: opened from « Objet oublié ? », so the type is already known. [driver]: the person drove this trip.
Future<(IncidentView, String)?> showQuickReport(BuildContext context, {required List<String> categories, bool lost = false, bool driver = false,
    required Future<IncidentView> Function(String category, String text, String? object) send}) => showModalBottomSheet<(IncidentView, String)>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _QuickReportSheet(categories: categories, send: send, lost: lost, driver: driver),
);

/// Founder, 30 December 2026: once the 30 minutes of direct contact are over, the assistance looks for it (« recherche gratuite,
/// sans garantie »). Returns what to tell the person, or null when the form was closed.
Future<String?> reportLostItem(BuildContext context, LoginFlow login, String kind, String reservationId, {bool driver = false}) async {
  final sender = IncidentSender(login);
  final sent = await showQuickReport(context, categories: const ['lost_item'], lost: true, driver: driver,
      send: (category, text, object) => sender.report(kind, reservationId, category, text, object: object));
  if (sent == null) return null;
  // K116: the driver is asked to look at once, and the client follows it on its own page.
  final returns = ObjectReturns.of(login);
  await returns.read();
  final back = returns.ofTrip(kind, reservationId);
  if (back != null && !back.over && context.mounted) await openReturn(context, login, back);
  return reportSentText(sent.$1, sent.$2);
}

class _QuickReportSheet extends StatefulWidget {
  const _QuickReportSheet({required this.categories, required this.send, required this.lost, required this.driver});
  final List<String> categories;
  final bool lost, driver;
  final Future<IncidentView> Function(String category, String text, String? object) send;
  @override
  State<_QuickReportSheet> createState() => _QuickReportSheetState();
}

class _QuickReportSheetState extends State<_QuickReportSheet> {
  final _text = TextEditingController();
  final _writing = FocusNode();
  late String? _category = widget.lost ? 'lost_item' : null;
  String? _object, _problem;
  bool _busy = false;
  /// The driver reads this one word and nothing else of the report: it tells him what to look for.
  bool get _asksObject => _category == 'lost_item' && !widget.driver;

  @override
  void dispose() {
    _text.dispose();
    _writing.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final category = _category, text = _text.text.trim();
    if (_busy) return;
    // Never a grey button: it shows what is missing, and goes there (founder, 16 December 2026).
    if (category == null) return setState(() => _problem = tr('Choisis d’abord le problème, en haut.'));
    if (_asksObject && _object == null) return setState(() => _problem = tr('Choisis d’abord le type d’objet, en haut.'));
    if (text.isEmpty) {
      setState(() => _problem = widget.lost ? tr('Décris l’objet pour pouvoir envoyer.') : tr('Écris ce qui s’est passé pour pouvoir envoyer.'));
      return _writing.requestFocus();
    }
    setState(() { _busy = true; _problem = null; });
    try {
      final view = await widget.send(category, text, _asksObject ? _object : null);
      if (mounted) Navigator.of(context).pop((view, category));
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _problem = incidentRefusalText(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Padding(
      // The keyboard pushes the form up instead of hiding the button.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(ouimoonEdge, 0, ouimoonEdge, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(!widget.lost ? tr('Signaler un problème') : widget.driver ? tr('Objet trouvé') : tr('Objet oublié'), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          // Founder, 12 December 2026 (« Assistance seule »): cash and safety reports never reach the other person.
          Text(_category == 'cash_request' || _category == 'safety'
              ? tr('Seule l’assistance Ouimoon lit ce signalement : l’autre personne ne le verra pas.')
              : _asksObject ? tr('Ton chauffeur voit seulement le type d’objet. Ce que tu écris va à l’assistance seule.')
              : tr('Seule l’assistance Ouimoon lit ce que tu écris. L’autre personne voit le sujet de ton signalement et les réponses de l’assistance, jamais tes mots.'), style: muted),
          const SizedBox(height: 12),
          if (!widget.lost) Wrap(spacing: 8, runSpacing: 4, children: [
            for (final c in widget.categories)
              ChoiceChip(label: Text(incidentCategories[c]!), selected: _category == c,
                  onSelected: _busy ? null : (_) => setState(() { _category = c; _problem = null; })),
          ]),
          if (_category == 'lost_item')
            Padding(padding: EdgeInsets.only(top: widget.lost ? 0 : 12), child: Text(key: const Key('regle-objet'), widget.driver
                ? tr('Dis ce que tu as trouvé et garde-le à l’abri : l’assistance prévient ton client. Le transport du retour est à sa charge.')
                : tr('La recherche est gratuite, sans garantie. S’il retrouve ton objet, tu paies son trajet pour te le rapporter : tu vois le prix avant de payer.'),
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
          if (_asksObject)
            Padding(padding: const EdgeInsets.only(top: 10), child: Wrap(spacing: 8, runSpacing: 4, children: [
              for (final o in lostObjects)
                ChoiceChip(key: ValueKey('objet-$o'), label: Text(lostObjectLabel(o)), selected: _object == o,
                    onSelected: _busy ? null : (_) => setState(() { _object = o; _problem = null; })),
            ])),
          if (_category == 'safety')
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(
                tr('En danger maintenant ? Appelle la police ({policeNumber}), la gendarmerie ({gendarmerieNumber}) ou les pompiers ({fireBrigadeNumber}).', {'policeNumber': policeNumber, 'gendarmerieNumber': gendarmerieNumber, 'fireBrigadeNumber': fireBrigadeNumber}),
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error, fontWeight: FontWeight.w600))),
          const SizedBox(height: 8),
          // Its key: a sentence that comes above while another leaves below never takes the keyboard away.
          TextField(key: const Key('texte-du-signalement'), controller: _text, focusNode: _writing, maxLength: maxReportLength, minLines: 3, maxLines: 6, enabled: !_busy,
              textCapitalization: TextCapitalization.sentences, onChanged: (_) { if (_problem != null) setState(() => _problem = null); },
              decoration: InputDecoration(labelText: !widget.lost ? tr('Ce qui s’est passé')
                  : widget.driver ? tr('L’objet trouvé') : tr('Décris-le, et dis où il est'))),
          if (_problem != null)
            Padding(padding: const EdgeInsets.only(top: 4, bottom: 4), child: Semantics(liveRegion: true,
                child: Text(_problem!, style: TextStyle(color: theme.colorScheme.error)))),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy ? null : _send,
            child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : Text(tr('Envoyer')),
          ),
          TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: Text(tr('Fermer'))),
        ]),
      ),
    );
  }
}

/// « Contester le paiement », opened from Activité only: the motive, a detailed account (30 characters at least, with a
/// live counter) and the warning to tick. Pops with the incident once the server took it.
class PaymentDisputePage extends StatefulWidget {
  const PaymentDisputePage({super.key, required this.summary, required this.send, this.rideUntil});
  /// The trip in one line (place, day, amount).
  final String summary;
  /// A city ride: the last moment to contest its payment (its own window, founder, 6 December 2026). Null for a voyage
  /// seat, contested within 48 hours.
  final DateTime? rideUntil;
  /// Sends the account (motive line, then the person's words) with acknowledged true.
  final Future<IncidentView> Function(String description) send;
  @override
  State<PaymentDisputePage> createState() => _PaymentDisputePageState();
}

class _PaymentDisputePageState extends State<PaymentDisputePage> {
  final _text = TextEditingController();
  String? _motive, _problem;
  bool _acknowledged = false, _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    final text = _text.text.trim();
    // The same words as the server's refusals, said before anything is sent.
    final local = _motive == null
        ? tr('Choisis le motif.')
        : text.length < minDisputeLength
            ? incidentRefusalText(const PhotoProblem(PhotoFailure.invalidResponse, 'TEXT_TOO_SHORT'), payment: true)
            : !_acknowledged
                ? incidentRefusalText(const PhotoProblem(PhotoFailure.invalidResponse, 'ACKNOWLEDGEMENT_REQUIRED'), payment: true)
                : null;
    if (local != null) {
      setState(() => _problem = local);
      return;
    }
    setState(() { _busy = true; _problem = null; });
    try {
      final view = await widget.send(tr('Motif : {_motive}\n{text}', {'_motive': _motive, 'text': text}));
      if (mounted) Navigator.of(context).pop(view);
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _problem = incidentRefusalText(problem, payment: true, ride: widget.rideUntil != null));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final count = _text.text.trim().length;
    final until = widget.rideUntil;
    // A city ride has its own deadline; a voyage seat keeps its 48 hours.
    final window = until == null
        ? tr('Un paiement se conteste dans les 48\u202fh qui suivent la fin du trajet, 3 fois au plus en 30 jours.')
        : tr('Ce paiement se conteste {v1} ; 3 contestations au plus en 30 jours.', {'v1': disputeUntilText(until, DateTime.now())});
    return Scaffold(
      appBar: AppBar(title: Text(tr('Contester le paiement'))),
      body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
        Text(widget.summary, style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(tr('L’assistance Ouimoon examine chaque contestation. Si tu as raison, tu es remboursé, au plus de ce que tu as payé. {window}', {'window': window}), style: muted),
        const SizedBox(height: 16),
        Text(tr('Motif'), style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final m in disputeMotives)
            ChoiceChip(label: Text(m), selected: _motive == m, onSelected: _busy ? null : (_) => setState(() => _motive = m)),
        ]),
        const SizedBox(height: 14),
        TextField(
          controller: _text, maxLength: maxDisputeLength, minLines: 4, maxLines: 8, enabled: !_busy,
          textCapitalization: TextCapitalization.sentences, onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: tr('Ce qui s’est passé, en détail')),
          // Live: how many characters are written, and how many are needed.
          buildCounter: (context, {required currentLength, required isFocused, maxLength}) => Text(
              count < minDisputeLength ? tr('{count} / {minDisputeLength} caractères minimum', {'count': count, 'minDisputeLength': minDisputeLength}) : tr('{count} caractères', {'count': count}),
              key: const Key('compteur-contestation'),
              style: theme.textTheme.bodySmall?.copyWith(
                  color: count < minDisputeLength ? theme.colorScheme.onSurfaceVariant : successColor(theme.colorScheme))),
        ),
        const SizedBox(height: 8),
        CheckboxListTile(
          value: _acknowledged,
          onChanged: _busy ? null : (v) => setState(() => _acknowledged = v ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: Text(_warning),
        ),
        if (_problem != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: Semantics(liveRegion: true,
              child: Text(_problem!, style: TextStyle(color: theme.colorScheme.error)))),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _busy ? null : _send,
          child: _busy
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
              : Text(tr('Envoyer la contestation')),
        ),
      ])),
    );
  }
}

/// What the server writes in place of the other person's words: each one writes to the assistance alone (K113).
const _forTheAssistance = '[texte réservé à l’assistance]';

/// How PersistentIncidentService opens the report of a client who did not answer, their phone elsewhere.
const _silence = 'Le client n’a pas répondu à la question « Es-tu bien arrivé ? ».';

/// One line of an incident's follow-up: who wrote it (a role, never a name) and what. Messages of the server (a refund
/// granted or refused, an amount taken from the earnings) are shown as they come.
///
/// Outside a payment dispute, « Sans suite » with an explanation is simply the service client's answer (simulated ride, 11
/// December 2026: « décision : Sans suite » read as a refusal under « Nous avons prévenu votre chauffeur »).
String incidentLine(IncidentMessage m, {String? category}) {
  if (m.text == _forTheAssistance) {
    final driver = m.authorRole == 'driver';
    return m.kind == 'contest' ? driver ? tr('Le chauffeur conteste la décision.') : tr('Le client conteste la décision.')
        : driver ? tr('Le chauffeur a écrit à l’assistance.') : tr('Le client a écrit à l’assistance.');
  }
  final who = switch (m.authorRole) {
    // Written by the server when nobody answered (1 January 2027): the client said nothing at all.
    _ when m.text?.startsWith(_silence) ?? false => 'Ouimoon',
    'client' => tr('Client'),
    'driver' => tr('Chauffeur'),
    'assistance' => tr('Assistance Ouimoon'),
    _ => 'Ouimoon',
  };
  final decision = incidentDecisions[m.decision];
  final text = m.text;
  if (m.kind == 'decision' && m.decision == 'no_action' && category != null && category != 'payment' && m.text != null) {
    return tr('{who} : {text}', {'who': who, 'text': text!});
  }
  if (m.kind == 'decision' && decision != null) {
    final line = tr('{who} – décision : {decision}', {'who': who, 'decision': decision});
    return text == null ? line : '$line · $text';
  }
  return tr('{who} : {text}', {'who': who, 'text': text ?? ''});
}

/// When the person will have an answer to a payment dispute still waiting for its first decision (founder, 6 December
/// 2026: a decision within 24 hours, rides and voyages alike): the deadline the server set, or « Réponse
/// sous 24 h » from a server that does not send it yet. Null for any other incident, once decided or contested, and once
/// the deadline has passed (never a promise already broken).
String? disputeAnswerText(IncidentView incident, DateTime now) {
  if (incident.category != 'payment' || incident.state != 'open') return null;
  final due = incident.decisionDueAt;
  if (due == null) return tr('Réponse sous 24\u202fh.');
  return now.isBefore(due) ? tr('Réponse au plus tard le {v1}.', {'v1': dayAndHourHere(due)}) : null;
}

/// One incident and its follow-up, with « Répondre » and, once decided, « Contester ». The same card in Voyages >
/// Incidents and in the detail of a trip in Activité. Closed by a final decision (review 8, M-1), neither: the card says
/// it is final and where to write.
class IncidentCard extends StatelessWidget {
  const IncidentCard({super.key, required this.incident, required this.onAnswer, this.busy = false});
  final IncidentView incident;
  final void Function(IncidentView incident, String kind) onAnswer;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final i = incident;
    final answer = disputeAnswerText(i, DateTime.now());
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${incidentCategories[i.category]} · ${i.decisionFinal ? tr('décision définitive')
          : switch (i.state) { 'open' => tr('en examen'), 'decided' => tr('décidé'), _ => tr('contesté') }}',
          style: theme.textTheme.titleSmall),
      if (i.reservationKind != null)
        Text(i.reservationKind == 'ride' ? tr('Course en ville') : tr('Voyage entre villes'),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      if (answer != null)
        Padding(padding: const EdgeInsets.only(top: 4), child: Text(answer, key: const Key('reponse-contestation'),
            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
      for (final m in i.messages) Padding(padding: const EdgeInsets.only(top: 6), child: Text(incidentLine(m, category: i.category))),
      if (i.decisionFinal)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(incidentFinalText(i), key: const Key('decision-definitive'),
            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)))
      else
        Wrap(spacing: 4, children: [
          TextButton(onPressed: busy ? null : () => onAnswer(i, 'reply'), child: Text(tr('Répondre'))),
          if (i.state == 'decided') TextButton(onPressed: busy ? null : () => onAnswer(i, 'contest'), child: Text(tr('Contester'))),
        ]),
    ])));
  }
}

/// A reply to the assistance, or a contest of its decision (1 to 1 000 characters).
class IncidentTextDialog extends StatefulWidget {
  const IncidentTextDialog({super.key, required this.title});
  final String title;
  @override
  State<IncidentTextDialog> createState() => _IncidentTextDialogState();
}

class _IncidentTextDialogState extends State<IncidentTextDialog> {
  final _text = TextEditingController();
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(controller: _text, maxLength: maxReportLength, maxLines: 4, onChanged: (_) => setState(() {}),
        decoration: InputDecoration(hintText: tr('Écris ton message ici'))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Fermer'))),
      FilledButton(onPressed: _text.text.trim().isEmpty ? null : () => Navigator.pop(context, _text.text.trim()), child: Text(tr('Envoyer'))),
    ],
  );
}

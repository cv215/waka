import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'account_sheet.dart';
import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'email_budget_page.dart' show doualaMoment;
import 'finance_page.dart' show francs;
import 'governance_pages.dart' show shortDate;
import 'incident_context.dart' show EmergencyLine;
import 'incident_context_page.dart';
import 'lost_item_returns.dart';
import 'models.dart';
import 'people_page.dart' show PersonSheetView;
import 'reply_choices.dart';
import 'silent_arrivals.dart' show SilentArrivals;
import 'support_mail.dart' show supportMailbox, writeFromSupport;
import 'unsettled_seats.dart';

Widget _command(IconData icon, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
  Icon(icon, size: 18), const SizedBox(width: 8),
  Flexible(child: Text(label, textAlign: TextAlign.center)),
]);

ButtonStyle _actionStyle({bool primary = false}) => TextButton.styleFrom(
    backgroundColor: primary ? AdminColors.ink : AdminColors.chip,
    foregroundColor: primary ? AdminColors.paper : AdminColors.ink,
    side: BorderSide.none,
    minimumSize: const Size(48, 52)); // as high as the other actions of the row


/// Founder, 6 December 2026: a payment dispute is decided within 24 hours. « À décider avant le … » at Douala's time, in
/// red with the words « délai dépassé » once the deadline has passed (the colour never carries it alone).
class DecisionDue extends StatelessWidget {
  const DecisionDue({super.key, required this.due, required this.overdue});
  final DateTime due;
  final bool overdue;
  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    return Text('À décider avant le ${doualaMoment(due)}, heure de Douala${overdue ? ' · délai dépassé' : ''}',
        style: overdue ? style?.copyWith(color: AdminColors.red, fontWeight: FontWeight.w700) : style);
  }
}

/// R12: requests about personal data, for a PRIVACY agent. Reading them is audited by the server;
/// closing records an outcome and a reason but deletes nothing by itself (procedure A05).
class PrivacyPage extends StatefulWidget {
  const PrivacyPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends State<PrivacyPage> {
  List<PrivacyItem>? _items;
  /// The addresses asked for on this screen, by request; empty when the account has none.
  final Map<String, String> _addresses = {};
  String? _message;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  Future<void> _load() async {
    final items = await s.api.privacyRequests(s.client!, s.clientRef, s.admin!);
    if (mounted) setState(() => _items = items);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await action();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _contact(PrivacyItem item) => _run(() async {
    final email = await s.api.privacyContact(s.client!, s.clientRef, s.admin!, item.requestId);
    if (mounted) setState(() => _addresses[item.requestId] = email ?? '');
  });

  Future<void> _answer(PrivacyItem item, String to) async {
    final sent = await writeFromSupport(context, s, to: to,
        subject: item.kind == 'access' ? 'Ta demande d’accès à tes données' : 'Ta demande de suppression de compte');
    if (sent && mounted) setState(() => _message = 'E-mail envoyé depuis $supportMailbox. Tu peux maintenant clôturer la demande.');
  }

  Future<void> _close(PrivacyItem item) async {
    final result = await showDialog<(String, String)>(context: context, builder: (_) => const _ClosureDialog());
    if (result == null) return;
    await _run(() async {
      await s.api.closePrivacyRequest(s.client!, s.clientRef, s.admin!, item.requestId, result.$1, result.$2);
      _message = 'Demande clôturée.';
      await _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final theme = Theme.of(context);
    return ListView(padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 14 : 22), children: [
      const AdminHeading('Demandes sur les données'),
      const SizedBox(height: 8),
      Text('Chaque lecture est journalisée.', style: theme.textTheme.bodySmall),
      const SizedBox(height: 8),
      const AdminNotice('Suppression traitée = compte fermé. Suppression après 30 jours sauf reconnexion, selon les règles de l’application.'),
      const SizedBox(height: 8),
      Text('Accès aux données · Réponds par e-mail avant clôture. Les adresses confirmées reçoivent un avis.',
          style: theme.textTheme.bodySmall),
      const SizedBox(height: 12),
      EmailDeletionCard(session: s),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
      const SizedBox(height: 12),
      if (items != null && items.isEmpty) const Text('Aucune demande.'),
      for (final item in items ?? const <PrivacyItem>[])
        Padding(padding: const EdgeInsets.only(bottom: 12), child: AdminPanel(children: [
          Text('${item.kind == 'access' ? 'Accès aux données' : 'Suppression'} · reçue le ${shortDate(item.receivedAt)}',
              style: theme.textTheme.titleSmall),
          Text([
            if (item.details != null) '« ${item.details} »',
            item.open ? 'À traiter' : 'Clôturée : ${item.outcome == 'completed' ? 'traitée' : 'refusée'} (${item.outcomeReason})',
          ].join('\n')),
          if (item.open) ...[
            if (_addresses[item.requestId] case final email?)
              if (email.isEmpty) const Text('Aucune adresse n’est lisible pour ce compte.')
              else ...[
                SelectableText(email),
                if (!s.canUseSupportMail) const Text('Fais répondre un agent de la boîte assistance.'),
              ],
            AdminActions(children: [
              if (_addresses[item.requestId] == null)
                OutlinedButton.icon(key: Key('contact-${item.requestId}'), onPressed: _busy ? null : () => _contact(item),
                    icon: const Icon(Icons.alternate_email), label: const Text('Voir l’adresse'))
              else if (_addresses[item.requestId] case final email? when s.canUseSupportMail && email.isNotEmpty)
                FilledButton.icon(onPressed: _busy ? null : () => _answer(item, email),
                    icon: const Icon(Icons.edit_outlined), label: const Text('Écrire')),
              TextButton(style: _actionStyle(), onPressed: _busy ? null : () => _close(item),
                  child: _command(Icons.task_alt, 'Clôturer')),
            ]),
          ],
        ])),
    ]);
  }
}

/// K46 (founder, 5 December 2026, « Code envoyé au compte »): a deletion asked by e-mail. The agent types the address;
/// Ouimoon sends a code to it. Until the person sends that code back, the agent learns nothing about the address, not
/// even whether an account uses it. Then the account is closed with the app's rules.
class EmailDeletionCard extends StatefulWidget {
  const EmailDeletionCard({super.key, required this.session});
  final AgentSession session;
  @override
  State<EmailDeletionCard> createState() => _EmailDeletionCardState();
}

class _EmailDeletionCardState extends State<EmailDeletionCard> {
  final _email = TextEditingController(), _code = TextEditingController();
  EmailDeletionStarted? _started;
  EmailDeletionOutcome? _outcome;
  String? _sentTo, _problem;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, {bool confirming = false}) async {
    if (_busy) return;
    setState(() { _busy = true; _problem = null; });
    try {
      await action();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _problem = _messageFor(problem, confirming));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _messageFor(Object problem, bool confirming) {
    if (problem is ApiProblem) {
      if (problem.code == 'EMAIL_INVALID' || (!confirming && problem.status == 400)) {
        return 'Vérifie l’adresse saisie, par exemple paul.etoa@gmail.com.';
      }
      if (confirming && problem.code == 'RESOURCE_NOT_FOUND') {
        return 'Demande introuvable : seul l’agent qui a envoyé le code peut la terminer, et jamais pour son propre compte.';
      }
      if (problem.code == 'SERVICE_UNAVAILABLE') return 'L’e-mail n’a pas pu partir. Réessaie dans quelques minutes.';
    }
    return messageFor(problem);
  }

  /// [again]: a new code to the same address, when the balance changed since the first one.
  void _send({bool again = false}) => _run(() async {
    final address = again ? _sentTo! : _email.text.trim();
    final started = await s.api.startEmailDeletion(s.client!, s.clientRef, s.admin!, address);
    if (!mounted) return;
    setState(() { _started = started; _sentTo = address; _outcome = null; _code.clear(); });
  });

  void _confirm() => _run(() async {
    final outcome = await s.api.confirmEmailDeletion(s.client!, s.clientRef, s.admin!, _started!.requestId,
        AgentSession.digitsOnly(_code.text));
    if (mounted) setState(() => _outcome = outcome);
  }, confirming: true);

  void _restart() => setState(() {
    _started = null; _outcome = null; _sentTo = null; _problem = null;
    _email.clear(); _code.clear();
  });

  static String _blockerText(String blocker, int? left) => switch (blocker) {
    'STAFF' => 'Cette personne fait partie de l’équipe Ouimoon : le fondateur retire d’abord ses accès à l’administration.',
    'RIDE_IN_PROGRESS' => 'Une course est en cours, en recherche ou pas encore réglée sur ce compte. Elle doit d’abord se terminer et être réglée, ou être annulée.',
    'VOYAGE_AHEAD' => 'Un voyage est à venir sur ce compte, réservé ou publié, ou une place payée n’est pas encore réglée. Il doit '
        'd’abord être annulé, ou passé et réglé (voir « Voyages à régler »).',
    'PAYMENT_IN_PROGRESS' => 'Un paiement ou un retrait est en cours sur ce compte. Réessaie dans quelques minutes avec le même code.',
    'MONEY_TO_WITHDRAW' => 'Il reste ${francs(left ?? 0)} sur ce compte, assez pour un retrait. Demande à la personne de les retirer '
        'depuis l’application, puis réessaie avec le même code.',
    'RENOUNCE_REQUIRED' => 'Le solde de ce compte a changé depuis l’envoi du code : il reste ${francs(left ?? 0)}. Envoie un nouveau '
        'code : son e-mail indique ce montant, et la personne y renonce en le renvoyant.',
    'SUSPENDED' => 'Ce compte est suspendu : vérifie d’abord pourquoi, avant toute suppression.',
    _ => 'Il reste de l’argent sur ce compte : seule la personne peut y renoncer.',
  };

  static String _day(DateTime value) {
    const months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre',
      'décembre'];
    final douala = value.toUtc().add(const Duration(hours: 1));
    return '${douala.day} ${months[douala.month - 1]} ${douala.year}';
  }

  @override
  Widget build(BuildContext context) {
    final started = _started, outcome = _outcome;
    final scheme = Theme.of(context).colorScheme;
    final closed = outcome != null && outcome.state != 'WAITING';
    final balanceChanged = outcome?.blocker == 'RENOUNCE_REQUIRED';
    return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Suppression demandée par e-mail', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 6),
      const Text('Adresse d’origine requise · Code à 6 chiffres valable 3 jours.'),
      const SizedBox(height: 6),
      Text('Sans ce code, l’existence du compte reste confidentielle.', style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 6),
      const AdminNotice('En renvoyant le code, la personne renonce au petit solde indiqué dans l’e-mail.'),
      const SizedBox(height: 8),
      if (started == null) ...[
        TextField(controller: _email, enabled: !_busy, keyboardType: TextInputType.emailAddress, autocorrect: false,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Adresse e-mail de la demande', hintText: 'paul.etoa@gmail.com')),
        const SizedBox(height: 8),
        FilledButton(onPressed: _busy || _email.text.trim().isEmpty ? null : _send,
            child: _command(Icons.send_outlined, 'Envoyer le code')),
      ] else ...[
        Text('Si un compte utilise $_sentTo, Ouimoon vient de lui envoyer un code, valable jusqu’au ${shortDate(started.expiresAt)}. '
            'Demande à la personne de te le renvoyer en réponse.'),
        if (!closed) ...[
          TextField(controller: _code, enabled: !_busy, keyboardType: TextInputType.number, onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Code renvoyé par la personne', hintText: '123456')),
          const SizedBox(height: 8),
          AdminActions(children: [
            if (balanceChanged)
              FilledButton(onPressed: _busy ? null : () => _send(again: true), child: _command(Icons.refresh, 'Envoyer un nouveau code'))
            else
              FilledButton(onPressed: _busy || AgentSession.digitsOnly(_code.text).length != 6 ? null : _confirm,
                  child: _command(Icons.person_off_outlined, 'Fermer le compte')),
            OutlinedButton.icon(onPressed: _busy ? null : _restart, icon: const Icon(Icons.add), label: const Text('Nouvelle demande')),
          ]),
        ],
        if (outcome != null && outcome.state == 'WAITING')
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(_blockerText(outcome.blocker!, outcome.leftXaf),
              style: TextStyle(color: scheme.error))),
        if (outcome != null && outcome.state == 'CLOSED')
          Text('Compte fermé. Il sera supprimé le ${_day(outcome.dueAt!)}. Date envoyée par e-mail. '
              'Une reconnexion avant cette date annule la suppression.'),
        if (outcome != null && outcome.state == 'ALREADY_CLOSING')
          Text('Ce compte est déjà fermé. Il sera supprimé le ${_day(outcome.dueAt!)}.'),
        if (closed) OutlinedButton.icon(onPressed: _restart, icon: const Icon(Icons.add), label: const Text('Nouvelle demande')),
      ],
      if (_problem != null) Padding(padding: const EdgeInsets.only(top: 8),
          child: Text(_problem!, style: TextStyle(color: scheme.error))),
    ])));
  }
}

class _ClosureDialog extends StatefulWidget {
  const _ClosureDialog();
  @override
  State<_ClosureDialog> createState() => _ClosureDialogState();
}

class _ClosureDialogState extends State<_ClosureDialog> {
  String _outcome = 'completed';
  final _reason = TextEditingController();
  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Clôturer la demande'),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      SegmentedButton<String>(
        segments: const [ButtonSegment(value: 'completed', label: Text('Traitée')), ButtonSegment(value: 'refused', label: Text('Refusée'))],
        selected: {_outcome},
        onSelectionChanged: (value) => setState(() => _outcome = value.first),
      ),
      TextField(controller: _reason, onChanged: (_) => setState(() {}),
          decoration: reasonDecoration('Motif (code en majuscules)', _reason.text, 'DEMANDE_TRAITEE')),
    ]),
    actions: [
      OutlinedButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close), label: const Text('Annuler')),
      FilledButton(
        onPressed: reasonPattern.hasMatch(_reason.text.trim()) ? () => Navigator.pop(context, (_outcome, _reason.text.trim())) : null,
        child: _command(Icons.task_alt, 'Clôturer'),
      ),
    ],
  );
}

/// ASSISTANCE: voyages whose boarding is locked after ten wrong codes; unlocking needs a reason.
class AssistancePage extends StatefulWidget {
  const AssistancePage({super.key, required this.session});
  final AgentSession session;
  @override
  State<AssistancePage> createState() => _AssistancePageState();
}

class _AssistancePageState extends State<AssistancePage> {
  List<LockedVoyage>? _voyages;
  List<AdminIncident>? _incidents;
  /// K82: which of these reports are an « Urgence », by incident.
  Map<String, EmergencyLine> _alerts = const {};
  String? _alertsMessage;
  /// K116: null when this server does not know the returns yet.
  List<AdminReturn>? _returns;
  /// One of them waits for a call or for the money, and no emergency does: they come before the reports, which can be many. Kept
  /// until the page is left, so that what has just been decided does not jump away.
  bool _returnsFirst = false;
  /// An « Urgence » is still open: the reports come first, before the clients who do not answer and the objects.
  bool _emergency = false;
  final _returnsKey = GlobalKey(), _silentKey = GlobalKey();
  final Map<String, String> _keys = {};
  final _reason = TextEditingController(text: 'PASSENGER_IDENTIFIED');
  /// [_incidentMessage] is shown under the incidents, [_message] under the locked voyages: each next to its action.
  String? _message, _incidentMessage;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _run(_load, incidents: true);
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final voyages = await s.api.lockedVoyages(s.client!, s.clientRef, s.admin!);
    final incidents = await s.api.incidents(s.client!, s.clientRef, s.admin!);
    var alerts = const <EmergencyLine>[];
    String? unread;
    try {
      alerts = await s.api.emergencyAlerts(s.client!, s.clientRef, s.admin!);
    } on ApiProblem catch (problem) {
      // The reports themselves are read: a server that does not know the alerts yet (404) has none.
      if (problem.status == 401) rethrow;
      if (problem.status != 404) unread = 'Les urgences n’ont pas pu être repérées dans cette liste : actualise.';
    }
    List<AdminReturn>? returns;
    try {
      returns = await s.api.returns(s.client!, s.clientRef, s.admin!);
    } on ResponseShapeError {
      // The reports and the emergencies are read all the same: nothing of the returns may hide them.
      unread = [?unread, 'Les retours d’objets n’ont pas pu être lus : actualise.'].join(' ');
    } on ApiProblem catch (problem) {
      if (problem.status == 401) rethrow;
      if (problem.status != 404) unread = [?unread, 'Les retours d’objets n’ont pas pu être lus : actualise.'].join(' ');
    }
    if (mounted) {
      setState(() {
        _voyages = voyages;
        _incidents = incidents;
        _alerts = {for (final alert in alerts) alert.incidentId: alert};
        _alertsMessage = unread;
        _returns = returns;
        _emergency = incidents.any((i) => i.state != 'decided' && _alerts.containsKey(i.incidentId));
        _returnsFirst = !_emergency && (_returnsFirst || (returns?.any((r) => r.waits) ?? false));
      });
    }
  }

  /// K86 (founder, 22 December 2026): « vérifie avec le chauffeur » had no way to know who drives. The sheet gives the
  /// name, the account and what may be done; the reading is written to the journal.
  Future<void> _openDriver(String voyageId) async {
    final String driver;
    try {
      driver = await s.api.lockedVoyageDriver(s.client!, s.clientRef, s.admin!, voyageId);
    } on ApiProblem catch (problem) {
      if (problem.status != 404) rethrow;
      if (mounted) setState(() => _message = 'Ce voyage n’est plus bloqué. Actualise la liste.');
      return;
    }
    if (!mounted) return;
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('Fiche')),
        body: SafeArea(top: false, child: PersonSheetView(session: s, accountId: driver))))));
  }

  /// K116: a voyage, a report from before, or a new attempt: the assistance asks the driver in the client's place.
  Future<void> _askReturn(AdminIncident incident) => _run(() async {
    try {
      await s.api.openReturn(s.client!, s.clientRef, s.admin!, incident.incidentId, reasonCode: 'DEMANDE_DU_CLIENT');
      await _load();
      _incidentMessage = 'Le chauffeur est prévenu : suis sa réponse dans « Objets à rapporter ».';
    } on ApiProblem catch (problem) {
      if (problem.status == 401) rethrow;
      _incidentMessage = returnMessageFor(problem);
    }
  }, incidents: true);

  Future<void> _run(Future<void> Function() action, {bool incidents = false}) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; _incidentMessage = null; });
    try {
      await action();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) {
        setState(() {
          if (incidents) {
            _incidentMessage = _messageFor(problem);
          } else {
            _message = messageFor(problem);
          }
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _messageFor(Object problem) => switch (problem is ApiProblem ? problem.code : null) {
    'REFUND_TOO_HIGH' => 'Montant trop élevé : on rend au plus ce que le client a payé, moins ce qui lui a déjà été rendu. Le maximum '
        'vient d’être relu : vérifie-le avant de recommencer.',
    'RESERVATION_NOT_ENDED' => 'Le trajet n’est pas encore terminé : rien n’est enregistré. Décide le remboursement après sa fin.',
    'REFUND_NOT_ALLOWED' => 'Un remboursement ne se décide que sur un litige de paiement : rien n’est enregistré. Choisis une autre '
        'décision.',
    'ACCOUNT_NOT_ACTIVE' => 'Le compte du client n’est pas actif (fermé, suspendu ou en cours de suppression) : aucun remboursement '
        'ne peut lui être décidé, rien n’est enregistré. Choisis une autre décision, ou réessaie quand son compte sera de nouveau actif.',
    'DRIVER_NOT_ACTIVE' => 'Le compte du chauffeur n’est pas actif : rien ne peut être repris sur ses gains, rien n’est enregistré. '
        'Réponds « Personne » à « Qui est en tort ? » (Ouimoon paie alors le remboursement), ou choisis une décision sans '
        'remboursement.',
    // Review 7, H1 (server limits of 6 December 2026): a text of 1 000 code points and 2 000 bytes at most; 20 decisions and
    // 32 000 bytes of text in all per incident.
    'TEXT_TOO_LONG' => 'Explication trop longue : 1\u202f000 caractères au plus (moins avec des émojis). Rien n’est enregistré : '
        'raccourcis-la, ou décide sans explication.',
    'MESSAGE_LIMIT_REACHED' => 'Cet incident a atteint sa limite de texte : rien n’est enregistré. Décide sans explication.',
    // Review 8, M-1 (founder, 6 December 2026): closed by a final decision, the agent's or the twentieth.
    'DECISION_FINAL' => 'Cet incident est déjà clos par une décision définitive : rien n’est enregistré. La liste vient d’être relue.',
    // Founder, 6 December 2026 (« Plus d’argent, le reste oui »): the payment of this reservation already has a final
    // decision; no money moves for it any more.
    'PAYMENT_DECISION_FINAL' => 'Le paiement de cette réservation a déjà reçu une décision définitive : aucun nouveau remboursement '
        'n’est possible, rien n’est enregistré. Choisis une décision sans remboursement : elle sera définitive.',
    // Only a reason code reserved to the server (SUPERSEDED) gets this answer from this route.
    'INVALID_REQUEST' when (problem as ApiProblem).status == 422 => reservedReasonMessage,
    _ => messageFor(problem),
  };

  Future<void> _decide(AdminIncident incident) async {
    final d = await showDialog<_Decision>(context: context, builder: (_) => _DecisionDialog(incident: incident));
    if (d == null) return;
    await _run(() async {
      final request = '${incident.incidentId}:${incident.version}:${d.decision}:${d.reasonCode}:${d.text}:${d.refundXaf}:${d.fault}'
          ':${d.definitive}';
      final key = _keys.putIfAbsent(request, randomKey);
      final AdminIncident decided;
      try {
        decided = await s.api.decideIncident(s.client!, s.clientRef, s.admin!, key, incident, d.decision, d.reasonCode, d.text,
            refundXaf: d.refundXaf, fault: d.fault, definitive: d.definitive);
      } on ApiProblem catch (problem) {
        // The bound may have moved (another refund was credited meanwhile): the maximum shown must be the server's. Closed
        // meanwhile (DECISION_FINAL): the list read again shows it.
        if (problem.code == 'REFUND_TOO_HIGH' || problem.code == 'DECISION_FINAL') {
          try {
            await _load();
          } on Object {
            // The refusal itself is what the agent needs to read.
          }
        }
        rethrow;
      }
      _keys.remove(request);
      final asked = d.definitive || incident.decisions + 1 >= maxIncidentDecisions;
      final refund = d.refundXaf == null ? null : '${francs(d.refundXaf!)} à rembourser, en attente de la finance.';
      // Founder, 6 December 2026 (« Plus d’argent, le reste oui »): the server closes a payment dispute whose reservation
      // already has a final decision on its payment, even unticked, and never with a refund; its answer says so.
      _incidentMessage = decided.decisionFinal && !asked
          ? 'Décision définitive enregistrée : le paiement de cette réservation avait déjà reçu une décision définitive, '
              'l’incident est clos.'
          : asked || decided.decisionFinal
              ? 'Décision définitive enregistrée : l’incident est clos.${refund == null ? '' : ' $refund'}'
              : refund == null ? 'Décision enregistrée.' : 'Décision enregistrée : $refund';
      await _load();
    }, incidents: true);
  }

  @override
  Widget build(BuildContext context) {
    final voyages = _voyages;
    final theme = Theme.of(context);
    final now = DateTime.now();
    String who(String role) => switch (role) {
      'client' => 'Client', 'driver' => 'Chauffeur', 'finance' => 'Finance', _ => 'Assistance' };
    final reports = _incidents;
    final compact = MediaQuery.sizeOf(context).width < 600;
    final back = [
      if (_returns case final returns?) ...[
        LostItemReturnsSection(key: _returnsKey, session: s, returns: returns, reload: _load),
        const Divider(height: 32),
      ],
    ];
    final silent = SilentArrivals(key: _silentKey, session: s);
    return ListView(padding: EdgeInsets.all(compact ? 14 : 22), children: [
      // First, unless someone calls for help: each of them leaves the list within the hour.
      if (!_emergency) silent,
      if (_returnsFirst) ...back,
      AdminHeading('Incidents', count: reports == null ? null : '${reports.length}',
        trailing: IconButton(tooltip: 'Actualiser', onPressed: _busy ? null : () => _run(_load, incidents: true),
            icon: const Icon(Icons.refresh))),
      const SizedBox(height: 8),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.lock_outline, color: AdminColors.mute, size: 17),
        const SizedBox(width: 8),
        Expanded(child: Text('Comptes et trajet · Noms visibles, lecture journalisée. Seule la finance rembourse.',
            style: theme.textTheme.bodySmall)),
      ]),
      const SizedBox(height: 12),
      if (_alertsMessage != null) AdminNotice(_alertsMessage!, urgent: true),
      if (_incidentMessage != null) Padding(padding: const EdgeInsets.only(top: 12),
          child: Semantics(liveRegion: true, child: Text(_incidentMessage!))),
      if (_incidents != null && _incidents!.isEmpty) const Text('Aucun incident.'),
      for (final i in reports ?? const <AdminIncident>[])
        Padding(padding: const EdgeInsets.only(bottom: 12), child: AdminPanel(children: [
          if (_alerts[i.incidentId] case final alert? when i.state != 'decided')
            AdminNotice('URGENCE · dernier appui ${doualaMoment(alert.lastAt)}, heure de Douala', urgent: true),
          Semantics(header: true, child: Text.rich(TextSpan(style: theme.textTheme.titleSmall, children: [
            TextSpan(text: '${reservationKindLabels[i.reservationKind]} · ${incidentCategoryLabels[i.category]}'),
            TextSpan(text: ' · ${i.decisionFinal ? 'Décidé (définitif)' : incidentStateLabels[i.state]}',
                style: TextStyle(color: i.category == 'safety' && i.state != 'decided' ? AdminColors.red : AdminColors.ink)),
            TextSpan(text: ' · version ${i.version}', style: theme.textTheme.bodySmall),
          ]))),
          if (i.decisionDueAt != null && i.state != 'decided') DecisionDue(due: i.decisionDueAt!, overdue: i.overdue(now)),
          if (i.paidXaf != null)
            Text('Payé par le client : ${francs(i.paidXaf!)} · déjà rendu : ${francs(i.alreadyRefundedXaf!)}',
                style: theme.textTheme.bodySmall),
          for (final (n, m) in i.messages.indexed)
            Container(
              decoration: BoxDecoration(border: Border(left: BorderSide(color: AdminColors.line, width: 2))),
              padding: const EdgeInsets.only(left: 10, top: 2, bottom: 2),
              child: Text(m.$2 == 'decision' ? '${who(m.$1)} · décision : ${incidentDecisionLabels[m.$3]}${m.$4 == null ? '' : ' · ${m.$4}'}'
                  : '${n == 0 && i.bySilence ? 'Ouimoon' : who(m.$1)} : ${m.$4 ?? ''}', style: theme.textTheme.bodyMedium),
            ),
          if (i.unseenByOther) const AdminNotice('L’autre personne a signalé un danger sur ce trajet : elle ne voit pas ce signalement et n’en est pas prévenue. '
              'Pour la joindre, réponds dans le sien. Ne le dis pas à l’auteur de ce signalement.', icon: Icons.visibility_off_outlined),
          if (!i.decisionFinal || i.reservationKind == 'ride') const Divider(height: 1),
          if (i.state != 'decided') TextButton(style: _actionStyle(primary: true),
              onPressed: _busy ? null : () => _decide(i), child: _command(Icons.gavel_outlined, 'Décider')),
          if (!i.decisionFinal || i.reservationKind == 'ride') AdminActions(minWidth: compact ? 130 : 215, children: [
            if (!i.decisionFinal)
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => IncidentContextPage(session: s, incidentId: i.incidentId, bySilence: i.bySilence))),
                icon: const Icon(Icons.route_outlined),
                label: Text(compact ? 'Trajet' : 'Voir les comptes et le trajet'),
              ),
            if (i.reservationKind == 'ride')
              OutlinedButton.icon(
                onPressed: () => showDialog<void>(context: context,
                    builder: (_) => RideMessagesDialog(session: s, incidentId: i.incidentId)),
                icon: const Icon(Icons.forum_outlined),
                label: Text(compact ? 'Messages' : 'Lire les messages de la course'),
              ),
            if (i.category == 'lost_item' && !i.unseenByOther && _returns != null && !_returns!.any((r) => r.incidentId == i.incidentId && (!r.over || r.state == 'delivered')))
              OutlinedButton.icon(onPressed: _busy ? null : () => _askReturn(i), icon: const Icon(Icons.assignment_return_outlined),
                  label: Text(compact ? 'Retour' : 'Demander le retour au chauffeur')),
          ]),
        ])),
      const SizedBox(height: 12),
      if (_emergency) silent,
      if (!_returnsFirst) ...back,
      UnsettledSeats(key: const ValueKey('voyages-a-regler'), session: s),
      const Divider(height: 32),
      AdminHeading('Voyages bloqués', count: voyages == null ? null : '${voyages.length}'),
      const SizedBox(height: 6),
      Text('Après 10 codes faux, vérifie avec le chauffeur avant de débloquer. Motif et déblocage journalisés.',
          style: theme.textTheme.bodySmall),
      const SizedBox(height: 12),
      // Rebuilt at each letter: « Débloquer » follows the code as it is typed.
      TextField(controller: _reason, onChanged: (_) => setState(() {}),
          decoration: reasonDecoration('Motif du déblocage (code)', _reason.text, 'VERIFIE_AVEC_CHAUFFEUR')),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
      const SizedBox(height: 12),
      if (voyages != null && voyages.isEmpty) const Text('Aucun voyage bloqué.'),
      for (final v in voyages ?? const <LockedVoyage>[])
        Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Voyage ${v.voyageId.substring(0, 8)} · départ ${shortDate(v.departureAt)}', style: theme.textTheme.titleSmall),
          Text('${v.failures} codes erronés', style: theme.textTheme.bodySmall),
          AdminActions(children: [
            TextButton(style: _actionStyle(), onPressed: _busy ? null : () => _run(() => _openDriver(v.voyageId)),
                child: _command(Icons.person_outline, 'Fiche du chauffeur')),
            TextButton(style: _actionStyle(primary: true),
              onPressed: _busy || !reasonPattern.hasMatch(_reason.text.trim()) ? null : () => _run(() async {
                await s.api.unlockVoyage(s.client!, s.clientRef, s.admin!, v.voyageId, _reason.text.trim());
                _message = 'Voyage débloqué.';
                await _load();
              }),
              child: _command(Icons.lock_open, 'Débloquer'),
            ),
          ]),
        ]))),
      const Divider(height: 32),
      // Founder, 19 December 2026 (« Les 4 corrections »): suspending an account, and lifting it.
      AccountSheetCard(key: const ValueKey('fiche-compte'), session: s),
    ]);
  }
}

/// What the agent decided; [refundXaf] and [fault] only for « Remboursement à étudier ». [definitive]: the agent closes
/// the incident with it (review 8, M-1).
class _Decision {
  const _Decision(this.decision, this.reasonCode, this.text, this.refundXaf, this.fault, this.definitive);
  final String decision, reasonCode;
  final String? text, fault;
  final int? refundXaf;
  final bool definitive;
}

class _DecisionDialog extends StatefulWidget {
  const _DecisionDialog({required this.incident});
  final AdminIncident incident;
  @override
  State<_DecisionDialog> createState() => _DecisionDialogState();
}

class _DecisionDialogState extends State<_DecisionDialog> {
  // The audience depends on the report. The chosen decision may still change,
  // so none of these lines announces an outcome or asks for a reply in a closed thread.
  bool get _confidential => const {'safety', 'cash_request'}.contains(widget.incident.category) || widget.incident.unseenByOther;
  List<ReplyOption> get _phrases {
    // Its author must not learn that a danger was reported: no sentence says who reads what.
    if (widget.incident.unseenByOther) {
      return const [ReplyOption('contact', 'Contacter l’assistance',
          'Pour toute précision, écris à $supportMailbox en indiquant la date du trajet.')];
    }
    if (_confidential) {
      return const [
        ReplyOption('visibility', 'Confidentialité',
            'L’autre personne du trajet ne voit ni ton signalement ni cette réponse.'),
        ReplyOption('security', 'Protéger tes codes',
            'Garde tes codes de connexion et de paiement pour toi.'),
        ReplyOption('contact', 'Contacter l’assistance',
            'Pour toute précision, écris à $supportMailbox en indiquant la date du trajet.'),
      ];
    }
    return [
      if (widget.incident.category == 'payment')
        const ReplyOption('payment', 'Vérifier le montant',
            'Pour vérifier le paiement, comparez le montant de la réservation avec celui du reçu.')
      else if (widget.incident.category == 'lost_item')
        const ReplyOption('return', 'Restituer un objet',
            'Si l’objet est retrouvé, l’assistance organise son retour : le transport est à la charge du client.')
      else if (widget.incident.category == 'vehicle')
        const ReplyOption('plate', 'Vérifier le véhicule',
            'Avant de monter, vérifiez que le véhicule correspond aux informations de la réservation.')
      else if (const {'delay', 'no_show_dispute'}.contains(widget.incident.category))
        const ReplyOption('meeting', 'Lieu et heure',
            'Vérifiez le lieu et l’heure de départ indiqués dans la réservation.'),
      const ReplyOption('privacy', 'Protéger les données',
          'Ne publiez ni coordonnées personnelles ni pièces d’identité dans le suivi du trajet.'),
      const ReplyOption('contact', 'Contacter l’assistance',
          'Pour toute précision, écrivez à $supportMailbox en indiquant la date du trajet.'),
    ];
  }

  String _decision = 'no_action';
  /// Never chosen in advance: the agent says who is at fault (E5).
  String? _fault;
  /// Review 8, M-1 (founder, 6 December 2026): never ticked in advance, except for the twentieth decision, always final.
  bool _definitive = false;
  bool get _last => widget.incident.decisions + 1 >= maxIncidentDecisions;
  final _reason = TextEditingController(), _text = TextEditingController(), _amount = TextEditingController();
  @override
  void dispose() {
    _reason.dispose();
    _text.dispose();
    _amount.dispose();
    super.dispose();
  }

  bool get _refund => _decision == 'refund_review';
  int? get _most => widget.incident.refundableXaf;

  /// Whole francs; spaces are allowed, as in « 1 500 ».
  int? get _typed {
    final digits = _amount.text.replaceAll(RegExp(r'\s'), '');
    return RegExp(r'^[0-9]{1,9}$').hasMatch(digits) ? int.parse(digits) : null;
  }

  String? get _amountError {
    if (_amount.text.trim().isEmpty) return null;
    final value = _typed, most = _most;
    if (value != null && value >= 1 && (most == null || value <= most)) return null;
    return most == null ? 'Un montant en francs, sans virgule, 1\u00a0F au moins.' : 'Un montant en francs, sans virgule, entre 1\u00a0F et ${francs(most)}.';
  }

  bool get _amountReady => _typed != null && _amountError == null;
  /// Everything already given back, or nothing paid through Ouimoon (second review, 6 December 2026): the maximum is 0
  /// and no amount can be sent.
  bool get _nothingLeft => _most != null && _most! <= 0;
  /// SUPERSEDED is the server's own reason (422 INVALID_REQUEST): the field never takes it.
  bool get _reserved => reservedReason(_reason.text.trim());

  bool get _valid => reasonPattern.hasMatch(_reason.text.trim()) && !_reserved &&
      (!_refund || (!_nothingLeft && _amountReady && _fault != null));

  /// Why « Enregistrer » waits, instead of a silent grey button.
  String? get _missing {
    if (!_refund || _nothingLeft) return null;
    final parts = [if (!_amountReady) 'le montant', if (_fault == null) 'qui est en tort'];
    return parts.isEmpty ? null : 'Pour enregistrer, indique ${parts.join(' et ')}.';
  }

  List<Widget> _refundFields(ThemeData theme) {
    final i = widget.incident, most = _most;
    if (_nothingLeft) {
      return [Padding(padding: const EdgeInsets.only(top: 8), child: Text(
          i.paidXaf == 0
              ? 'Le client n’a rien payé via Ouimoon pour cette réservation : un remboursement est impossible. Choisis une autre décision.'
              : 'Tout ce que le client a payé lui a déjà été rendu : un remboursement est impossible. Choisis une autre décision.',
          style: TextStyle(color: theme.colorScheme.error)))];
    }
    return [
      TextField(controller: _amount, keyboardType: TextInputType.number, onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Montant à rembourser (F)',
            helperText: most == null ? 'Au plus ce que le client a payé, moins ce qui lui a déjà été rendu.'
                : 'Au plus ${francs(most)} : ${francs(i.paidXaf!)} payés par le client, ${francs(i.alreadyRefundedXaf!)} déjà rendus.',
            helperMaxLines: 3,
            errorText: _amountError,
            errorMaxLines: 2,
          )),
      const SizedBox(height: 12),
      Text('Qui est en tort ?', style: theme.textTheme.titleSmall),
      RadioGroup<String>(groupValue: _fault, onChanged: (value) => setState(() => _fault = value), child: Column(children: [
        for (final e in refundFaultLabels.entries)
          RadioListTile<String>(value: e.key, contentPadding: EdgeInsets.zero, title: Text(e.value),
              subtitle: Text(e.key == 'driver' ? 'Sur ses gains, dans la limite de sa part. Ouimoon complète.' : 'Payé par Ouimoon.')),
      ])),
      Text('Aucun versement immédiat. La finance crédite le client ou refuse.', style: theme.textTheme.bodySmall),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final missing = _missing, allowed = widget.incident.refundAllowed;
    final reason = reasonDecoration('Motif (code)', _reason.text, 'AUCUN_MANQUEMENT');
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      title: const Text('Décision motivée'),
      contentPadding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
        Text('${reservationKindLabels[widget.incident.reservationKind]} · ${incidentCategoryLabels[widget.incident.category]}',
            style: theme.textTheme.titleSmall),
        if (widget.incident.decisionDueAt case final due?)
          DecisionDue(due: due, overdue: widget.incident.overdue(DateTime.now())),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _decision, isExpanded: true, decoration: const InputDecoration(labelText: 'Décision'),
          // Second review (6 December 2026): « Remboursement à étudier » only on a payment dispute (REFUND_NOT_ALLOWED).
          items: [
            for (final e in incidentDecisionLabels.entries)
              if (e.key != 'refund_review' || allowed) DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (value) => setState(() => _decision = value!),
        ),
        if (!allowed) Padding(padding: const EdgeInsets.only(top: 8), child: Text(
            'Pas de remboursement sur ce signalement : seul un litige de paiement peut en ouvrir un.', style: theme.textTheme.bodySmall)),
        // The server rejects the waiting request (SUPERSEDED) when a new decision is recorded: the agent knows it first.
        if (widget.incident.refundMayWait) const Padding(padding: EdgeInsets.only(top: 8), child: AdminNotice(
            'Un remboursement attend encore la finance : cette nouvelle décision le remplace, il ne sera pas versé.')),
        const SizedBox(height: 12),
        if (_refund) ...[..._refundFields(theme), const Divider(height: 24)],
        TextField(controller: _reason, onChanged: (_) => setState(() {}),
            decoration: _reserved ? reason.copyWith(errorText: reservedReasonMessage) : reason),
        // One touch fills a usual reason for this kind of report (simulated ride, 11 December 2026).
        if (incidentReasonSuggestions[widget.incident.category] case final suggestions?)
          Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, runSpacing: 4, children: [
            for (final e in suggestions.entries)
              ChoiceChip(label: Text(e.value), selected: _reason.text.trim() == e.key,
                  onSelected: (_) => setState(() => _reason.text = e.key)),
          ])),
        const SizedBox(height: 10),
        TextField(controller: _text, maxLength: 1000, maxLines: 3,
            // The other person never sees a report of danger or of cash asked (founder, 12 December 2026).
            decoration: _confidential
                ? const InputDecoration(labelText: 'Explication lue par la personne qui a signalé (facultative)',
                    helperText: 'L’autre personne du trajet ne voit ni ce signalement, ni cette explication.', helperMaxLines: 8)
                : const InputDecoration(labelText: 'Explication lue par les deux parties (facultative)',
                    helperText: 'Le client et le chauffeur la lisent dans le suivi de cette course. Ils ne lisent pas ce que l’autre t’a écrit : '
                        'transmets ce qui est utile, sans numéro ni adresse.', helperMaxLines: 8)),
        const SizedBox(height: 8),
        ReplyChoices(id: 'incident', title: 'Ajouter des phrases', controller: _text, maxLength: 1000, maxBytes: 2000,
            enabled: true, onChanged: () => setState(() {}), options: _phrases),
        CheckboxListTile(
          key: const Key('decision-definitive'), contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading,
          value: _last || _definitive, onChanged: _last ? null : (value) => setState(() => _definitive = value ?? false),
          title: const Text('Décision définitive'),
          subtitle: Text(_last
              ? 'C’est la ${maxIncidentDecisions}e décision de cet incident : elle est définitive.'
              : 'Clôture sans réponse, contestation ni nouvelle décision possible.'),
        ),
        if (missing != null) Text(missing, style: theme.textTheme.bodySmall),
      ])),
      actions: [
        OutlinedButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close), label: const Text('Annuler')),
        FilledButton(
          onPressed: _valid
              ? () => Navigator.pop(context, _Decision(_decision, _reason.text.trim(),
                  _text.text.trim().isEmpty ? null : _text.text.trim(), _refund ? _typed : null, _refund ? _fault : null,
                  _definitive && !_last))
              : null,
          child: _command(Icons.check, 'Enregistrer'),
        ),
      ],
    );
  }
}

/// A reason code field that always says how to write it, and why its button waits, instead of a silent grey button.
InputDecoration reasonDecoration(String label, String text, String example) {
  final value = text.trim();
  return InputDecoration(
    labelText: label,
    helperText: 'En majuscules, sans espace ni accent, par exemple $example.',
    helperMaxLines: 3,
    errorText: value.isEmpty || reasonPattern.hasMatch(value)
        ? null
        : 'Majuscules, chiffres et _ seulement, 3 caractères au moins (par exemple $example).',
    errorMaxLines: 2,
  );
}

/// « Écran de lecture » (founder, 9 December 2026): the messages of the city ride a report is about. The agent first
/// confirms that the reading serves this report; the server writes every reading (the list and each photo) to the audit
/// journal. Roles only: never a name, a number or an address.
class RideMessagesDialog extends StatefulWidget {
  const RideMessagesDialog({super.key, required this.session, required this.incidentId});
  final AgentSession session;
  final String incidentId;
  @override
  State<RideMessagesDialog> createState() => _RideMessagesDialogState();
}

class _RideMessagesDialogState extends State<RideMessagesDialog> {
  List<ReviewMessage>? _messages;
  /// Null: not read (an older server, or a refusal); the messages show all the same, and the screen says so.
  List<ReviewCall>? _calls;
  final Map<String, Future<Uint8List>> _photos = {};
  bool _busy = false;
  String? _error;
  AgentSession get s => widget.session;

  static String _problem(Object error) => switch (error) {
    ApiProblem(status: 403) => 'Cette lecture est réservée au service client (fonction Assistance).',
    ApiProblem(status: 404) => 'Aucun message pour ce signalement : ce n’est pas une course en ville, tu es l’une des deux parties, '
        'ou les messages ont été effacés (90 jours).',
    ApiProblem(status: 401) => 'Ta session d’administration a expiré : reconnecte-toi.',
    _ => 'Pas de réponse du serveur. Réessaie.',
  };

  Future<void> _read() async {
    setState(() { _busy = true; _error = null; });
    try {
      final messages = await s.api.rideMessages(s.client!, s.clientRef, s.admin!, widget.incidentId);
      List<ReviewCall>? calls;
      try { calls = await s.api.rideCalls(s.client!, s.clientRef, s.admin!, widget.incidentId); } catch (_) { }
      if (mounted) setState(() { _messages = messages; _calls = calls; });
    } catch (error) {
      if (mounted) setState(() => _error = _problem(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _photo(String messageId) {
    final photo = s.api.rideMessagePhoto(s.client!, s.clientRef, s.admin!, widget.incidentId, messageId);
    // A refusal arrives through the FutureBuilder below, even if it comes before the next frame.
    photo.ignore();
    setState(() { _photos[messageId] = photo; });
  }

  static String _who(String by) => by == 'client' ? 'Client' : 'Chauffeur';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final messages = _messages, calls = _calls;
    // Messages and calls as they happened.
    final said = <(DateTime, ReviewMessage?, ReviewCall?)>[
      for (final m in messages ?? const <ReviewMessage>[]) (m.at, m, null),
      for (final c in calls ?? const <ReviewCall>[]) (c.at, null, c),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return AlertDialog(
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 568),
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      title: const Text('Messages et appels de la course'),
      content: SizedBox(width: 520, child: messages == null
          ? SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Lecture réservée à ce signalement. Chaque lecture et photo ouverte est journalisée avec ton compte et l’heure.'),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 12),
                  child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)))),
            ]))
          : said.isEmpty
              ? Text(calls == null ? 'Aucun message. Les appels ne se lisent pas pour le moment : ferme et réessaie.'
                  : 'Les deux parties ne se sont ni écrit ni appelées.')
              : ListView(shrinkWrap: true, children: [
                  if (calls == null) Text('Les appels ne se lisent pas pour le moment : ferme et réessaie.', style: theme.textTheme.bodySmall)
                  else if (calls.isNotEmpty) Text('Les appels ne sont jamais enregistrés : seulement l’heure, la durée et la fin.', style: theme.textTheme.bodySmall),
                  for (final (at, m, c) in said)
                    if (c != null) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Padding(padding: const EdgeInsets.only(top: 2, right: 8), child: Icon(c.seconds > 0 ? Icons.call_outlined : Icons.phone_missed_outlined, size: 20)),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${_who(c.by)} · ${doualaMoment(at)}', style: theme.textTheme.labelMedium), Text(c.said),
                      ])),
                    ]))
                    else if (m != null) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${_who(m.by)} · ${doualaMoment(m.at)}', style: theme.textTheme.labelMedium),
                        if (m.kind == 'text') SelectableText(m.text ?? '')
                        else if (_photos[m.messageId] == null)
                          SizedBox(width: double.infinity, child: OutlinedButton.icon(onPressed: () => _photo(m.messageId),
                              icon: const Icon(Icons.photo_outlined), label: const Text('Voir la photo')))
                        else FutureBuilder<Uint8List>(future: _photos[m.messageId], builder: (context, shot) =>
                            shot.hasError ? Text(_problem(shot.error!), style: TextStyle(color: theme.colorScheme.error))
                            : !shot.hasData ? const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator())
                            : ConstrainedBox(constraints: const BoxConstraints(maxHeight: 320),
                                child: Image.memory(shot.data!, fit: BoxFit.contain,
                                    semanticLabel: 'Photo envoyée par le ${m.by == 'client' ? 'client' : 'chauffeur'}'))),
                      ])),
                ])),
      actions: [
        OutlinedButton.icon(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close),
            label: Text(messages == null ? 'Annuler' : 'Fermer')),
        if (messages == null)
          FilledButton(onPressed: _busy ? null : _read, child: _command(Icons.forum_outlined, _busy ? 'Lecture…' : 'Lire les messages')),
      ],
    );
  }
}

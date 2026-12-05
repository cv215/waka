import 'package:flutter/material.dart';

import 'admin_api.dart' show ApiProblem;
import 'agent_session.dart';
import 'finance_page.dart' show francs;
import 'governance_pages.dart' show shortDate;
import 'models.dart';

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
    return ListView(padding: const EdgeInsets.all(24), children: [
      Text('Demandes sur les données', style: Theme.of(context).textTheme.headlineSmall),
      const Text('Chaque lecture d’une demande est inscrite au journal. Clôturer une demande de suppression en « traitée » '
          'ferme le compte, avec les mêmes règles que dans l’application : il est supprimé 30 jours plus tard, sauf si la '
          'personne se reconnecte avant.'),
      const SizedBox(height: 12),
      EmailDeletionCard(session: s),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
      const SizedBox(height: 12),
      if (items != null && items.isEmpty) const Text('Aucune demande.'),
      for (final item in items ?? const <PrivacyItem>[])
        Card(child: ListTile(
          title: Text('${item.kind == 'access' ? 'Accès aux données' : 'Suppression'} · reçue le ${shortDate(item.receivedAt)}'),
          subtitle: Text([
            if (item.details != null) '« ${item.details} »',
            item.open ? 'À traiter' : 'Clôturée : ${item.outcome == 'completed' ? 'traitée' : 'refusée'} (${item.outcomeReason})',
          ].join('\n')),
          trailing: item.open ? TextButton(onPressed: _busy ? null : () => _close(item), child: const Text('Clôturer')) : null,
        )),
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
    'RIDE_IN_PROGRESS' => 'Une course est en cours ou en recherche sur ce compte. Elle doit d’abord se terminer ou être annulée.',
    'VOYAGE_AHEAD' => 'Un voyage est à venir sur ce compte, réservé ou publié. Il doit d’abord être annulé ou passé.',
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
      const Text('Saisis l’adresse d’où vient la demande. Ouimoon y envoie un code à 6 chiffres, valable 3 jours. Tant que la '
          'personne ne t’a pas renvoyé ce code, tu ne sais rien de cette adresse, pas même si un compte l’utilise. S’il reste un '
          'petit solde, l’e-mail en donne le montant : en renvoyant le code, la personne y renonce.'),
      const SizedBox(height: 8),
      if (started == null) ...[
        TextField(controller: _email, enabled: !_busy, keyboardType: TextInputType.emailAddress, autocorrect: false,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Adresse e-mail de la demande', hintText: 'paul.etoa@gmail.com')),
        const SizedBox(height: 8),
        Align(alignment: Alignment.centerLeft, child: FilledButton(
            onPressed: _busy || _email.text.trim().isEmpty ? null : _send, child: const Text('Envoyer le code'))),
      ] else ...[
        Text('Si un compte utilise $_sentTo, Ouimoon vient de lui envoyer un code, valable jusqu’au ${shortDate(started.expiresAt)}. '
            'Écris à la personne qu’elle va le recevoir et qu’elle doit te le renvoyer en réponse.'),
        if (!closed) ...[
          TextField(controller: _code, enabled: !_busy, keyboardType: TextInputType.number, onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Code renvoyé par la personne', hintText: '123456')),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            if (balanceChanged)
              FilledButton(onPressed: _busy ? null : () => _send(again: true), child: const Text('Envoyer un nouveau code'))
            else
              FilledButton(onPressed: _busy || AgentSession.digitsOnly(_code.text).length != 6 ? null : _confirm,
                  child: const Text('Fermer le compte')),
            TextButton(onPressed: _busy ? null : _restart, child: const Text('Nouvelle demande')),
          ]),
        ],
        if (outcome != null && outcome.state == 'WAITING')
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(_blockerText(outcome.blocker!, outcome.leftXaf),
              style: TextStyle(color: scheme.error))),
        if (outcome != null && outcome.state == 'CLOSED')
          Text('Compte fermé. Il sera supprimé le ${_day(outcome.dueAt!)}. La personne a reçu un e-mail avec cette date ; si '
              'elle se reconnecte avant, la suppression est annulée.'),
        if (outcome != null && outcome.state == 'ALREADY_CLOSING')
          Text('Ce compte est déjà fermé. Il sera supprimé le ${_day(outcome.dueAt!)}.'),
        if (closed) Align(alignment: Alignment.centerLeft,
            child: TextButton(onPressed: _restart, child: const Text('Nouvelle demande'))),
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
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
      FilledButton(
        onPressed: reasonPattern.hasMatch(_reason.text.trim()) ? () => Navigator.pop(context, (_outcome, _reason.text.trim())) : null,
        child: const Text('Clôturer'),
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
  final Map<String, String> _keys = {};
  final _reason = TextEditingController(text: 'PASSENGER_IDENTIFIED');
  String? _message;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final voyages = await s.api.lockedVoyages(s.client!, s.clientRef, s.admin!);
    final incidents = await s.api.incidents(s.client!, s.clientRef, s.admin!);
    if (mounted) setState(() { _voyages = voyages; _incidents = incidents; });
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

  Future<void> _decide(AdminIncident incident) async {
    final result = await showDialog<(String, String, String?)>(context: context, builder: (_) => const _DecisionDialog());
    if (result == null) return;
    await _run(() async {
      final request = '${incident.incidentId}:${incident.version}:${result.$1}:${result.$2}:${result.$3}';
      final key = _keys.putIfAbsent(request, randomKey);
      await s.api.decideIncident(s.client!, s.clientRef, s.admin!, key, incident, result.$1, result.$2, result.$3);
      _keys.remove(request);
      _message = 'Décision enregistrée.';
      await _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final voyages = _voyages;
    String who(String role) => switch (role) { 'client' => 'Client', 'driver' => 'Chauffeur', _ => 'Assistance' };
    return ListView(padding: const EdgeInsets.all(24), children: [
      Text('Incidents', style: Theme.of(context).textTheme.headlineSmall),
      const Text('Les identités des parties ne sont jamais affichées. Une décision ne déplace aucun argent : un remboursement '
          'passe par la finance.'),
      if (_incidents != null && _incidents!.isEmpty) const Text('Aucun incident.'),
      for (final i in _incidents ?? const <AdminIncident>[])
        Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${incidentCategoryLabels[i.category]} · ${incidentStateLabels[i.state]} · version ${i.version}', style: Theme.of(context).textTheme.titleSmall),
          for (final m in i.messages)
            Text(m.$2 == 'decision' ? '${who(m.$1)} · décision : ${incidentDecisionLabels[m.$3]}${m.$4 == null ? '' : ' · ${m.$4}'}'
                : '${who(m.$1)} : ${m.$4 ?? ''}'),
          if (i.state != 'decided')
            Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: _busy ? null : () => _decide(i), child: const Text('Décider'))),
        ]))),
      const Divider(height: 32),
      Text('Voyages bloqués', style: Theme.of(context).textTheme.headlineSmall),
      const Text('Après 10 codes d’embarquement faux, un voyage est bloqué. Vérifie la situation avec le chauffeur, '
          'puis débloque avec un motif : l’action est inscrite au journal.'),
      const SizedBox(height: 12),
      // Rebuilt at each letter: « Débloquer » follows the code as it is typed.
      TextField(controller: _reason, onChanged: (_) => setState(() {}),
          decoration: reasonDecoration('Motif du déblocage (code)', _reason.text, 'VERIFIE_AVEC_CHAUFFEUR')),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
      const SizedBox(height: 12),
      if (voyages != null && voyages.isEmpty) const Text('Aucun voyage bloqué.'),
      for (final v in voyages ?? const <LockedVoyage>[])
        Card(child: ListTile(
          title: Text('Voyage ${v.voyageId.substring(0, 8)} · départ ${shortDate(v.departureAt)}'),
          subtitle: Text('${v.failures} codes erronés'),
          trailing: TextButton(
            onPressed: _busy || !reasonPattern.hasMatch(_reason.text.trim()) ? null : () => _run(() async {
              await s.api.unlockVoyage(s.client!, s.clientRef, s.admin!, v.voyageId, _reason.text.trim());
              _message = 'Voyage débloqué.';
              await _load();
            }),
            child: const Text('Débloquer'),
          ),
        )),
    ]);
  }
}

class _DecisionDialog extends StatefulWidget {
  const _DecisionDialog();
  @override
  State<_DecisionDialog> createState() => _DecisionDialogState();
}

class _DecisionDialogState extends State<_DecisionDialog> {
  String _decision = 'no_action';
  final _reason = TextEditingController(), _text = TextEditingController();
  @override
  void dispose() {
    _reason.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Décision motivée'),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      DropdownButtonFormField<String>(
        initialValue: _decision, isExpanded: true, decoration: const InputDecoration(labelText: 'Décision'),
        items: [for (final e in incidentDecisionLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
        onChanged: (value) => setState(() => _decision = value!),
      ),
      TextField(controller: _reason, onChanged: (_) => setState(() {}),
          decoration: reasonDecoration('Motif (code)', _reason.text, 'AUCUN_MANQUEMENT')),
      TextField(controller: _text, maxLength: 1000, maxLines: 3,
          decoration: const InputDecoration(labelText: 'Explication lue par les deux parties (facultative)')),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
      FilledButton(
        onPressed: reasonPattern.hasMatch(_reason.text.trim())
            ? () => Navigator.pop(context, (_decision, _reason.text.trim(), _text.text.trim().isEmpty ? null : _text.text.trim()))
            : null,
        child: const Text('Enregistrer'),
      ),
    ],
  );
}

/// A reason code field that always says how to write it, and why its button waits, instead of a silent grey button.
InputDecoration reasonDecoration(String label, String text, String example) {
  final value = text.trim();
  return InputDecoration(
    labelText: label,
    helperText: 'En majuscules, sans espace ni accent, par exemple $example.',
    helperMaxLines: 2,
    errorText: value.isEmpty || reasonPattern.hasMatch(value)
        ? null
        : 'Majuscules, chiffres et _ seulement, 3 caractères au moins (par exemple $example).',
    errorMaxLines: 2,
  );
}

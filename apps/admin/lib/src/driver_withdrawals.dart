import 'package:flutter/material.dart';

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'models.dart';
import 'pages.dart' show ReviewPage;
import 'tasks.dart' show TaskRow, Urgency, waited, waitedShort;

/// Founder, 13 December 2026: the queue stays shared. An examiner never removes an approved driver alone: he asks, with
/// a reason; the chief examiner, the deputy or the super administrator accepts or refuses, never the one who asked.
/// Accepted, the driver no longer receives rides; nothing is deleted and he may send a new file.
const withdrawalReasons = {
  'FAUX_DOCUMENTS': 'Faux papiers ou fraude au dossier',
  'CONDUITE_DANGEREUSE': 'Conduite dangereuse',
  'PLAINTES_REPETEES': 'Plaintes répétées de clients',
  'COMPORTEMENT_INACCEPTABLE': 'Comportement inacceptable (violence, harcèlement)',
  'VEHICULE_NON_CONFORME': 'Véhicule non conforme',
  'PAIEMENT_HORS_APPLI': 'Paiements hors de l’application',
  'DEMANDE_DU_CHAUFFEUR': 'Demande du chauffeur',
  'AUTRE': 'Autre motif (à préciser)',
};

const withdrawalRefusals = {
  'MOTIF_INSUFFISANT': 'Motif insuffisant',
  'AVERTISSEMENT_SUFFIT': 'Un avertissement suffit',
  'ERREUR_DE_CHAUFFEUR': 'Erreur : ce n’est pas le bon chauffeur',
  'AUTRE': 'Autre raison',
};

/// One request, as the server gives it to an examiner.
class Withdrawal {
  const Withdrawal({required this.withdrawalId, required this.applicationId, required this.driverAccountId,
      required this.category, required this.reasonCode, required this.details, required this.requestedAt, required this.mine,
      required this.state, required this.decidedAt, required this.decisionReason, required this.mayDecide,
      required this.upcomingVoyages, required this.upcomingPassengers, required this.replay});
  final String withdrawalId, applicationId, driverAccountId, category, reasonCode, details, state;
  final DateTime requestedAt;
  final DateTime? decidedAt;
  final String? decisionReason;
  final bool mine, mayDecide, replay;
  final int upcomingVoyages, upcomingPassengers;

  factory Withdrawal.parse(Object? value) {
    final m = exact(value, {'withdrawalId', 'applicationId', 'driverAccountId', 'category', 'reasonCode', 'details',
      'requestedAt', 'mine', 'state', 'decidedAt', 'decisionReason', 'mayDecide', 'upcomingVoyages', 'upcomingPassengers', 'replay'});
    final state = m['state'], details = m['details'], reason = m['reasonCode'], refusal = m['decisionReason'];
    if (!{'pending', 'accepted', 'refused'}.contains(state) || !{'taxi', 'private'}.contains(m['category'])
        || !withdrawalReasons.containsKey(reason) || details is! String || details.isEmpty || details.runes.length > 500
        || (refusal != null && !withdrawalRefusals.containsKey(refusal)) || (state == 'refused') != (refusal != null)
        || m['mine'] is! bool || m['mayDecide'] is! bool || m['replay'] is! bool
        || m['upcomingVoyages'] is! int || m['upcomingPassengers'] is! int || (m['upcomingVoyages'] as int) < 0
        || (m['upcomingPassengers'] as int) < 0) {
      throw const ResponseShapeError();
    }
    final decidedAt = optionalInstant(m['decidedAt']);
    if ((state == 'pending') != (decidedAt == null) || (state != 'pending' && m['mayDecide'] == true)) throw const ResponseShapeError();
    return Withdrawal(withdrawalId: uuid(m['withdrawalId']), applicationId: uuid(m['applicationId']),
        driverAccountId: uuid(m['driverAccountId']), category: m['category'] as String, reasonCode: reason as String,
        details: details, requestedAt: instant(m['requestedAt']), mine: m['mine'] as bool, state: state as String,
        decidedAt: decidedAt, decisionReason: refusal as String?, mayDecide: m['mayDecide'] as bool,
        upcomingVoyages: m['upcomingVoyages'] as int, upcomingPassengers: m['upcomingPassengers'] as int, replay: m['replay'] as bool);
  }

  static List<Withdrawal> parseList(Object? value) {
    if (value is! List || value.length > 220) throw const ResponseShapeError();
    final list = List<Withdrawal>.unmodifiable(value.map(Withdrawal.parse));
    if (list.map((w) => w.withdrawalId).toSet().length != list.length) throw const ResponseShapeError();
    return list;
  }
}

/// An approved driver of the list.
class ApprovedDriver {
  const ApprovedDriver(this.applicationId, this.accountId, this.category, this.submittedAt, this.withdrawalPending);
  final String applicationId, accountId, category;
  final DateTime submittedAt;
  final bool withdrawalPending;
}

class ApprovedDriversPage {
  const ApprovedDriversPage(this.items, this.next);
  final List<ApprovedDriver> items;
  final String? next;
  factory ApprovedDriversPage.parse(Object? value) {
    final m = exact(value, {'items', 'next'});
    final items = m['items'];
    if (items is! List || items.length > 50) throw const ResponseShapeError();
    return ApprovedDriversPage(List.unmodifiable(items.map((item) {
      final d = exact(item, {'applicationId', 'accountId', 'category', 'submittedAt', 'withdrawalPending'});
      if (!{'taxi', 'private'}.contains(d['category']) || d['withdrawalPending'] is! bool) throw const ResponseShapeError();
      return ApprovedDriver(uuid(d['applicationId']), uuid(d['accountId']), d['category'] as String, instant(d['submittedAt']),
          d['withdrawalPending'] as bool);
    })), pageCursor(m['next']));
  }
}

String _category(String code) => code == 'taxi' ? 'taxi' : 'voiture personnelle';

String _problem(Object problem) {
  if (problem is ApiProblem && problem.code == 'CONFLICT_OF_INTEREST') {
    return 'Tu ne peux pas décider de ta propre demande, ni d’une demande qui te concerne : un autre décideur s’en charge.';
  }
  return messageFor(problem);
}

/// Asks with a reason and a text, then sends; returns the request, or null when cancelled. The text and the reason are
/// written to the journal; the key makes a second click harmless.
Future<Withdrawal?> askWithdrawal(BuildContext context, AgentSession s, String applicationId) =>
    showDialog<Withdrawal>(context: context, builder: (_) => _AskWithdrawal(session: s, applicationId: applicationId));

class _AskWithdrawal extends StatefulWidget {
  const _AskWithdrawal({required this.session, required this.applicationId});
  final AgentSession session;
  final String applicationId;
  @override
  State<_AskWithdrawal> createState() => _AskWithdrawalState();
}

class _AskWithdrawalState extends State<_AskWithdrawal> {
  /// One key for this dialog: a second click, or a retry after a lost answer, gives the same request back.
  final _key = randomKey();
  final _text = TextEditingController();
  String? _reason, _error;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() { _busy = true; _error = null; });
    try {
      final asked = await s.api.requestWithdrawal(s.client!, s.clientRef, s.admin!, widget.applicationId, _key, _reason!, _text.text);
      if (mounted) Navigator.pop(context, asked);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() { _busy = false; _error = _problem(problem); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = _text.text.trim().runes.length;
    final ready = _reason != null && count >= 1 && count <= 500 && !_busy;
    return AlertDialog(
      title: const Text('Demander le retrait de ce chauffeur'),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Tu ne retires pas le chauffeur toi-même : ta demande va au chef examinateur et aux administrateurs, '
              'qui l’acceptent ou la refusent. S’ils acceptent, il ne reçoit plus de courses. Rien n’est effacé, et il '
              'pourra déposer un nouveau dossier.'),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            key: const Key('withdrawal-reason'),
            initialValue: _reason,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Motif'),
            items: [for (final e in withdrawalReasons.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: _busy ? null : (value) => setState(() => _reason = value),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('withdrawal-details'),
            controller: _text,
            enabled: !_busy,
            minLines: 3,
            maxLines: 6,
            maxLength: 500,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Ce qui s’est passé',
                hintText: 'Par exemple : trois clients signalent des excès de vitesse sur l’axe Douala–Yaoundé cette semaine.'),
          ),
          Text('Ton nom, l’heure, le motif et ce texte sont inscrits au journal.', style: Theme.of(context).textTheme.bodySmall),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 12),
              child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: AdminColors.red)))),
        ],
      ))),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(key: const Key('withdrawal-send'), onPressed: ready ? _send : null,
            child: Text(_busy ? 'Envoi…' : 'Envoyer la demande')),
      ],
    );
  }
}

/// The approved drivers, a page at a time, or one driver found by the account identifier he reads in his app.
class ApprovedDriversList extends StatefulWidget {
  const ApprovedDriversList({super.key, required this.session});
  final AgentSession session;
  @override
  State<ApprovedDriversList> createState() => _ApprovedDriversListState();
}

class _ApprovedDriversListState extends State<ApprovedDriversList> {
  final _search = TextEditingController();
  final List<ApprovedDriver> _items = [];
  String? _next, _error, _account;
  bool _loading = false, _loaded = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({required bool reset}) async {
    setState(() { _loading = true; _error = null; });
    try {
      final page = await s.api.approvedDrivers(s.client!, s.clientRef, s.admin!, after: reset ? null : _next, account: _account);
      if (!mounted) return;
      setState(() {
        if (reset) _items.clear();
        _items.addAll(page.items);
        _next = page.next;
        _loaded = true;
      });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = messageFor(problem));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _find() {
    final value = _search.text.trim().toLowerCase();
    if (value.isNotEmpty && !uuidPattern.hasMatch(value)) {
      setState(() => _error = 'Colle l’identifiant complet du compte, par exemple 3f2a8c1e-5b7d-4e9a-8c21-0d6f4b9e7a13.');
      return;
    }
    _account = value.isEmpty ? null : value;
    _load(reset: true);
  }

  Future<void> _ask(ApprovedDriver driver) async {
    final asked = await askWithdrawal(context, s, driver.applicationId);
    if (asked == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Demande envoyée au chef examinateur et aux administrateurs.')));
    await _load(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, now = DateTime.now();
    final side = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(title: const Text('Chauffeurs approuvés')),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 16, side, 32), children: [
        Text('Les plus anciens en tête, 50 par page. Pour un chauffeur précis, colle l’identifiant de compte qu’il lit dans '
            'son application (Compte > Mon identifiant).', style: text.bodySmall),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: TextField(key: const Key('approved-search'), controller: _search, onSubmitted: (_) => _find(),
              decoration: const InputDecoration(labelText: 'Identifiant', hintText: 'Identifiant du compte', prefixIcon: Icon(Icons.search)))),
          const SizedBox(width: 8),
          FilledButton.tonal(onPressed: _loading ? null : _find, child: const Text('Chercher')),
        ]),
        const SizedBox(height: 12),
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error!)),
        if (_loaded && _items.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 24),
            child: Text('Aucun chauffeur approuvé ne correspond.', textAlign: TextAlign.center)),
        for (final (i, d) in _items.indexed) ...[
          if (i > 0) const Divider(indent: 66),
          TaskRow(
            icon: d.category == 'taxi' ? Icons.local_taxi_outlined : Icons.directions_car_outlined,
            title: 'Chauffeur ${_category(d.category)}',
            detail: 'Compte ${d.accountId.substring(0, 8)}… · dossier envoyé ${waited(d.submittedAt, now)}',
            pill: d.withdrawalPending ? 'Retrait demandé' : null,
            urgency: d.withdrawalPending ? Urgency.soon : Urgency.normal,
            onTap: () => _open(d),
          ),
        ],
        if (_next != null) Padding(padding: const EdgeInsets.only(top: 12), child: OutlinedButton(
            key: const Key('approved-next'), onPressed: _loading ? null : () => _load(reset: false),
            child: const Text('Voir les 50 suivants'))),
      ]),
    );
  }

  Future<void> _open(ApprovedDriver d) async {
    final choice = await showModalBottomSheet<String>(context: context, builder: (context) => SafeArea(child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.folder_open_outlined), title: const Text('Voir le dossier'),
            onTap: () => Navigator.pop(context, 'open')),
        ListTile(key: const Key('approved-ask'), leading: const Icon(Icons.person_off_outlined), enabled: !d.withdrawalPending,
            title: Text(d.withdrawalPending ? 'Retrait déjà demandé' : 'Demander le retrait'),
            subtitle: d.withdrawalPending ? const Text('La demande attend dans « Demandes de retrait ».') : null,
            onTap: () => Navigator.pop(context, 'ask')),
      ],
    )));
    if (!mounted) return;
    if (choice == 'open') {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReviewPage(session: s, applicationId: d.applicationId)));
    } else if (choice == 'ask') {
      await _ask(d);
    }
  }
}

/// The withdrawal requests: waiting first, then the latest decided. Everyone with ADMISSION reads them; only the chief
/// examiner, the deputy and the super administrator see the buttons, and never on their own request.
class WithdrawalsList extends StatefulWidget {
  const WithdrawalsList({super.key, required this.session});
  final AgentSession session;
  @override
  State<WithdrawalsList> createState() => _WithdrawalsListState();
}

class _WithdrawalsListState extends State<WithdrawalsList> {
  List<Withdrawal>? _items;
  String? _error;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _busy = true; _error = null; });
    try {
      final items = await s.api.withdrawals(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() => _items = items);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decide(Withdrawal w, {required bool accept}) async {
    String? refusal;
    final yes = await showDialog<bool>(context: context, builder: (context) => StatefulBuilder(builder: (context, setState) {
      return AlertDialog(
        title: Text(accept ? 'Retirer ce chauffeur ?' : 'Refuser la demande ?'),
        content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: Column(
          mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (accept) ...[
              const Text('Il ne recevra plus de courses à partir de maintenant ; une course en cours se termine normalement. '
                  'Son dossier, ses pièces et son historique sont gardés, et il pourra déposer un nouveau dossier.'),
              if (w.upcomingVoyages > 0) Padding(padding: const EdgeInsets.only(top: 12), child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AdminColors.amberWash, borderRadius: AdminRadii.tile),
                child: Text('${w.upcomingVoyages} voyage${w.upcomingVoyages > 1 ? 's' : ''} à venir avec '
                    '${w.upcomingPassengers} passager${w.upcomingPassengers > 1 ? 's' : ''} déjà inscrit${w.upcomingPassengers > 1 ? 's' : ''} : '
                    'ils disparaissent de la recherche, et l’assistance doit prévenir ces passagers. Rien n’est remboursé automatiquement.'),
              )),
            ] else
              DropdownButtonFormField<String>(
                key: const Key('withdrawal-refusal'),
                initialValue: refusal,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Raison du refus'),
                items: [for (final e in withdrawalRefusals.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (value) => setState(() => refusal = value),
              ),
            const SizedBox(height: 12),
            Text('Ta décision est inscrite au journal.', style: Theme.of(context).textTheme.bodySmall),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(key: const Key('withdrawal-confirm'), onPressed: accept || refusal != null ? () => Navigator.pop(context, true) : null,
              child: Text(accept ? 'Retirer le chauffeur' : 'Refuser la demande')),
        ],
      );
    }));
    if (yes != true || !mounted) return;
    setState(() { _busy = true; _error = null; });
    try {
      await s.api.decideWithdrawal(s.client!, s.clientRef, s.admin!, w.withdrawalId, refusal: accept ? null : refusal);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(accept ? 'Chauffeur retiré.' : 'Demande refusée.')));
      await _load();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() { _busy = false; _error = _problem(problem); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items, text = Theme.of(context).textTheme, now = DateTime.now();
    final side = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 24.0;
    final waiting = [...?items?.where((w) => w.state == 'pending')], decided = [...?items?.where((w) => w.state != 'pending')];
    return Scaffold(
      appBar: AppBar(title: const Text('Demandes de retrait'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 16, side, 32), children: [
        Text('Un examinateur demande, le chef examinateur ou un administrateur décide. Personne ne décide de sa propre demande.',
            style: text.bodySmall),
        const SizedBox(height: 12),
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Semantics(liveRegion: true, child: Text(_error!))),
        if (items != null && waiting.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 16),
            child: Text('Aucune demande en attente.', textAlign: TextAlign.center)),
        for (final w in waiting) _card(context, w, now),
        if (decided.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Décidées récemment', style: text.titleMedium),
          for (final w in decided) _card(context, w, now),
        ],
      ]),
    );
  }

  Widget _card(BuildContext context, Withdrawal w, DateTime now) {
    final text = Theme.of(context).textTheme;
    final status = switch (w.state) {
      'pending' => 'En attente · demandée ${waited(w.requestedAt, now)}${w.mine ? ' par toi' : ''}',
      'accepted' => 'Chauffeur retiré ${waited(w.decidedAt!, now)}',
      _ => 'Refusée ${waited(w.decidedAt!, now)} · ${withdrawalRefusals[w.decisionReason]}',
    };
    return Card(key: Key('withdrawal-${w.withdrawalId}'), child: Padding(padding: const EdgeInsets.all(16), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(withdrawalReasons[w.reasonCode]!, style: text.titleSmall)),
          if (w.state == 'pending') Text(waitedShort(w.requestedAt, now), style: text.bodySmall),
        ]),
        const SizedBox(height: 4),
        Text('Chauffeur ${_category(w.category)} · compte ${w.driverAccountId.substring(0, 8)}…', style: text.bodySmall),
        Text(status, style: text.bodySmall),
        const SizedBox(height: 8),
        Text(w.details),
        if (w.state == 'pending' && w.upcomingVoyages > 0) Padding(padding: const EdgeInsets.only(top: 8), child: Text(
            '${w.upcomingVoyages} voyage${w.upcomingVoyages > 1 ? 's' : ''} à venir, ${w.upcomingPassengers} passager'
            '${w.upcomingPassengers > 1 ? 's' : ''} déjà inscrit${w.upcomingPassengers > 1 ? 's' : ''}.',
            style: text.bodySmall?.copyWith(color: AdminColors.amber))),
        Wrap(spacing: 8, runSpacing: 8, children: [
          TextButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => ReviewPage(session: s, applicationId: w.applicationId))),
              icon: const Icon(Icons.folder_open_outlined), label: const Text('Voir le dossier')),
          if (w.mayDecide) ...[
            OutlinedButton(key: Key('refuse-${w.withdrawalId}'), onPressed: _busy ? null : () => _decide(w, accept: false),
                child: const Text('Refuser')),
            FilledButton(key: Key('accept-${w.withdrawalId}'), onPressed: _busy ? null : () => _decide(w, accept: true),
                child: const Text('Retirer le chauffeur')),
          ],
        ]),
      ],
    )));
  }
}

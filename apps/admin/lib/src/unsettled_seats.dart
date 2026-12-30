import 'package:flutter/material.dart';

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'assistance_pages.dart' show reasonDecoration;
import 'email_budget_page.dart' show doualaMoment;
import 'finance_page.dart' show francs;
import 'models.dart';

/// ASSISTANCE: the voyages nobody settled a day after the arrival (founder, 15 December 2026, « L'assistance décide »). The
/// agent pays the driver, gives the money back, or applies the rule of an absent passenger; it moves at once, and only once.
class UnsettledSeats extends StatefulWidget {
  const UnsettledSeats({super.key, required this.session});
  final AgentSession session;
  @override
  State<UnsettledSeats> createState() => _UnsettledSeatsState();
}

/// Kept while the page scrolls or the incidents above arrive: the list is read once, and the last answer stays readable.
class _UnsettledSeatsState extends State<UnsettledSeats> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  List<UnsettledSeat>? _seats;
  String? _message;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  Future<void> _load() async {
    final seats = await s.api.unsettledSeats(s.client!, s.clientRef, s.admin!);
    if (mounted) setState(() => _seats = seats);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await action();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = _messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _messageFor(Object problem) => switch (problem is ApiProblem ? problem.code : null) {
    'RESOURCE_NOT_FOUND' => 'Cette place n’attend plus de décision : elle a déjà été réglée, une seule fois. La liste vient d’être relue.',
    'ACCOUNT_NOT_ACTIVE' => 'Le compte du passager n’est pas actif (fermé, suspendu ou en cours de suppression) : rien ne peut lui être '
        'rendu, aucun argent n’a bougé.',
    _ => messageFor(problem),
  };

  Future<void> _decide(UnsettledSeat seat, _Outcome outcome) async {
    final reason = await showDialog<String>(context: context, builder: (_) => _SettlementDialog(seat: seat, outcome: outcome));
    if (reason == null || !mounted) return;
    await _run(() async {
      try {
        await s.api.settleSeat(s.client!, s.clientRef, s.admin!, seat.reservationId, outcome: outcome.name, reasonCode: reason);
      } on ApiProblem {
        // Whatever the refusal, the list says what is still to settle.
        try { await _load(); } on Object { /* the refusal is the message to read */ }
        rethrow;
      }
      _message = switch (outcome) {
        _Outcome.driver => 'Décision enregistrée : le chauffeur est payé.',
        _Outcome.client => 'Décision enregistrée : ${francs(seat.totalXaf)} rendus au passager.',
        _Outcome.absent => 'Décision enregistrée : passager absent, 30 % retenus, le reste lui est rendu.',
      };
      await _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context), seats = _seats;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AdminHeading('Voyages à régler', count: seats == null ? null : '${seats.length}'),
      if (seats != null && seats.isNotEmpty)
        const Padding(padding: EdgeInsets.only(top: 6), child: AdminNotice('L’argent attend ta décision.')),
      const AdminHelp(title: 'Quelles places apparaissent ici ?', child: Text(
          'Un jour après l’arrivée prévue, les places payées sans code d’embarquement ni absence déclarée apparaissent ici '
          'si le départ a tardé, si le passager a signalé un problème ou si le chauffeur a déclaré une absence sans preuve '
          'de sa présence au rendez-vous.\n\nLes passagers déjà à bord apparaissent immédiatement en cas de signalement '
          'ou d’annulation en route.')),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 12),
          child: Semantics(liveRegion: true, child: Text(_message!))),
      const SizedBox(height: 12),
      if (seats != null && seats.isEmpty) const Text('Aucun voyage à régler.'),
      for (final seat in seats ?? const <UnsettledSeat>[])
        Padding(padding: const EdgeInsets.only(bottom: 12), child: AdminPanel(children: [
          Text('${seat.fromPlace} → ${seat.toPlace} · ${francs(seat.totalXaf)}', style: theme.textTheme.titleSmall),
          Text('${seat.seats == 1 ? '1 place' : '${seat.seats} places'} · arrivée prévue le ${doualaMoment(seat.arrivalAt)}, heure de Douala'),
          Text(seat.startedAt == null ? 'Le chauffeur n’a jamais démarré ce voyage dans l’application.'
              : 'Démarré le ${doualaMoment(seat.startedAt!)}${seat.startedInTime ? '' : ', après l’arrivée prévue'}.'),
          if (seat.reported) const Text('Le passager a signalé un problème : lis son signalement dans « Incidents » avant de décider.'),
          if (seat.boardedAt != null) Text('Passager monté le ${doualaMoment(seat.boardedAt!)} avec son code. Le chauffeur a déjà reçu 30 % de sa part : '
              'si tu rembourses le passager, cette avance est reprise sur ses gains.'),
          if (seat.absenceClaimed) const Text('Le chauffeur a voulu déclarer ce passager absent, mais son téléphone n’a pas montré la voiture au '
              'rendez-vous : demande à chacun ce qui s’est passé avant de décider.'),
          Text('Voyage ${seat.voyageId.substring(0, 8)} · réservation ${seat.reservationId.substring(0, 8)}', style: theme.textTheme.bodySmall),
          const Divider(height: 1),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton(onPressed: _busy ? null : () => _decide(seat, _Outcome.client), child: const Text('Rembourser le passager')),
            OutlinedButton(onPressed: _busy ? null : () => _decide(seat, _Outcome.driver), child: const Text('Payer le chauffeur')),
            // Nobody misses a car that never left.
            if (seat.startedAt != null && seat.boardedAt == null) OutlinedButton(onPressed: _busy ? null : () => _decide(seat, _Outcome.absent), child: const Text('Passager absent')),
          ]),
        ])),
    ]);
  }
}

/// The names are the server's.
enum _Outcome { driver, client, absent }

/// Before any money moves: who receives what, that it is final, and why.
class _SettlementDialog extends StatefulWidget {
  const _SettlementDialog({required this.seat, required this.outcome});
  final UnsettledSeat seat;
  final _Outcome outcome;
  @override
  State<_SettlementDialog> createState() => _SettlementDialogState();
}

class _SettlementDialogState extends State<_SettlementDialog> {
  late final _example = switch (widget.outcome) {
    _Outcome.driver => 'VOYAGE_FAIT', _Outcome.client => 'VOYAGE_NON_FAIT', _Outcome.absent => 'PASSAGER_ABSENT' };
  late final _reason = TextEditingController(text: _example);

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seat = widget.seat, outcome = widget.outcome, valid = reasonPattern.hasMatch(_reason.text.trim());
    return AlertDialog(
      title: Text(switch (outcome) {
        _Outcome.driver => 'Payer le chauffeur ?', _Outcome.client => 'Rembourser le passager ?', _Outcome.absent => 'Passager absent ?' }),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
        Text(switch (outcome) {
          _Outcome.driver => 'Sur ${francs(seat.totalXaf)}, 90 % vont au chauffeur et 10 % à Ouimoon. Le passager reçoit une notification et a 48 heures pour '
                'contester.',
          _Outcome.client => 'Le passager retrouve ${francs(seat.totalXaf)}, la totalité, sur son crédit Ouimoon. Le chauffeur ne reçoit rien.',
          _Outcome.absent => 'La voiture est partie sans lui : sur ${francs(seat.totalXaf)}, 30 % sont retenus, partagés entre le chauffeur '
              'et Ouimoon. Le reste revient sur le crédit du passager.',
        }),
        const SizedBox(height: 8),
        const Text('L’argent bouge tout de suite. La décision est inscrite au journal.'),
        const SizedBox(height: 12),
        TextField(controller: _reason, onChanged: (_) => setState(() {}),
            decoration: reasonDecoration('Motif (code)', _reason.text, _example)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(onPressed: valid ? () => Navigator.pop(context, _reason.text.trim()) : null,
            child: Text(switch (outcome) {
              _Outcome.driver => 'Payer le chauffeur', _Outcome.client => 'Rembourser', _Outcome.absent => 'Appliquer les 30 %' })),
      ],
    );
  }
}

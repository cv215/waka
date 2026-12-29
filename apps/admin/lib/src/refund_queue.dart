import 'package:flutter/material.dart';

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'assistance_pages.dart' show DecisionDue, reasonDecoration;
import 'finance_page.dart' show francs;
import 'governance_pages.dart' show shortDate;
import 'models.dart';
import 'reply_choices.dart';

/// The refusals of a refund, in the finance agent's words.
String refundMessageFor(Object problem) => switch (problem is ApiProblem ? problem.code : null) {
  'CONFLICT_OF_INTEREST' => 'Tu as pris part à ce dossier : un autre agent doit le traiter.',
  'ALREADY_DECIDED' => 'Cette demande a déjà été traitée. La liste vient d’être relue.',
  'VERSION_CONFLICT' => 'Cette demande a changé depuis ta lecture. La liste vient d’être relue : vérifie-la avant de décider.',
  'REFUND_TOO_HIGH' => 'Ce montant dépasse ce qui reste à rendre au client : une partie lui a déjà été remboursée. '
      'Refuse la demande avec un motif.',
  'RESERVATION_NOT_ENDED' => 'Le trajet n’est pas encore terminé : rien n’est crédité. La demande reste à étudier jusqu’à sa fin.',
  // Second review (6 December 2026): never a credit to an account that is not active, nothing taken from such a driver.
  'ACCOUNT_NOT_ACTIVE' => 'Le compte du client n’est pas actif (fermé, suspendu ou en cours de suppression) : rien n’est crédité. '
      'Laisse la demande à étudier s’il peut redevenir actif, ou refuse-la avec un motif.',
  'DRIVER_NOT_ACTIVE' => 'Le compte du chauffeur en tort n’est pas actif : rien ne peut être repris sur ses gains, rien n’est '
      'crédité. Refuse la demande avec un motif et préviens le service client : avec « Personne » en tort, c’est Ouimoon qui paie.',
  // Review 7, H1: only a refusal carries a text, its explanation (1 000 code points and 2 000 bytes at most, within the
  // incident's 32 000 bytes of text in all).
  'TEXT_TOO_LONG' => 'Explication trop longue : 1\u202f000 caractères au plus (moins avec des émojis). Rien n’est enregistré : '
      'raccourcis-la, ou refuse sans explication.',
  'MESSAGE_LIMIT_REACHED' => 'Cet incident a atteint sa limite de texte : rien n’est enregistré. Refuse sans explication ; le '
      'client lira « Remboursement refusé par la finance. »',
  // Only a reason code reserved to the server (SUPERSEDED) gets this answer from these routes.
  'INVALID_REQUEST' when (problem as ApiProblem).status == 422 => reservedReasonMessage,
  _ => messageFor(problem),
};

/// After a credit, what the ledger really moved, from the server's answer:
/// « 3 000 F crédités : 2 500 F repris sur les gains du chauffeur, 500 F payés par Ouimoon. »
String creditedMessage(RefundOutcome o) {
  String agreed(int amount, String word) => amount == 1 ? word : '${word}s';
  final parts = [
    if (o.driverTakenXaf > 0) '${francs(o.driverTakenXaf)} repris sur les gains du chauffeur',
    if (o.revenueTakenXaf > 0) '${francs(o.revenueTakenXaf)} ${agreed(o.revenueTakenXaf, 'payé')} par Ouimoon',
  ];
  return '${francs(o.amountXaf)} ${agreed(o.amountXaf, 'crédité')} : ${parts.join(', ')}. C’est inscrit au journal.';
}

/// E5 (founder, 5 December 2026, « Du chauffeur s'il est en tort »): the refunds the service client granted wait here for
/// FINANCE, who credits the client or refuses with a reason. Never the agent who decided, never a party: the server
/// refuses them (CONFLICT_OF_INTEREST).
class RefundQueue extends StatefulWidget {
  const RefundQueue({super.key, required this.session, this.onCredited});
  final AgentSession session;
  /// A credit changed the ledger's totals: the page reads them again.
  final VoidCallback? onCredited;
  @override
  State<RefundQueue> createState() => _RefundQueueState();
}

class _RefundQueueState extends State<RefundQueue> with AutomaticKeepAliveClientMixin {
  String _state = 'pending';
  List<RefundItem>? _items;
  String? _message;
  bool _busy = false;
  /// One key per request: after a lost answer the same action sends the same key, and the client is never credited twice.
  /// Kept while the page scrolls (keep-alive), lost only when the agent leaves the page.
  final Map<String, String> _keys = {};
  AgentSession get s => widget.session;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  Future<void> _load() async {
    final state = _state;
    final items = await s.api.refunds(s.client!, s.clientRef, s.admin!, state);
    if (mounted && state == _state) setState(() => _items = items);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await action();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = refundMessageFor(problem));
      // Someone else decided, or the request changed: what is shown must be what the server holds now.
      if (problem is ApiProblem && {'ALREADY_DECIDED', 'VERSION_CONFLICT', 'REFUND_TOO_HIGH'}.contains(problem.code)) {
        try {
          await _load();
        } on Object {
          // The refusal is already written on the page.
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _show(String state) {
    if (state == _state || _busy) return;
    setState(() { _state = state; _items = null; });
    _run(_load);
  }

  Future<void> _credit(RefundItem item) async {
    final confirmed = await showDialog<bool>(context: context, builder: (_) => _CreditDialog(item: item));
    if (confirmed != true) return;
    await _run(() async {
      final request = 'approval:${item.refundId}:${item.version}';
      final key = _keys.putIfAbsent(request, randomKey);
      final outcome = await s.api.approveRefund(s.client!, s.clientRef, s.admin!, key, item);
      _keys.remove(request);
      _message = creditedMessage(outcome);
      await _load();
      widget.onCredited?.call();
    });
  }

  Future<void> _refuse(RefundItem item) async {
    final result = await showDialog<(String, String?)>(context: context, builder: (_) => const _RefusalDialog());
    if (result == null) return;
    await _run(() async {
      final request = 'rejection:${item.refundId}:${item.version}:${result.$1}:${result.$2}';
      final key = _keys.putIfAbsent(request, randomKey);
      await s.api.rejectRefund(s.client!, s.clientRef, s.admin!, key, item, result.$1, result.$2);
      _keys.remove(request);
      _message = 'Remboursement refusé. C’est inscrit au journal.';
      await _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final items = _items;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const AdminHeading('Remboursements à étudier', icon: Icons.undo_rounded),
      const SizedBox(height: 8),
      const Text('Le service client a donné raison au client. Crédite le montant ou refuse-le avec un motif.'),
      const SizedBox(height: 6),
      Text('Chauffeur en tort · Reprise sur ses gains, limitée à sa part.\nPersonne en tort · Ouimoon paie.',
          style: theme.textTheme.bodySmall),
      const SizedBox(height: 12),
      LayoutBuilder(builder: (context, box) {
        final compact = box.maxWidth < 300 * MediaQuery.textScalerOf(context).scale(14) / 14;
        if (compact) {
          return Wrap(spacing: 6, runSpacing: 4, children: [
            for (final e in refundStateLabels.entries)
              ChoiceChip(label: Text(e.value), selected: _state == e.key, showCheckmark: false,
                  onSelected: _busy ? null : (_) => _show(e.key)),
          ]);
        }
        return Align(alignment: Alignment.centerLeft, child: SegmentedButton<String>(
          segments: [for (final e in refundStateLabels.entries) ButtonSegment(value: e.key, label: Text(e.value))],
          selected: {_state},
          showSelectedIcon: false,
          onSelectionChanged: _busy ? null : (value) => _show(value.first),
        ));
      }),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 12),
          child: Semantics(liveRegion: true, child: Text(_message!))),
      if (items != null && items.isEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(switch (_state) {
        'pending' => 'Aucun remboursement à étudier.',
        'approved' => 'Aucun remboursement accordé.',
        _ => 'Aucun remboursement refusé.',
      })),
      const SizedBox(height: 8),
      for (final r in items ?? const <RefundItem>[]) _card(theme, r),
    ]);
  }

  Widget _card(ThemeData theme, RefundItem r) {
    final small = theme.textTheme.bodySmall;
    // A request replaced by a new decision is closed: neither « Créditer » nor « Refuser ».
    final pending = r.state == 'pending' && !r.superseded, over = pending && !r.creditable;
    final settled = r.settledReasonCode;
    return Padding(padding: const EdgeInsets.only(top: 10), child: AdminPanel(gap: 6, children: [
      Text('${francs(r.amountXaf)} · ${reservationKindLabels[r.reservationKind]}',
          style: theme.textTheme.titleLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
      if (pending && r.decisionDueAt != null) DecisionDue(due: r.decisionDueAt!, overdue: r.overdue(DateTime.now())),
      if (settled != null)
        Text(r.superseded ? refundReasonLabel(settled) : 'Motif du refus : ${refundReasonLabel(settled)}', style: theme.textTheme.titleSmall),
      Text('En tort : ${r.fault == 'driver' ? 'le chauffeur' : 'personne (panne, erreur de Ouimoon)'}'),
      const Divider(),
      Wrap(spacing: 20, runSpacing: 4, children: [
        Text('Payé par le client : ${francs(r.paidXaf)}', style: theme.textTheme.titleSmall),
        Text('Déjà rendu : ${francs(r.alreadyRefundedXaf)}', style: theme.textTheme.titleSmall),
        Text('Part du chauffeur : ${francs(r.driverShareXaf)}', style: theme.textTheme.titleSmall),
      ]),
      const Divider(),
      Text('Motif du service client : ${r.decidedReasonCode} · le ${shortDate(r.decidedAt)}', style: small),
      Text('Incident ${r.incidentId.substring(0, 8)}', style: small),
      if (over) AdminNotice(switch (r) {
        // Since 6 December 2026 « payé » counts only what entered the reservation's hold: it may be 0.
        RefundItem(paidXaf: 0) => 'Le client n’a rien payé via Ouimoon pour cette réservation : rien ne peut être crédité. '
            'Refuse la demande avec un motif.',
        RefundItem(leftXaf: 0) => 'Tout ce que le client a payé lui a déjà été rendu : ce montant ne peut plus être crédité. '
            'Refuse la demande avec un motif.',
        _ => 'Il ne reste que ${francs(r.leftXaf)} à rendre au client : ce montant ne peut plus être crédité. '
            'Refuse la demande avec un motif.',
      }, urgent: true),
      if (pending) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton(onPressed: _busy || over ? null : () => _credit(r), child: Text('Créditer ${francs(r.amountXaf)}')),
        OutlinedButton(onPressed: _busy ? null : () => _refuse(r), child: const Text('Refuser')),
      ])),
    ]));
  }
}

/// Before any money moves: the amount, who pays it, and that it is final.
class _CreditDialog extends StatelessWidget {
  const _CreditDialog({required this.item});
  final RefundItem item;

  @override
  Widget build(BuildContext context) {
    final r = item;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('Créditer ${francs(r.amountXaf)} ?'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
        Text('Le client reçoit ${francs(r.amountXaf)} sur son crédit Ouimoon '
            '(${r.reservationKind == 'ride' ? 'course en ville' : 'voyage'}).'),
        const SizedBox(height: 8),
        if (r.fromDriverXaf > 0) Text('Repris sur les gains du chauffeur : ${francs(r.fromDriverXaf)}', style: theme.textTheme.titleSmall),
        if (r.fromOuimoonXaf > 0) Text('Payé par Ouimoon : ${francs(r.fromOuimoonXaf)}', style: theme.textTheme.titleSmall),
        if (r.fault == 'driver' && r.fromOuimoonXaf > 0)
          Text('Au-delà de sa part de ${francs(r.driverShareXaf)}, Ouimoon paie le reste.', style: theme.textTheme.bodySmall),
        if (r.fromDriverXaf > 0)
          Text('S’il a déjà tout retiré, ses prochaines courses comblent la différence.', style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        const Text('C’est définitif et inscrit au journal.'),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text('Créditer ${francs(r.amountXaf)}')),
      ],
    );
  }
}

class _RefusalDialog extends StatefulWidget {
  const _RefusalDialog();
  @override
  State<_RefusalDialog> createState() => _RefusalDialogState();
}

class _RefusalDialogState extends State<_RefusalDialog> {
  final _reason = TextEditingController(), _text = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reason = _reason.text.trim();
    // SUPERSEDED belongs to the server (a request replaced by a new decision): a refusal never borrows it.
    final reserved = reservedReason(reason);
    final decoration = reasonDecoration('Motif du refus (code)', _reason.text, 'PREUVE_INSUFFISANTE');
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      contentPadding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
      title: const Text('Refuser le remboursement'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
        const Text('Le client et le chauffeur lisent « Remboursement refusé par la finance. », puis ton explication.'),
        TextField(controller: _reason, onChanged: (_) => setState(() {}),
            decoration: reserved ? decoration.copyWith(errorText: reservedReasonMessage) : decoration),
        TextField(controller: _text, maxLength: 1000, maxLines: 3,
            decoration: const InputDecoration(labelText: 'Explication jointe (facultative)')),
        const SizedBox(height: 8),
        ReplyChoices(id: 'refund', title: 'Ajouter des phrases', controller: _text, maxLength: 1000, maxBytes: 2000,
            enabled: true, onChanged: () => setState(() {}), options: const [
          ReplyOption('payment', 'Paiement via Ouimoon',
              'Seul le montant payé via Ouimoon pour cette réservation peut être remboursé.'),
          ReplyOption('balance', 'Sommes déjà rendues',
              'Les sommes déjà remboursées sont déduites du montant qui peut encore être rendu.'),
          ReplyOption('privacy', 'Sécurité du paiement',
              'Gardez vos codes de paiement et vos coordonnées bancaires confidentiels.'),
        ]),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: reasonPattern.hasMatch(reason) && !reserved ? () {
            final text = _text.text.trim();
            Navigator.pop(context, (reason, text.isEmpty ? null : text));
          } : null,
          child: const Text('Refuser'),
        ),
      ],
    );
  }
}

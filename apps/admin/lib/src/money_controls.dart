import 'package:flutter/material.dart';

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'finance_page.dart' show francs;
import 'governance_pages.dart' show shortDate;
import 'models.dart';

/// Founder, 16 December 2026: what the nightly controls of the money found. An answer whose parts contradict each other
/// is refused, like the other figures of this page.
class MoneyControls {
  const MoneyControls(this.withdrawalsPaused, this.historyCheckedAt, this.historyLines, this.alarms, this.forgedXaf, this.forgedPockets, this.lastAlarm,
      this.comparable, this.comparedAt, this.comparedOperations, this.comparisonLate, this.gaps, this.openGaps, this.running, this.mayDecide);
  final bool withdrawalsPaused, comparable, comparisonLate, running, mayDecide;
  final DateTime? historyCheckedAt, comparedAt;
  final int? historyLines, comparedOperations;
  /// What the lines written without the application bring, and to how many accounts.
  final int forgedXaf, forgedPockets;
  /// The number of the last alarm, given back with a decision: one raised since is read first.
  final String lastAlarm;
  final int openGaps;
  final List<LedgerAlarm> alarms;
  final List<ProviderGap> gaps;

  /// The server writes no more alarms than this at once: the figures above are then the least there is.
  static const mostAlarms = 50;
  bool get many => alarms.length == mostAlarms;

  factory MoneyControls.parse(Object? value) {
    final m = exact(value, {'withdrawalsPaused', 'historyCheckedAt', 'historyLines', 'alarms', 'forgedXaf', 'forgedPockets', 'lastAlarm',
      'comparable', 'comparedAt', 'comparedOperations',
      'comparisonLate', 'gaps', 'openGaps', 'running', 'mayDecide'});
    final alarms = m['alarms'], gaps = m['gaps'], open = m['openGaps'], forged = m['forgedXaf'], pockets = m['forgedPockets'], last = m['lastAlarm'];
    if (alarms is! List<Object?> || alarms.length > mostAlarms || forged is! int || pockets is! int || forged < 0 || pockets < 0 || (forged == 0) != (pockets == 0) || gaps is! List<Object?> || gaps.length > 100 || open is! int || open < gaps.length
        || gaps.length < 100 && open != gaps.length || last is! String || !_whole.hasMatch(last)) {
      throw const ResponseShapeError();
    }
    for (final k in const ['withdrawalsPaused', 'comparable', 'comparisonLate', 'running', 'mayDecide']) {
      if (m[k] is! bool) throw const ResponseShapeError();
    }
    final result = MoneyControls(m['withdrawalsPaused'] as bool, optionalInstant(m['historyCheckedAt']), _count(m['historyLines']),
        alarms.map(LedgerAlarm.parse).toList(), forged, pockets, last, m['comparable'] as bool, optionalInstant(m['comparedAt']), _count(m['comparedOperations']),
        m['comparisonLate'] as bool, gaps.map(ProviderGap.parse).toList(), open, m['running'] as bool, m['mayDecide'] as bool);
    if (!result.withdrawalsPaused && (result.alarms.isNotEmpty || forged > 0) || (result.historyCheckedAt == null) != (result.historyLines == null)
        || (result.comparedAt == null) != (result.comparedOperations == null)) {
      throw const ResponseShapeError();
    }
    return result;
  }
}

final _whole = RegExp(r'^(0|[1-9][0-9]{0,18})$');

int? _count(Object? value) {
  if (value == null) return null;
  if (value is! int || value < 0) throw const ResponseShapeError();
  return value;
}

/// One thing found in the history of the money: a line without a genuine seal, or a history that is no longer the same.
class LedgerAlarm {
  const LedgerAlarm(this.id, this.reason, this.raisedAt, this.entryId, this.amountXaf, this.pocket, this.entryAt);
  final int id;
  final String reason;
  final DateTime raisedAt;
  final int? entryId, amountXaf;
  final String? pocket;
  final DateTime? entryAt;
  static const reasons = {
    'LINE_FORGED': 'Ligne écrite ou modifiée sans passer par l’application',
    'HISTORY_CHANGED': 'Des lignes déjà vérifiées ont été modifiées ou effacées',
    'CHECKPOINT_CHANGED': 'Un contrôle déjà enregistré a été modifié',
    'CHECKPOINT_MISSING': 'Un contrôle déjà enregistré a disparu',
  };
  static const pockets = {'credit': 'crédit d’une personne', 'earnings': 'gains d’une personne', 'other': 'autre compte'};
  factory LedgerAlarm.parse(Object? value) {
    final m = exact(value, {'id', 'reason', 'raisedAt', 'entryId', 'amountXaf', 'pocket', 'entryAt'});
    final id = m['id'], reason = m['reason'], entry = m['entryId'], amount = m['amountXaf'], pocket = m['pocket'];
    if (id is! int || id < 1 || !reasons.containsKey(reason) || entry is! int? || amount is! int? || pocket is! String? || pocket != null && !pockets.containsKey(pocket)) {
      throw const ResponseShapeError();
    }
    return LedgerAlarm(id, reason as String, instant(m['raisedAt']), entry, amount, pocket, optionalInstant(m['entryAt']));
  }
}

/// An operation that Ouimoon and the provider do not tell in the same way.
class ProviderGap {
  const ProviderGap(this.id, this.kind, this.itemKind, this.itemId, this.reference, this.oursXaf, this.theirsXaf, this.occurredAt, this.foundAt);
  final String id, kind, reference;
  final String? itemKind, itemId;
  final int? oursXaf, theirsXaf;
  final DateTime occurredAt, foundAt;
  static const kinds = {
    'UNKNOWN_IN': 'Argent reçu chez SasPay, inconnu de Ouimoon',
    'UNKNOWN_OUT': 'Argent sorti de SasPay, inconnu de Ouimoon',
    'RECEIVED_NOT_CREDITED': 'Paiement reçu chez SasPay, pas compté dans Ouimoon',
    'CREDITED_NOT_RECEIVED': 'Compté dans Ouimoon, jamais reçu chez SasPay',
    'SENT_AND_GIVEN_BACK': 'Retrait payé par SasPay et aussi rendu dans Ouimoon',
    'MARKED_SENT_NOT_SENT': 'Retrait marqué envoyé, pas payé par SasPay',
    'AMOUNT_DIFFERS': 'Le montant n’est pas le même',
    'LEDGER_WITHOUT_OPERATION': 'Argent ajouté à l’historique sans aucun paiement',
  };
  factory ProviderGap.parse(Object? value) {
    final m = exact(value, {'id', 'kind', 'itemKind', 'itemId', 'reference', 'oursXaf', 'theirsXaf', 'occurredAt', 'foundAt'});
    final kind = m['kind'], item = m['itemKind'], itemId = m['itemId'], reference = m['reference'];
    if (!kinds.containsKey(kind) || !const {null, 'payment', 'withdrawal'}.contains(item) || (item == null) != (itemId == null)
        || reference is! String || reference.isEmpty || reference.length > 100) {
      throw const ResponseShapeError();
    }
    return ProviderGap(uuid(m['id']), kind as String, item as String?, itemId == null ? null : uuid(itemId), reference, _count(m['oursXaf']),
        _count(m['theirsXaf']), instant(m['occurredAt']), instant(m['foundAt']));
  }
}

/// « Contrôles », in the Finance page. FINANCE reads it and may ask for a control now; only the super administrator
/// reopens the withdrawals or closes a difference, each time with a reason written to the journal.
class MoneyControlsCard extends StatefulWidget {
  const MoneyControlsCard({super.key, required this.session, this.onMoneyChanged, this.onPaused});
  final AgentSession session;
  /// True while the withdrawals are stopped: the page then shows this card before everything else.
  final ValueChanged<bool>? onPaused;
  /// Undoing forged lines changes the totals shown above.
  final VoidCallback? onMoneyChanged;
  @override
  State<MoneyControlsCard> createState() => _MoneyControlsCardState();
}

class _MoneyControlsCardState extends State<MoneyControlsCard> {
  MoneyControls? _controls;
  String? _message;
  bool _busy = false, _changed = false;
  final _answer = GlobalKey();
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _run(() => s.api.moneyControls(s.client!, s.clientRef, s.admin!));
  }

  Future<bool> _run(Future<MoneyControls> Function() action, [String? done]) async {
    if (_busy) return false;
    setState(() { _busy = true; _message = null; _changed = false; });
    try {
      final controls = await action();
      if (mounted) {
        setState(() { _controls = controls; _message = done; });
        widget.onPaused?.call(controls.withdrawalsPaused);
        _showMessage();
      }
      return true;
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = messageFor(problem));
      _showMessage();
      _changed = problem is ApiProblem && problem.code == 'AMOUNT_CHANGED';
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// On a telephone the answer may be above or below what is on the screen: it is brought into view, and nothing moves
  /// when it already is.
  void _showMessage() {
    if (_message == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final policy in [ScrollPositionAlignmentPolicy.keepVisibleAtEnd, ScrollPositionAlignmentPolicy.keepVisibleAtStart]) {
        final shown = _answer.currentContext;
        if (shown != null) Scrollable.ensureVisible(shown, alignmentPolicy: policy);
      }
    });
  }

  Future<void> _reopen() async {
    final read = _controls!;
    final answer = await showDialog<(String, String)>(context: context, builder: (_) => _ReopenDialog(read));
    if (answer == null) return;
    final done = await _run(() => s.api.reopenWithdrawals(s.client!, s.clientRef, s.admin!, answer.$1, read, answer.$2),
        'Les retraits sont rouverts. Ta décision est inscrite au journal.');
    if (done) widget.onMoneyChanged?.call();
    // Other lines were found since: the amount is read again, and the decision made again in front of it.
    if (_changed && mounted) {
      await _run(() => s.api.moneyControls(s.client!, s.clientRef, s.admin!),
          'Rien n’a été décidé : la somme trouvée a changé depuis ta lecture. La voici à jour, relis-la avant de choisir.');
    }
  }

  Future<void> _close(ProviderGap gap) async {
    final reason = await showDialog<String>(context: context, builder: (_) => const _CloseDialog());
    if (reason == null) return;
    await _run(() => s.api.closeProviderGap(s.client!, s.clientRef, s.admin!, gap.id, reason), 'Écart classé et inscrit au journal.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), c = _controls;
    Widget line(bool? good, String text) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(switch (good) { true => Icons.check_circle_outline, false => Icons.warning_amber_rounded, null => Icons.info_outline },
          size: 18, color: switch (good) { true => AdminColors.green, false => AdminColors.red, null => AdminColors.mute }),
      const SizedBox(width: 8),
      Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
    ]);
    final answer = _message == null ? null : Padding(key: _answer, padding: const EdgeInsets.symmetric(vertical: 12),
        child: Semantics(liveRegion: true, child: Text(_message!, style: const TextStyle(fontWeight: FontWeight.w600))));
    return AdminPanel(children: [
      const AdminHeading('Contrôles', icon: Icons.fact_check_outlined),
      if (c != null) ...[
        if (c.withdrawalsPaused) _paused(theme, c)
        else line(c.historyCheckedAt == null ? null : true, c.historyCheckedAt == null ? 'Historique de l’argent : première vérification dans quelques minutes.'
            : 'Historique de l’argent intact : ${c.historyLines} lignes vérifiées le ${shortDate(c.historyCheckedAt!)}.'),
        ?answer,
        if (!c.comparable) line(null, 'Ce prestataire ne donne pas la liste de ses opérations : pas de comparaison possible.')
        else if (c.comparedAt == null) line(c.comparisonLate ? false : null, 'Comparaison avec SasPay : pas encore faite.')
        else line(!c.comparisonLate, 'Comparé avec SasPay le ${shortDate(c.comparedAt!)} : ${c.comparedOperations} opérations.'),
        if (c.comparisonLate) line(false, 'SasPay ne donne plus sa liste depuis plus de deux jours. Les paiements et les retraits continuent.'),
        if (c.comparedAt != null && c.openGaps == 0) line(true, 'Aucun écart à regarder.'),
        if (c.openGaps > 0) ...[
          line(false, c.openGaps == 1 ? '1 écart à regarder. Rien n’a été bloqué ni changé.'
              : '${c.openGaps} écarts à regarder. Rien n’a été bloqué ni changé.'),
          for (final gap in c.gaps) _gap(gap, c.mayDecide),
          if (c.openGaps > c.gaps.length) Text('Les ${c.gaps.length} plus récents sont affichés.', style: theme.textTheme.bodySmall),
        ],
      ],
      if (c == null && answer != null) answer,
      const Divider(),
      AdminActions(children: [
        OutlinedButton(
          onPressed: _busy || (c?.running ?? false) ? null : () => _run(() => s.api.runMoneyControls(s.client!, s.clientRef, s.admin!),
              'Contrôle demandé : il commence dans moins d’une minute. Touche « Actualiser » pour voir le résultat.'),
          child: const Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.fact_check_outlined, size: 18), SizedBox(width: 8), Flexible(child: Text('Contrôler maintenant')),
          ]),
        ),
        OutlinedButton.icon(onPressed: _busy ? null : () => _run(() => s.api.moneyControls(s.client!, s.clientRef, s.admin!)),
            icon: const Icon(Icons.refresh), label: const Text('Actualiser')),
      ]),
      const AdminHelp(title: 'Quand ont-ils lieu ?', child: Text(
          'Chaque nuit à 3 h 30, Ouimoon relit tout l’historique de l’argent et le compare avec les opérations de SasPay.')),
    ]);
  }

  Widget _paused(ThemeData theme, MoneyControls c) {
    final ink = TextStyle(color: theme.colorScheme.onErrorContainer);
    return Semantics(liveRegion: true, child: Container(
      margin: const EdgeInsets.only(top: 12), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: theme.colorScheme.errorContainer, borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Retraits arrêtés : l’historique de l’argent a été modifié', style: theme.textTheme.titleMedium!.merge(ink)),
        Text('Les courses et les paiements continuent.', style: ink),
        if (c.forgedXaf > 0) Padding(padding: const EdgeInsets.only(top: 8), child: Text('En tout : ${_added(c)}.',
            style: ink.copyWith(fontWeight: FontWeight.w600))),
        for (final a in c.alarms) Padding(padding: const EdgeInsets.only(top: 8), child: SelectableText([
          LedgerAlarm.reasons[a.reason]!,
          if (a.amountXaf != null) francs(a.amountXaf!),
          if (a.pocket != null) LedgerAlarm.pockets[a.pocket!]!,
          if (a.entryAt != null) 'ligne du ${shortDate(a.entryAt!)}',
          'trouvé le ${shortDate(a.raisedAt)}',
        ].join(' · '), style: ink)),
        const SizedBox(height: 12),
        if (c.mayDecide) Align(alignment: Alignment.centerLeft,
            child: FilledButton(onPressed: _busy ? null : _reopen, child: const Text('Rouvrir les retraits')))
        else Text('Seul le super administrateur peut rouvrir les retraits. Il a été prévenu par e-mail.', style: ink),
      ]),
    ));
  }

  Widget _gap(ProviderGap gap, bool mayDecide) => Padding(padding: const EdgeInsets.only(top: 4), child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Divider(height: 16),
      Text(ProviderGap.kinds[gap.kind]!, style: Theme.of(context).textTheme.titleSmall),
      Text([
        if (gap.oursXaf != null) 'Ouimoon : ${francs(gap.oursXaf!)}',
        if (gap.theirsXaf != null) 'SasPay : ${francs(gap.theirsXaf!)}',
        shortDate(gap.occurredAt),
      ].join(' · ')),
      SelectableText('${switch (gap.itemKind) { 'payment' => 'Paiement', 'withdrawal' => 'Retrait', _ => 'Référence' }} ${gap.itemId ?? gap.reference}'
          '${gap.itemId == null || gap.itemId == gap.reference ? '' : '\nRéférence SasPay ${gap.reference}'}',
          style: Theme.of(context).textTheme.bodySmall),
      if (mayDecide) OutlinedButton.icon(onPressed: _busy ? null : () => _close(gap),
          icon: const Icon(Icons.done), label: const Text('Vérifié, classer')),
    ],
  ));
}

String _added(MoneyControls c) => '${francs(c.forgedXaf)}, sur ${c.forgedPockets} ${c.forgedPockets == 1 ? 'compte' : 'comptes'}';

class _ReopenDialog extends StatefulWidget {
  const _ReopenDialog(this.controls);
  final MoneyControls controls;
  @override
  State<_ReopenDialog> createState() => _ReopenDialogState();
}

class _ReopenDialogState extends State<_ReopenDialog> {
  final _reason = TextEditingController(text: 'HISTORIQUE_VERIFIE');
  /// No choice made in advance: undoing a true line takes real money away from somebody.
  late String? _lines = _wasAdded ? null : 'undo';
  bool get _wasAdded => widget.controls.forgedXaf > 0;
  String? _error;

  @override
  void dispose() { _reason.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final c = widget.controls;
    return AlertDialog(
    title: const Text('Rouvrir les retraits'),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(_wasAdded ? 'Argent ajouté sans passer par l’application : ${_added(c)}.'
          : 'Aucune somme ajoutée : des lignes ont été changées ou effacées.', style: const TextStyle(fontWeight: FontWeight.w600)),
      if (c.many) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Autant de lignes d’un coup viennent plutôt d’une ancienne version du '
          'serveur que d’une fraude. Fais vérifier le serveur avant de choisir.')),
      const SizedBox(height: 8),
      Text(_wasAdded ? 'Que faire de cet argent ? Rien n’est effacé, tout reste au journal.'
          : 'Fais d’abord chercher ce qui a changé. Ensuite, l’historique repart de ce qu’il contient aujourd’hui.'),
      if (_wasAdded) RadioGroup<String>(groupValue: _lines, onChanged: (v) => setState(() { _lines = v; _error = null; }), child: const Column(children: [
        RadioListTile<String>(value: 'undo', title: Text('Retirer cet argent'), subtitle: Text('Personne n’a fait ces opérations. Les comptes reviennent à leur vrai solde.')),
        RadioListTile<String>(value: 'keep', title: Text('Garder cet argent'), subtitle: Text('Seulement si tu sais d’où il vient.')),
      ])),
      const SizedBox(height: 8),
      TextField(controller: _reason, decoration: const InputDecoration(labelText: 'Motif en majuscules')),
      if (_error != null) Text(_error!),
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Fermer')),
      FilledButton(onPressed: () {
        final reason = _reason.text.trim();
        if (!reasonPattern.hasMatch(reason)) {
          setState(() => _error = 'Motif en majuscules, par exemple HISTORIQUE_VERIFIE.');
        } else if (_lines case final String lines) {
          Navigator.of(context).pop((lines, reason));
        } else {
          setState(() => _error = 'Choisis d’abord : retirer ou garder cet argent.');
        }
      }, child: const Text('Rouvrir')),
    ],
    );
  }
}

class _CloseDialog extends StatefulWidget {
  const _CloseDialog();
  @override
  State<_CloseDialog> createState() => _CloseDialogState();
}

class _CloseDialogState extends State<_CloseDialog> {
  final _reason = TextEditingController(text: 'VERIFIE_DANS_SASPAY');
  String? _error;

  @override
  void dispose() { _reason.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Classer cet écart'),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Vérifie d’abord l’opération dans le tableau de bord de SasPay. L’écart quitte la liste ; aucun solde ne change.'),
      const SizedBox(height: 8),
      TextField(controller: _reason, decoration: const InputDecoration(labelText: 'Motif en majuscules')),
      if (_error != null) Text(_error!),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Fermer')),
      FilledButton(onPressed: () {
        final reason = _reason.text.trim();
        if (!reasonPattern.hasMatch(reason)) {
          setState(() => _error = 'Motif en majuscules, par exemple VERIFIE_DANS_SASPAY.');
        } else {
          Navigator.of(context).pop(reason);
        }
      }, child: const Text('Classer')),
    ],
  );
}

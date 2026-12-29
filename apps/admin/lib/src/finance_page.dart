import 'package:flutter/material.dart';

import 'admin_theme.dart';
import 'agent_session.dart';
import 'governance_pages.dart' show shortDate;
import 'models.dart';
import 'money_controls.dart';
import 'refund_queue.dart';

const _methods = {'cm.mtn': 'MTN', 'cm.orange': 'Orange', 'credit': 'crédit', 'earnings': 'gains'};
const financeStateLabels = {'pending': 'en attente', 'sent': 'envoyé', 'review': 'à vérifier', 'succeeded': 'réussi', 'failed': 'échoué'};
const _providers = {'saspay': 'SasPay', 'campay': 'CamPay', 'fapshi': 'Fapshi', 'notchpay': 'NotchPay', 'moneyfusion': 'MoneyFusion',
  'simulated': 'SasPay (paiements simulés)', 'fake': 'le prestataire local', 'none': 'aucun prestataire'};

/// 1450300 -> "1 450 300 F".
String francs(int amount) => '${amount.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '\u202f')}\u00a0F';

/// FINANCE (R14): the totals of the ledger against the provider, and the cases to settle after checking
/// the provider's dashboard. Every decision has a reason and is written to the audit journal.
class FinancePage extends StatefulWidget {
  const FinancePage({super.key, required this.session});
  final AgentSession session;
  @override
  State<FinancePage> createState() => _FinancePageState();
}

class _FinancePageState extends State<FinancePage> {
  FinanceOverview? _overview;
  List<FinanceCase>? _cases;
  ProviderBalance? _balance;
  String? _message, _balanceMessage;
  bool _busy = false, _balanceBusy = false, _withdrawalsPaused = false;
  /// The card moves to the top when the withdrawals are stopped; the key keeps what it shows.
  final _controlsKey = GlobalKey();
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _run(_load);
    _readBalance();
  }

  /// Apart from the rest: a provider that does not answer never hides the registry or the cases.
  Future<void> _readBalance([Future<ProviderBalance> Function()? action]) async {
    if (_balanceBusy) return;
    setState(() { _balanceBusy = true; _balanceMessage = null; });
    try {
      final balance = await (action ?? () => s.api.providerBalance(s.client!, s.clientRef, s.admin!))();
      if (mounted) setState(() { _balance = balance; if (action != null) _balanceMessage = 'Nouveau départ enregistré et inscrit au journal.'; });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _balanceMessage = messageFor(problem));
    } finally {
      if (mounted) setState(() => _balanceBusy = false);
    }
  }

  Future<void> _restart() async {
    final reason = await showDialog<String>(context: context, builder: (_) => const _RestartDialog());
    if (reason == null) return;
    await _readBalance(() => s.api.resetProviderBalance(s.client!, s.clientRef, s.admin!, reason));
  }

  Future<void> _load() async {
    final overview = await s.api.financeOverview(s.client!, s.clientRef, s.admin!);
    final cases = await s.api.financeCases(s.client!, s.clientRef, s.admin!);
    if (mounted) setState(() { _overview = overview; _cases = cases; });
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

  Future<void> _resolve(FinanceCase item) async {
    final result = await showDialog<(String, int, String)>(context: context, builder: (_) => _ResolveDialog(item: item));
    if (result == null) return;
    await _run(() async {
      await s.api.resolveCase(s.client!, s.clientRef, s.admin!, item, result.$1, result.$2, result.$3);
      _message = 'Décision enregistrée et inscrite au journal.';
      await _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final o = _overview;
    final theme = Theme.of(context);
    final side = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 24.0;
    final controls = MoneyControlsCard(key: _controlsKey, session: s, onMoneyChanged: () => _run(_load),
        onPaused: (paused) { if (paused != _withdrawalsPaused) setState(() => _withdrawalsPaused = paused); });
    return ListView(padding: EdgeInsets.all(side), children: [
      Semantics(header: true, child: Text('Argent', style: theme.textTheme.headlineSmall)),
      const SizedBox(height: 12),
      // Always mount the checks, even when the ledger fills a small screen. They can report a stop.
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_withdrawalsPaused) ...[controls, const SizedBox(height: 16)],
        LayoutBuilder(builder: (context, box) {
          final gauge = _gauge(theme, o);
          if (o == null) return gauge;
          final ledger = _ledger(theme, o);
          if (box.maxWidth < 660 * MediaQuery.textScalerOf(context).scale(15) / 15) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              gauge, const SizedBox(height: 12), ledger,
            ]);
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: ledger), const SizedBox(width: 16), Expanded(child: gauge),
          ]);
        }),
        if (!_withdrawalsPaused) ...[const SizedBox(height: 16), controls],
      ]),
      if (_message != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8),
          child: Semantics(liveRegion: true, child: Text(_message!))),
      const Divider(height: 32),
      AdminHeading('À régler', icon: Icons.receipt_long_outlined, count: _cases?.length.toString()),
      const SizedBox(height: 6),
      Text('Vérifie le tableau de bord du prestataire. Toute décision contraire sera refusée.',
          style: theme.textTheme.bodyMedium),
      if (_cases != null && _cases!.isEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Row(children: [
        Icon(Icons.check_circle_outline, size: 18, color: AdminColors.green),
        const SizedBox(width: 8),
        const Expanded(child: Text('Rien à régler.')),
      ])),
      for (final c in _cases ?? const <FinanceCase>[])
        Padding(padding: const EdgeInsets.only(top: 10), child: AdminPanel(children: [
          Text('${c.kind == 'payment' ? 'Paiement' : 'Retrait'} · ${francs(c.amountXaf)} · ${_methods[c.method]} · ${financeStateLabels[c.state]}',
              style: theme.textTheme.titleMedium),
          Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, children: [
            Text('${shortDate(c.createdAt)} · ${c.id}', style: theme.textTheme.bodySmall),
            FilledButton.icon(onPressed: _busy ? null : () => _resolve(c),
                icon: const Icon(Icons.fact_check_outlined), label: const Text('Régler')),
          ]),
        ])),
      const SizedBox(height: 10),
      const AdminHelp(title: 'Quelles opérations ?', child: Text(
          'Les montants incohérents et les opérations sans statut final après une heure.')),
      const Divider(height: 32),
      // E5: a credit moves money between the ledger's accounts, so the totals above are read again. The key keeps the
      // queue (and its idempotency keys) when the totals appear above it and shift its place in the list.
      RefundQueue(key: const ValueKey('refund-queue'), session: s, onCredited: () => _run(_load)),
    ]);
  }
}

extension on _FinancePageState {
  Widget _ledger(ThemeData theme, FinanceOverview o) {
    final text = theme.textTheme;
    final entries = [
      ('Crédits des clients', o.creditXaf),
      ('Gains des chauffeurs et parrains', o.earningsXaf),
      ('Réservé aux prestations en cours', o.heldXaf),
      ('Retraits en route', o.payoutsInFlightXaf),
      ('Recettes Ouimoon', o.revenueXaf),
      if (o.promotionsXaf != 0) ('Offres de lancement payées par Ouimoon', o.promotionsXaf),
    ];
    return AdminPanel(gap: 10, children: [
      const AdminHeading('Registre Ouimoon', icon: Icons.account_balance_wallet_outlined),
      MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Attendu chez le prestataire', style: text.bodySmall),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(francs(o.expectedAtProviderXaf),
            style: text.headlineMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]))),
      ])),
      const Divider(),
      AdminFacts([for (final (label, amount) in entries) (label, francs(amount))]),
    ]);
  }

  Widget _gauge(ThemeData theme, FinanceOverview? o) {
    final b = _balance;
    final name = b == null ? 'le prestataire' : _providers[b.provider] ?? b.provider;
    final lines = <Widget>[];
    Widget alert(String text) => Semantics(liveRegion: true, child: AdminNotice(text, urgent: true));
    if (b != null && !b.supported) {
      lines.add(AdminNotice(b.provider == 'none' ? 'Aucun prestataire de paiement n’est branché.'
          : 'Ce prestataire ne donne pas son solde : suis-le dans son tableau de bord.'));
    } else if (b != null && b.readAt == null) {
      lines.add(alert('Solde pas encore lu : le prestataire ne répond pas. Réessaie dans une minute.'));
    } else if (b != null) {
      final available = b.availableXaf!;
      if (b.referenceXaf == 0) {
        lines.add(Text('Disponible : ${francs(available)}. La jauge démarre à la première somme reçue.'));
      } else {
        final share = (available / b.referenceXaf).clamp(0.0, 1.0);
        lines.add(Text('${francs(available)} disponibles sur ${francs(b.referenceXaf)} au départ (${b.percent} %)',
            style: theme.textTheme.titleMedium));
        lines.add(Semantics(
          label: 'Jauge du solde', value: '${b.percent} pour cent du départ',
          child: ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(
            value: share, minHeight: 12,
            color: b.low ? theme.colorScheme.error : theme.colorScheme.primary,
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
          )),
        ));
      }
      if (!b.fresh) {
        lines.add(alert('Le prestataire ne répond pas : ce sont les chiffres de la dernière lecture.'));
      }
      if (b.frozen) {
        lines.add(alert('Le prestataire bloque ce compte. Contacte-le avant de valider des retraits.'));
      } else if (b.low) {
        lines.add(alert('Il reste moins de ${ProviderBalance.lowPercent} % du solde de départ. Recharge ou contacte le prestataire avant le blocage des retraits.'));
      }
      lines.add(AdminFacts([('En attente', francs(b.pendingXaf!)), ('Bloqué', francs(b.frozenXaf!))]));
      lines.add(Text([
        if (b.referenceAt != null) 'départ fixé le ${shortDate(b.referenceAt!)}',
        'lu le ${shortDate(b.readAt!)}',
      ].join(' · '), style: theme.textTheme.bodySmall));
    }
    if (o != null) {
      lines.add(Text('Comparatif · le registre Ouimoon attend ${francs(o.expectedAtProviderXaf)}.',
          style: theme.textTheme.bodySmall));
    }
    if (_balanceMessage != null) {
      lines.add(Padding(padding: const EdgeInsets.only(top: 8), child: Semantics(liveRegion: true, child: Text(_balanceMessage!))));
    }
    final canRestart = b != null && b.fresh && (b.availableXaf ?? 0) > 0;
    return AdminPanel(children: [
        AdminHeading('Solde chez $name', icon: Icons.account_balance_outlined),
        ...lines,
        const Divider(),
        AdminActions(children: [
          FilledButton.icon(onPressed: _balanceBusy ? null : _readBalance,
              icon: const Icon(Icons.refresh), label: const Text('Relire le solde')),
          if (canRestart) OutlinedButton.icon(onPressed: _balanceBusy ? null : _restart,
              icon: const Icon(Icons.restart_alt), label: const Text('Repartir du solde actuel')),
        ]),
        if (b != null && b.percent != null) AdminHelp(title: 'Comment lire la jauge ?', child: Text(
            'Chaque prestataire a sa jauge, calculée depuis son premier solde ou le dernier départ choisi.\n\n'
            'Le total attendu doit égaler la somme des soldes d’encaissement et de retrait chez le prestataire.',
            style: theme.textTheme.bodySmall)),
    ]);
  }
}

class _RestartDialog extends StatefulWidget {
  const _RestartDialog();
  @override
  State<_RestartDialog> createState() => _RestartDialogState();
}

class _RestartDialogState extends State<_RestartDialog> {
  final _reason = TextEditingController(text: 'PROVIDER_TOPPED_UP');
  String? _error;

  @override
  void dispose() { _reason.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Repartir du solde actuel'),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Le solde lu maintenant devient le nouveau départ de la jauge, par exemple après une recharge. '
          'C’est inscrit au journal.'),
      const SizedBox(height: 8),
      TextField(controller: _reason, decoration: const InputDecoration(labelText: 'Motif (code en majuscules)')),
      if (_error != null) Text(_error!),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuler')),
      FilledButton(onPressed: () {
        final reason = _reason.text.trim();
        if (!reasonPattern.hasMatch(reason)) {
          setState(() => _error = 'Motif en majuscules, par exemple PROVIDER_TOPPED_UP.');
        } else {
          Navigator.of(context).pop(reason);
        }
      }, child: const Text('Repartir de ce solde')),
    ],
  );
}

class _ResolveDialog extends StatefulWidget {
  const _ResolveDialog({required this.item});
  final FinanceCase item;
  @override
  State<_ResolveDialog> createState() => _ResolveDialogState();
}

class _ResolveDialogState extends State<_ResolveDialog> {
  late final bool _payment = widget.item.kind == 'payment';
  late String _outcome = _payment ? 'received' : 'sent';
  late final _amount = TextEditingController(text: '${widget.item.amountXaf}');
  final _reason = TextEditingController(text: 'PROVIDER_DASHBOARD_CHECKED');
  String? _error;

  @override
  void dispose() { _amount.dispose(); _reason.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final options = _payment
        ? {'received': 'Reçu chez le prestataire', 'not_received': 'Pas reçu'}
        : {'sent': 'Envoyé par le prestataire', 'not_sent': 'Pas envoyé : tout rendre'};
    return AlertDialog(
      title: Text(_payment ? 'Régler un paiement' : 'Régler un retrait'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        RadioGroup<String>(groupValue: _outcome, onChanged: (v) => setState(() => _outcome = v!), child: Column(children: [
          for (final e in options.entries) RadioListTile<String>(value: e.key, title: Text(e.value)),
        ])),
        if (_outcome == 'received') ...[
          TextField(controller: _amount, keyboardType: TextInputType.number, decoration: const InputDecoration(
              labelText: 'Montant réellement reçu (F)')),
          const Text('Il va dans le crédit Ouimoon du payeur, jamais directement à la prestation.'),
        ],
        const SizedBox(height: 8),
        TextField(controller: _reason, decoration: const InputDecoration(labelText: 'Motif (code en majuscules)')),
        if (_error != null) Text(_error!),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuler')),
        FilledButton(onPressed: () {
          final amount = _outcome == 'received' ? int.tryParse(_amount.text.trim()) : 0;
          if (amount == null || (_outcome == 'received' && (amount < 1 || amount > widget.item.amountXaf))) {
            setState(() => _error = 'Montant entre 1 et ${francs(widget.item.amountXaf)}.');
          } else if (!reasonPattern.hasMatch(_reason.text.trim())) {
            setState(() => _error = 'Motif en majuscules, par exemple PROVIDER_DASHBOARD_CHECKED.');
          } else {
            Navigator.of(context).pop((_outcome, amount, _reason.text.trim()));
          }
        }, child: const Text('Enregistrer')),
      ],
    );
  }
}

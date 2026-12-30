import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'email_budget_page.dart' show doualaMoment;
import 'finance_page.dart' show francs;
import 'models.dart';

String _range(int lowest) => 'Écris une somme de $lowest à ${francs(withdrawalMinimumHighest)}, par centaines.';

String withdrawalMinimumMessage(Object error, [int lowest = withdrawalMinimumLowest]) {
  if (error is ApiProblem && error.uncertain) {
    return 'Pas de réponse fiable du serveur. Touche « Réessayer » : le changement ne sera pas appliqué deux fois.';
  }
  if (error is ApiProblem) {
    final text = switch (error.code) {
      'SETTING_OUT_OF_RANGE' => _range(lowest),
      'ACTION_NOT_ALLOWED' => 'Ton compte n’a pas l’accès « Réglages ».',
      'IDEMPOTENCY_KEY_REUSED' => 'Ce changement ne correspond plus à la tentative précédente. Vérifie la somme, puis confirme à '
          'nouveau.',
      AdminApi.settingChanged => 'Le minimum a changé entre-temps : vérifie la somme affichée avant de recommencer.',
      _ => null,
    };
    if (text != null) return text;
  }
  return messageFor(error);
}

/// A change asked, kept with its key while its answer is unknown: sent again as confirmed, never applied twice.
class _Pending {
  const _Pending(this.key, this.xaf);
  final String key;
  final int xaf;
}

/// Founder, 28 December 2026 (« que je peux … mettre le minimum de retrait »): the smallest sum passengers and drivers can
/// withdraw, in the « Réglages » page of the super administrator.
class WithdrawalMinimumCard extends StatefulWidget {
  const WithdrawalMinimumCard({super.key, required this.session});
  final AgentSession session;
  @override
  State<WithdrawalMinimumCard> createState() => _WithdrawalMinimumCardState();
}

class _WithdrawalMinimumCardState extends State<WithdrawalMinimumCard> {
  static const _usual = [500, 1000, 2000, 5000];
  bool _valid(int xaf) => WithdrawalMinimum.valid(xaf) && xaf >= _view!.lowest;
  final _sum = TextEditingController();
  WithdrawalMinimum? _view;
  _Pending? _pending;
  String? _message;
  bool _loading = false, _busy = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _sum.dispose();
    super.dispose();
  }

  Future<void> _load({bool keepMessage = false}) async {
    if (_loading) return;
    setState(() { _loading = true; if (!keepMessage) _message = null; });
    try {
      final view = await s.api.withdrawalMinimum(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() { _view = view; _sum.text = '${view.xaf}'; });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted && !keepMessage) setState(() => _message = withdrawalMinimumMessage(problem));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _ask() async {
    final view = _view, xaf = int.tryParse(_sum.text);
    if (view == null || xaf == null || xaf == view.xaf || !_valid(xaf) || _busy) return;
    final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Changer le minimum ?'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
          children: [
        for (final line in [
          'Passagers et chauffeurs pourront retirer à partir de ${francs(xaf)}, au lieu de ${francs(view.xaf)}, frais compris. '
              'Cela vaut dès maintenant.',
          if (xaf < view.xaf)
            'Sur un petit retrait, la part fixe des frais pèse plus.'
          else
            'Une personne qui a moins de ${francs(xaf)} ne pourra plus les retirer avant d’atteindre cette somme. Si elle supprime '
                'son compte, elle y renonce.',
          'Les retraits déjà demandés ne changent pas. C’est inscrit au journal.',
        ]) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(line)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Retour')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Changer le minimum')),
      ],
    ));
    if (ok != true || !mounted) return;
    final pending = _pending;
    await _send(_Pending(pending != null && pending.xaf == xaf ? pending.key : randomKey(), xaf));
  }

  void _saved(WithdrawalMinimum view) {
    _view = view;
    _pending = null;
    _sum.text = '${view.xaf}';
    _message = 'Minimum enregistré : ${francs(view.xaf)}, dès maintenant.';
  }

  Future<void> _send(_Pending pending) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; _pending = pending; });
    try {
      final view = await s.api.setWithdrawalMinimum(s.client!, s.clientRef, s.admin!, pending.key, pending.xaf);
      if (mounted) setState(() => _saved(view));
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) {
        setState(() {
          _message = withdrawalMinimumMessage(problem, _view?.lowest ?? withdrawalMinimumLowest);
          // A clear refusal ends this attempt; only an unknown outcome keeps its key for « Réessayer ».
          if (!(problem is ApiProblem && problem.uncertain)) _pending = null;
        });
      }
      // The change may have been made although its answer was lost: today's sum says it.
      if (mounted && problem is ApiProblem && (problem.uncertain || problem.code == AdminApi.settingChanged)) {
        await _load(keepMessage: true);
        if (mounted && problem.uncertain && _view?.xaf == pending.xaf) setState(() => _saved(_view!));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final view = _view, pending = _pending;
    final xaf = int.tryParse(_sum.text);
    final valid = xaf != null && view != null && _valid(xaf);
    final at = view?.updatedAt;
    return AdminPanel(key: const ValueKey('withdrawal-minimum'), gap: 12, children: [
      const AdminHeading('Minimum de retrait', icon: Icons.account_balance_wallet_outlined),
      const Divider(),
      if (_loading || _busy) const LinearProgressIndicator(minHeight: 2),
      if (_message != null) Semantics(liveRegion: true, child: Text(_message!)),
      if (pending != null && !_busy) Align(alignment: Alignment.centerLeft,
          child: OutlinedButton(onPressed: () => _send(pending), child: Text('Réessayer : ${francs(pending.xaf)}'))),
      if (view == null && !_loading) Align(alignment: Alignment.centerLeft,
          child: OutlinedButton(onPressed: _load, child: const Text('Réessayer'))),
      if (view != null) ...[
        Text('Actuellement : ${francs(view.xaf)}', style: text.titleLarge),
        Text(at == null ? 'Valeur de départ, jamais changée.'
            : 'Changé le ${doualaMoment(at)}, heure de Douala, par ${view.updatedBy}.', style: text.bodySmall),
        const Text('La plus petite somme qu’un passager ou un chauffeur peut retirer, frais compris.'),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final usual in _usual.where((xaf) => xaf >= view.lowest)) ChoiceChip(label: Text(francs(usual)), selected: xaf == usual,
              onSelected: _busy ? null : (_) => setState(() => _sum.text = '$usual')),
        ]),
        TextField(
          key: const ValueKey('withdrawal-minimum-field'),
          controller: _sum,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
          decoration: InputDecoration(labelText: 'Nouveau minimum', suffixText: 'F', errorText: valid ? null : _range(view.lowest), errorMaxLines: 3),
          onChanged: (_) => setState(() {}),
        ),
        if (view.lowest > withdrawalMinimumLowest) Text('Avec les frais de paiement du moment, un retrait de moins de ${francs(view.lowest)} ne '
            'laisserait presque rien à la personne.', style: text.bodySmall),
        const Divider(),
        FilledButton(onPressed: _busy || !valid || xaf == view.xaf ? null : _ask, child: const Row(
          mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.save_outlined, size: 18), SizedBox(width: 8), Flexible(child: Text('Enregistrer')),
          ],
        )),
      ],
    ]);
  }
}

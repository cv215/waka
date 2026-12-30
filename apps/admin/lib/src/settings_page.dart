import 'package:flutter/material.dart';

import 'activity_notifications_page.dart';
import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'email_budget_page.dart' show doualaMoment;
import 'models.dart';
import 'withdrawal_minimum_card.dart';

/// « 4 h »: whole hours as the page writes them.
String hoursLabel(int hours) => '$hours\u202fh';

/// The setting's refusals, in the founder's words; anything else as everywhere in the administration.
String disputeWindowMessage(Object error) {
  if (error is ApiProblem && error.uncertain) {
    return 'Pas de réponse fiable du serveur. Touche « Réessayer » : le changement ne sera pas appliqué deux fois.';
  }
  if (error is ApiProblem) {
    final text = switch (error.code) {
      'WINDOW_OUT_OF_RANGE' => 'Choisis un délai en heures entières, de $disputeWindowLowest à $disputeWindowHighest heures.',
      'ACTION_NOT_ALLOWED' => 'Ton compte n’a pas l’accès « Réglages ».',
      'IDEMPOTENCY_KEY_REUSED' => 'Ce changement ne correspond plus à la tentative précédente. Vérifie le délai choisi, puis '
          'confirme à nouveau.',
      AdminApi.windowChanged => 'Le délai a changé entre-temps : vérifie la valeur affichée avant de recommencer.',
      _ => null,
    };
    if (text != null) return text;
  }
  return messageFor(error);
}

/// A change asked, kept with its key while its answer is unknown: retried as it was confirmed, never applied twice.
class _Pending {
  const _Pending(this.key, this.hours);
  final String key;
  final int hours;
}

/// Founder, 6 December 2026: « on va passer à 1 h minimum et 4 h maximum ». The super administrator's settings:
/// the time a client has to dispute a city ride's payment, the smallest withdrawal, the activity notifications. A finished ride keeps the deadline set when it ended.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  DisputeWindow? _view;
  int? _choice;
  String? _message;
  bool _loading = false, _busy = false;
  _Pending? _pending;
  int _generation = 0;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Only the last reading is shown, whatever order the answers come back in.
  Future<void> _load({bool keepMessage = false}) async {
    final generation = ++_generation;
    setState(() { _loading = true; if (!keepMessage) _message = null; });
    try {
      final view = await s.api.disputeWindow(s.client!, s.clientRef, s.admin!);
      if (mounted && generation == _generation) setState(() { _view = view; _choice = null; });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted && generation == _generation) setState(() => _message = disputeWindowMessage(problem));
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _ask() async {
    final view = _view, hours = _choice;
    if (view == null || hours == null || hours == view.hours || _busy) return;
    final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Changer le délai ?'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
          children: [
        for (final line in [
          'Le client pourra contester le paiement d’une course pendant ${hoursLabel(hours)} après sa fin, au lieu de '
              '${hoursLabel(view.hours)}. Cela vaut pour les courses qui se terminent à partir de maintenant.',
          'Les courses déjà terminées gardent leur propre délai.',
          'Les bonus de parrainage sont validés à la fin du délai de chaque course, s’il n’y a pas de contestation, puis '
              'versés le lendemain à 4\u202fh (heure de Douala). Les voyages gardent 48 heures après l’embarquement.',
          'C’est inscrit au journal.',
        ]) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(line)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Retour')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Changer le délai')),
      ],
    ));
    if (ok != true || !mounted) return;
    // The same key as long as the agent sends the same change again: a lost answer is never applied twice.
    final pending = _pending;
    await _send(_Pending(pending != null && pending.hours == hours ? pending.key : randomKey(), hours));
  }

  Future<void> _send(_Pending pending) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; _pending = pending; });
    try {
      final view = await s.api.setDisputeWindow(s.client!, s.clientRef, s.admin!, pending.key, pending.hours);
      if (mounted) {
        setState(() {
          _view = view;
          _choice = null;
          _pending = null;
          _message = 'Délai enregistré : ${hoursLabel(view.hours)} pour les courses qui se terminent à partir de maintenant.';
        });
      }
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) {
        setState(() {
          _message = disputeWindowMessage(problem);
          // A clear refusal ends this attempt; only an unknown outcome keeps its key for « Réessayer ».
          if (!(problem is ApiProblem && problem.uncertain)) _pending = null;
        });
      }
      // Another value came back: the page shows today's, and the agent decides again.
      if (mounted && problem is ApiProblem && problem.code == AdminApi.windowChanged) await _load(keepMessage: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final side = narrow ? 16.0 : 24.0;
    final view = _view, pending = _pending;
    return RefreshIndicator(onRefresh: _load, color: AdminColors.ink, child: ListView(
      padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 32),
      children: [
        Row(children: [
          Expanded(child: Text('Réglages', style: text.headlineSmall)),
          IconButton(tooltip: 'Actualiser', onPressed: _loading || _busy ? null : _load, icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 2),
        Text(s.canManageGrants ? 'Changements inscrits au journal. Tu es prévenu si quelqu’un d’autre en fait un.'
                : 'Changements inscrits au journal. Le fondateur est prévenu.',
            style: text.bodyMedium?.copyWith(color: AdminColors.mute)),
        const SizedBox(height: 10),
        SizedBox(height: 2, child: _loading || _busy ? const LinearProgressIndicator(minHeight: 2) : null),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 10),
            child: Semantics(liveRegion: true, child: Text(_message!))),
        if (pending != null && !_busy) Padding(padding: const EdgeInsets.only(top: 8), child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(onPressed: () => _send(pending), child: Text('Réessayer : ${hoursLabel(pending.hours)}')))),
        if (view == null && !_loading) Padding(padding: const EdgeInsets.only(top: 8),
            child: Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: _load, child: const Text('Réessayer')))),
        const SizedBox(height: 16),
        AdminColumns(minWidth: 325, children: [
          WithdrawalMinimumCard(key: const ValueKey('withdrawal-minimum-setting'), session: s),
          if (view != null) _window(context, view) else const SizedBox.shrink(),
          // Keep the notification card alive while the independent dispute window loads.
          ActivitySettingsCard(key: const ValueKey('activity-settings'), session: s),
        ]),
      ],
    ));
  }

  Widget _window(BuildContext context, DisputeWindow view) {
    final text = Theme.of(context).textTheme;
    final chosen = _choice ?? view.hours;
    final at = view.updatedAt;
    return AdminPanel(
      key: const ValueKey('payment-dispute-window'),
      gap: 12, children: [
        const AdminHeading('Délai pour contester le paiement d’une course', icon: Icons.schedule_outlined),
        const Divider(),
        Text('Actuellement : ${hoursLabel(view.hours)}', style: text.titleLarge),
        Text(at == null ? 'Valeur de départ, jamais changée.'
            : 'Changé le ${doualaMoment(at)}, heure de Douala, par ${view.updatedBy}.', style: text.bodySmall),
        const Text('En ville, le délai court dès la fin de la course.'),
        LayoutBuilder(builder: (context, box) {
          if (box.maxWidth < 248 * MediaQuery.textScalerOf(context).scale(14) / 14) {
            return Wrap(spacing: 8, runSpacing: 4, children: [
              for (final h in view.choices)
                ChoiceChip(label: Text(hoursLabel(h)), selected: chosen == h, showCheckmark: false,
                    onSelected: _busy ? null : (_) => setState(() => _choice = h)),
            ]);
          }
          return SegmentedButton<int>(
            showSelectedIcon: false,
            segments: [for (final h in view.choices) ButtonSegment(value: h, label: Text(hoursLabel(h)))],
            selected: {chosen},
            onSelectionChanged: _busy ? null : (picked) => setState(() => _choice = picked.first),
          );
        }),
        Text('Bonus de parrainage validé à l’échéance, versé le lendemain à 4\u202fh (heure de Douala).',
            style: text.bodySmall),
        Text('Voyages · 48 heures après l’embarquement, sans changement.', style: text.titleSmall),
        const Divider(),
        FilledButton(onPressed: _busy || chosen == view.hours ? null : _ask, child: const Row(
          mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.save_outlined, size: 18), SizedBox(width: 8), Flexible(child: Text('Enregistrer')),
          ],
        )),
      ],
    );
  }
}

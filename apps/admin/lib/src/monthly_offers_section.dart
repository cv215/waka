import 'package:flutter/material.dart';

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'finance_page.dart' show francs;
import 'models.dart';
import 'statistics_page.dart' show monthNames;
import 'tasks.dart' show Urgency, UrgencyPill;

/// K88, « Remise du mois, sur mesure » (founder, 22 December 2026): each month's budget, worked out by the server from the
/// passengers who agreed. Totals only, never a person. The founder alone accepts, refuses or stops it.
class MonthlyOffersSection extends StatefulWidget {
  const MonthlyOffersSection({super.key, required this.session});
  final AgentSession session;
  @override
  State<MonthlyOffersSection> createState() => MonthlyOffersSectionState();
}

class MonthlyOffersSectionState extends State<MonthlyOffersSection> {
  MonthlyOffersView? _view;
  String? _message;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() => _run(_read);

  Future<void> _read() async {
    final view = await s.api.monthlyOffers(s.client!, s.clientRef, s.admin!);
    if (mounted) setState(() => _view = view);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await action();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) {
        setState(() => _message = switch (problem is ApiProblem ? problem.code : null) {
          'INVALID_REQUEST' => 'Cette remise ne peut plus être accordée : le mois est fini, ou ses chiffres ont changé depuis le calcul. '
              'Tu peux seulement la refuser.',
          'SUPER_ADMIN_ONLY' => 'Ton compte n’a pas l’accès « Décisions réservées ».',
          _ => messageFor(problem),
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decide(MonthlyCampaign c, String decision) async {
    final month = _month(c.month);
    final (title, text, act, done) = switch (decision) {
      'accept' => ('Accorder la remise ${_of(month)}\u00a0?', '${_people(c.offers)} ${c.offers == 1 ? 'recevra sa remise' : 'recevront leur remise'} tout de '
          'suite, jusqu’à la fin du mois. Ouimoon paiera ${francs(c.offeredXaf)} au plus.', 'Accorder', 'Remise accordée.'),
      'refuse' => ('Refuser la remise ${_of(month)}\u00a0?', 'Personne n’aura de remise sur mesure ce mois-ci. Ce choix est définitif pour $month.', 'Refuser', 'Remise refusée.'),
      _ => ('Arrêter la remise ${_of(month)}\u00a0?', 'Plus aucune course n’aura cette remise, et elle ne pourra pas être relancée. Les courses déjà acceptées la gardent.',
          'Arrêter', 'Remise arrêtée.'),
    };
    final sure = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      scrollable: true, insetPadding: const EdgeInsets.all(16), title: Text(title), content: Text(text), actions: [
      OutlinedButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
      FilledButton.icon(onPressed: () => Navigator.pop(context, true),
          icon: Icon(switch (decision) { 'accept' => Icons.check, 'refuse' => Icons.close, _ => Icons.stop_circle_outlined }),
          label: Text(act)),
    ]));
    if (sure != true) return;
    await _run(() async {
      await s.api.decideMonthlyOffer(s.client!, s.clientRef, s.admin!, c.id!, decision);
      _message = done;
      await _read();
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, view = _view;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const AdminHeading('Remise du mois, sur mesure', icon: Icons.calendar_month_outlined,
          subtitle: 'Rien ne part sans l’accord du fondateur ou de son adjoint.'),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true, child: Text(_message!))),
      const SizedBox(height: 5),
      if (view == null && _busy) LinearProgressIndicator(color: AdminColors.ink),
      if (view == null && !_busy) OutlinedButton.icon(onPressed: load, icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
      if (view != null) ...[
        Text('${view.agreed == 0 ? 'Aucun passager n’a encore' : '${_people(view.agreed)} ${view.agreed == 1 ? 'a' : 'ont'}'} activé « Mes offres sur mesure ». '
            'Prochain calcul : ${_day(view.nextAt)}.', style: text.bodySmall),
        for (final c in view.months) ...[const SizedBox(height: 12), _card(c)],
      ],
      const AdminHelp(title: 'Calcul de la remise', child: Text(
        'Les courses du mois précédent servent de base. Maximum 20 % du revenu généré par passager inscrit '
        'et 500 000\u00a0F au total.')),
    ]);
  }

  Widget _card(MonthlyCampaign c) {
    final text = Theme.of(context).textTheme, now = DateTime.now().toUtc(), over = !c.endsAt.isAfter(now);
    final month = _month(c.month), before = _month(c.basedOn);
    final figures = text.bodySmall?.copyWith(color: AdminColors.mute, fontFeatures: const [FontFeature.tabularFigures()]);
    final (word, urgency) = switch (c.state) {
      'none' => ('Aucune remise', Urgency.normal),
      'pending' when over => ('Trop tard', Urgency.normal),
      'pending' => ('En attente d’accord', Urgency.soon),
      'active' when over => ('Terminée', Urgency.normal),
      'active' => ('En cours', Urgency.normal),
      'refused' => ('Refusée', Urgency.normal),
      'ended' when c.decidedAt == null => ('Sans réponse', Urgency.normal),
      _ => ('Arrêtée', Urgency.normal),
    };
    final unanswered = c.state == 'ended' && c.decidedAt == null, spent = !unanswered && {'active', 'ended'}.contains(c.state);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AdminColors.paper, borderRadius: AdminRadii.tile, border: Border.all(color: AdminColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, runSpacing: 6, children: [
          Text('${month[0].toUpperCase()}${month.substring(1)} ${c.month.substring(0, 4)}', style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          UrgencyPill(word, urgency),
        ]),
        const SizedBox(height: 8),
        if (c.state == 'none') Text(c.people == 0 ? 'Aucune course ${_of(before)} ne donnait droit à une remise.'
            : 'Les courses ${_of(before)} ne permettaient aucune remise sans perte.', style: text.bodyMedium)
        else if (unanswered) Text('Personne n’a eu de remise ce mois-là.', style: text.bodyMedium)
        else ...[
          Text(spent ? '${francs(c.spentXaf)} utilisés sur ${francs(c.offeredXaf)} au plus' : '${francs(c.offeredXaf)} au plus',
              style: text.titleSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
          Text('${_people(c.offers)} · ${_rides(c.rides)} · ${francs(c.largestXaf)} au plus pour une même personne', style: figures),
          if (spent) Text(c.uses == 0 ? 'Pas encore utilisée' : '${_rides(c.uses)} avec la remise', style: figures),
        ],
        if (c.people > 0) Text('${_people(c.people)} ${c.people == 1 ? 'a' : 'ont'} rapporté ${francs(c.earnedXaf)} à Ouimoon en $before, frais de paiement déduits', style: figures),
        if (c.mayDecide) ...[
          const SizedBox(height: 12),
          AdminActions(children: [
            FilledButton.icon(onPressed: _busy ? null : () => _decide(c, 'accept'),
                icon: const Icon(Icons.check), label: const Text('Accorder la remise')),
            OutlinedButton.icon(onPressed: _busy ? null : () => _decide(c, 'refuse'),
                icon: const Icon(Icons.close), label: const Text('Refuser la remise')),
          ]),
        ] else if (c.state == 'active' && !over && s.canDirect) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: _busy ? null : () => _decide(c, 'stop'),
              icon: const Icon(Icons.stop_circle_outlined), label: const Text('Arrêter la remise')),
        ],
      ]),
    );
  }

  static String _month(String value) => monthNames[int.parse(value.substring(5)) - 1];
  static String _of(String month) => {'a', 'o'}.contains(month[0]) ? 'd’$month' : 'de $month';
  static String _people(int n) => n <= 1 ? '$n passager' : '$n passagers';
  static String _rides(int n) => n <= 1 ? '$n course' : '$n courses';
  /// In Douala, one hour ahead of UTC all year, whatever the computer's clock says.
  static String _day(DateTime at) {
    final l = at.toUtc().add(const Duration(hours: 1));
    return 'le ${l.day == 1 ? '1er' : l.day} ${monthNames[l.month - 1]} à ${l.hour} h, heure du Cameroun';
  }
}

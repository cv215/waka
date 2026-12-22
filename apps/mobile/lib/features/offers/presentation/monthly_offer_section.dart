import 'package:flutter/material.dart';

import '../../../core/presentation/ask_before.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/monthly_offer_models.dart';
import '../../identity/data/offer_models.dart' show francs;
import '../../identity/data/vehicle_photo_models.dart';
import 'offer_card.dart';

/// « Mes offres sur mesure » (K88, founder, 22 December 2026: « en fonction de leur bilan d'activité sur le mois, leur
/// proposer une offre sur mesure », with the person's agreement). Off at first: turning it on says what is looked at before
/// anything is. Every figure comes from the server; [onView] tells the page what is shown.
class MonthlyOfferSection extends StatefulWidget {
  const MonthlyOfferSection({super.key, required this.login, required this.onView});
  final LoginFlow login;
  final ValueChanged<MonthlyOfferView> onView;
  @override
  State<MonthlyOfferSection> createState() => _MonthlyOfferSectionState();
}

class _MonthlyOfferSectionState extends State<MonthlyOfferSection> {
  MonthlyOfferView? _view;
  bool _busy = false, _notRead = false, _notSaved = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => _ask((gateway, session, client) => gateway.monthlyOffer(session, client), saving: false);

  Future<void> _ask(Future<MonthlyOfferView> Function(MonthlyOfferGateway, LoginSession, String) call, {required bool saving}) async {
    if (_busy) return;
    setState(() { _busy = true; _notRead = _notSaved = false; });
    try {
      final session = widget.login.session, client = widget.login.clientInstance;
      if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.denied);
      final view = await call(widget.login.gateway as MonthlyOfferGateway, session, client);
      if (!mounted) return;
      setState(() => _view = view);
      widget.onView(view);
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => saving ? _notSaved = true : _notRead = true);
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _turn(bool on) async {
    if (_busy) return;
    final sure = on ? await _agree() : _view?.offer == null || await askBefore(context, title: tr('Arrêter tes offres sur mesure ?'),
        text: tr('Ta remise du mois sera perdue, même si tu les réactives plus tard.'), keep: tr('Garder'), act: tr('Arrêter'));
    if (!sure || !mounted) return;
    await _ask((gateway, session, client) => gateway.agreeToMonthlyOffer(session, client, on), saving: true);
  }

  /// What the person agrees to, before anything is looked at.
  Future<bool> _agree() async => await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) {
      final theme = Theme.of(context);
      Widget line(IconData icon, String title, String text) => Padding(padding: const EdgeInsets.only(top: 16), child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 22, color: theme.colorScheme.onSurface),
          const SizedBox(width: 14),
          Expanded(child: Text.rich(TextSpan(children: [
            TextSpan(text: '$title ', style: const TextStyle(fontWeight: FontWeight.w600)), TextSpan(text: text),
          ]))),
        ],
      ));
      return SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Recevoir des offres sur mesure ?').replaceFirst(' ?', '\u00a0?'), style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(tr('Au début de chaque mois, Ouimoon regarde ton mois passé et te propose une remise adaptée. Certains mois, il n’y en a pas.')),
          line(Icons.receipt_long_outlined, tr('Ce qui est regardé :'), tr('tes courses terminées, leur prix, partagées ou VIP, et celles qui ont été remboursées ou signalées.')),
          line(Icons.insights_outlined, tr('Ton bilan te montre aussi :'), tr('tes voyages et ce que tu as payé.')),
          line(Icons.lock_outline, tr('Jamais :'), tr('tes adresses, tes trajets, tes messages.')),
          line(Icons.toggle_off_outlined, tr('Tu restes libre :'), tr('tu peux tout arrêter ici, quand tu veux.')),
          const SizedBox(height: 24),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Activer'))),
          const SizedBox(height: 8),
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Pas maintenant'))),
        ],
      )));
    },
  ) ?? false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), view = _view;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    if (view == null) {
      if (!_notRead) return const SizedBox.shrink();
      return Padding(padding: const EdgeInsets.only(bottom: 16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(liveRegion: true, child: Text(tr('Tes offres sur mesure n’ont pas pu être chargées.'), style: muted)),
        TextButton(onPressed: _busy ? null : _load, child: Text(tr('Réessayer'))),
      ]));
    }
    final offer = view.offer;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(tr('Mes offres sur mesure'), style: theme.textTheme.titleMedium),
        subtitle: Text(tr('Chaque mois, une remise adaptée à tes courses.')),
        value: view.active,
        onChanged: _busy ? null : _turn,
      ),
      if (_notSaved) Semantics(liveRegion: true, child: Text(tr('Ce choix n’a pas pu être enregistré. Réessaie.'),
          style: TextStyle(color: theme.colorScheme.error))),
      if (offer != null) ...[
        const SizedBox(height: 8),
        OfferCard(title: tr('Remise du mois'), amount: '−${francs(offer.discountXaf)}', icon: Icons.event_available_outlined,
            detail: '${offer.ridesLeft == 1 ? tr('Sur ta prochaine course') : tr('Sur tes {ridesLeft} prochaines courses', {'ridesLeft': offer.ridesLeft})} · '
                '${tr('Jusqu’au {day} {month}', {'day': offer.lastDay.$3, 'month': monthName(offer.lastDay.$2)})}'),
      ],
      if (view.active) ...[
        if (offer == null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(
            tr('Aucune remise pour le moment. La prochaine sera calculée le 1er {month}, selon tes courses du mois.', {'month': monthName(view.nextMonth)}),
            style: muted)),
        const SizedBox(height: 20),
        Text(tr('Ton bilan'), style: theme.textTheme.titleMedium),
        for (final month in view.months) _month(theme, month),
      ],
      const Divider(height: 40),
    ]);
  }

  /// « Janvier   1 040 F », what was taken below, and what Ouimoon paid.
  Widget _month(ThemeData theme, MonthSummary month) {
    final name = monthName(month.month), small = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final taken = [if (month.rides > 0) _rides(month), if (month.voyages > 0) month.voyages == 1 ? tr('1 voyage') : tr('{n} voyages', {'n': month.voyages})];
    return Padding(padding: const EdgeInsets.only(top: 12), child: MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Expanded(child: Text('${name[0].toUpperCase()}${name.substring(1)}', style: theme.textTheme.bodyLarge)),
        if (taken.isNotEmpty) Text(francs(month.spentXaf), style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()])),
      ]),
      Text(taken.isEmpty ? tr('Aucun trajet') : taken.join(' · '), style: small),
      if (month.savedXaf > 0) Text(tr('{amount} économisés', {'amount': francs(month.savedXaf)}),
          style: small?.copyWith(color: successColor(theme.colorScheme))),
    ])));
  }

  static String _rides(MonthSummary month) {
    if (month.rides == 1) return tr('1 course');
    return month.favorite == 'vip' ? tr('{n} courses, surtout VIP', {'n': month.rides}) : tr('{n} courses, surtout partagées', {'n': month.rides});
  }
}

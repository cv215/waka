import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'email_budget_page.dart' show doualaMoment;
import 'models.dart';
import 'statistics_page.dart' show grouped;

// Founder, 13 December 2026: the notifications that make clients open Ouimoon. « 5 notifications minimum par jour et
// des notifications qui donnent envie de faire une course. » The super administrator sets how many and when; the
// statistics show, by kind, how many left, were opened and made people turn them off.

/// « 8 h »: the hour of Douala as the page writes it.
String hourLabel(int hour) => '$hour h';

/// The kinds in the founder's words.
const activityKindLabels = {
  'first_ride': 'Ta première course t’attend',
  'voyage_seats': 'Places libres en voyage',
  'drivers_nearby': 'Chauffeurs près de toi',
  'city_moment': 'Moments de la ville',
  'weekly_rides': 'Chiffres de la semaine',
  'ride_wish': 'Envie de faire une course',
  'none': 'Coupées sans notification reçue avant',
};

String activitySettingsMessage(Object error) {
  if (error is ApiProblem && error.uncertain) {
    return 'Pas de réponse fiable du serveur. Touche « Réessayer » : le changement ne sera pas appliqué deux fois.';
  }
  if (error is ApiProblem) {
    final text = switch (error.code) {
      'SETTING_OUT_OF_RANGE' => 'Choisis de 0 à $activityMaxPerDay notifications par jour, entre ${hourLabel(activityEarliestHour)} '
          'et ${hourLabel(activityLatestHour)}, avec au moins deux heures d’écart.',
      'ACTION_NOT_ALLOWED' => 'Seul le super administrateur peut voir et changer ce réglage.',
      'IDEMPOTENCY_KEY_REUSED' => 'Ce changement ne correspond plus à la tentative précédente. Vérifie les valeurs, puis confirme à '
          'nouveau.',
      AdminApi.settingChanged => 'Le réglage a changé entre-temps : vérifie les valeurs affichées avant de recommencer.',
      _ => null,
    };
    if (text != null) return text;
  }
  return messageFor(error);
}

class _Choice {
  const _Choice(this.perDay, this.startHour, this.endHour, this.weeklyRidesMin);
  final int perDay, startHour, endHour, weeklyRidesMin;
  bool same(ActivitySettings v) =>
      perDay == v.perDay && startHour == v.startHour && endHour == v.endHour && weeklyRidesMin == v.weeklyRidesMin;
  bool sameAs(_Choice o) =>
      perDay == o.perDay && startHour == o.startHour && endHour == o.endHour && weeklyRidesMin == o.weeklyRidesMin;
}

class _Pending {
  const _Pending(this.key, this.choice);
  final String key;
  final _Choice choice;
}

/// The setting, in the « Réglages » page of the super administrator.
class ActivitySettingsCard extends StatefulWidget {
  const ActivitySettingsCard({super.key, required this.session});
  final AgentSession session;
  @override
  State<ActivitySettingsCard> createState() => _ActivitySettingsCardState();
}

class _ActivitySettingsCardState extends State<ActivitySettingsCard> {
  ActivitySettings? _view;
  _Choice? _choice;
  _Pending? _pending;
  String? _message;
  bool _loading = false, _busy = false;
  int _generation = 0;
  final _rides = TextEditingController();
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _rides.dispose();
    super.dispose();
  }

  Future<void> _load({bool keepMessage = false}) async {
    final generation = ++_generation;
    setState(() { _loading = true; if (!keepMessage) _message = null; });
    try {
      final view = await s.api.activitySettings(s.client!, s.clientRef, s.admin!);
      if (mounted && generation == _generation) {
        setState(() { _view = view; _choice = null; _rides.text = '${view.weeklyRidesMin}'; });
      }
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted && generation == _generation) setState(() => _message = activitySettingsMessage(problem));
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  _Choice _current(ActivitySettings view) =>
      _choice ?? _Choice(view.perDay, view.startHour, view.endHour, view.weeklyRidesMin);

  void _pick(ActivitySettings view, {int? perDay, int? startHour, int? endHour, int? weeklyRidesMin}) {
    final c = _current(view);
    setState(() => _choice = _Choice(perDay ?? c.perDay, startHour ?? c.startHour, endHour ?? c.endHour,
        weeklyRidesMin ?? c.weeklyRidesMin));
  }

  Future<void> _ask() async {
    final view = _view;
    if (view == null || _busy) return;
    final choice = _current(view);
    if (choice.same(view) || !ActivitySettings.valid(choice.perDay, choice.startHour, choice.endHour, choice.weeklyRidesMin)) return;
    final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Changer le réglage ?'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
          children: [
        for (final line in [
          choice.perDay == 0
              ? 'Plus aucune notification d’activité ne partira. Les alertes des courses continuent.'
              : 'Jusqu’à ${choice.perDay} notification${choice.perDay > 1 ? 's' : ''} par jour et par personne, réparties entre '
                  '${hourLabel(choice.startHour)} et ${hourLabel(choice.endHour)} (heure de Douala).',
          'Les chiffres de la semaine d’une ville sont annoncés à partir de ${grouped(choice.weeklyRidesMin)} trajets en 7 jours.',
          'Cela vaut à partir de maintenant. C’est inscrit au journal.',
        ]) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(line)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Retour')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Changer le réglage')),
      ],
    ));
    if (ok != true || !mounted) return;
    final pending = _pending;
    await _send(_Pending(pending != null && pending.choice.sameAs(choice) ? pending.key : randomKey(), choice));
  }

  Future<void> _send(_Pending pending) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; _pending = pending; });
    final c = pending.choice;
    try {
      final view = await s.api.setActivitySettings(s.client!, s.clientRef, s.admin!, pending.key, c.perDay, c.startHour, c.endHour,
          c.weeklyRidesMin);
      if (mounted) {
        setState(() {
          _view = view;
          _choice = null;
          _pending = null;
          _rides.text = '${view.weeklyRidesMin}';
          _message = 'Réglage enregistré.';
        });
      }
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) {
        setState(() {
          _message = activitySettingsMessage(problem);
          if (!(problem is ApiProblem && problem.uncertain)) _pending = null;
        });
      }
      if (mounted && problem is ApiProblem && problem.code == AdminApi.settingChanged) await _load(keepMessage: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final view = _view, pending = _pending;
    return Container(
      key: const ValueKey('activity-notifications'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(color: AdminColors.wash, borderRadius: AdminRadii.tile),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const AdminHeading('Notifications d’activité des clients', icon: Icons.notifications_none_rounded),
        const SizedBox(height: 8),
        Text('Si la colonne « Coupées » des statistiques monte, baisse le nombre par jour.', style: text.bodySmall),
        SizedBox(height: 10, child: _loading || _busy ? const Align(alignment: Alignment.bottomCenter,
            child: LinearProgressIndicator(minHeight: 2)) : null),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 6),
            child: Semantics(liveRegion: true, child: Text(_message!))),
        if (pending != null && !_busy) Padding(padding: const EdgeInsets.only(top: 8), child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(onPressed: () => _send(pending), child: const Text('Réessayer')))),
        if (view == null && !_loading) Padding(padding: const EdgeInsets.only(top: 8),
            child: Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: _load, child: const Text('Réessayer')))),
        if (view != null) ..._form(context, view),
        const SizedBox(height: 12),
        const AdminHelp(title: 'Quand les clients sont-ils prévenus ?', child: Text(
          'Ces messages concernent les chauffeurs à proximité, les places libres, la pluie, le vendredi soir, le bilan de la semaine ou la première course. '
          'Aucun envoi la nuit, moins de 20 minutes après le précédent, juste après une ouverture de Ouimoon ou après une course.')),
      ]),
    );
  }

  List<Widget> _form(BuildContext context, ActivitySettings view) {
    final text = Theme.of(context).textTheme;
    final c = _current(view);
    final at = view.updatedAt;
    final valid = ActivitySettings.valid(c.perDay, c.startHour, c.endHour, c.weeklyRidesMin);
    Widget hours(String label, int value, int from, int to, void Function(int) changed) => DropdownButtonFormField<int>(
      isExpanded: true,
      initialValue: value,
      decoration: InputDecoration(labelText: label),
      items: [for (var h = from; h <= to; h++) DropdownMenuItem(value: h, child: Text(hourLabel(h)))],
      onChanged: _busy ? null : (h) { if (h != null) changed(h); },
    );
    return [
      const SizedBox(height: 8),
      Text(view.perDay == 0 ? 'Actuellement : arrêtées'
          : 'Actuellement : ${view.perDay} par jour, de ${hourLabel(view.startHour)} à ${hourLabel(view.endHour)}',
          style: text.titleLarge),
      const SizedBox(height: 2),
      Text(at == null ? 'Valeur de départ, jamais changée.'
          : 'Changé le ${doualaMoment(at)}, heure de Douala, par ${view.updatedBy}.', style: text.bodySmall),
      const SizedBox(height: 14),
      Text('Notifications par jour et par personne', style: text.labelLarge),
      const SizedBox(height: 6),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (var n = 0; n <= view.maxPerDay; n++) ChoiceChip(
          label: Text('$n'),
          selected: c.perDay == n,
          onSelected: _busy ? null : (_) => _pick(view, perDay: n),
        ),
      ]),
      const SizedBox(height: 14),
      LayoutBuilder(builder: (context, box) {
        final start = hours('À partir de', c.startHour, view.earliestHour, view.latestHour - 2, (h) => _pick(view, startHour: h));
        final end = hours('Jusqu’à', c.endHour, view.earliestHour + 2, view.latestHour, (h) => _pick(view, endHour: h));
        if (box.maxWidth < 300 * MediaQuery.textScalerOf(context).scale(14) / 14) {
          return Column(children: [start, const SizedBox(height: 12), end]);
        }
        return Row(children: [Expanded(child: start), const SizedBox(width: 12), Expanded(child: end)]);
      }),
      const SizedBox(height: 14),
      TextField(
        controller: _rides,
        enabled: !_busy,
        keyboardType: TextInputType.number,
        maxLength: 7,
        decoration: const InputDecoration(labelText: 'Seuil de trajets par semaine', counterText: '', helperMaxLines: 5,
            helperText: 'Le nombre de trajets d’une ville en 7 jours n’est annoncé qu’au-dessus de ce seuil.'),
        onChanged: (value) {
          final n = int.tryParse(value.trim());
          _pick(view, weeklyRidesMin: n ?? -1);
        },
      ),
      if (!valid) Padding(padding: const EdgeInsets.only(top: 8), child: Text(
          'Choisis au moins deux heures d’écart, et un seuil de 1 à 1 000 000 trajets.',
          style: text.bodySmall?.copyWith(color: AdminColors.red))),
      const SizedBox(height: 16),
      Align(alignment: Alignment.centerLeft, child: FilledButton(
          onPressed: _busy || c.same(view) || !valid ? null : _ask, child: const Text('Enregistrer'))),
    ];
  }
}

/// « Notifications d’activité » in the statistics: by kind, sent, opened (and the share), turned off.
class ActivityMetricsSection extends StatefulWidget {
  const ActivityMetricsSection({super.key, required this.session});
  final AgentSession session;
  @override
  State<ActivityMetricsSection> createState() => ActivityMetricsSectionState();
}

class ActivityMetricsSectionState extends State<ActivityMetricsSection> {
  ActivityMetrics? _view;
  String? _message;
  bool _seven = true, _loading = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() { _loading = true; _message = null; });
    try {
      final view = await s.api.activityMetrics(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() => _view = view);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = messageFor(problem));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final view = _view;
    final rows = view == null ? const <ActivityKindCount>[] : (_seven ? view.lastSevenDays : view.lastThirtyDays);
    String share(ActivityKindCount r) => r.sent == 0 ? '–' : '${(r.opened * 100 / r.sent).round()} %';
    final total = rows.fold<(int, int, int)>((0, 0, 0), (t, r) => (t.$1 + r.sent, t.$2 + r.opened, t.$3 + r.turnedOff));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text('Notifications d’activité', style: text.titleLarge)),
      const SizedBox(height: 6),
      Text('Par type : combien sont parties, combien ont été ouvertes, et combien de personnes ont coupé les notifications '
          '(dans Compte, ou en les bloquant sur leur téléphone) dans les 48 heures après en avoir reçu une de ce type. '
          'Aucune donnée personnelle.', style: text.bodyMedium?.copyWith(color: AdminColors.mute)),
      const SizedBox(height: 12),
      SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: const [ButtonSegment(value: true, label: Text('7 jours')), ButtonSegment(value: false, label: Text('30 jours'))],
        selected: {_seven},
        onSelectionChanged: (chosen) => setState(() => _seven = chosen.first),
      ),
      const SizedBox(height: 6),
      SizedBox(height: 2, child: _loading ? const LinearProgressIndicator(minHeight: 2) : null),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Row(children: [
        Expanded(child: Semantics(liveRegion: true, child: Text(_message!))),
        TextButton(onPressed: _loading ? null : load, child: const Text('Réessayer')),
      ])),
      if (view != null) ...[
        const SizedBox(height: 8),
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(
          key: const ValueKey('activity-metrics'),
          columnSpacing: 18,
          horizontalMargin: 4,
          columns: const [
            DataColumn(label: Text('Type')),
            DataColumn(label: Text('Envoyées'), numeric: true),
            DataColumn(label: Text('Ouvertes'), numeric: true),
            DataColumn(label: Text('Part'), numeric: true),
            DataColumn(label: Text('Coupées'), numeric: true),
          ],
          rows: [
            for (final r in rows) DataRow(cells: [
              DataCell(Text(activityKindLabels[r.kind]!)),
              DataCell(Text(r.kind == 'none' ? '' : grouped(r.sent))),
              DataCell(Text(r.kind == 'none' ? '' : grouped(r.opened))),
              DataCell(Text(r.kind == 'none' ? '' : share(r))),
              DataCell(Text(grouped(r.turnedOff))),
            ]),
            DataRow(cells: [
              DataCell(Text('Total', style: text.titleSmall)),
              DataCell(Text(grouped(total.$1), style: text.titleSmall)),
              DataCell(Text(grouped(total.$2), style: text.titleSmall)),
              DataCell(Text(total.$1 == 0 ? '–' : '${(total.$2 * 100 / total.$1).round()} %', style: text.titleSmall)),
              DataCell(Text(grouped(total.$3), style: text.titleSmall)),
            ]),
          ],
        )),
        const SizedBox(height: 4),
        Text('Compté le ${doualaMoment(view.countedAt)}, heure de Douala.', style: text.bodySmall),
      ],
    ]);
  }
}

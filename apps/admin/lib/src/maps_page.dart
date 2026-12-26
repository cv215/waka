import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'email_budget_page.dart' show doualaMoment;
import 'models.dart';
import 'statistics_page.dart' show grouped;

/// « Google », « Ouimoon »: a map as the page names it.
String mapName(String provider) => provider == 'ouimoon' ? 'Ouimoon' : 'Google';

/// « passagers », « chauffeurs »: a public as the page names it.
String audienceName(String audience) => audience == 'drivers' ? 'chauffeurs' : 'passagers';

/// Why a map cannot be chosen now, in the founder's words.
String? mapRefusalText(String? code) => switch (code) {
  'MAPS_ENGINE_DOWN' => 'Notre moteur ne répond pas : la carte Ouimoon n’est pas possible pour l’instant.',
  'MAPS_PLACES_MISSING' => 'La liste de nos lieux manque sur le serveur.',
  'MAPS_GOOGLE_KEY_MISSING' => 'La clé Google du serveur manque.',
  _ => null,
};

/// The button's refusals, in the founder's words; anything else as everywhere in the administration.
String mapsMessage(Object error) {
  if (error is ApiProblem && error.uncertain) {
    return 'Pas de réponse fiable du serveur. Touche « Réessayer » : le changement ne sera pas appliqué deux fois.';
  }
  if (error is ApiProblem) {
    final text = mapRefusalText(error.code) ?? switch (error.code) {
      'RATE_LIMITED' => '$mapChangesPerDay changements par jour au plus. Réessaie demain.',
      'ACTION_NOT_ALLOWED' => 'Seul le super administrateur peut voir et changer la carte.',
      'IDEMPOTENCY_KEY_REUSED' => 'Ce changement ne correspond plus à la tentative précédente. Vérifie la carte choisie, puis '
          'confirme à nouveau.',
      AdminApi.mapChanged => 'La carte a changé entre-temps : vérifie le choix affiché avant de recommencer.',
      AdminApi.franceChanged => 'L’ouverture de la France a changé entre-temps : vérifie l’état affiché avant de recommencer.',
      _ => null,
    };
    if (text != null) return text;
  }
  return messageFor(error);
}

/// A change asked, kept with its key while its answer is unknown: retried as it was confirmed, never applied twice. For all
/// of France, [audience] is [_france] and [provider] is « open » or « closed ».
class _Pending {
  const _Pending(this.key, this.audience, this.provider);
  final String key, audience, provider;
  bool get france => audience == _france;
  String get retry => france
      ? (provider == 'open' ? 'Réessayer : ouvrir toute la France' : 'Réessayer : refermer toute la France')
      : 'Réessayer : ${mapName(provider)} pour les ${audienceName(audience)}';
}

const _france = 'france';

/// Founder, 20 December 2026 (« Bouton dans l'admin », « mais pas que le basculement sur le passager hein chauffeur compris
/// aussi »): Google or the Ouimoon map (MapLibre and our engine), for the passengers and for the drivers. A ride under way
/// keeps its map. The super administrator only; each change is in the journal.
class MapsPage extends StatefulWidget {
  const MapsPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<MapsPage> createState() => _MapsPageState();
}

class _MapsPageState extends State<MapsPage> {
  MapsSettings? _view;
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
      final view = await s.api.maps(s.client!, s.clientRef, s.admin!);
      if (mounted && generation == _generation) setState(() => _view = view);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted && generation == _generation) setState(() => _message = mapsMessage(problem));
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _ask(String audience, String provider) async {
    final view = _view;
    if (view == null || _busy || view.of(audience).provider == provider) return;
    final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text('Passer la carte des ${audienceName(audience)} sur ${mapName(provider)} ?'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
          children: [
        for (final line in [
          'Les courses en cours gardent leur carte.',
          'Les ${audienceName(audience)} verront la carte ${mapName(provider)} à leur prochaine ouverture ou dans la minute.',
          'C’est inscrit au journal.',
        ]) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(line)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Retour')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Changer la carte')),
      ],
    ));
    if (ok != true || !mounted) return;
    // The same key as long as the founder sends the same change again: a lost answer is never applied twice.
    final pending = _pending;
    final same = pending != null && pending.audience == audience && pending.provider == provider;
    await _send(_Pending(same ? pending.key : randomKey(), audience, provider));
  }

  /// Founder, 20 December 2026: « active aussi la possibilité de rouler à toute la france j'ai besoin de tester mais permet moi
  /// de fermer cette possibilité moi meme depuis mon poste admin ».
  Future<void> _askFrance(bool open) async {
    final view = _view;
    if (view == null || _busy || view.franceOpen == open) return;
    final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(open ? 'Ouvrir toute la France ?' : 'Refermer toute la France ?'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
          children: [
        for (final line in open ? const [
          'Départ et arrivée partout en France métropolitaine (sans la Corse), jamais entre la France et le Cameroun.',
          '60 km de route au plus, d’une ville à l’autre aussi, comme ailleurs.',
          'Avec la carte Ouimoon, les prix marchent dans le Nord-Pas-de-Calais ; ailleurs en France, mets la carte Google.',
          'Tu pourras refermer quand tu veux. C’est inscrit au journal.',
        ] : const [
          'Seuls le Cameroun et le Nord restent ouverts.',
          'Les courses déjà commandées continuent ; un prix déjà affiché peut encore être commandé pendant 5 minutes au plus.',
          'C’est inscrit au journal.',
        ]) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(line)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Retour')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(open ? 'Ouvrir' : 'Refermer')),
      ],
    ));
    if (ok != true || !mounted) return;
    final provider = open ? 'open' : 'closed', pending = _pending;
    final same = pending != null && pending.france && pending.provider == provider;
    await _send(_Pending(same ? pending.key : randomKey(), _france, provider));
  }

  Future<void> _send(_Pending pending) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; _pending = pending; });
    try {
      final view = pending.france
          ? await s.api.setFrance(s.client!, s.clientRef, s.admin!, pending.key, pending.provider == 'open')
          : await s.api.setMap(s.client!, s.clientRef, s.admin!, pending.key, pending.audience, pending.provider);
      if (mounted) {
        setState(() {
          _view = view;
          _pending = null;
          _message = pending.france
              ? (view.franceOpen ? 'Toute la France : ouverte.' : 'Toute la France : fermée. Le Cameroun et le Nord restent ouverts.')
              : 'Carte des ${audienceName(pending.audience)} : ${mapName(view.of(pending.audience).provider)}.';
        });
      }
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) {
        setState(() {
          _message = mapsMessage(problem);
          // A clear refusal ends this attempt; only an unknown outcome keeps its key for « Réessayer ».
          if (!(problem is ApiProblem && problem.uncertain)) _pending = null;
        });
      }
      // A refusal may come from a change of the server's state: the page shows today's, with the reason beside it.
      if (mounted && problem is ApiProblem && !problem.uncertain) await _load(keepMessage: true);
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
          Expanded(child: Text('Cartes', style: text.headlineSmall)),
          IconButton(tooltip: 'Actualiser', onPressed: _loading || _busy ? null : _load, icon: const Icon(Icons.refresh)),
        ]),
        Text('Chaque changement est inscrit au journal.', style: text.bodySmall),
        SizedBox(height: 2, child: _loading || _busy ? const LinearProgressIndicator(minHeight: 2) : null),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 10),
            child: Semantics(liveRegion: true, child: Text(_message!))),
        if (pending != null && !_busy) Padding(padding: const EdgeInsets.only(top: 8), child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(onPressed: () => _send(pending), child: Text(pending.retry)))),
        if (view == null && !_loading) Padding(padding: const EdgeInsets.only(top: 8),
            child: Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: _load, child: const Text('Réessayer')))),
        if (view != null) ...[
          const SizedBox(height: 12),
          AdminColumns(children: [
            _map(context, view, 'passengers', 'Carte des passagers'),
            _map(context, view, 'drivers', 'Carte des chauffeurs'),
          ]),
          const AdminHelp(title: 'Quelle carte est utilisée ?', child: Text(
            'Passagers et chauffeurs ont chacun leur réglage. La carte Ouimoon utilise le moteur de calcul d’itinéraires de Ouimoon.')),
          const SizedBox(height: 6),
          _franceTile(context, view),
          const SizedBox(height: 16),
          _state(context, view),
        ],
      ],
    ));
  }

  Widget _map(BuildContext context, MapsSettings view, String audience, String title) {
    final text = Theme.of(context).textTheme;
    final choice = view.of(audience);
    final refused = mapRefusalText(choice.refusedReason);
    final at = choice.changedAt;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(color: AdminColors.wash, borderRadius: AdminRadii.tile),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AdminHeading(title, icon: audience == 'passengers' ? Icons.person_outline_rounded : Icons.directions_car_outlined),
        const SizedBox(height: 2),
        Text(at == null ? 'Google depuis le départ, jamais changée.'
            : 'Depuis le ${doualaMoment(at)}, heure de Douala ; avant : ${mapName(choice.previous ?? 'google')}.', style: text.bodySmall),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          key: ValueKey('map-$audience'),
          showSelectedIcon: false,
          segments: [
            for (final provider in const ['google', 'ouimoon'])
              ButtonSegment(value: provider, label: Text(mapName(provider)),
                  // The map that cannot work now is greyed, with its reason below.
                  enabled: provider == choice.provider || choice.refusedReason == null),
          ],
          selected: {choice.provider},
          onSelectionChanged: _busy ? null : (picked) => _ask(audience, picked.first),
        ),
        if (refused != null) Padding(padding: const EdgeInsets.only(top: 10),
            child: AdminNotice(refused)),
      ]),
    );
  }

  Widget _franceTile(BuildContext context, MapsSettings view) {
    final text = Theme.of(context).textTheme;
    final at = view.franceChangedAt;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(color: AdminColors.wash, borderRadius: AdminRadii.tile),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const AdminHeading('Rouler dans toute la France', icon: Icons.map_outlined),
        const SizedBox(height: 2),
        Text(view.franceOpen
            ? 'Ouvert depuis le ${doualaMoment(at!)}, heure de Douala : toute la France métropolitaine.'
            : at == null ? 'Fermé : le Cameroun et le Nord seulement.'
            : 'Fermé depuis le ${doualaMoment(at)}, heure de Douala : le Cameroun et le Nord seulement.', style: text.bodySmall),
        const SizedBox(height: 12),
        SegmentedButton<bool>(
          key: const ValueKey('france'),
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: false, label: Text('Fermé')),
            ButtonSegment(value: true, label: Text('Ouvert')),
          ],
          selected: {view.franceOpen},
          onSelectionChanged: _busy ? null : (picked) => _askFrance(picked.first),
        ),
      ]),
    );
  }

  Widget _state(BuildContext context, MapsSettings view) {
    final text = Theme.of(context).textTheme;
    final lines = [
      view.engineAnswers ? 'Notre moteur répond.' : 'Notre moteur ne répond pas.',
      view.googleConfigured
          ? 'Appels Google aujourd’hui : ${grouped(view.googleRoutesUsed)} sur ${grouped(view.googleRoutesLimit)} itinéraires, '
              '${grouped(view.googlePlacesUsed)} sur ${grouped(view.googlePlacesLimit)} recherches d’adresses.'
          : 'Pas de clé Google sur le serveur.',
      'Changements restants aujourd’hui : ${view.changesLeftToday} sur $mapChangesPerDay',
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final line in lines) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(line, style: text.bodyMedium)),
    ]);
  }
}

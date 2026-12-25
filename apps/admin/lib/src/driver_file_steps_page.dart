import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'email_budget_page.dart' show doualaMoment;
import 'models.dart';
import 'review_reasons.dart' show documentNames;

/// The name of something a driver file asks for; an unknown code of a newer server shows as it is.
String fileStepName(String code) => switch (code) {
  'brand' => 'Marque',
  'model' => 'Modèle',
  'year' => 'Année',
  'color' => 'Couleur',
  'registration' => 'Plaque',
  'authorizedTotalCapacity' => 'Nombre total de places (carte grise)',
  'offeredPassengerSeats' => 'Places proposées aux passagers',
  'usageRight' => 'À qui est la voiture',
  'PH01' => 'Avant de la voiture, avec la plaque',
  'IDENTITY_VIDEO' => 'Vidéo d’identité',
  _ => photoLabels[code] ?? documentNames[code] ?? code,
};

/// The four groups of the page; anything new falls in the papers.
enum _Group {
  car('La voiture', Icons.directions_car_outlined),
  photos('Les photos', Icons.photo_camera_outlined),
  papers('Les papiers', Icons.description_outlined),
  video('La vidéo', Icons.videocam_outlined);
  const _Group(this.title, this.icon);
  final String title;
  final IconData icon;

  static _Group of(String code) {
    if (code == 'IDENTITY_VIDEO') return video;
    if (photoViews.contains(code)) return photos;
    return code.startsWith(RegExp('[a-z]')) ? car : papers;
  }
}

String driverFileStepsMessage(Object error) {
  if (error is ApiProblem && error.uncertain) {
    return 'Pas de réponse fiable du serveur. Touche « Réessayer » : le changement ne sera pas appliqué deux fois.';
  }
  if (error is ApiProblem) {
    final text = switch (error.code) {
      'ACTION_NOT_ALLOWED' => 'Seul le fondateur peut changer la longueur du dossier.',
      'IDEMPOTENCY_KEY_REUSED' => 'Ce changement ne correspond plus à la tentative précédente. Vérifie la liste, puis enregistre à nouveau.',
      AdminApi.settingChanged => 'La liste a changé entre-temps : vérifie-la avant de recommencer.',
      _ => null,
    };
    if (text != null) return text;
  }
  return messageFor(error);
}

/// K94 (founder, 25 December 2026: « donnes moi juste la main mise dessus »): each thing of the driver file is asked before
/// or after its sending. Every examiner reads it; the server lets the founder alone change it.
class DriverFileStepsPage extends StatefulWidget {
  const DriverFileStepsPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<DriverFileStepsPage> createState() => _DriverFileStepsPageState();
}

class _DriverFileStepsPageState extends State<DriverFileStepsPage> {
  DriverFileSteps? _view;
  List<String> _before = const [];
  /// A change whose answer was lost: sent again with the same key.
  (String, List<String>)? _pending;
  String? _message;
  bool _loading = false, _busy = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool keepMessage = false}) async {
    setState(() { _loading = true; if (!keepMessage) _message = null; });
    try {
      final view = await s.api.driverFileSteps(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() { _view = view; _before = view.before; _pending = null; });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = driverFileStepsMessage(problem));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _set(Iterable<String> before) => setState(() {
    _before = DriverFileSteps.complete(before, _view!.known);
    _pending = null;
    _message = null;
  });
  void _place(String code, bool before) => _set(before ? [..._before, code] : [for (final c in _before) if (c != code) c]);

  Future<void> _save() async {
    if (_busy) return;
    final (key, before) = _pending ?? (randomKey(), _before);
    setState(() { _busy = true; _message = null; _pending = (key, before); });
    try {
      final view = await s.api.setDriverFileSteps(s.client!, s.clientRef, s.admin!, key, before);
      if (mounted) setState(() { _view = view; _before = view.before; _pending = null; _message = 'Enregistré : tous les dossiers en cours suivent déjà ce choix.'; });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (!mounted) return;
      setState(() {
        _message = driverFileStepsMessage(problem);
        if (!(problem is ApiProblem && problem.uncertain)) _pending = null;
      });
      if (problem is ApiProblem && {AdminApi.settingChanged, 'ACTION_NOT_ALLOWED'}.contains(problem.code)) await _load(keepMessage: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = _view, text = Theme.of(context).textTheme;
    final side = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(title: const Text('Longueur du dossier'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: _loading || _busy ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: ListView(
          padding: EdgeInsets.fromLTRB(side, 16, side, 32), children: [
        const Text('Avant : le chauffeur le donne pour pouvoir envoyer son dossier. Après : il l’ajoute quand il veut, pendant que '
            'l’équipe examine ou une fois validé.'),
        const SizedBox(height: 6),
        Text('Cela ne change pas ce qu’il faut pour valider un dossier.', style: text.bodySmall),
        SizedBox(height: 12, child: _loading || _busy ? const Align(alignment: Alignment.bottomCenter,
            child: LinearProgressIndicator(minHeight: 2)) : null),
        if (view == null && !_loading) ...[
          Semantics(liveRegion: true, child: Text(_message ?? '')),
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: _load, child: const Text('Réessayer'))),
        ],
        if (view != null) ..._list(view, text),
      ]))),
    );
  }

  List<Widget> _list(DriverFileSteps view, TextTheme text) {
    final free = view.mayChange && !_busy, at = view.updatedAt;
    final changed = _before.join(',') != view.before.join(',');
    return [
      Semantics(liveRegion: true, child: Text('${_before.length} chose${_before.length > 1 ? 's' : ''} à donner avant l’envoi',
          key: const Key('file-steps-count'), style: text.titleLarge)),
      for (final group in _Group.values) if (view.known.any((c) => _Group.of(c) == group)) ...[
        const SizedBox(height: 20),
        Semantics(header: true, child: Row(children: [
          Icon(group.icon, size: 20, color: AdminColors.soft),
          const SizedBox(width: 10),
          Text(group.title, style: text.titleMedium),
        ])),
        const SizedBox(height: 4),
        for (final code in view.known.where((c) => _Group.of(c) == group)) _row(view, code, free, text),
      ],
      const SizedBox(height: 20),
      if (_message != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Semantics(liveRegion: true, child: Text(_message!))),
      if (view.mayChange) Wrap(spacing: 12, runSpacing: 8, children: [
        FilledButton(key: const Key('save-file-steps'), onPressed: free && (changed || _pending != null) ? _save : null,
            child: Text(_pending != null && !_busy ? 'Réessayer' : 'Enregistrer')),
        if (changed) TextButton(onPressed: free ? () => _set(view.before) : null, child: const Text('Annuler')),
      ]) else Text('Seul le fondateur peut changer cette liste.', style: text.bodySmall?.copyWith(color: AdminColors.mute)),
      const SizedBox(height: 10),
      Text(at == null ? 'Réglage de départ, jamais changé.' : 'Changé le ${doualaMoment(at)}, heure de Douala, par ${view.updatedBy}.',
          style: text.bodySmall),
    ];
  }

  /// Why this one stays before, or null when it can be moved.
  String? _held(DriverFileSteps view, String code) {
    if (view.locked.contains(code)) return 'Toujours demandé avant';
    if (code == 'registration' && _before.any(DriverFileSteps.vehiclePapers.contains)) return 'Demandée avec un papier de la voiture';
    if (code == 'usageRight' && _before.contains('USE_AUTHORIZATION')) return 'Demandé avec l’autorisation du propriétaire';
    return null;
  }

  Widget _row(DriverFileSteps view, String code, bool free, TextTheme text) {
    final before = _before.contains(code), held = _held(view, code), name = fileStepName(code);
    return Container(
      key: Key('file-step-$code'),
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AdminColors.line))),
      child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name),
          if (held != null) Text(held, style: text.bodySmall?.copyWith(color: AdminColors.mute)),
        ])),
        const SizedBox(width: 12),
        if (held != null) Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.lock_outline, size: 18, color: AdminColors.mute),
          const SizedBox(width: 6),
          const Text('Avant'),
        ])
        else if (!view.mayChange) Text(before ? 'Avant' : 'Après', style: before ? null : TextStyle(color: AdminColors.mute))
        else Semantics(container: true, label: name, child: SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [ButtonSegment(value: true, label: Text('Avant')), ButtonSegment(value: false, label: Text('Après'))],
          selected: {before},
          onSelectionChanged: free ? (choice) => _place(code, choice.first) : null,
        )),
      ]),
    );
  }
}

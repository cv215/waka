import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'email_budget_page.dart' show doualaMoment;
import 'models.dart';
import 'review_reasons.dart' show documentNames;

/// The name of a piece that can be chosen; an unknown code of a newer server shows as it is.
String keyPieceName(String code) => switch (code) {
  'IDENTITY_VIDEO' => 'Vidéo d’identité',
  'VEHICLE_PHOTOS' => 'Photos de la voiture (les six)',
  _ => documentNames[code] ?? code,
};

String keyFilePiecesMessage(Object error) {
  if (error is ApiProblem && error.uncertain) {
    return 'Pas de réponse fiable du serveur. Touche « Réessayer » : le changement ne sera pas appliqué deux fois.';
  }
  if (error is ApiProblem) {
    final text = switch (error.code) {
      'ACTION_NOT_ALLOWED' => 'Seuls le fondateur, le suppléant et le chef examinateur peuvent changer cette liste.',
      'IDEMPOTENCY_KEY_REUSED' => 'Ce changement ne correspond plus à la tentative précédente. Vérifie la liste, puis enregistre à nouveau.',
      AdminApi.settingChanged => 'La liste a changé entre-temps : vérifie-la avant de recommencer.',
      _ => null,
    };
    if (text != null) return text;
  }
  return messageFor(error);
}

/// K90 (founder, 24 December 2026: « permet aux admin de definir les pieces les plus importante de facon libre »): the
/// pieces named first by the daily reminder. Every examiner reads the list; the server says who may change it.
class KeyFilePiecesPage extends StatefulWidget {
  const KeyFilePiecesPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<KeyFilePiecesPage> createState() => _KeyFilePiecesPageState();
}

class _KeyFilePiecesPageState extends State<KeyFilePiecesPage> {
  KeyFilePieces? _view;
  List<String> _pieces = const [];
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
      final view = await s.api.keyFilePieces(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() { _view = view; _pieces = view.pieces; });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = keyFilePiecesMessage(problem));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _set(List<String> pieces) => setState(() { _pieces = pieces; _pending = null; _message = null; });
  void _move(int from, int to) => _set([..._pieces]..insert(to, _pieces[from])..removeAt(from < to ? from : from + 1));

  Future<void> _save() async {
    if (_busy) return;
    final (key, pieces) = _pending ?? (randomKey(), _pieces);
    setState(() { _busy = true; _message = null; _pending = (key, pieces); });
    try {
      final view = await s.api.setKeyFilePieces(s.client!, s.clientRef, s.admin!, key, pieces);
      if (mounted) setState(() { _view = view; _pieces = view.pieces; _pending = null; _message = 'Liste enregistrée.'; });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (!mounted) return;
      setState(() {
        _message = keyFilePiecesMessage(problem);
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
      appBar: AppBar(title: const Text('Pièces importantes'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: _loading || _busy ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: ListView(
          padding: EdgeInsets.fromLTRB(side, 16, side, 32), children: [
        const Text('Chaque soir, la relance cite d’abord ces pièces à ceux qui n’ont pas fini leur dossier : seulement celles '
            'qui manquent encore à la personne, dans l’ordre choisi ici.'),
        const SizedBox(height: 6),
        Text('Une pièce que tu demandes seulement après l’envoi (« Longueur du dossier chauffeur ») n’est pas citée, sauf si elle '
            'est à corriger. Cela ne change pas ce qu’il faut pour valider un dossier.', style: text.bodySmall),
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

  List<Widget> _list(KeyFilePieces view, TextTheme text) {
    final free = view.mayChange && !_busy;
    final others = [for (final code in view.known) if (!_pieces.contains(code)) code];
    final at = view.updatedAt;
    final changed = _pieces.join(',') != view.pieces.join(',');
    return [
      const SizedBox(height: 8),
      AdminHeading('Citées en premier', icon: Icons.format_list_numbered, count: '${_pieces.length}'),
      if (_pieces.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12),
          child: Text('Aucune : la relance demande seulement de finir le dossier.')),
      for (final (i, code) in _pieces.indexed) Card(key: Key('key-piece-$code'), child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Row(children: [
          Text('${i + 1}', style: text.titleMedium),
          const SizedBox(width: 14),
          Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(keyPieceName(code)))),
          if (view.mayChange) ...[
            IconButton(tooltip: 'Monter', onPressed: free && i > 0 ? () => _move(i, i - 1) : null, icon: const Icon(Icons.arrow_upward)),
            IconButton(tooltip: 'Descendre', onPressed: free && i < _pieces.length - 1 ? () => _move(i, i + 2) : null,
                icon: const Icon(Icons.arrow_downward)),
            IconButton(tooltip: 'Retirer', onPressed: free ? () => _set([for (final c in _pieces) if (c != code) c]) : null,
                icon: const Icon(Icons.close)),
          ],
        ]),
      )),
      const SizedBox(height: 4),
      Text('Sur le téléphone, les trois premières qui manquent ; dans l’e-mail, toutes.', style: text.bodySmall),
      if (view.mayChange && others.isNotEmpty) ...[
        const SizedBox(height: 20),
        const AdminHeading('Ajouter une pièce', icon: Icons.note_add_outlined),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final code in others) ActionChip(key: Key('add-piece-$code'), avatar: const Icon(Icons.add, size: 18), label: Text(keyPieceName(code)),
              onPressed: free ? () => _set([..._pieces, code]) : null),
        ]),
      ],
      const SizedBox(height: 20),
      if (_message != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Semantics(liveRegion: true, child: Text(_message!))),
      if (view.mayChange) Wrap(spacing: 12, runSpacing: 8, children: [
        FilledButton(key: const Key('save-key-pieces'), onPressed: free && (changed || _pending != null) ? _save : null,
            child: Text(_pending != null && !_busy ? 'Réessayer' : 'Enregistrer')),
        if (changed) TextButton(onPressed: free ? () => _set(view.pieces) : null, child: const Text('Annuler')),
      ]) else Text('Seuls le fondateur, le suppléant et le chef examinateur peuvent changer cette liste.',
          style: text.bodySmall?.copyWith(color: AdminColors.mute)),
      const SizedBox(height: 10),
      Text(at == null ? 'Liste de départ, jamais changée.' : 'Changée le ${doualaMoment(at)}, heure de Douala, par ${view.updatedBy}.',
          style: text.bodySmall),
    ];
  }
}

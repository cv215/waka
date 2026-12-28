import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'models.dart';
import 'pages.dart' show ReviewPage;
import 'tasks.dart';
import 'video_player_none.dart' if (dart.library.js_interop) 'video_player_web.dart';

/// Founder, 6 December 2026: each person films themself with their identity card; examiners (ADMISSION) accept or refuse
/// with a reason. Required in a driver's file, optional for a client. The video is erased 30 days after the decision;
/// the decision, its date, its reason and its agent stay.
class IdentityVideosPage extends StatefulWidget {
  const IdentityVideosPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<IdentityVideosPage> createState() => _IdentityVideosPageState();
}

class _IdentityVideosPageState extends State<IdentityVideosPage> {
  List<IdentityVideoItem>? _items;
  String? _error;
  bool _loading = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final items = await s.api.identityVideos(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() => _items = items);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = messageFor(problem));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    // Drivers first (their file waits on it), then the oldest.
    final items = [...?_items]..sort((a, b) => a.driver != b.driver ? (a.driver ? -1 : 1) : a.sentAt.compareTo(b.sentAt));
    final width = MediaQuery.sizeOf(context).width;
    final side = width > 900 ? (width - 840) / 2 : width < 600 ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(title: const Text('Vidéos d’identité'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 16, side, 32), children: [
        AdminPanel(children: [
          AdminHeading(_items != null && items.isEmpty ? 'Aucune vidéo en attente.' : 'Vidéos à examiner',
              icon: Icons.video_camera_front_outlined, count: _items == null || items.isEmpty ? null : '${items.length}',
              subtitle: 'Les chauffeurs d’abord, puis la plus ancienne. Ta propre vidéo n’apparaît jamais ici.'),
        ]),
        const SizedBox(height: 12),
        if (_error != null) Semantics(liveRegion: true, child: AdminNotice(_error!, urgent: true)),
        for (final (i, item) in items.indexed) ...[
          if (i > 0) const Divider(indent: 40),
          TaskRow(
            icon: item.driver ? Icons.badge_outlined : Icons.person_outline,
            title: item.driver ? 'Chauffeur · vidéo du dossier' : 'Client · vidéo facultative',
            detail: 'Envoyée ${waited(item.sentAt, now)} · ${(item.durationMs / 1000).round()} s · '
                '${(item.byteSize / 1048576).toStringAsFixed(1)} Mo',
            pill: waitedShort(item.sentAt, now),
            urgency: byAge(item.sentAt, now),
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => IdentityVideoReviewPage(session: s, item: item)));
              if (mounted) await _load();
            },
          ),
        ],
      ]),
    );
  }
}

class IdentityVideoReviewPage extends StatefulWidget {
  const IdentityVideoReviewPage({super.key, required this.session, required this.item});
  final AgentSession session;
  final IdentityVideoItem item;
  @override
  State<IdentityVideoReviewPage> createState() => _IdentityVideoReviewPageState();
}

class _IdentityVideoReviewPageState extends State<IdentityVideoReviewPage> {
  (Uint8List, String)? _video;
  String _action = 'accept';
  String? _reason, _error, _key, _keyFor;
  /// Asked for, and it could not be shown: it may then be refused, never accepted.
  bool _busy = false, _unreadable = false;
  AgentSession get s => widget.session;
  IdentityVideoItem get item => widget.item;

  /// Loaded only on request: each viewing is written to the audit journal.
  Future<void> _watch() async {
    setState(() { _busy = true; _error = null; });
    try {
      final video = await s.api.identityVideoContent(s.client!, s.clientRef, s.admin!, item.videoId);
      if (mounted) setState(() => _video = video);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() { _error = _message(problem); _unreadable = true; });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decide() async {
    final reason = _action == 'refuse' ? _reason : null;
    // The same decision as the last attempt keeps its key: a lost answer is never applied twice.
    final what = '$_action/$reason';
    if (what != _keyFor) { _keyFor = what; _key = randomKey(); }
    setState(() { _busy = true; _error = null; });
    try {
      await s.api.decideIdentityVideo(s.client!, s.clientRef, s.admin!, _key!, item.videoId, _action, reason);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_action == 'accept'
          ? 'Identité acceptée.' : 'Vidéo refusée : la personne lit le motif et peut en envoyer une autre.')));
      Navigator.of(context).pop();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = _message(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _message(Object problem) => problem is ApiProblem && problem.code == 'ALREADY_DECIDED'
      ? 'Cette vidéo a déjà reçu une décision, ou une plus récente l’a remplacée. Reviens à la liste et actualise-la.'
      : messageFor(problem);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final video = _video;
    // Never decided unseen: the person is judged on the video, not on a line of a list.
    final missing = video == null && (_action == 'accept' || !_unreadable) ? 'Regarde d’abord la vidéo pour pouvoir décider.'
        : _action != 'accept' && _reason == null ? 'Choisis un motif : la personne le lit.' : null;
    final ready = !_busy && missing == null;
    final width = MediaQuery.sizeOf(context).width;
    final side = width > 900 ? (width - 840) / 2 : width < 600 ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(title: Text(item.driver ? 'Vidéo d’identité · chauffeur' : 'Vidéo d’identité · client')),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 16, side, 32), children: [
        const AdminPanel(children: [
          AdminHeading('Vérifie, dans la vidéo :', icon: Icons.video_camera_front_outlined),
          Text('• le visage est bien visible, de face ;\n'
              '• la carte d’identité est lisible (nom, photo, date de validité) ;\n'
              '• la photo de la carte correspond au visage filmé ;\n'
              '• pour un chauffeur, le nom de la carte est celui du dossier.'),
        ]),
        const SizedBox(height: 16),
        if (video == null)
          Align(alignment: Alignment.centerLeft, child: FilledButton.tonalIcon(onPressed: _busy ? null : _watch,
              icon: const Icon(Icons.play_circle_outline), label: const Text('Regarder la vidéo (lecture tracée)')))
        else
          Center(child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360, maxHeight: 640),
            child: IdentityVideoPlayer(bytes: video.$1, contentType: video.$2),
          )),
        if (item.driver && item.applicationId != null) ...[
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => ReviewPage(session: s, applicationId: item.applicationId!))),
            icon: const Icon(Icons.folder_open_outlined), label: const Text('Ouvrir le dossier chauffeur'))),
        ],
        const Divider(height: 32),
        const AdminHeading('Décision', icon: Icons.fact_check_outlined),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'accept', label: Text('Accepter')),
            ButtonSegment(value: 'refuse', label: Text('Refuser')),
          ],
          selected: {_action},
          onSelectionChanged: (value) => setState(() => _action = value.first),
        ),
        if (_action == 'refuse') ...[
          const SizedBox(height: 8),
          const Text('Motif, lu par la personne avec un conseil pour refaire sa vidéo :'),
          RadioGroup<String>(
            groupValue: _reason,
            onChanged: (value) => setState(() => _reason = value),
            child: Column(children: [
              for (final entry in identityVideoReasons.entries)
                RadioListTile<String>(contentPadding: EdgeInsets.zero, value: entry.key, title: Text(entry.value)),
            ]),
          ),
        ],
        const SizedBox(height: 12),
        Text('La vidéo est effacée 30 jours après ta décision ; la décision, sa date, son motif et ton nom restent au journal.',
            style: text.bodySmall),
        const SizedBox(height: 12),
        FilledButton(onPressed: ready ? _decide : null, child: const Text('Enregistrer la décision')),
        if (missing != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(missing, style: text.bodySmall)),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true, child: Text(_error!))),
      ]),
    );
  }
}

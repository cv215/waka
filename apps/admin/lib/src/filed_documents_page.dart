import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'end_date.dart' show frenchDay;
import 'filed_documents.dart';
import 'media_files.dart';
import 'media_files_none.dart' if (dart.library.js_interop) 'media_files_web.dart' as files;
import 'statistics_page.dart' show grouped;
import 'tasks.dart' show LoadingRows;
import 'video_player_none.dart' if (dart.library.js_interop) 'video_player_web.dart';

String _of(int count, String one, String many) => '${grouped(count)} ${count > 1 ? many : one}';
String _day(DateTime value) => frenchDay(inDouala(value));
String _moment(DateTime value) {
  final d = inDouala(value);
  return '${frenchDay(d)} à ${'${d.hour}'.padLeft(2, '0')}:${'${d.minute}'.padLeft(2, '0')}';
}

/// « Documents classés » (founder, 26 December 2026, K101: « fais en sorte que les doc envoyé une fois validé ou non soit
/// ranger et classer et daté et nommé par le nom du chauffeur dans un lot chauffeur + nom de sa ville pareil pour les clients
/// c'est important »): the lots and their towns, then the people of a town, then the documents of a person, one at a time.
/// Each level is a page of its own, so the back button of the browser or of the phone goes up one level.
class FiledDocumentsPage extends StatelessWidget {
  const FiledDocumentsPage({super.key, required this.session, this.saver});
  final AgentSession session;
  final MediaSaver? saver;

  @override
  Widget build(BuildContext context) => _Level<List<FiledFolder>>(
    session: session,
    path: const [],
    load: (s) => s.api.filedFolders(s.client!, s.clientRef, s.admin!),
    children: (context, folders) => [
      AdminColumns(minWidth: 300, children: [
        for (final MapEntry(key: lot, value: title) in filedLots.entries) _lot(context, lot, title, [
          // The real towns first, in the server's order (the biggest ones on top).
          ...folders.where((f) => f.lot == lot && f.city != unknownCity), ...folders.where((f) => f.lot == lot && f.city == unknownCity),
        ]),
      ]),
      const SizedBox(height: 12),
      const AdminHelp(title: 'Comment sont-ils rangés ?', child: Text(
          'Un document arrive ici dès son envoi, validé ou non. La ville est celle de la première connexion de la personne : elle ne '
          'change plus ensuite. « Ville inconnue » : aucune connexion depuis une ville reconnue pour l’instant.')),
    ],
  );

  Widget _lot(BuildContext context, String lot, String title, List<FiledFolder> towns) => AdminPanel(gap: 4, children: [
    AdminHeading(title, icon: lot == 'drivers' ? Icons.directions_car_outlined : Icons.person_outline),
    if (towns.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(lot == 'drivers'
        ? 'Aucun document de chauffeur pour l’instant. Il sera rangé ici dès l’envoi d’un dossier.'
        : 'Aucun document de client pour l’instant. Une vidéo d’identité sera rangée ici dès son envoi.',
        style: Theme.of(context).textTheme.bodySmall)),
    for (final town in towns) AdminLink(title: town.label, icon: town.city == unknownCity ? Icons.location_off_outlined : Icons.location_city_outlined,
        subtitle: '${_of(town.people, 'personne', 'personnes')} · ${_of(town.documents, 'document', 'documents')}',
        onTap: () => _go(context, _TownPage(session: session, folder: town, saver: saver))),
  ]);
}

void _go(BuildContext context, Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

/// One level: the path to it, its content, its refusal with « Réessayer ».
class _Level<T> extends StatefulWidget {
  const _Level({super.key, required this.session, required this.path, required this.load, required this.children, this.refusal});
  final AgentSession session;
  /// The levels to come through, this one last. Empty at the top.
  final List<String> path;
  final Future<T> Function(AgentSession) load;
  final List<Widget> Function(BuildContext, T) children;
  /// A refusal in this level's own words, or null for the usual ones.
  final String? Function(Object)? refusal;
  @override
  State<_Level<T>> createState() => _LevelState<T>();
}

class _LevelState<T> extends State<_Level<T>> {
  T? _value;
  String? _error;
  bool _loading = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    if (s.canExamine) _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final value = await widget.load(s);
      if (mounted) setState(() => _value = value);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = widget.refusal?.call(problem) ?? messageFor(problem));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width, value = _value;
    final side = width > 900 ? (width - 840) / 2 : width < 600 ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(title: const Text('Documents classés'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: _loading || !s.canExamine ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(padding: EdgeInsets.fromLTRB(side, widget.path.isEmpty ? 16 : 8, side, 32), children: [
        if (!s.canExamine) const Text('La fonction ADMISSION est nécessaire pour lire les documents.')
        else ...[
          if (widget.path.isNotEmpty) _Path(widget.path),
          if (_error != null) ...[
            Semantics(liveRegion: true, child: AdminNotice(_error!, urgent: true)),
            const SizedBox(height: 8),
            OutlinedButton.icon(onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
            const SizedBox(height: 12),
          ],
          if (value != null) ...widget.children(context, value) else if (_error == null) const LoadingRows(),
        ],
      ]),
    );
  }
}

/// « Chauffeurs › Douala › Paul Etoa »: every step but the last goes back to its level.
class _Path extends StatelessWidget {
  const _Path(this.steps);
  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(padding: const EdgeInsets.only(bottom: 8), child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
      for (final (i, step) in steps.indexed) if (i < steps.length - 1)
        Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(child: TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(44, 44), tapTargetSize: MaterialTapTargetSize.padded,
                padding: const EdgeInsets.symmetric(horizontal: 6)),
            onPressed: () {
              var up = steps.length - 1 - i;
              Navigator.of(context).popUntil((route) => up-- == 0 || route.isFirst);
            },
            child: Text(step),
          )),
          ExcludeSemantics(child: Icon(Icons.chevron_right_rounded, size: 18, color: AdminColors.mute)),
        ])
      else
        Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8), child: Text(step, style: text.bodyMedium?.copyWith(color: AdminColors.mute))),
    ]));
  }
}

class _TownPage extends StatefulWidget {
  const _TownPage({required this.session, required this.folder, this.saver});
  final AgentSession session;
  final FiledFolder folder;
  final MediaSaver? saver;
  @override
  State<_TownPage> createState() => _TownPageState();
}

class _TownPageState extends State<_TownPage> {
  final _search = TextEditingController();
  FiledFolder get folder => widget.folder;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _line(FiledPerson person) => [
    _of(person.documents, 'document', 'documents'),
    if (person.waiting > 0) '${grouped(person.waiting)} en attente',
    if (person.refused > 0) _of(person.refused, 'refusé', 'refusés'),
  ].join(' · ');

  @override
  Widget build(BuildContext context) => _Level<FiledPeople>(
    session: widget.session,
    path: [filedLots[folder.lot]!, folder.label],
    load: (s) => s.api.filedPeople(s.client!, s.clientRef, s.admin!, folder.lot, folder.city),
    children: (context, town) {
      if (town.people.isEmpty) return const [Text('Personne dans cette ville pour l’instant.')];
      final found = [for (final person in town.people) if (nameMatches(person.name, _search.text)) person];
      return [
        TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(labelText: 'Chercher un nom', prefixIcon: const Icon(Icons.search),
              suffixIcon: _search.text.isEmpty ? null : IconButton(tooltip: 'Effacer la recherche', icon: const Icon(Icons.close),
                  onPressed: () => setState(_search.clear))),
        ),
        const SizedBox(height: 8),
        if (town.more) const Padding(padding: EdgeInsets.only(bottom: 8), child: AdminNotice(
            'Cette ville compte plus de 500 personnes. La liste en montre 500, et la recherche porte seulement sur elles.')),
        if (found.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('Personne ne correspond à cette recherche.')),
        for (final (i, person) in found.indexed) ...[
          if (i > 0) const Divider(height: 1, indent: 42),
          AdminLink(title: person.name ?? 'Nom non renseigné', icon: Icons.folder_shared_outlined,
              subtitle: '${_line(person)}\nDernier envoi le ${_day(person.lastSentAt)}',
              onTap: () => _go(context, _PersonDocumentsPage(session: widget.session, folder: folder, person: person, saver: widget.saver))),
        ],
      ];
    },
  );
}

/// What has been opened of one document. The bytes are kept while the page is open: seeing then downloading is one reading.
class _Opened {
  Uint8List? bytes;
  late String extension;
  bool shown = false, busy = false, saving = false;
  String? refusal;
}

class _PersonDocumentsPage extends StatefulWidget {
  const _PersonDocumentsPage({required this.session, required this.folder, required this.person, this.saver});
  final AgentSession session;
  final FiledFolder folder;
  final FiledPerson person;
  final MediaSaver? saver;
  @override
  State<_PersonDocumentsPage> createState() => _PersonDocumentsPageState();
}

class _PersonDocumentsPageState extends State<_PersonDocumentsPage> {
  static const _filters = {null: 'Tous', FiledState.accepted: 'Validés', FiledState.refused: 'Refusés', FiledState.waiting: 'En attente'};
  final _opened = <String, _Opened>{};
  FiledState? _filter;
  AgentSession get s => widget.session;

  /// « Voir » or, with [save], « Télécharger »: the only two things that read a content.
  Future<void> _read(FiledSheet sheet, FiledDocument document, {required bool save}) async {
    final opened = _opened.putIfAbsent(document.id, _Opened.new);
    if (opened.busy) return;
    setState(() { opened.refusal = null; opened.saving = save; });
    if (opened.bytes == null) {
      setState(() => opened.busy = true);
      try {
        if (document.isVideo) {
          final (bytes, type) = await s.api.identityVideoContent(s.client!, s.clientRef, s.admin!, document.id);
          opened.extension = type == 'video/webm' ? 'webm' : 'mp4';
          opened.bytes = bytes;
        } else {
          final bytes = await s.api.image(s.client!, s.clientRef, s.admin!, photo: document.kind == 'photo', id: document.id);
          opened.extension = 'jpg';
          opened.bytes = bytes;
        }
      } on Object catch (problem) {
        s.handleSessionLoss(problem);
        opened.refusal = switch (problem) {
          ApiProblem(status: 404) => 'Ce document n’est plus disponible, ou il n’est pas accessible avec ton compte.',
          ApiProblem(status: 429) => 'Trop de lectures en peu de temps. Attends un peu avant de réessayer.',
          _ => messageFor(problem),
        };
      } finally {
        opened.busy = false;
      }
      if (!mounted) return;
    }
    final bytes = opened.bytes;
    if (bytes != null && save) {
      (widget.saver ?? files.saveMedia)(filedFileName(city: sheet.cityLabel, person: sheet.name, document: document.name,
          sentAt: document.sentAt, state: document.state, extension: opened.extension), bytes);
    }
    setState(() { if (bytes != null && !save) opened.shown = true; });
  }

  void _enlarge(FiledDocument document, Uint8List image) => Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true,
      builder: (_) => Scaffold(appBar: AppBar(title: Text(document.name)),
          body: InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(image, fit: BoxFit.contain))))));

  @override
  Widget build(BuildContext context) => _Level<FiledSheet>(
    session: s,
    path: [filedLots[widget.folder.lot]!, widget.folder.label, widget.person.name ?? 'Nom non renseigné'],
    load: (s) => s.api.filedOf(s.client!, s.clientRef, s.admin!, widget.person.accountId),
    refusal: (problem) => switch (problem) {
      ApiProblem(status: 404) => 'Aucun document accessible pour cette personne : compte fermé, ou accès réservé.',
      ApiProblem(code: 'TOO_MANY_REQUESTS') => 'Tu as ouvert les documents de 100 personnes en 24 heures, le maximum. Réessaie demain.',
      _ => null,
    },
    children: (context, sheet) {
      if (sheet.documents.isEmpty) return const [Text('Aucun document pour cette personne.')];
      int count(FiledState? state) => state == null ? sheet.documents.length : sheet.documents.where((d) => d.state == state).length;
      final shown = [for (final document in sheet.documents) if (_filter == null || document.state == _filter) document];
      return [
        Text('Chaque ouverture est inscrite au journal. Un fichier téléchargé reste sur ton appareil : efface-le dès qu’il ne sert plus.',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final MapEntry(key: state, value: label) in _filters.entries)
            ChoiceChip(label: Text('$label (${count(state)})'), selected: _filter == state, showCheckmark: false,
                materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (_) => setState(() => _filter = state)),
        ]),
        const SizedBox(height: 8),
        if (shown.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('Aucun document avec ce résultat.')),
        for (final document in shown) Padding(padding: const EdgeInsets.only(bottom: 12), child: _card(sheet, document)),
      ];
    },
  );

  Widget _card(FiledSheet sheet, FiledDocument document) {
    final text = Theme.of(context).textTheme, opened = _opened[document.id], bytes = opened?.bytes, busy = opened?.busy ?? false;
    final decided = document.decidedAt, until = document.validUntil, shown = bytes != null && opened!.shown;
    final lines = [
      'Envoyé le ${_moment(document.sentAt)}',
      switch (document.state) {
        FiledState.waiting => 'Pas encore examiné',
        FiledState.replaced => 'Remplacé par un autre avant d’être examiné',
        final state => '${state.label}${decided == null ? '' : ' le ${_moment(decided)}'}',
      },
      if (until != null) 'Date de fin : ${frenchDay(until)}',
      if (!document.current && document.state != FiledState.replaced) 'Ancienne version',
    ];
    return AdminPanel(key: ValueKey(document.id), children: [
      AdminHeading(document.name, icon: document.isVideo ? Icons.videocam_outlined
          : document.kind == 'photo' ? Icons.photo_outlined : Icons.description_outlined, trailing: _StateLabel(document.state)),
      Text(lines.join('\n'), style: text.bodySmall),
      if (!document.available)
        Text(document.isVideo ? 'Contenu effacé : une vidéo est gardée au plus 30 jours après la décision. Sa date et son résultat restent.'
            : 'Contenu effacé. Sa date et son résultat restent.', style: text.bodySmall)
      else ...[
        if (opened?.refusal != null) ...[
          Semantics(liveRegion: true, child: AdminNotice(opened!.refusal!, urgent: true)),
          OutlinedButton.icon(onPressed: () => _read(sheet, document, save: opened.saving), icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
        ],
        if (busy) const LinearProgressIndicator(),
        if (shown && document.isVideo)
          Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 360, maxHeight: 640),
              child: IdentityVideoPlayer(bytes: bytes, contentType: 'video/${opened.extension}')))
        else if (shown) ...[
          ConstrainedBox(constraints: const BoxConstraints(maxHeight: 420), child: GestureDetector(onTap: () => _enlarge(document, bytes),
              child: Image.memory(bytes, fit: BoxFit.contain, semanticLabel: document.name))),
          FilledButton.tonalIcon(onPressed: () => _enlarge(document, bytes), icon: const Icon(Icons.zoom_in), label: const Text('Agrandir')),
        ],
        AdminActions(minWidth: 140, children: [
          if (shown)
            OutlinedButton.icon(onPressed: () => setState(() => opened.shown = false),
                icon: const Icon(Icons.visibility_off_outlined), label: const Text('Masquer'))
          else
            OutlinedButton.icon(onPressed: busy ? null : () => _read(sheet, document, save: false),
                icon: const Icon(Icons.visibility_outlined), label: const Text('Voir')),
          OutlinedButton.icon(onPressed: busy ? null : () => _read(sheet, document, save: true),
              icon: const Icon(Icons.download_outlined), label: const Text('Télécharger')),
        ]),
      ],
    ]);
  }
}

/// The result, always a word and an icon, never a colour alone.
class _StateLabel extends StatelessWidget {
  const _StateLabel(this.state);
  final FiledState state;

  @override
  Widget build(BuildContext context) {
    final (icon, color, wash) = switch (state) {
      FiledState.accepted => (Icons.check_circle_outline, AdminColors.green, AdminColors.greenWash),
      FiledState.refused => (Icons.cancel_outlined, AdminColors.red, AdminColors.redWash),
      FiledState.waiting => (Icons.hourglass_empty, AdminColors.amber, AdminColors.amberWash),
      FiledState.replaced => (Icons.history, AdminColors.mute, AdminColors.chip),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: wash, borderRadius: AdminRadii.control),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 5),
        Flexible(child: Text(state.label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color))),
      ]),
    );
  }
}

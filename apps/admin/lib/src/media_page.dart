import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'media_files.dart';
import 'media_files_none.dart' if (dart.library.js_interop) 'media_files_web.dart' as files;
import 'models.dart';
import 'statistics_page.dart' show shortDayLabel;

/// The library's refusals, in the agent's words; anything else as everywhere in the administration.
String mediaMessage(Object error, {bool upload = false}) {
  if (error is ApiProblem && error.uncertain && upload) {
    return 'Pas de réponse fiable du serveur. Touche « Réessayer l’envoi » : le fichier ne sera pas ajouté deux fois.';
  }
  if (error is ApiProblem && !error.uncertain) {
    // A proxy in front of the server may refuse with the status alone.
    final code = error.code ?? switch (error.status) {
      413 => 'MEDIA_TOO_LARGE', 415 => 'UNSUPPORTED_MEDIA', 429 => 'TOO_MANY_REQUESTS', 507 => 'MEDIA_LIBRARY_FULL', _ => null };
    final text = switch (code) {
      'UNSUPPORTED_MEDIA' => 'Format refusé : la médiathèque accepte seulement les images PNG ou JPEG et les PDF.',
      'MEDIA_TOO_LARGE' => 'Fichier trop lourd : 10 Mo au plus. Réduis l’image ou allège le PDF, puis réessaie.',
      // 422: an image wider or taller than 8 000 pixels, or above 25 million pixels in all.
      'IMAGE_TOO_BIG' => 'Image trop grande : 8\u202f000 pixels de côté et 17,5 millions de pixels au plus (un A3 à 300 dpi). Réduis-la puis réessaie.',
      'TOO_MANY_REQUESTS' => 'Tu as déjà envoyé 50 fichiers aujourd’hui : c’est la limite. Réessaie demain.',
      'MEDIA_LIBRARY_FULL' => 'La médiathèque est pleine (2 Go). Supprime des fichiers qui ne servent plus, ou préviens le fondateur.',
      'POST_NOT_ALLOWED' => 'Seuls la personne qui a envoyé ce fichier, le responsable du service, le suppléant et le fondateur '
          'peuvent le supprimer.',
      'RESOURCE_NOT_FOUND' => 'Ce fichier n’est plus dans la médiathèque.',
      'IDEMPOTENCY_KEY_REUSED' => 'Cet envoi ne correspond plus à la tentative précédente. Choisis à nouveau le fichier.',
      _ => null,
    };
    if (text != null) return text;
    if (upload && error.status == 400) return 'Donne au fichier un nom de 1 à 80 caractères, en texte simple.';
  }
  return messageFor(error);
}

/// « 1,2 Mo », « 340 Ko »: what a person reads on a phone.
String sizeLabel(int bytes) {
  if (bytes < 1024) return '$bytes octets';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} Ko';
  final mb = bytes / (1024 * 1024);
  return '${mb.toStringAsFixed(mb < 10 ? 1 : 0).replaceAll('.', ',')} Mo';
}

final _unsafeInFileName = RegExp('[\\\\/:*?"<>|\\u0000-\\u001F\\u007F-\\u009F\\u061C\\u200E\\u200F\\u202A-\\u202E\\u2066-\\u2069]');

/// The name a download is saved under: the library's name, without what a file system refuses, and the true extension.
String downloadName(MediaItem item) {
  var base = item.name.replaceAll(_unsafeInFileName, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  base = base.replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
  return '${base.isEmpty ? 'fichier' : base}.${item.extension}';
}

/// A first name for the file, from the device's file name: no extension, no hidden characters, 80 characters at most.
String suggestedMediaName(String fileName) {
  final dot = fileName.lastIndexOf('.');
  var base = (dot > 0 ? fileName.substring(0, dot) : fileName).replaceAll(_unsafeInFileName, ' ').replaceAll('_', ' ');
  base = base.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (base.length > 80) base = base.substring(0, 80).trim();
  return base;
}

/// An image is previewed only when its size stays reasonable for a phone to decode.
bool _previewable(MediaItem item) => item.isImage && item.width! * item.height! <= 24000000;

/// An upload, kept with its key while its answer is unknown.
class _Pending {
  const _Pending(this.key, this.name, this.bytes);
  final String key, name;
  final Uint8List bytes;
}

/// E6 (founder, 5 December 2026), « Médiathèque »: the images and PDFs of the Publicité, Design and Graphisme posts.
/// Thumbnails only for PNG and JPEG read through the content route; a PDF is never shown, only downloaded.
class MediaPage extends StatefulWidget {
  /// [picker] and [saver]: the browser's file chooser and download by default (tests give their own).
  const MediaPage({super.key, required this.session, this.picker, this.saver});
  final AgentSession session;
  final MediaPicker? picker;
  final MediaSaver? saver;
  @override
  State<MediaPage> createState() => _MediaPageState();
}

class _MediaPageState extends State<MediaPage> {
  List<MediaItem>? _items;
  String? _message;
  bool _busy = false;
  String? _sending;
  _Pending? _retry;
  final Set<String> _downloading = {};
  // Thumbnails read once and kept while the page lives, the oldest dropped past the budget.
  final Map<String, Future<Uint8List?>> _thumbs = {};
  final Map<String, int> _thumbSizes = {};
  int _thumbBytes = 0;
  static const _thumbBudget = 48 * 1024 * 1024;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  Future<void> _load() async {
    final items = await s.api.media(s.client!, s.clientRef, s.admin!);
    if (mounted) setState(() => _items = items);
  }

  Future<void> _run(Future<void> Function() action, {String Function(Object) describe = messageFor}) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await action();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = describe(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _drop(String id) {
    _thumbs.remove(id);
    _thumbBytes -= _thumbSizes.remove(id) ?? 0;
    _items = _items?.where((i) => i.id != id).toList();
  }

  Future<Uint8List?> _thumbnail(MediaItem item) {
    final client = s.client, admin = s.admin;
    final cached = _thumbs.remove(item.id);
    if (cached != null) return _thumbs[item.id] = cached;
    if (client == null || admin == null) return Future.value(null);
    final future = s.api.mediaContent(client, s.clientRef, admin, item).then<Uint8List?>((bytes) => bytes, onError: (Object problem) {
      s.handleSessionLoss(problem);
      return null;
    });
    _thumbs[item.id] = future;
    _thumbSizes[item.id] = item.sizeBytes;
    _thumbBytes += item.sizeBytes;
    while (_thumbBytes > _thumbBudget && _thumbs.length > 1) {
      final oldest = _thumbs.keys.first;
      _thumbs.remove(oldest);
      _thumbBytes -= _thumbSizes.remove(oldest) ?? 0;
    }
    return future;
  }

  /// The chooser opens first, within the touch itself, as browsers require.
  Future<void> _add() async {
    setState(() => _message = null);
    final picked = await (widget.picker ?? files.pickMedia)(maxMediaBytes);
    if (picked == null || !mounted) return;
    final bytes = picked.bytes;
    if (bytes == null || picked.size > maxMediaBytes || bytes.length > maxMediaBytes) {
      setState(() => _message = mediaMessage(const ApiProblem(413, 'MEDIA_TOO_LARGE')));
      return;
    }
    final type = mediaTypeOf(bytes);
    if (type == null) {
      setState(() => _message = mediaMessage(const ApiProblem(415, 'UNSUPPORTED_MEDIA')));
      return;
    }
    final name = await showDialog<String>(context: context,
        builder: (_) => _UploadDialog(suggested: suggestedMediaName(picked.fileName), type: type, size: bytes.length));
    if (name == null || !mounted) return;
    await _send(_Pending(randomKey(), name, bytes));
  }

  Future<void> _send(_Pending pending) async {
    if (_sending != null) return;
    setState(() { _sending = pending.name; _message = null; _retry = null; });
    try {
      final item = await s.api.uploadMedia(s.client!, s.clientRef, s.admin!, pending.key, pending.name, pending.bytes);
      if (mounted) {
        setState(() {
          _items = [item, ...?_items?.where((i) => i.id != item.id)];
          _message = '« ${item.name} » est dans la médiathèque.';
        });
      }
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) {
        setState(() {
          _message = mediaMessage(problem, upload: true);
          // The same key again, so a file that did arrive is not stored twice.
          if (problem is ApiProblem && problem.uncertain) _retry = pending;
        });
      }
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  Future<void> _download(MediaItem item) async {
    if (_downloading.contains(item.id)) return;
    setState(() { _downloading.add(item.id); _message = null; });
    try {
      final cached = _thumbs[item.id] == null ? null : await _thumbs[item.id];
      final bytes = cached ?? await s.api.mediaContent(s.client!, s.clientRef, s.admin!, item);
      (widget.saver ?? files.saveMedia)(downloadName(item), bytes);
      if (mounted) setState(() => _message = 'Téléchargement lancé : ${downloadName(item)}');
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) {
        setState(() {
          if (problem is ApiProblem && problem.status == 404) _drop(item.id);
          _message = mediaMessage(problem);
        });
      }
    } finally {
      if (mounted) setState(() => _downloading.remove(item.id));
    }
  }

  Future<void> _delete(MediaItem item) async {
    final sure = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      scrollable: true,
      title: const Text('Supprimer ce fichier ?'),
      content: Text('« ${item.name} » sera supprimé définitivement pour toute l’équipe. Action inscrite au journal.'),
      actions: [
        OutlinedButton.icon(onPressed: () => Navigator.pop(context, false), icon: const Icon(Icons.close), label: const Text('Annuler')),
        FilledButton(style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true), child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.delete_outline, size: 18), SizedBox(width: 8), Flexible(child: Text('Supprimer')),
            ])),
      ],
    ));
    if (sure != true || !mounted) return;
    await _run(() async {
      try {
        await s.api.deleteMedia(s.client!, s.clientRef, s.admin!, item.id);
      } on ApiProblem catch (problem) {
        // Already gone (a lost answer, or someone else was quicker): the list says so.
        if (problem.status != 404) rethrow;
        if (mounted) setState(() { _drop(item.id); _message = mediaMessage(problem); });
        return;
      }
      if (mounted) setState(() { _drop(item.id); _message = '« ${item.name} » est supprimé.'; });
    }, describe: mediaMessage);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final side = narrow ? 16.0 : 24.0;
    final items = _items;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return RefreshIndicator(onRefresh: () => _run(_load), color: AdminColors.ink, child: CustomScrollView(slivers: [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 16),
        sliver: SliverToBoxAdapter(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('Médiathèque', style: text.headlineSmall)),
            IconButton(tooltip: 'Actualiser', onPressed: _busy ? null : () => _run(_load), icon: const Icon(Icons.refresh)),
          ]),
          Text('Partage avec l’équipe · PNG, JPEG ou PDF · 10 Mo max.', style: text.bodySmall),
          const SizedBox(height: 10),
          AdminActions(children: [
            FilledButton.icon(onPressed: _sending != null ? null : _add, icon: const Icon(Icons.upload_outlined),
                label: const Text('Ajouter un fichier')),
          ]),
          const SizedBox(height: 6),
          Text('Envois et suppressions inscrits au journal.', style: text.bodySmall),
          const AdminHelp(title: 'Confidentialité des images', child: Text(
            'Le serveur retire la localisation et les références de l’appareil photo.')),
          if (_sending != null) ...[
            const SizedBox(height: 12),
            Text('Envoi de « $_sending »…', style: text.bodyMedium),
            const SizedBox(height: 6),
            const LinearProgressIndicator(minHeight: 2),
          ],
          if (_message != null) Padding(padding: const EdgeInsets.only(top: 12),
              child: Semantics(liveRegion: true, child: Text(_message!))),
          if (_retry != null && _sending == null) Padding(padding: const EdgeInsets.only(top: 8),
              child: AdminActions(children: [
                OutlinedButton.icon(onPressed: () => _send(_retry!), icon: const Icon(Icons.refresh), label: const Text('Réessayer l’envoi')),
              ])),
          const SizedBox(height: 8),
          if (items == null && _busy) const LinearProgressIndicator(minHeight: 2),
          if (items == null && !_busy) AdminActions(children: [
            OutlinedButton.icon(onPressed: () => _run(_load), icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
          ]),
          if (items != null && items.isNotEmpty)
            Text('${items.length} fichier${items.length == 1 ? '' : 's'} · Plus récents en premier', style: text.titleSmall),
          // Founder, 6 December 2026: the PDFs stay, and a downloaded one is opened in the browser, never in a PDF reader.
          if (items != null && items.any((i) => !i.isImage)) const _PdfReminder(),
          if (items != null && items.isEmpty) const _Empty(),
        ])),
      ),
      if (items != null && items.isNotEmpty) SliverLayoutBuilder(builder: (context, box) {
        final width = box.crossAxisExtent - 2 * side;
        final columns = math.max(1, (width + 12) ~/ (320 * scale.clamp(1.0, 1.65)));
        Widget tile(MediaItem item) => _MediaTile(
          key: ValueKey(item.id),
          item: item,
          thumbnail: _Thumbnail(key: ValueKey('thumb-${item.id}'), item: item, load: _thumbnail),
          downloading: _downloading.contains(item.id),
          onDownload: () => _download(item),
          onDelete: item.mine || s.canDeleteAnyMedia ? (_busy ? null : () => _delete(item)) : null,
          canDelete: item.mine || s.canDeleteAnyMedia,
        );
        return SliverPadding(
          padding: EdgeInsets.fromLTRB(side, 0, side, 32),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(childCount: (items.length / columns).ceil(), (context, row) {
              final first = row * columns;
              return Padding(padding: const EdgeInsets.only(bottom: 12),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (var i = 0; i < columns; i++) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(child: first + i < items.length ? tile(items[first + i]) : const SizedBox.shrink()),
                  ],
                ]));
            }),
          ),
        );
      }),
    ]));
  }
}

/// Right above the files to download: where a downloaded PDF should be opened.
const pdfReminder = 'Ouvre les PDF téléchargés dans ton navigateur (Chrome, Safari…), pas dans Acrobat ou un autre lecteur.';

class _PdfReminder extends StatelessWidget {
  const _PdfReminder();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: const AdminNotice(pdfReminder, icon: Icons.picture_as_pdf_outlined),
  );
}

class _Empty extends StatelessWidget {
  const _Empty();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Center(child: Text('Aucun fichier pour l’instant', style: Theme.of(context).textTheme.titleMedium)),
  );
}

class _MediaTile extends StatelessWidget {
  const _MediaTile({super.key, required this.item, required this.thumbnail, required this.downloading, required this.onDownload,
      required this.onDelete, required this.canDelete});
  final MediaItem item;
  final Widget thumbnail;
  final bool downloading, canDelete;
  final VoidCallback onDownload;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final kind = item.isImage ? item.extension == 'png' ? 'PNG' : 'JPEG' : 'PDF';
    // Keep the date next to the author even when the file name wraps.
    final who = '${shortDayLabel(item.uploadedAt.toLocal())} · ${item.mine ? 'Toi' : item.uploadedBy}';
    final details = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(item.name, style: text.titleSmall),
      const SizedBox(height: 4),
      Text([kind, sizeLabel(item.sizeBytes), if (item.isImage) '${item.width}×${item.height}'].join(' · '), style: text.bodySmall),
      Text(who, style: text.bodySmall),
    ]);
    return AdminPanel(padding: 12, gap: 12, children: [
      LayoutBuilder(builder: (context, box) {
        final stack = box.maxWidth < MediaQuery.textScalerOf(context).scale(14) * 17;
        final preview = ClipRRect(borderRadius: AdminRadii.control,
            child: SizedBox.square(dimension: stack ? math.min(200.0, box.maxWidth) : 100, child: thumbnail));
        if (stack) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [preview, const SizedBox(height: 8), details]);
        }
        return Row(children: [preview, const SizedBox(width: 12), Expanded(child: details)]);
      }),
      AdminActions(minWidth: 140, children: [
        Tooltip(message: 'Télécharger', excludeFromSemantics: true, child: FilledButton.icon(
          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10)),
          onPressed: downloading ? null : onDownload,
          icon: downloading
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.download_outlined, size: 18),
          label: const Text('Télécharger', textAlign: TextAlign.center),
        )),
        if (canDelete) Tooltip(message: 'Supprimer', excludeFromSemantics: true, child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 52),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10)),
            onPressed: onDelete, icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('Supprimer', textAlign: TextAlign.center))),
      ]),
    ]);
  }
}

/// A PNG or JPEG of reasonable size is previewed from its bytes; a PDF and anything too heavy get an icon instead.
class _Thumbnail extends StatefulWidget {
  const _Thumbnail({super.key, required this.item, required this.load});
  final MediaItem item;
  final Future<Uint8List?> Function(MediaItem) load;
  @override
  State<_Thumbnail> createState() => _ThumbnailState();
}

class _ThumbnailState extends State<_Thumbnail> {
  Future<Uint8List?>? _bytes;

  @override
  void initState() {
    super.initState();
    if (_previewable(widget.item)) _bytes = widget.load(widget.item);
  }

  Widget _icon(IconData icon, String? label) => ColoredBox(color: AdminColors.wash, child: Center(child: Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 36, color: AdminColors.mute),
      if (label != null) Padding(padding: const EdgeInsets.only(top: 4),
          child: FittedBox(fit: BoxFit.scaleDown, child: Text(label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(color: AdminColors.mute)))),
    ],
  )));

  @override
  Widget build(BuildContext context) {
    if (!widget.item.isImage) return _icon(Icons.picture_as_pdf_outlined, 'PDF');
    final bytes = _bytes;
    if (bytes == null) return _icon(Icons.image_outlined, 'Aperçu trop lourd');
    return FutureBuilder<Uint8List?>(future: bytes, builder: (context, snapshot) {
      final data = snapshot.data;
      if (data == null) {
        return snapshot.connectionState == ConnectionState.done
            ? _icon(Icons.broken_image_outlined, 'Aperçu indisponible')
            : _icon(Icons.image_outlined, null);
      }
      return LayoutBuilder(builder: (context, box) => Image.memory(
        data,
        fit: BoxFit.cover,
        // Decoded at the tile's size, not the file's.
        cacheWidth: (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).round().clamp(64, 800),
        gaplessPlayback: true,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => _icon(Icons.broken_image_outlined, 'Aperçu indisponible'),
      ));
    });
  }
}

class _UploadDialog extends StatefulWidget {
  const _UploadDialog({required this.suggested, required this.type, required this.size});
  final String suggested, type;
  final int size;
  @override
  State<_UploadDialog> createState() => _UploadDialogState();
}

class _UploadDialogState extends State<_UploadDialog> {
  late final _name = TextEditingController(text: widget.suggested);
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (!validMediaName(name)) {
      setState(() => _error = 'De 1 à 80 caractères, en texte simple.');
      return;
    }
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    final kind = switch (widget.type) { 'image/png' => 'Image PNG', 'image/jpeg' => 'Image JPEG', _ => 'PDF' };
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      scrollable: true,
      title: const Text('Ajouter à la médiathèque'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$kind · ${sizeLabel(widget.size)}', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        TextField(
          controller: _name,
          autofocus: true,
          maxLength: 80,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(labelText: 'Nom du fichier', hintText: 'Affiche lancement Yaoundé', errorText: _error,
              helperText: 'Visible par toute l’équipe.', helperMaxLines: 3, errorMaxLines: 4),
        ),
      ]),
      actions: [
        OutlinedButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close), label: const Text('Annuler')),
        FilledButton.icon(onPressed: _submit, icon: const Icon(Icons.upload_outlined), label: const Text('Envoyer')),
      ],
    );
  }
}

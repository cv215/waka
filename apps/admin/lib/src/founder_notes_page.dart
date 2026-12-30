import 'package:flutter/material.dart';

import 'admin_theme.dart';
import 'agent_session.dart';
import 'governance_pages.dart' show shortDate;
import 'models.dart';

/// The founder's notebook: fees, papers to obtain, decisions waiting. Super administrator only; the text comes
/// from a private file on the server and is shown as plain text (titles, lists, tables, bold), never as HTML.
class FounderNotesPage extends StatefulWidget {
  const FounderNotesPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<FounderNotesPage> createState() => _FounderNotesPageState();
}

class _FounderNotesPageState extends State<FounderNotesPage> {
  FounderNotes? _notes;
  String? _message;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      final notes = await s.api.founderNotes(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() => _notes = notes);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final notes = _notes;
    return SelectionArea(child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 48), children: [
      Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AdminPanel(gap: 2, children: [
            AdminHeading('Carnet privé', icon: Icons.lock_outline_rounded,
                trailing: TextButton(onPressed: _busy ? null : _load, child: const Text('Recharger'))),
            Text(notes?.updatedAt == null ? 'Visible par le fondateur et par qui il en a donné l’accès.'
                : 'Visible par le fondateur et par qui il en a donné l’accès · mis à jour le ${shortDate(notes!.updatedAt!)}',
                style: Theme.of(context).textTheme.bodySmall),
          ]),
          const SizedBox(height: 6),
          if (_message != null) Semantics(liveRegion: true, child: Text(_message!)),
          if (notes != null && !notes.present)
            const Text('Pas encore de carnet sur le serveur. Il arrive avec la prochaine mise en ligne.'),
          if (notes != null && notes.present) ...markdownBlocks(context, notes.text),
        ],
      ))),
    ]));
  }
}

/// A small, safe subset of Markdown: #, ##, ### titles, "- " lists (two spaces for a sub-list), "1. " lists,
/// tables made of "|" lines, **bold** and `code`. Everything else is a paragraph. Nothing is ever interpreted as a link.
List<Widget> markdownBlocks(BuildContext context, String text) {
  final theme = Theme.of(context);
  final out = <Widget>[];
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  final paragraph = <String>[];
  void flush() {
    if (paragraph.isEmpty) return;
    out.add(Padding(padding: const EdgeInsets.only(bottom: 8),
        child: Text.rich(inline(paragraph.join(' '), theme.textTheme.bodyMedium))));
    paragraph.clear();
  }
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trimLeft();
    if (trimmed.isEmpty) { flush(); continue; }
    if (trimmed.startsWith('|')) {
      flush();
      final rows = <List<String>>[];
      while (i < lines.length && lines[i].trimLeft().startsWith('|')) {
        final cells = lines[i].trim().replaceAll(RegExp(r'^\||\|$'), '').split('|').map((c) => c.trim()).toList();
        if (!cells.every((c) => RegExp(r'^:?-{2,}:?$').hasMatch(c))) rows.add(cells);
        i++;
      }
      i--;
      out.add(_table(theme, rows));
      continue;
    }
    final heading = RegExp(r'^(#{1,3}) (.*)$').firstMatch(trimmed);
    if (heading != null) {
      flush();
      final level = heading.group(1)!.length;
      final style = level == 1 ? theme.textTheme.headlineSmall : level == 2 ? theme.textTheme.titleLarge : theme.textTheme.titleMedium;
      out.add(Padding(padding: EdgeInsets.only(top: level == 1 ? 0 : 20, bottom: 8),
          child: Semantics(header: true, child: Text.rich(inline(heading.group(2)!, style)))));
      continue;
    }
    final bullet = RegExp(r'^- (.*)$').firstMatch(trimmed);
    final number = RegExp(r'^(\d{1,3})\. (.*)$').firstMatch(trimmed);
    if (bullet != null || number != null) {
      flush();
      final depth = ((line.length - trimmed.length) ~/ 2).clamp(0, 3);
      // Founder, 22 December 2026: « Une checklist […] dans mon côté admin ». « - [ ] » is still to do, « - [x] » is done.
      final box = bullet == null ? null : RegExp(r'^\[([ x])\] (.*)$').firstMatch(bullet.group(1)!);
      if (box != null) {
        final done = box.group(1) == 'x';
        out.add(Padding(padding: EdgeInsets.only(left: 4 + depth * 20.0, bottom: 8), child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(right: 8), child: Icon(done ? Icons.check_box : Icons.check_box_outline_blank, size: 20,
                semanticLabel: done ? 'Fait' : 'À faire', color: done ? AdminColors.green : theme.colorScheme.onSurfaceVariant)),
            Expanded(child: Text.rich(inline(box.group(2)!, theme.textTheme.bodyMedium))),
          ],
        )));
        continue;
      }
      out.add(Padding(padding: EdgeInsets.only(left: 4 + depth * 20.0, bottom: 4), child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 24, child: Text(bullet != null ? '•' : '${number!.group(1)}.', style: theme.textTheme.bodyMedium)),
          Expanded(child: Text.rich(inline(bullet != null ? bullet.group(1)! : number!.group(2)!, theme.textTheme.bodyMedium))),
        ],
      )));
      continue;
    }
    paragraph.add(trimmed);
  }
  flush();
  return out;
}

Widget _table(ThemeData theme, List<List<String>> rows) {
  if (rows.isEmpty) return const SizedBox.shrink();
  final width = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
  return Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Table(
      defaultColumnWidth: const IntrinsicColumnWidth(),
      border: TableBorder.all(color: theme.dividerColor),
      children: [
        for (var r = 0; r < rows.length; r++) TableRow(
          decoration: r == 0 ? BoxDecoration(color: theme.colorScheme.surfaceContainerHighest) : null,
          children: [
            for (var c = 0; c < width; c++) Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 280),
                    child: Text.rich(inline(c < rows[r].length ? rows[r][c] : '',
                        r == 0 ? theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600) : theme.textTheme.bodyMedium)))),
          ],
        ),
      ],
    ),
  ));
}

/// **bold** and `code` inside a line; an unmatched marker stays as typed.
TextSpan inline(String text, TextStyle? style) {
  final spans = <TextSpan>[];
  final pattern = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`');
  var last = 0;
  for (final m in pattern.allMatches(text)) {
    if (m.start > last) spans.add(TextSpan(text: text.substring(last, m.start)));
    spans.add(m.group(1) != null
        ? TextSpan(text: m.group(1), style: const TextStyle(fontWeight: FontWeight.w700))
        : TextSpan(text: m.group(2), style: const TextStyle(fontFamily: 'monospace')));
    last = m.end;
  }
  if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
  return TextSpan(style: style, children: spans);
}

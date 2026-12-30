import 'package:flutter/material.dart';

import 'admin_theme.dart';

enum RequestKind { document, photo, vehicle, correction }

class RequestLine {
  const RequestLine(this.id, this.name, this.kind, this.checked);
  final String id, name;
  final RequestKind kind;
  final bool checked;
}

/// When several photos or vehicle fields are missing, the group can be
/// toggled directly or opened to make a more precise selection.
class RequestChecklist extends StatefulWidget {
  const RequestChecklist({super.key, required this.lines, required this.onChanged, required this.enabled});
  final List<RequestLine> lines;
  final void Function(List<RequestLine> lines, bool value) onChanged;
  final bool enabled;

  @override
  State<RequestChecklist> createState() => _RequestChecklistState();
}

class _RequestChecklistState extends State<RequestChecklist> {
  final _expanded = <String>{};

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final lines = widget.lines;
    List<RequestLine> ofKind(RequestKind kind) => lines.where((l) => l.kind == kind).toList();
    Widget row(String id, String label, List<RequestLine> items, {bool group = false, bool heading = false}) {
      final count = items.where((l) => l.checked).length;
      final open = _expanded.contains(id);
      final full = count == items.length;
      return Row(children: [
        Expanded(child: CheckboxListTile(
          key: Key('request-$id'),
          value: full ? true : count == 0 ? false : null,
          tristate: items.length > 1, controlAffinity: ListTileControlAffinity.leading,
          contentPadding: const EdgeInsets.only(right: 6),
          title: Text(label, style: heading ? text.titleMedium : text.bodyMedium),
          secondary: group || heading ? Text('$count/${items.length}', style: text.labelMedium) : null,
          onChanged: widget.enabled ? (_) => widget.onChanged(items, !full) : null,
        )),
        if (group) IconButton(
          key: Key('request-expand-$id'),
          tooltip: open ? 'Replier · $label' : 'Détailler · $label',
          onPressed: () => setState(() {
            if (open) {
              _expanded.remove(id);
            } else {
              _expanded.add(id);
            }
          }),
          icon: Icon(open ? Icons.expand_less : Icons.expand_more),
        ),
      ]);
    }
    Widget item(RequestLine line) => row(line.id, line.name, [line]);
    List<Widget> group(RequestKind kind, String id, String label) {
      final items = ofKind(kind);
      if (items.isEmpty) return [];
      if (items.length == 1) return [item(items.single)];
      return [
        row(id, label, items, group: true),
        if (_expanded.contains(id))
          Padding(padding: const EdgeInsets.only(left: 14), child: Column(children: items.map(item).toList())),
      ];
    }
    final corrections = ofKind(RequestKind.correction);
    return Padding(padding: const EdgeInsets.only(bottom: 12), child: Material(
      color: AdminColors.wash, shape: RoundedRectangleBorder(borderRadius: AdminRadii.tile,
          side: BorderSide(color: AdminColors.line)), clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Material(color: AdminColors.chip, child: row('all', 'À demander', lines, heading: true)),
        for (final l in ofKind(RequestKind.document)) item(l),
        ...group(RequestKind.photo, 'photos', 'Photos du véhicule'),
        ...group(RequestKind.vehicle, 'vehicle', 'Infos du véhicule'),
        if (corrections.isNotEmpty) ...[
          const Divider(height: 1),
          Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
              child: Text('Pièces à refaire', style: text.titleSmall)),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text('Décocher retire l’avis « À corriger » sans valider la pièce.', style: text.bodySmall)),
          for (final l in corrections) item(l),
        ],
      ]),
    ));
  }
}

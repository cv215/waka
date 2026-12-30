import 'dart:convert';

import 'package:flutter/material.dart';

import 'admin_theme.dart';

class ReplyOption {
  const ReplyOption(this.id, this.label, this.line);
  final String id, label, line;
}

/// Optional, editable lines. Only whole lines that have been explicitly
/// deselected are removed. A line edited by the agent becomes their own.
class ReplyChoices extends StatelessWidget {
  const ReplyChoices({super.key, required this.id, required this.title, required this.controller,
    required this.maxLength, required this.enabled, required this.onChanged, required this.options, this.maxBytes});
  final String id, title;
  final TextEditingController controller;
  final int maxLength;
  final int? maxBytes;
  final bool enabled;
  final VoidCallback onChanged;
  final List<ReplyOption> options;

  Future<void> _open(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final original = controller.text;
    final lines = original.split('\n');
    final initial = {for (final o in options) if (lines.contains(o.line)) o.id};
    final checked = {...initial};
    String updated() {
      final result = [...lines];
      for (final o in options) {
        if (initial.contains(o.id) && !checked.contains(o.id)) result.remove(o.line);
      }
      final kept = result.join('\n');
      final add = [for (final o in options) if (checked.contains(o.id) && !initial.contains(o.id)) o.line];
      if (add.isEmpty) return kept;
      return [if (kept.isNotEmpty) kept, ...add].join('\n');
    }

    final change = await showModalBottomSheet<String>(
      context: context, isScrollControlled: true, useSafeArea: true, backgroundColor: AdminColors.wash,
      builder: (context) => StatefulBuilder(builder: (context, refresh) {
        final next = updated();
        final fits = next.length <= maxLength && (maxBytes == null || utf8.encode(next).length <= maxBytes!);
        final text = Theme.of(context).textTheme;
        return SafeArea(top: false, child: FractionallySizedBox(heightFactor: .9, child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const SizedBox(width: 6),
              Expanded(child: Text(title, style: text.titleMedium)),
              IconButton(tooltip: 'Fermer', icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
            ]),
            Expanded(child: SingleChildScrollView(child: Column(children: [
              for (final option in options) CheckboxListTile(
                key: Key('reply-$id-${option.id}'), controlAffinity: ListTileControlAffinity.leading,
                contentPadding: const EdgeInsets.only(right: 6), value: checked.contains(option.id),
                title: Text(option.label, style: text.titleSmall),
                subtitle: Text(option.line, style: text.bodySmall),
                onChanged: (v) => refresh(() {
                  if (v == true) {
                    checked.add(option.id);
                  } else {
                    checked.remove(option.id);
                  }
                }),
              ),
            ]))),
            if (!fits) Semantics(liveRegion: true, child: Text('Réponse trop longue. Retire une option.',
                style: text.bodySmall?.copyWith(color: AdminColors.red))),
            const SizedBox(height: 6),
            FilledButton(key: Key('reply-$id-apply'),
                onPressed: fits ? () => Navigator.pop(context, next) : null, child: const Text('Appliquer')),
          ]),
        )));
      }),
    );
    if (!context.mounted || change == null || change == original || controller.text != original) return;
    controller.value = TextEditingValue(text: change, selection: TextSelection.collapsed(offset: change.length));
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    if (options.isEmpty) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: OutlinedButton.icon(
      key: Key('reply-$id'), onPressed: enabled ? () => _open(context) : null,
      icon: const Icon(Icons.checklist_rounded), label: Text(title, textAlign: TextAlign.center),
    ));
  }
}

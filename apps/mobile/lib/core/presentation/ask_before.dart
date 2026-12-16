import 'package:flutter/material.dart';

/// Asks before an action that cannot be undone; false when the dialog is closed any other way.
Future<bool> askBefore(BuildContext context, {required String title, required String text, required String keep, required String act}) async =>
    await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(title.replaceFirst(' ?', '\u00a0?')), // the « ? » never alone on its line
      content: Text(text),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(keep)),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(act)),
      ],
    )) ?? false;

import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../data/examiner_client.dart';

/// Over every screen while the account of Google Play's examiner is signed in (founder, 25 December 2026): it says that
/// nothing is real, and gives the simulated client's code to type. Nothing at all for everybody else.
class ExaminerStrip extends StatelessWidget {
  const ExaminerStrip({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ExaminerNotice?>(
    valueListenable: examinerNotice,
    // Always the same place in the tree: the screens below keep their state when the strip comes or goes.
    builder: (context, notice, _) => Column(children: [
      if (notice != null) _strip(context, notice),
      Expanded(key: const ValueKey('app'), child: MediaQuery.removePadding(context: context, removeTop: notice != null, child: child)),
    ]),
  );

  Widget _strip(BuildContext context, ExaminerNotice notice) {
    final scheme = Theme.of(context).colorScheme, code = notice.code;
    return Material(key: const ValueKey('examiner'), color: scheme.inverseSurface, child: SafeArea(bottom: false, child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: SizedBox(width: double.infinity, child: Semantics(liveRegion: true, child: Text(
        code == null ? tr('Démonstration : course simulée, sans argent réel')
            : tr('Démonstration : le code du client est {code}', {'code': '${code.substring(0, 3)} ${code.substring(3)}'}),
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onInverseSurface, fontWeight: FontWeight.w600),
      ))),
    )));
  }
}

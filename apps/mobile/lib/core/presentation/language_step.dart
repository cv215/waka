import 'package:flutter/material.dart';

import 'language_choice.dart';
import 'waka_logo.dart';

/// The first screen when the app opens on a new phone: both languages, said in both languages, one touch to go on.
/// The phone's own language is shown first.
class LanguageStep extends StatelessWidget {
  const LanguageStep({super.key, required this.onChosen});
  final ValueChanged<AppLanguage> onChosen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = appLanguage.value;
    final order = [first, ...AppLanguage.values.where((l) => l != first)];
    return Scaffold(body: SafeArea(child: LayoutBuilder(builder: (context, box) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
      child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 480, minHeight: box.maxHeight - 48),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisAlignment: MainAxisAlignment.center, children: [
          const Align(alignment: Alignment.centerLeft, child: WakaLogo(height: 28)),
          const SizedBox(height: 40),
          Semantics(header: true, child: Text('Choisis ta langue',
              style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700))),
          const SizedBox(height: 4),
          Text('Choose your language', style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 28),
          for (final language in order) ...[
            LanguageTile(language: language, selected: language == first, onTap: () => onChosen(language)),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 8),
          Text('Tu pourras la changer dans Compte. · You can change it later in Account.',
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ]),
      )),
    ))));
  }
}

/// One language, written in its own language, with a large touch area.
class LanguageTile extends StatelessWidget {
  const LanguageTile({super.key, required this.language, required this.selected, required this.onTap});
  final AppLanguage language;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(button: true, selected: selected, child: Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: selected ? scheme.onSurface : scheme.outlineVariant, width: selected ? 2 : 1)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 64), child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(children: [
            Expanded(child: Text(language.label, style: Theme.of(context).textTheme.titleLarge)),
            Icon(selected ? Icons.check_circle : Icons.chevron_right, color: scheme.onSurface),
          ]),
        )),
      ),
    ));
  }
}

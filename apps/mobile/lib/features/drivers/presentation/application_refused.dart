import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../identity/data/driver_document_models.dart';
import '../../rides/presentation/navigation_links.dart';
import 'authorization_withdrawn.dart';
import 'decision_reasons.dart';

/// K82 (audit of 21 December 2026): a refused candidate read « Choisis ton type de chauffeur », as if he had never sent
/// anything. He now reads the decision, its reason in words, the examiner's explanation, and what he can do.
class ApplicationRefused extends StatelessWidget {
  const ApplicationRefused(this.refusal, {super.key, this.onNewFile, this.change = false, this.openLink = openExternally});
  final DriverRefusal refusal;
  /// Starts a new file of the same type; null when it cannot be done from here.
  final VoidCallback? onNewFile;
  /// A change of situation asked by an approved driver: his present profile stays.
  final bool change;
  final Future<bool> Function(Uri link) openLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final day = MaterialLocalizations.of(context).formatMediumDate(refusal.decidedAt.toLocal());
    final body = theme.textTheme.bodyMedium?.copyWith(color: scheme.onErrorContainer);
    final title = change ? tr('Changement refusé') : tr('Dossier refusé');
    return Container(
      key: const Key('application-refused'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.info_outline_rounded, color: scheme.onErrorContainer),
          const SizedBox(width: 10),
          Expanded(child: Semantics(header: true, child: Text(title,
              style: theme.textTheme.titleLarge?.copyWith(color: scheme.onErrorContainer, fontWeight: FontWeight.w700)))),
        ]),
        const SizedBox(height: 8),
        Text(tr('Motif : {reason}', {'reason': decisionReasonLabel(refusal.reasonCode)}),
            style: theme.textTheme.titleSmall?.copyWith(color: scheme.onErrorContainer)),
        Text(tr('Décidé le {day} par l’équipe Ouimoon.', {'day': day}), style: body),
        if (refusal.details != null) ...[
          const SizedBox(height: 12),
          Text(refusal.details!, style: body),
        ],
        const SizedBox(height: 14),
        Text(tr('Et maintenant ?'), style: theme.textTheme.titleSmall?.copyWith(color: scheme.onErrorContainer)),
        const SizedBox(height: 4),
        if (change) ...[
          Text(tr('Ton profil actuel ne change pas.'), style: body),
          const SizedBox(height: 4),
        ],
        Text(refusalNextStep(refusal.reasonCode), style: body),
        if (onNewFile != null) ...[
          const SizedBox(height: 10),
          FilledButton.icon(onPressed: onNewFile, icon: const Icon(Icons.assignment_outlined),
              label: Text(tr('Déposer un nouveau dossier'))),
        ],
        const SizedBox(height: 14),
        AssistanceContact(subject: title, style: body, openLink: openLink),
      ]),
    );
  }
}

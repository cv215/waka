import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../identity/data/driver_access_models.dart';
import '../../rides/presentation/navigation_links.dart';

/// The address the public pages already give for any question (confidentialite.html, supprimer-mon-compte.html).
const supportAddress = 'assistance@ouimoon.com';

/// The reason of a withdrawal, as the driver reads it. The codes are those of the administration's closed list
/// (apps/admin/lib/src/driver_withdrawals.dart, DriverWithdrawals.REASONS on the server); a test fails when the list
/// gains one without its text here. The examiner's own explanation is never sent to the phone.
String withdrawalReasonLabel(String code) => switch (code) {
  'FAUX_DOCUMENTS' => tr('Pièces fausses ou fraude au dossier'),
  'CONDUITE_DANGEREUSE' => tr('Conduite dangereuse'),
  'PLAINTES_REPETEES' => tr('Plaintes répétées de clients'),
  'COMPORTEMENT_INACCEPTABLE' => tr('Comportement inacceptable'),
  'VEHICULE_NON_CONFORME' => tr('Véhicule non conforme'),
  'PAIEMENT_HORS_APPLI' => tr('Paiements demandés hors de l’application'),
  'DEMANDE_DU_CHAUFFEUR' => tr('À ta demande'),
  'AUTRE' => tr('Autre motif'),
  _ => tr('Autre motif'),
};

/// Founder, 13 December 2026: the driver whose authorization was withdrawn reads it clearly, instead of « no file »:
/// the reason in words, what it changes, that he may send a new file, and how to reach the assistance.
class AuthorizationWithdrawn extends StatelessWidget {
  const AuthorizationWithdrawn(this.withdrawal, {super.key, this.onNewFile, this.openLink = openExternally});
  final DriverWithdrawal withdrawal;
  /// Starts a new file of the same type; null when a file is already being prepared or examined.
  final VoidCallback? onNewFile;
  final Future<bool> Function(Uri link) openLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final day = MaterialLocalizations.of(context).formatMediumDate(withdrawal.withdrawnAt.toLocal());
    final body = theme.textTheme.bodyMedium?.copyWith(color: scheme.onErrorContainer);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.block_rounded, color: scheme.onErrorContainer),
          const SizedBox(width: 10),
          Expanded(child: Semantics(header: true, child: Text(tr('Autorisation retirée'),
              style: theme.textTheme.titleLarge?.copyWith(color: scheme.onErrorContainer, fontWeight: FontWeight.w700)))),
        ]),
        const SizedBox(height: 8),
        Text(tr('Motif : {reason}', {'reason': withdrawalReasonLabel(withdrawal.reasonCode)}),
            style: theme.textTheme.titleSmall?.copyWith(color: scheme.onErrorContainer)),
        Text(tr('Décidé le {day} par l’équipe Ouimoon.', {'day': day}), style: body),
        const SizedBox(height: 12),
        Text(tr('Tu ne reçois plus de courses ni de réservations de voyages.'), style: body),
        const SizedBox(height: 4),
        Text(tr('Ton dossier, tes pièces et ton historique sont gardés : rien n’est effacé.'), style: body),
        const SizedBox(height: 12),
        Text(onNewFile != null
            ? tr('Tu peux déposer un nouveau dossier : un agent l’examinera avant toute nouvelle course.')
            : tr('Ton nouveau dossier est enregistré : un agent l’examinera avant toute nouvelle course.'), style: body),
        if (onNewFile != null) ...[
          const SizedBox(height: 10),
          FilledButton.icon(onPressed: onNewFile, icon: const Icon(Icons.assignment_outlined),
              label: Text(tr('Déposer un nouveau dossier'))),
        ],
        const SizedBox(height: 14),
        AssistanceContact(subject: tr('Autorisation retirée'), style: body, openLink: openLink),
      ]),
    );
  }
}

/// « Une question sur cette décision ? »: the assistance's address, to write to or to copy.
class AssistanceContact extends StatelessWidget {
  const AssistanceContact({super.key, required this.subject, this.style, this.openLink = openExternally});
  final String subject;
  final TextStyle? style;
  final Future<bool> Function(Uri link) openLink;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(tr('Une question sur cette décision ? Écris à l’assistance Ouimoon :'), style: style),
    const SizedBox(height: 4),
    Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
      SelectableText(supportAddress, style: style?.copyWith(fontWeight: FontWeight.w700)),
      TextButton.icon(
        onPressed: () async {
          final opened = await openLink(Uri(scheme: 'mailto', path: supportAddress,
              query: 'subject=${Uri.encodeComponent(subject)}'));
          // A browser never says whether a mail app answered: the other way is written each time.
          if ((!opened || kIsWeb) && context.mounted) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(duration: const Duration(seconds: 8), content: Text(opened
                ? tr('Si ton application d’e-mail ne s’ouvre pas, écris-nous à {address}.', {'address': supportAddress})
                : tr('Aucune application d’e-mail ne s’est ouverte. Écris-nous à {address}.', {'address': supportAddress})),
                persist: false, action: SnackBarAction(label: tr('Copier l’adresse'),
                    onPressed: () => Clipboard.setData(const ClipboardData(text: supportAddress)))));
          }
        },
        icon: const Icon(Icons.mail_outline, size: 18),
        label: Text(tr('Écrire')),
      ),
      TextButton.icon(
        onPressed: () async {
          await Clipboard.setData(const ClipboardData(text: supportAddress));
          if (context.mounted) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('Adresse copiée.'))));
          }
        },
        icon: const Icon(Icons.copy_rounded, size: 18),
        label: Text(tr('Copier')),
      ),
    ]),
  ]);
}

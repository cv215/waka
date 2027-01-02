import 'package:flutter/material.dart';

import 'admin_theme.dart';

const functionLabels = {
  'ADMISSION': 'Admissions des chauffeurs',
  'ASSISTANCE': 'Assistance',
  'FINANCE': 'Finances',
  'AUDIT': 'Journal',
  'HABILITATIONS': 'Super administrateur',
  'PRIVACY': 'Données personnelles',
  'TEAM': 'Équipe',
  'STATISTICS': 'Statistiques',
  'MEDIA': 'Médiathèque',
  'PROMOTIONS': 'Offres et codes promo',
  'EMAIL_BUDGET': 'Budget d’e-mails',
  'CONNECTION_ZONES': 'Connexions par ville',
  'STATISTICS_RESET': 'Remise à zéro des statistiques',
  'SUPPORT_MAIL': 'Boîte assistance',
  'PROMOTION_APPROVAL': 'Accord des offres',
  'CONTROLS': 'Interrupteurs et prix',
  'LIVE_RIDES': 'Suivi des courses',
  'SETTINGS': 'Réglages',
  'MAPS': 'Cartes',
  'FOUNDER_NOTES': 'Carnet du fondateur',
  'DIRECTION': 'Décisions réservées',
  'PROSPECTION': 'Mes inscrits',
};

/// What each access opens, in the words shown when choosing it.
const functionDetails = {
  'ADMISSION': 'Examiner les dossiers et autoriser la conduite.',
  'ASSISTANCE': 'Signalements et litiges des courses et voyages.',
  'FINANCE': 'Paiements, remboursements et versements aux chauffeurs.',
  'PRIVACY': 'Demandes d’accès et de suppression des données clients.',
  'AUDIT': 'Actions sensibles en lecture seule.',
  'HABILITATIONS': 'Le rôle du fondateur : personne d’autre ne touche à ses accès, à son compte ni à son dossier.',
  'TEAM': 'Inviter des personnes et gérer les postes de l’équipe, dans les limites de son propre poste.',
  'STATISTICS': 'Consulter les statistiques globales, sans aucune donnée personnelle.',
  'MEDIA': 'Gérer les images et les visuels de Ouimoon.',
  'PROMOTIONS': 'Créer, suspendre et arrêter les offres de lancement, payées par Ouimoon dans leur budget.',
  'EMAIL_BUDGET': 'Suivi et hausse à 10\u202f000 e-mails/jour maximum pendant 24 h, 7 ou 30 jours. Le fondateur reçoit un e-mail à chaque hausse.',
  'CONNECTION_ZONES': 'Carte du Cameroun par ville, chauffeurs et passagers sans aucun nom. Chaque consultation est inscrite au journal.',
  'STATISTICS_RESET': 'Par catégorie, carte comprise si accessible. Retour aux totaux possible. Chaque remise à zéro est inscrite au journal, sans effacement.',
  'SUPPORT_MAIL': 'Lire et répondre sur assistance@ouimoon.com. Chaque envoi est inscrit au journal avec le nom de la personne.',
  'PROMOTION_APPROVAL': 'Accorder ou refuser une offre de lancement créée par quelqu’un d’autre, avant qu’elle commence. Jamais '
      'la sienne. Ouvre aussi la page Prospecteurs, en lecture.',
  'CONTROLS': 'Mettre un service en pause, changer les prix et l’abonnement, écrire à tout le monde. Le fondateur est prévenu.',
  'LIVE_RIDES': 'Voir les voitures et les courses en cours sur la carte.',
  'SETTINGS': 'Délai de litige, minimum de retrait, notifications d’ouverture. Le fondateur est prévenu.',
  'MAPS': 'Choisir la carte des passagers et des chauffeurs, ouvrir les courses en France. Le fondateur est prévenu.',
  'FOUNDER_NOTES': 'Lire le carnet privé : frais, papiers à obtenir, décisions en attente.',
  'DIRECTION': 'Remise du mois, longueur du dossier chauffeur, recherche d’appareils, compte d’examen. '
      'S’ajoute aux pages déjà ouvertes par ses autres accès.',
  'PROSPECTION': 'Son code, ses QR et les personnes inscrites avec : leur nom en court, comme « Serge N. ».',
};

/// The accesses by kind of work, so that twenty switches read as five short lists. Every access is in one of them: a new one
/// that nobody filed shows under « Autres » rather than nowhere.
const accessGroups = {
  'Le travail de tous les jours': ['PROSPECTION', 'ADMISSION', 'ASSISTANCE', 'SUPPORT_MAIL', 'PRIVACY'],
  'L’argent et les offres': ['FINANCE', 'PROMOTIONS', 'PROMOTION_APPROVAL'],
  'Voir ce qui se passe': ['STATISTICS', 'LIVE_RIDES', 'CONNECTION_ZONES', 'AUDIT'],
  'Régler Ouimoon': ['CONTROLS', 'SETTINGS', 'MAPS', 'MEDIA', 'EMAIL_BUDGET'],
  'À donner avec prudence': ['TEAM', 'DIRECTION', 'STATISTICS_RESET', 'FOUNDER_NOTES'],
};

/// Names in the order of the groups, for a sentence: « Finances, Journal ».
String accessNames(Iterable<String> functions) {
  final wanted = functions.toSet();
  final ordered = [for (final group in accessGroups.values) for (final f in group) if (wanted.remove(f)) f, ...wanted];
  return ordered.map((f) => functionLabels[f] ?? f).join(', ');
}

/// K119 (founder, 1 January 2027: « de la plus facile et intuitive des manière »): every access as a switch, by kind of work, the
/// same list for a person and for a post. Nothing leaves before « Enregistrer »: what changed stays marked until then.
class AccessSwitches extends StatelessWidget {
  const AccessSwitches({super.key, required this.offered, required this.on, required this.before, required this.onChanged, this.locked = const {}, this.notes = const {}});
  /// The accesses shown, those [on], and those that were on [before] any change.
  final Set<String> offered, on, before;
  /// Shown, never changed here; its reason is in [notes].
  final Set<String> locked;
  /// A few words under a name, in addition to what the access opens.
  final Map<String, String> notes;
  /// Null while the page works, or when nothing may be changed.
  final void Function(String function, bool on)? onChanged;

  @override
  Widget build(BuildContext context) {
    final filed = {for (final group in accessGroups.values) ...group};
    final others = offered.difference(filed).toList();
    final groups = {...accessGroups, if (others.isNotEmpty) 'Autres': others};
    final text = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final group in groups.entries)
        if (group.value.any(offered.contains)) ...[
          Padding(padding: const EdgeInsets.only(top: 14, bottom: 2), child: Semantics(header: true,
              child: Text(group.key, style: text.labelMedium?.copyWith(color: AdminColors.mute)))),
          AdminColumns(minWidth: 322, gap: 4, children: [for (final f in group.value) if (offered.contains(f)) _one(context, f)]),
        ],
    ]);
  }

  Widget _one(BuildContext context, String function) {
    final active = on.contains(function), changed = active != before.contains(function), note = notes[function];
    final fixed = onChanged == null || locked.contains(function);
    final style = Theme.of(context).textTheme.bodySmall;
    return SwitchListTile(
      key: ValueKey('access-$function'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
      tileColor: changed ? AdminColors.chip : null,
      title: Text(functionLabels[function] ?? function),
      subtitle: Text.rich(TextSpan(children: [
        if (changed) TextSpan(text: active ? 'Sera ouvert. ' : 'Sera fermé. ', style: style?.copyWith(color: AdminColors.ink, fontWeight: FontWeight.w700)),
        if (note != null) TextSpan(text: '$note ', style: style?.copyWith(color: onChanged == null ? Theme.of(context).disabledColor : AdminColors.soft, fontWeight: FontWeight.w600)),
        TextSpan(text: functionDetails[function] ?? ''),
      ])),
      value: active,
      // Held but not in the founder's hand here (a break, an access that comes with the post): never as black as one that is open.
      trackColor: fixed && active ? WidgetStatePropertyAll(AdminColors.mute.withValues(alpha: .55)) : null,
      onChanged: fixed ? null : (value) => onChanged!(function, value),
    );
  }
}

/// At the bottom of a page of switches, where the finger is: how much is not saved yet, « Annuler » and « Enregistrer », then what
/// came of it. Never at the top of the page: after a long list, nobody would see it.
class SaveBar extends StatelessWidget {
  const SaveBar({super.key, required this.changes, required this.busy, required this.onCancel, required this.onSave, this.done, this.problem, this.impossible});
  final int changes;
  final bool busy;
  final VoidCallback onCancel, onSave;
  /// [done]: what was saved. [problem]: why it was not. [impossible]: why this choice cannot be kept; it can always be undone.
  final String? done, problem, impossible;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, refusal = problem ?? (changes > 0 ? impossible : null);
    if (changes == 0 && done == null && refusal == null) return const SizedBox.shrink();
    return Material(
      color: AdminColors.wash,
      child: SafeArea(top: false, child: Container(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: AdminColors.line))),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        // A long answer never takes the whole of a small screen: it scrolls in its own place.
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .5),
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (refusal != null) Padding(padding: EdgeInsets.only(bottom: changes > 0 ? 10 : 0), child: Semantics(liveRegion: true, child: AdminNotice(refusal, urgent: true)))
          else if (done != null) Semantics(liveRegion: true, child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.check_circle_outline, color: AdminColors.green, size: 20),
            const SizedBox(width: 9),
            Expanded(child: Text(done!, style: text.titleSmall?.copyWith(color: AdminColors.green))),
          ])),
          if (changes > 0) Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 8, children: [
            Semantics(liveRegion: true, child: Text(changes == 1 ? '1 changement pas encore enregistré' : '$changes changements pas encore enregistrés', style: text.titleSmall)),
            // One under the other on a small phone with large letters, never cut.
            Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
              TextButton(onPressed: busy ? null : onCancel, child: const Text('Annuler')),
              FilledButton(onPressed: busy || impossible != null ? null : onSave, child: const Text('Enregistrer')),
            ]),
          ]),
        ])),
      )),
    );
  }
}

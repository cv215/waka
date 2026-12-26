import 'package:flutter/material.dart';

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'models.dart';

/// Founder, 13 December 2026: « mettre à 0 certaines statistiques », for the super administrator and the members he
/// chose (STATISTICS_RESET). A reset never deletes anything: the figures of the category count again from the moment of
/// the reset, and « Revenir aux chiffres complets » gives them back. The server checks the access on every change.
class ResetCategory {
  const ResetCategory(this.code, this.label, this.covers, this.effect, this.untouched);
  final String code, label;
  /// What it covers, in the words of the tiles (the choice of the category).
  final String covers;
  /// What happens, said in the confirmation.
  final String effect;
  /// What is kept, said in the confirmation so nobody fears losing data.
  final String untouched;
}

const _everybody = 'Ce changement concerne toute l’équipe autorisée.';

const resetCategories = [
  ResetCategory('ACCOUNTS', 'Nouveaux comptes', 'Total et graphique',
      'Le total et le graphique repartent de zéro maintenant. $_everybody', 'Aucun compte n’est supprimé.'),
  ResetCategory('DRIVERS', 'Chauffeurs', 'Candidatures et chauffeurs approuvés',
      'Les candidatures et chauffeurs approuvés repartent de zéro maintenant. $_everybody',
      'Aucun dossier ni aucune décision n’est effacé.'),
  ResetCategory('RIDES', 'Courses en ville', 'Courses terminées, annulées, absences et clients actifs',
      'Courses terminées, annulées, absences et graphique repartent de zéro. Les anciennes courses ne comptent plus '
          'dans les clients actifs. $_everybody',
      'Aucune course ni aucun paiement n’est effacé.'),
  ResetCategory('VOYAGES', 'Voyages', 'Places et clients actifs',
      'Les places repartent de zéro. Les anciens voyages ne comptent plus dans les clients actifs. '
          '$_everybody', 'Aucun voyage ni aucun paiement n’est effacé.'),
  ResetCategory('REFERRALS', 'Parrainages', 'Total des parrainages',
      'Les parrainages repartent de zéro maintenant. $_everybody', 'Aucun lien de parrainage n’est effacé.'),
  ResetCategory('OFFERS', 'Offres utilisées', 'Total des utilisations',
      'Les utilisations repartent de zéro maintenant. $_everybody', 'Aucune offre ni aucun code n’est effacé.'),
  ResetCategory('MAPS', 'Appels Google', 'Comptage par jour',
      'Le compteur journalier repartira de zéro demain. $_everybody', 'Rien n’est effacé.'),
  ResetCategory('CONNECTIONS', 'Carte des connexions', 'Carte et chiffres',
      'Pour tous les lecteurs, la carte comptera uniquement les personnes ouvrant l’app après la remise à zéro '
          'et leur activité depuis.', 'Aucune ville et aucun compte ne sont effacés.'),
];

ResetCategory resetCategory(String code) => resetCategories.firstWhere((c) => c.code == code);

/// « 13 décembre 2026 à 10 h 05 », in Douala time (UTC+1, no summer time).
String doualaMoment(DateTime at) {
  const months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre',
    'novembre', 'décembre'];
  final d = at.toUtc().add(const Duration(hours: 1));
  return '${d.day == 1 ? '1er' : d.day} ${months[d.month - 1]} ${d.year} à ${d.hour} h ${d.minute.toString().padLeft(2, '0')}';
}

/// When [code] counts from [at], in words: the Google calls are counted per Douala day, so from the next day.
String countedSince(String code, DateTime at) {
  if (code != 'MAPS') return 'depuis le ${doualaMoment(at)}';
  const months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre',
    'novembre', 'décembre'];
  final d = at.toUtc().add(const Duration(hours: 1));
  final next = DateTime.utc(d.year, d.month, d.day + 1);
  return 'à partir du ${next.day == 1 ? '1er' : next.day} ${months[next.month - 1]} ${next.year}';
}

/// Asks first, saying exactly what starts again from zero and what is kept; then sends it. Returns the server's answer,
/// or null when the person cancelled or the server refused (the message is then shown by [onMessage]).
Future<StatisticsBaseline?> confirmAndChange(BuildContext context, AgentSession s, String code,
    {required bool reset, required void Function(String) onMessage}) async {
  final category = resetCategory(code);
  final yes = await showDialog<bool>(context: context, builder: (context) {
    final text = Theme.of(context).textTheme;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      scrollable: true,
      title: Text(reset ? 'Remettre « ${category.label} » à zéro ?' : 'Revenir aux chiffres complets ?'),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(reset
              ? category.effect
              : '« ${category.label} » comptera de nouveau depuis le début.'),
          const SizedBox(height: 10),
          Text(reset ? '${category.untouched} Retour aux chiffres complets possible à tout moment.' : category.untouched,
              style: text.bodyMedium?.copyWith(color: AdminColors.mute)),
          const SizedBox(height: 10),
          Text('Ton nom, l’heure et la catégorie sont inscrits au journal.', style: text.bodySmall),
        ],
      )),
      actions: [
        OutlinedButton.icon(onPressed: () => Navigator.pop(context, false), icon: const Icon(Icons.close), label: const Text('Annuler')),
        FilledButton.icon(key: const Key('reset-confirm'), onPressed: () => Navigator.pop(context, true),
            icon: Icon(reset ? Icons.restart_alt_rounded : Icons.restore),
            label: Text(reset ? 'Remettre à zéro' : 'Revenir aux chiffres complets')),
      ],
    );
  });
  if (yes != true) return null;
  try {
    final answer = await s.api.changeStatisticsBaseline(s.client!, s.clientRef, s.admin!, code, reset: reset);
    onMessage(reset
        ? '« ${category.label} » est compté ${countedSince(code, answer.countFrom!)}.'
        : '« ${category.label} » est revenu aux chiffres complets.');
    return answer;
  } on Object catch (problem) {
    s.handleSessionLoss(problem);
    onMessage(problem is ApiProblem && problem.status == 403
        ? 'Tu n’as pas, ou plus, l’accès « Remise à zéro des statistiques ». Demande-le au fondateur.'
        : messageFor(problem));
    return null;
  }
}

/// The choice of the category to reset, from the statistics page; the map's own button resets the map only.
Future<String?> chooseCategory(BuildContext context, Map<String, DateTime> current) => showDialog<String>(
  context: context,
  builder: (context) {
    final text = Theme.of(context).textTheme;
    return SimpleDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      title: const Text('Que remettre à zéro ?'),
      children: [
        Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 8), child: Text(
            'Une seule catégorie, sans effacer les données.',
            style: text.bodyMedium?.copyWith(color: AdminColors.mute))),
        for (final c in resetCategories.where((c) => c.code != 'CONNECTIONS'))
          SimpleDialogOption(
            key: Key('reset-${c.code}'),
            onPressed: () => Navigator.pop(context, c.code),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.label, style: text.titleSmall),
                Text(current.containsKey(c.code) ? 'Déjà compté ${countedSince(c.code, current[c.code]!)}' : c.covers,
                    style: text.bodySmall),
              ])),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right, size: 20),
            ]),
          ),
      ],
    );
  },
);

/// Said above the figures to everyone who reads them, so a zero is never taken for a fall: which categories count from
/// a reset, and since when. The holders of the access also get « Revenir aux chiffres complets ».
class ResetNotice extends StatelessWidget {
  const ResetNotice({super.key, required this.baselines, required this.canRestore, required this.onRestore});
  final Map<String, DateTime> baselines;
  final bool canRestore;
  final void Function(String code) onRestore;

  @override
  Widget build(BuildContext context) {
    if (baselines.isEmpty) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final codes = [for (final c in resetCategories) if (baselines.containsKey(c.code)) c.code];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(color: AdminColors.amberWash, borderRadius: AdminRadii.tile),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.exposure_zero, size: 18, color: AdminColors.amber),
          const SizedBox(width: 8),
          Expanded(child: Text(codes.length == 1 ? 'Chiffres remis à zéro' : 'Chiffres remis à zéro (${codes.length})',
              style: text.titleSmall)),
        ]),
        const SizedBox(height: 4),
        for (final code in codes) ...[
          Text('${resetCategory(code).label} : compté ${countedSince(code, baselines[code]!)}', style: text.bodyMedium),
          if (canRestore) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: AdminActions(children: [
            OutlinedButton.icon(key: Key('restore-$code'), onPressed: () => onRestore(code),
                icon: const Icon(Icons.restore), label: const Text('Revenir aux chiffres complets')),
          ])),
        ],
      ]),
    );
  }
}

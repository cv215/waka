import 'admin_api.dart';
import 'agent_session.dart' show messageFor;
import 'controls_models.dart';
import 'finance_page.dart' show francs;
import 'statistics_page.dart' show dayLabel;

export 'finance_page.dart' show francs;

/// A service as the page names it, what a passenger or a driver does with it, and what putting it on hold does.
class ServiceWords {
  const ServiceWords(this.name, this.use, this.held);
  final String name, use, held;
}

const serviceWords = {
  'rides': ServiceWords('Courses en ville', 'Devis et commandes, en partagé ou VIP',
      'Plus de nouvelle commande, partagée ou VIP. Les courses en cours vont jusqu’à leur fin et restent payées.'),
  'vip': ServiceWords('VIP', 'Voiture entière, 4 personnes au plus',
      'Plus de nouvelle course VIP. Les places partagées restent ouvertes, et les VIP en cours vont jusqu’à leur fin.'),
  'voyages': ServiceWords('Voyages entre villes', 'Publication et réservation',
      'Plus de nouveau trajet ni de nouvelle réservation. Les places déjà réservées restent valables.'),
  'sign_ups': ServiceWords('Nouveaux comptes', 'Inscription des passagers et chauffeurs',
      'Plus de nouveau compte. Les personnes qui en ont déjà un se connectent comme d’habitude.'),
  'top_ups': ServiceWords('Recharges du crédit', 'Via Mobile Money',
      'Plus de nouvelle recharge. Celles déjà demandées vont au bout, et payer une course reste possible.'),
  'withdrawals': ServiceWords('Retraits', 'Vers le numéro Mobile Money',
      'Plus de nouveau retrait. Ceux déjà demandés vont au bout, et l’argent reste sur les comptes.'),
};

String daysLabel(int days) => days == 1 ? '1 jour' : '$days jours';
/// « +10 % », « -5 % », « 0 % ».
String percentLabel(int percent) => '${percent > 0 ? '+' : ''}$percent\u202f%';

/// The day in Douala, where he and the drivers read it.
String doualaDay(DateTime value) => dayLabel(value.toUtc().add(const Duration(hours: 1)));
/// Midnight in Douala at the start of this calendar day.
DateTime doualaMidnight(DateTime day) => DateTime.utc(day.year, day.month, day.day).subtract(const Duration(hours: 1));

String appName(String app) => app == 'driver' ? 'Ouimoon Chauffeur' : 'Ouimoon';

String audienceWords(String audience) => switch (audience) {
  'passengers' => 'Passagers', 'drivers' => 'Chauffeurs', 'private_drivers' => 'Chauffeurs particuliers', _ => 'Tout le monde',
};

/// The refusals of this page, in the founder's words; anything else as everywhere in the administration.
String controlsMessage(Object error, {bool rates = false}) {
  if (error is ApiProblem && error.uncertain) {
    return 'Pas de réponse fiable du serveur. Touche « Réessayer » : le changement ne sera pas appliqué deux fois.';
  }
  if (error is ApiProblem) {
    final wait = error.retryAfter;
    final text = switch (error.code) {
      'RATE_LIMITED' => 'Limite du jour atteinte : $controlChangesPerDay changements et $controlPushesPerDay notifications au plus. '
          '${wait == null ? 'Réessaie demain.' : 'Réessaie dans ${_wait(wait)}.'}',
      'ACTION_NOT_ALLOWED' => 'Ton compte n’a pas l’accès « Interrupteurs et prix ».',
      'SETTING_OUT_OF_RANGE' => 'Une valeur sort des limites permises. Corrige-la, puis recommence.',
      'PRICES_CHANGED' when rates => 'Ces frais ont changé entre-temps. Regarde ceux affichés avant de recommencer.',
      'PRICES_CHANGED' => 'Les prix ont changé entre-temps. Regarde les prix affichés avant de recommencer.',
      'PRICES_OUT_OF_RANGE' => 'Ces prix sont trop loin de ceux du 30 décembre 2026 : entre la moitié et le double, et le VIP toujours '
          'plus cher qu’une place.',
      'IDEMPOTENCY_KEY_REUSED' => 'Ce changement ne correspond plus à la tentative précédente. Vérifie l’état affiché, puis confirme à nouveau.',
      'RESOURCE_NOT_FOUND' => 'Ce message n’existe plus. Actualise la page.',
      _ => null,
    };
    if (text != null) return text;
  }
  return messageFor(error);
}

/// Reading or a preview: nothing was asked to change, so nothing may be applied twice.
String readingMessage(Object error) => error is ApiProblem && error.uncertain
    ? 'Pas de réponse du serveur. Vérifie la connexion, puis réessaie.' : controlsMessage(error);

String _wait(Duration wait) {
  if (wait.inMinutes < 60) return '${wait.inMinutes < 1 ? 1 : wait.inMinutes} min';
  return '${(wait.inMinutes / 60).ceil()} h';
}

/// A line of the history, from the short code the server keeps.
String changeWords(ControlLine line) {
  final parts = line.detail.split(':');
  switch (line.control) {
    case 'service' when parts.length == 2 && serviceWords.containsKey(parts[0]):
      return '${serviceWords[parts[0]]!.name} : ${parts[1] == 'paused' ? 'en pause' : 'ouvert à nouveau'}';
    case 'subscription' when parts.length >= 3:
      final price = int.tryParse(parts[1].replaceAll('F', '')), trial = int.tryParse(parts[2].replaceAll('d', ''));
      if (price != null && trial != null) {
        return parts[0] == 'on' ? 'Abonnement allumé : ${francs(price)}, ${daysLabel(trial)} d’essai'
            : 'Abonnement éteint (${francs(price)}, ${daysLabel(trial)} d’essai gardés pour plus tard)';
      }
    case 'android' when parts.length == 3:
      return parts[1] == '0' && parts[2] == '0' ? '${appName(parts[0])} sur Android : réglage effacé'
          : '${appName(parts[0])} sur Android : version ${parts[2]} publiée, version ${parts[1]} au minimum';
    case 'announcement':
      return parts[0] == 'withdrawn' ? 'Message retiré' : 'Message envoyé : ${audienceWords(parts[0]).toLowerCase()}';
    case 'provider_rates':
      final name = parts.first == 'saspay' ? 'SasPay' : parts.first;
      return parts.last == 'kept' ? 'Frais de $name : gardés comme avant' : 'Frais de $name : nouveaux frais appliqués';
    case 'prices':
      final seats = parts.length >= 4 ? int.tryParse(parts[1]) : null, vip = parts.length >= 4 ? int.tryParse(parts[3]) : null;
      return seats != null && vip != null ? 'Prix : places ${percentLabel(seats)}, VIP ${percentLabel(vip)}'
          : parts.last == firstPricesVersion ? 'Retour aux prix du 30 décembre'
          : parts.last == 'launch-v10' || parts.last == 'launch-v9' ? 'Retour aux prix du 26 décembre'
          : parts.last == 'launch-v8' ? 'Retour aux prix du 25 décembre'
          : parts.last == 'launch-v7' ? 'Retour aux prix du 21 décembre' : 'Retour aux prix d’avant';
  }
  return 'Changement enregistré';
}

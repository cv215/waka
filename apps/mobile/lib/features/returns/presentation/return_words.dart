import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/outcome_line.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/return_models.dart';
import '../../identity/data/vehicle_photo_models.dart';

/// What was left in the car, as the client chooses it.
String lostObjectLabel(String object) => switch (object) {
  'phone' => tr('Téléphone'),
  'bag' => tr('Sac'),
  'wallet' => tr('Portefeuille'),
  'keys' => tr('Clés'),
  'papers' => tr('Papiers'),
  'clothes' => tr('Vêtement'),
  _ => tr('Autre chose'),
};

/// « ton téléphone »: said to the client.
String yourObject(String? object) => switch (object) {
  'phone' => tr('ton téléphone'),
  'bag' => tr('ton sac'),
  'wallet' => tr('ton portefeuille'),
  'keys' => tr('tes clés'),
  'papers' => tr('tes papiers'),
  'clothes' => tr('ton vêtement'),
  _ => tr('ton objet'),
};

/// « un téléphone »: what the driver looks for.
String anObject(String? object) => switch (object) {
  'phone' => tr('un téléphone'),
  'bag' => tr('un sac'),
  'wallet' => tr('un portefeuille'),
  'keys' => tr('des clés'),
  'papers' => tr('des papiers'),
  'clothes' => tr('un vêtement'),
  _ => tr('un objet'),
};

/// « le téléphone »: what the driver brings back.
String theObject(String? object) => switch (object) {
  'phone' => tr('le téléphone'),
  'bag' => tr('le sac'),
  'wallet' => tr('le portefeuille'),
  'keys' => tr('les clés'),
  'papers' => tr('les papiers'),
  'clothes' => tr('le vêtement'),
  _ => tr('l’objet'),
};

/// Ended by the client's code: it is in his hands. Paid by a decision of the assistance, nobody knows.
bool handedOver(ReturnView r) => r.state == 'delivered' && r.endedBy == 'code';

/// Where the return stands, in one line: on the bar, the cards and the page alike.
String returnTitle(ReturnView r) => r.isClient
    ? switch (r.state) {
        'asked' => tr('Ton chauffeur regarde dans sa voiture'),
        'found' || 'priced' => tr('Ton chauffeur a {object}', {'object': yourObject(r.object)}),
        'not_found' => tr('Ton chauffeur n’a pas trouvé {object}', {'object': yourObject(r.object)}),
        'paid' => tr('Retour payé : ton chauffeur va partir'),
        'on_way' => tr('Ton chauffeur arrive avec {object}', {'object': yourObject(r.object)}),
        'arrived' => tr('Ton chauffeur est là avec {object}', {'object': yourObject(r.object)}),
        'disputed' => tr('L’assistance étudie ce retour'),
        'delivered' when handedOver(r) => tr('Tu as récupéré {object}', {'object': yourObject(r.object)}),
        'delivered' => tr('L’assistance a réglé ce retour'),
        'refunded' => tr('Retour annulé : tu es remboursé'),
        _ => tr('Demande terminée'),
      }
    : switch (r.state) {
        'asked' => tr('Un client a oublié {object} dans ta voiture', {'object': anObject(r.object)}),
        'found' || 'priced' => tr('Tu as retrouvé {object}', {'object': theObject(r.object)}),
        'not_found' => tr('Tu n’as pas trouvé {object}', {'object': theObject(r.object)}),
        'paid' => tr('Retour payé : {money} pour toi', {'money': francs(r.driverXaf ?? 0)}),
        'on_way' => tr('Tu rapportes {object} à ton client', {'object': theObject(r.object)}),
        'arrived' => tr('Remets {object} à ton client', {'object': theObject(r.object)}),
        'disputed' => tr('L’assistance étudie ce retour'),
        'delivered' when handedOver(r) => tr('Objet remis, merci'),
        'delivered' => tr('L’assistance a réglé ce retour'),
        'refunded' => tr('Retour annulé : ton client est remboursé'),
        _ => tr('Demande terminée'),
      };

/// What comes next, under the title of a card.
String returnNext(ReturnView r) => r.isClient
    ? switch (r.state) {
        'asked' => tr('Tu es prévenu dès qu’il répond'),
        'found' => tr('Choisis où le retrouver et vois le prix'),
        'priced' => tr('{money} pour le retour, à payer', {'money': francs(r.priceXaf ?? 0)}),
        'not_found' => tr('L’assistance peut encore t’aider'),
        'paid' => tr('Ton code est prêt'),
        'on_way' => tr('Suis-le sur la carte'),
        'arrived' => r.waitUntil == null ? tr('Il t’attend') : tr('Il t’attend jusqu’à {time}', {'time': clockTime(r.waitUntil!.toLocal())}),
        'disputed' => tr('Ton argent reste gardé par Ouimoon'),
        'delivered' => handedOver(r) ? tr('Le retour est terminé') : tr('Ton chauffeur est payé'),
        'refunded' => tr('{money} dans ton crédit Ouimoon', {'money': francs(r.priceXaf ?? 0)}),
        _ => tr('Tu n’as rien payé'),
      }
    : switch (r.state) {
        'asked' => tr('Regarde bien, puis réponds'),
        'found' || 'priced' => tr('Ton client choisit le lieu et paie ton trajet'),
        'not_found' => tr('Tu peux encore changer ta réponse'),
        'paid' => tr('Pars dès que tu peux'),
        'on_way' => tr('Dis quand tu es arrivé'),
        'arrived' => tr('Il te donne son code en échange'),
        'disputed' => r.byCode ? tr('Il arrive ? Entre son code') : tr('L’argent reste gardé par Ouimoon'),
        'delivered' => tr('{money} dans tes gains', {'money': francs(r.driverXaf ?? 0)}),
        // His client gave up, or he did: the thing may still be in his car.
        _ => tr('Si tu as l’objet, garde-le à l’abri'),
      };

/// Something is expected from this person now.
bool returnWaitsForMe(ReturnView r) => (r.isClient ? const {'found', 'priced', 'arrived'} : const {'asked', 'paid', 'on_way', 'arrived'}).contains(r.state)
    // The assistance looks at it, but his client's code still ends it: the driver keeps his button at hand.
    || !r.isClient && r.state == 'disputed' && r.byCode;

Outcome returnOutcome(ReturnView r) => switch (r.state) {
  'found' || 'priced' => Outcome.good,
  'delivered' => handedOver(r) || !r.isClient ? Outcome.good : Outcome.told,
  'not_found' => Outcome.bad,
  'refunded' || 'cancelled' => Outcome.told,
  _ => Outcome.waiting,
};

/// The refusals whose way out is the assistance.
bool assistanceHelps(PhotoProblem problem) => const {'TOO_MANY_PLACES', 'TOO_MANY_PRICES', 'DRIVER_UNAVAILABLE'}.contains(problem.code);

/// Why the server refused, in words.
String returnMessage(PhotoProblem problem) => switch (problem.code) {
  'RETURN_CHANGED' => tr('Ce retour vient de changer : regarde où il en est.'),
  'POSITION_NEEDED' => tr('Ouimoon a besoin de ta position pour calculer ton trajet. Autorise-la, ou va dehors si elle l’est déjà, puis réessaie.'),
  'TOO_MANY_PLACES' => tr('Tu as choisi 3 lieux, c’est le maximum. Écris à l’assistance, elle peut t’en redonner.'),
  'TOO_MANY_PRICES' => tr('Trop de prix demandés pour ce retour. Écris à l’assistance, elle peut t’en redonner.'),
  'PAYMENT_PENDING' => tr('Un paiement de ce retour attend sur ton téléphone. Confirme-le, ou réessaie dans quelques minutes.'),
  'DRIVER_RETURNING' => tr('Ton chauffeur rapporte déjà un autre objet. Réessaie dans un moment.'),
  'RIDE_IN_PROGRESS' => tr('Termine d’abord ta course en cours, puis pars.'),
  'RETURN_IN_PROGRESS' => tr('Termine d’abord l’autre retour, puis pars.'),
  'TOO_EARLY' => tr('Attends ton client 10 minutes avant de le dire absent.'),
  'WRONG_CODE' => tr('Ce code ne correspond pas : demande à ton client le code affiché sur son téléphone.'),
  'CODE_LOCKED' => tr('Trop de codes faux : l’assistance vérifie, puis décide. L’argent reste gardé.'),
  'DRIVER_UNAVAILABLE' => tr('Ton chauffeur ne peut pas revenir pour le moment. Écris à l’assistance, elle t’aide.'),
  'ROUTE_UNAVAILABLE' => tr('Le trajet n’a pas pu être calculé. Réessaie dans un instant.'),
  _ => switch (problem.failure) {
    PhotoFailure.outsideServiceArea => tr('Ce lieu est hors de la zone de Ouimoon. Choisis-en un autre.'),
    PhotoFailure.noRoute => tr('Aucune route ne mène à ce lieu. Choisis un point sur une rue.'),
    PhotoFailure.distanceOutOfRange => tr('Ce lieu est trop loin de ton chauffeur. Choisis-en un plus près.'),
    PhotoFailure.tooManyAttempts => tooManyRequestsText(problem.retryAfter, tr('Trop de demandes. Réessaie plus tard.')),
    PhotoFailure.denied => tr('La session est refusée. Reconnecte-toi.'),
    PhotoFailure.notFound => tr('Ce retour n’existe plus.'),
    PhotoFailure.unavailable => tr('Le service est momentanément indisponible. Réessaie plus tard.'),
    PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie.'),
    _ => tr('Cette action n’est pas possible maintenant.'),
  },
};

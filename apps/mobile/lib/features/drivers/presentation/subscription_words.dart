import '../../../core/presentation/language_choice.dart';
import '../../home/application/app_controls.dart';

// The subscription of the private drivers, in words (founder, 21 December 2026: « laisse moi la main pour decider depuis cet
// espace quand l'activer et à combien »): off, nothing is asked; then his price, his trial and his day. Before the server has
// answered no price is written: a wrong one would be worse than none.

SubscriptionTerms? get _terms => appControls.view.subscription;

/// The day everybody's trial ends, while it still runs (it starts the day the subscription does).
DateTime? get _freeUntil {
  final terms = _terms;
  return terms == null || !terms.active || !DateTime.now().isBefore(terms.trialUntil!) ? null : terms.trialUntil;
}

/// Asked for, now or from a day already fixed. Unknown: yes, as before.
bool get subscriptionAsked => _terms?.active ?? true;

/// Something to buy at [now]: the server refuses before the first day.
bool subscriptionOnSale(DateTime now) => _terms == null || _terms!.active && !now.isBefore(_terms!.startsAt!);

/// « 3 000 F », « 3,000 F ».
String get _price {
  final digits = '${_terms!.priceXaf}'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => appLanguage.value == AppLanguage.en ? ',' : ' ');
  return '$digits F';
}

String get _days => _terms!.trialDays == 1 ? tr('1 jour') : tr('{days} jours', {'days': _terms!.trialDays});

/// « 28 décembre », in Douala: the server's day is counted there.
String _day(DateTime at) {
  final d = at.toUtc().add(const Duration(hours: 1));
  return '${d.day == 1 ? tr('1er') : d.day} ${monthName(d.month)}';
}

/// One line for a person who chooses between taxi and private.
String get privateDriverText {
  final terms = _terms, until = _freeUntil;
  if (terms == null) return tr('Essai gratuit, puis abonnement de 30 jours');
  if (!terms.active) return tr('Gratuit pour le moment');
  if (until != null) return tr('Gratuit jusqu’au {day}, puis {price} pour 30 jours', {'day': _day(until), 'price': _price});
  return tr('Essai de {days}, puis {price} pour 30 jours', {'days': _days, 'price': _price});
}

/// The same, inside the guide's sentence.
String get privateDriverGuideLine =>
    tr('Particulier : {terms}.', {'terms': privateDriverText[0].toLowerCase() + privateDriverText.substring(1)});

/// The guide's step « Ton accès de particulier », after the provisional access.
List<String> get privateDriverGuide {
  final terms = _terms, until = _freeUntil;
  if (terms == null) {
    return [
      tr('Ta première course terminée et payée lance ton essai gratuit.'),
      tr('Ensuite, un abonnement de 30 jours, depuis « Mon accès chauffeur ». Rien n’est renouvelé sans toi.'),
    ];
  }
  if (!terms.active) {
    return [tr('Aucun abonnement n’est demandé pour le moment. Si cela change, tu es prévenu et tu as d’abord un essai gratuit.')];
  }
  return [
    until != null ? _free(until) : tr('Ta première course terminée et payée lance ton essai gratuit : {days}.', {'days': _days}),
    tr('Ensuite, {price} pour 30 jours, depuis « Mon accès chauffeur ». Rien n’est renouvelé sans toi.', {'price': _price}),
  ];
}

/// A driver whose own trial starts later keeps it whole: never less than this day.
String _free(DateTime until) => tr('Tu conduis gratuitement au moins jusqu’au {day}.', {'day': _day(until)});

/// « Accès actif », without a paid period.
String get trialText {
  final until = _freeUntil;
  if (!subscriptionAsked) return tr('Aucun abonnement n’est demandé pour le moment.');
  return until != null ? _free(until) : tr('Tu es dans ton essai gratuit.');
}

/// « Accès provisoire »: what happens after the first ride.
String get beforeFirstRideText {
  final until = _freeUntil;
  if (!subscriptionAsked) return tr('Aucun abonnement n’est demandé pour le moment.');
  if (until != null) return _free(until);
  return _terms == null ? tr('Ton essai gratuit commencera seulement après ta première course payée et terminée.')
      : tr('Ton essai gratuit de {days} commencera seulement après ta première course payée et terminée.', {'days': _days});
}

String get subscriptionRequiredText => _terms == null
    ? tr('Ton essai est terminé : un abonnement de 30 jours est nécessaire pour de nouvelles courses en ville.')
    : tr('Ton essai est terminé : un abonnement de {price} pour 30 jours est nécessaire pour de nouvelles courses en ville.', {'price': _price});

String get subscriptionLabel =>
    _terms == null ? tr('Abonnement de 30 jours') : tr('Abonnement de 30 jours ({price})', {'price': _price});

String get buySubscriptionLabel =>
    _terms == null ? tr('Prendre 30 jours d’abonnement') : tr('Prendre 30 jours d’abonnement ({price})', {'price': _price});

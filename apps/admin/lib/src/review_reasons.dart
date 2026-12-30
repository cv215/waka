/// Motifs proposés à l'examinateur d'un dossier chauffeur, et préremplissage du motif et de l'explication
/// (demande du fondateur du 12 décembre 2026 : « proposer un motif de refus en fonction des choix fait par le
/// responsable […] de façon intelligente même s'il y a plusieurs pièces à changer »).
///
/// Le serveur accepte tout code au format `[A-Z][A-Z0-9_]{2,47}` (AdmissionReviewService) : chaque code ci-dessous
/// le respecte, et l'examinateur garde toujours « Autre code… » pour en saisir un lui-même.
library;

/// Ce que l'élément jugé représente : une photo du véhicule, une pièce de la personne (identité, permis, jamais
/// dérogeable) ou une pièce du véhicule.
enum ItemKind { photo, personDocument, vehicleDocument }

/// Un motif : son code pour le serveur, son libellé pour l'examinateur, et ce que le candidat lit dans l'explication.
/// Un motif « définitif » propose un refus plutôt qu'une correction.
class ReasonOption {
  const ReasonOption(this.code, this.label, this.phrase, {this.definitive = false});
  final String code, label, phrase;
  final bool definitive;
}

/// Un élément du dossier tel que l'examinateur l'a jugé.
class JudgedItem {
  const JudgedItem({required this.key, required this.kind, required this.name, this.result, this.reason = '',
      this.expired = false, this.acceptedBefore = false});
  /// Vue de la photo (PH01…) ou code de l'exigence (IDENTITY…).
  final String key;
  final ItemKind kind;
  /// Nom court, lisible par le candidat.
  final String name;
  /// 'acceptable', 'to_correct' ou null (pas encore jugé).
  final String? result;
  final String reason;
  final bool expired, acceptedBefore;

  bool get toFix => result == 'to_correct';
  /// Rien à reprocher : jugé acceptable maintenant, ou accepté lors d'un examen précédent et toujours valable.
  bool get fine => result == 'acceptable' || (result == null && acceptedBefore && !expired);
}

/// Un élément attendu que le candidat n'a pas envoyé (photo, pièce ou information du véhicule).
class MissingItem {
  const MissingItem(this.name, {this.information = false, this.id = ''});
  final String id;
  final String name;
  /// Une information du véhicule à compléter, plutôt qu'un fichier à envoyer.
  final bool information;
}

/// La valeur de la liste qui ouvre la saisie libre.
const otherReason = '__OTHER__';
const maxDetails = 500;

// Motifs d'un élément « à corriger ».
const _photoUnusable = ReasonOption('PHOTO_UNUSABLE', 'Floue ou trop sombre', 'photo floue, trop sombre ou inutilisable');
const _photoFraming = ReasonOption('PHOTO_FRAMING', 'Mal cadrée ou mauvais côté',
    'véhicule mal cadré ou photographié du mauvais côté');
const _plateUnreadable = ReasonOption('PLATE_UNREADABLE', 'Plaque illisible', 'plaque d’immatriculation illisible');
const _photoMismatch = ReasonOption('PHOTO_VEHICLE_MISMATCH', 'Pas le véhicule déclaré', 'ce n’est pas le véhicule déclaré');
const _vehicleNotEligible = ReasonOption('VEHICLE_NOT_ELIGIBLE', 'Véhicule non éligible (refus)',
    'le véhicule ne remplit pas les conditions de Ouimoon', definitive: true);
const _documentUnreadable = ReasonOption('DOCUMENT_UNREADABLE', 'Illisible ou floue', 'photo illisible ou floue');
const _documentIncomplete = ReasonOption('DOCUMENT_INCOMPLETE', 'Coupée ou incomplète (recto, verso)',
    'pièce coupée ou incomplète (recto et verso attendus)');
const _documentExpired = ReasonOption('DOCUMENT_EXPIRED', 'Expirée', 'date de validité dépassée');
const _documentWrongType = ReasonOption('DOCUMENT_WRONG_TYPE', 'Pas la pièce demandée', 'ce n’est pas la pièce demandée');
const _documentFalsified = ReasonOption('DOCUMENT_FALSIFIED', 'Non conforme ou falsifiée (refus)', 'pièce non conforme',
    definitive: true);
const _nameMismatch = ReasonOption('NAME_MISMATCH', 'Nom différent du compte', 'le nom ne correspond pas à celui de ton compte');
const _licenceCategory = ReasonOption('LICENCE_CATEGORY_WRONG', 'Catégorie de permis insuffisante',
    'la catégorie du permis ne couvre pas ce véhicule');
const _vehicleMismatch = ReasonOption('VEHICLE_MISMATCH', 'Ne correspond pas au véhicule déclaré',
    'ne correspond pas au véhicule déclaré (marque, modèle ou immatriculation)');
const _insuranceNotCovering = ReasonOption('INSURANCE_NOT_COVERING', 'Ne couvre pas le transport de passagers',
    'l’assurance ne couvre pas le transport de passagers');

// Motifs de la décision.
const _missingItems = ReasonOption('MISSING_ITEMS', 'Éléments manquants', '');
const _photosToCorrect = ReasonOption('PHOTOS_TO_CORRECT', 'Photos à refaire', '');
const _identityToCorrect = ReasonOption('IDENTITY_DOCUMENTS_TO_CORRECT', 'Identité ou permis à refaire', '');
const _vehicleDocumentsToCorrect = ReasonOption('VEHICLE_DOCUMENTS_TO_CORRECT', 'Pièces du véhicule à refaire', '');
const _documentsToCorrect = ReasonOption('DOCUMENTS_TO_CORRECT', 'Pièces à refaire', '');
const _severalToCorrect = ReasonOption('SEVERAL_ITEMS_TO_CORRECT', 'Plusieurs éléments à reprendre', '');
const _identityMismatch = ReasonOption('IDENTITY_MISMATCH', 'Identité qui ne correspond pas', '');
const _driverNotEligible = ReasonOption('DRIVER_NOT_ELIGIBLE', 'Conducteur non éligible (permis)', '');
const _duplicate = ReasonOption('DUPLICATE_APPLICATION', 'Dossier en double', '');
const _complete = ReasonOption('APPLICATION_COMPLETE', 'Dossier complet et conforme', '');
const _withWaiver = ReasonOption('APPROVED_WITH_WAIVER', 'Approuvé avec dérogation', '');

const _refusals = [_vehicleNotEligible, _documentFalsified, _identityMismatch, _driverNotEligible, _duplicate];
const _groups = [_missingItems, _photosToCorrect, _identityToCorrect, _vehicleDocumentsToCorrect, _documentsToCorrect,
  _severalToCorrect];

/// Tous les motifs connus, par code (libellé de la liste, phrase de l'explication).
final Map<String, ReasonOption> reasonCatalog = {
  for (final o in [_photoUnusable, _photoFraming, _plateUnreadable, _photoMismatch, _vehicleNotEligible, _documentUnreadable,
    _documentIncomplete, _documentExpired, _documentWrongType, _documentFalsified, _nameMismatch, _licenceCategory,
    _vehicleMismatch, _insuranceNotCovering, ..._groups, ..._refusals, _complete, _withWaiver]) o.code: o,
};

/// Noms courts des pièces, lisibles par le candidat (le catalogue du serveur porte des intitulés longs).
const documentNames = {
  'IDENTITY': 'Pièce d’identité (CNI ou passeport)',
  'DRIVING_LICENCE': 'Permis de conduire',
  'REGISTRATION_CERTIFICATE': 'Carte grise',
  'INSURANCE': 'Attestation d’assurance',
  'TECHNICAL_INSPECTION': 'Visite technique',
  'USE_AUTHORIZATION': 'Autorisation du propriétaire',
  'TRANSPORT_LICENCE': 'Licence de transport',
  'PUBLIC_TRANSPORT_CARD': 'Carte bleue (transport public)',
  'PAID_TRANSPORT_AUTHORIZATION': 'Autorisation de transport rémunéré',
};

/// Les motifs pertinents pour un élément à corriger, le plus probable d'abord.
List<ReasonOption> itemOptions(ItemKind kind, String key, {String category = 'taxi'}) => switch (kind) {
  ItemKind.photo => [
    if (key == 'PH02') _plateUnreadable,
    _photoUnusable, _photoFraming,
    if (key == 'PH01') _plateUnreadable,
    _photoMismatch, _vehicleNotEligible,
  ],
  ItemKind.personDocument => [
    _documentUnreadable, _documentIncomplete, _documentExpired, _documentWrongType, _nameMismatch,
    if (key == 'DRIVING_LICENCE') _licenceCategory,
    _documentFalsified,
  ],
  ItemKind.vehicleDocument => [
    _documentUnreadable, _documentIncomplete, _documentExpired, _documentWrongType, _vehicleMismatch,
    if (key == 'INSURANCE' && category == 'taxi') _insuranceNotCovering,
    if (key == 'REGISTRATION_CERTIFICATE') _vehicleNotEligible,
    _documentFalsified,
  ],
};

/// Le motif proposé dès qu'un élément est marqué « à corriger ».
String defaultItemReason(ItemKind kind, String key, {bool expired = false}) => switch (kind) {
  ItemKind.photo => key == 'PH02' ? _plateUnreadable.code : _photoUnusable.code,
  _ => expired ? _documentExpired.code : _documentUnreadable.code,
};

/// La décision adaptée à l'examen en cours, ou null s'il reste des éléments à juger sans rien à reprocher.
String? proposeAction(List<JudgedItem> items, List<MissingItem> missing) {
  final toFix = items.where((i) => i.toFix);
  if (toFix.any((i) => reasonCatalog[i.reason]?.definitive ?? false)) return 'refuse';
  if (toFix.isNotEmpty || missing.isNotEmpty) return 'request_correction';
  if (items.isNotEmpty && items.every((i) => i.fine)) return 'approve';
  return null;
}

/// Le motif de la décision, pour l'action choisie ; '' quand il n'y a rien à proposer.
String proposeReason(String action, List<JudgedItem> items, List<MissingItem> missing, {bool waivers = false}) {
  final toFix = items.where((i) => i.toFix).toList();
  switch (action) {
    case 'approve':
      return waivers ? _withWaiver.code : _complete.code;
    case 'refuse':
      final reasons = toFix.map((i) => i.reason).toSet();
      if (reasons.contains(_documentFalsified.code)) return _documentFalsified.code;
      if (reasons.contains(_vehicleNotEligible.code)) return _vehicleNotEligible.code;
      if (reasons.contains(_nameMismatch.code)) return _identityMismatch.code;
      if (toFix.isEmpty) return '';
      if (toFix.every((i) => i.kind == ItemKind.personDocument)) return _driverNotEligible.code;
      return _vehicleNotEligible.code;
    default:
      if (toFix.isEmpty) return missing.isEmpty ? '' : _missingItems.code;
      if (missing.isNotEmpty) return _severalToCorrect.code;
      final reasons = toFix.map((i) => i.reason).toSet();
      if (reasons.length == 1 && _validCode(reasons.single)) return reasons.single;
      final kinds = toFix.map((i) => i.kind).toSet();
      if (kinds.length == 1) {
        return switch (kinds.single) {
          ItemKind.photo => _photosToCorrect.code,
          ItemKind.personDocument => _identityToCorrect.code,
          ItemKind.vehicleDocument => _vehicleDocumentsToCorrect.code,
        };
      }
      return kinds.contains(ItemKind.photo) ? _severalToCorrect.code : _documentsToCorrect.code;
  }
}

/// Les motifs de décision à proposer dans la liste : la proposition d'abord, puis seulement ceux qui ont un sens
/// pour l'action et les éléments marqués.
List<ReasonOption> decisionOptions(String action, List<JudgedItem> items, List<MissingItem> missing, {String proposed = '',
    bool waivers = false}) {
  final toFix = items.where((i) => i.toFix).toList();
  final kinds = toFix.map((i) => i.kind).toSet();
  final list = switch (action) {
    'approve' => [if (waivers) _withWaiver, _complete, if (!waivers) _withWaiver],
    'refuse' => _refusals,
    _ when toFix.isEmpty && missing.isEmpty => [..._groups, _documentUnreadable, _plateUnreadable],
    _ => [
      for (final i in toFix) ?reasonCatalog[i.reason],
      if (missing.isNotEmpty) _missingItems,
      if (kinds.contains(ItemKind.photo)) _photosToCorrect,
      if (kinds.contains(ItemKind.personDocument)) _identityToCorrect,
      if (kinds.contains(ItemKind.vehicleDocument)) _vehicleDocumentsToCorrect,
      if (kinds.contains(ItemKind.personDocument) && kinds.contains(ItemKind.vehicleDocument)) _documentsToCorrect,
      _severalToCorrect,
    ],
  };
  final first = reasonCatalog[proposed];
  final seen = <String>{};
  return [for (final o in [?first, ...list]) if (seen.add(o.code)) o];
}

/// L'explication pour le candidat, en français, jamais plus de [maxDetails] caractères ; '' quand il n'y a rien à dire.
String proposeDetails(String action, String reasonCode, List<JudgedItem> items, List<MissingItem> missing,
    {List<String> waived = const []}) {
  final toFix = items.where((i) => i.toFix).toList();
  if (action == 'approve') {
    if (waived.isEmpty) return 'Bonne nouvelle : ton dossier est approuvé. Bienvenue chez Ouimoon !';
    return _fit('Bonne nouvelle : ton dossier est approuvé. Bienvenue chez Ouimoon ! Envoie maintenant ces pièces depuis « Mes pièces », dans ton profil chauffeur :',
        [for (final name in waived) '• $name.'], '', waived.map((n) => (n, '')).toList());
  }
  final lines = [for (final i in toFix) (i.name, _phrase(i)), for (final m in missing) (m.name, _missingPhrase(m))];
  if (action == 'refuse') {
    final head = switch (reasonCode) {
      'VEHICLE_NOT_ELIGIBLE' => 'Nous ne pouvons pas accepter ton dossier : le véhicule présenté ne remplit pas les conditions de Ouimoon.',
      'DOCUMENT_FALSIFIED' => 'Nous ne pouvons pas accepter ton dossier : une ou plusieurs pièces ne sont pas conformes.',
      'IDENTITY_MISMATCH' => 'Nous ne pouvons pas accepter ton dossier : les pièces envoyées ne correspondent pas à ton identité.',
      'DRIVER_NOT_ELIGIBLE' => 'Nous ne pouvons pas accepter ton dossier : tu ne remplis pas les conditions pour conduire avec Ouimoon.',
      'DUPLICATE_APPLICATION' => 'Nous ne pouvons pas accepter ce dossier : un autre dossier existe déjà à ton nom.',
      _ => 'Nous ne pouvons pas accepter ton dossier.',
    };
    final tail = reasonCode == _vehicleNotEligible.code
        ? 'Tu peux faire une nouvelle demande avec un autre véhicule.'
        : 'Pour toute question, contacte l’assistance Ouimoon.';
    final concerned = [for (final i in toFix) (i.name, _phrase(i))];
    if (concerned.isEmpty) return '$head $tail';
    return _fit('$head\nÉléments concernés :', [for (final (n, p) in concerned) '• $n : $p.'], tail, concerned);
  }
  if (lines.isEmpty) return '';
  // For a list of missing files, give the instruction once, not on every row.
  if (toFix.isEmpty && missing.length > 1 && missing.every((m) => !m.information)) {
    final allPhotos = missing.where((m) => m.name.startsWith('Photo « ')).length == 6;
    return _fit('Il manque ${missing.length} éléments à ton dossier.', [
      for (final m in missing)
        if (!allPhotos || !m.name.startsWith('Photo « ')) '• ${m.name}',
      if (allPhotos) '• Les 6 photos du véhicule',
    ], 'Ajoute-les dans l’application, puis renvoie ton dossier.', lines);
  }
  final one = lines.length == 1;
  final head = one
      ? 'Merci pour ton dossier. Un élément est à reprendre avant de pouvoir le valider :'
      : 'Merci pour ton dossier. ${lines.length} éléments sont à reprendre avant de pouvoir le valider :';
  final tail = one ? 'Corrige-le dans l’application, puis renvoie ton dossier.' : 'Corrige-les dans l’application, puis renvoie ton dossier.';
  return _fit(head, [for (final (n, p) in lines) '• $n : $p.'], tail, lines);
}

String _phrase(JudgedItem item) => reasonCatalog[item.reason]?.phrase.nonEmpty ?? 'à reprendre';
String _missingPhrase(MissingItem m) => m.information ? 'à compléter' : 'manquant, à envoyer';

/// En entier si possible ; sinon les éléments regroupés par problème ; sinon leurs noms seuls ; coupé en dernier recours.
String _fit(String head, List<String> bullets, String tail, List<(String, String)> lines) {
  String join(List<String> body) => [head, ...body, if (tail.isNotEmpty) tail].join('\n');
  final full = join(bullets);
  if (full.length <= maxDetails) return full;
  final byPhrase = <String, List<String>>{};
  for (final (name, phrase) in lines) {
    byPhrase.putIfAbsent(phrase, () => []).add(name);
  }
  final grouped = join([for (final e in byPhrase.entries) '• ${e.key.isEmpty ? '' : '${_capital(e.key)} : '}${_short(e.value)}.']);
  if (grouped.length <= maxDetails) return grouped;
  final names = join(['• ${_capital(_short([for (final l in lines) l.$1]))}.']);
  if (names.length <= maxDetails) return names;
  // Last resort: as many names as fit, cut at a comma, the closing sentence kept.
  final room = maxDetails - [head, if (tail.isNotEmpty) tail].join('\n').length - 4;
  final list = _capital(_short([for (final l in lines) l.$1]));
  final cut = list.substring(0, room).lastIndexOf(', ');
  return join(['• ${list.substring(0, cut < 0 ? room : cut)}…']);
}

/// « Photo « Avant », Photo « Côté gauche » » devient « photos « Avant », « Côté gauche » » ; les six : « les 6 photos ».
String _short(List<String> names) {
  const prefix = 'Photo « ';
  final photos = [for (final n in names) if (n.startsWith(prefix)) n.substring('Photo '.length)];
  const vehicle = 'Véhicule : ';
  final fields = [for (final n in names) if (n.startsWith(vehicle)) n.substring(vehicle.length).toLowerCase()];
  final others = [for (final n in names) if (!n.startsWith(prefix) && !n.startsWith(vehicle)) n];
  final merged = switch (photos.length) {
    0 => <String>[],
    1 => ['Photo ${photos.single}'],
    6 => ['les 6 photos'],
    _ => ['photos ${photos.join(', ')}'],
  };
  return [...merged, ...others, if (fields.length == 1) '$vehicle${fields.single}',
    if (fields.length > 1) 'informations du véhicule (${fields.join(', ')})'].join(', ');
}

String _capital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
bool _validCode(String s) => RegExp(r'^[A-Z][A-Z0-9_]{2,47}$').hasMatch(s);

extension on String {
  String? get nonEmpty => isEmpty ? null : this;
}

import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/review_reasons.dart';

JudgedItem photo(String view, {String? result, String reason = ''}) =>
    JudgedItem(key: view, kind: ItemKind.photo, name: 'Photo « ${photoLabels[view]} »', result: result, reason: reason);
JudgedItem doc(String code, {String? result, String reason = '', bool expired = false, bool acceptedBefore = false}) => JudgedItem(
    key: code,
    kind: const {'IDENTITY', 'DRIVING_LICENCE'}.contains(code) ? ItemKind.personDocument : ItemKind.vehicleDocument,
    name: documentNames[code]!, result: result, reason: reason, expired: expired, acceptedBefore: acceptedBefore);
JudgedItem fix(JudgedItem i, [String? reason]) => JudgedItem(key: i.key, kind: i.kind, name: i.name, result: 'to_correct',
    reason: reason ?? defaultItemReason(i.kind, i.key, expired: i.expired), expired: i.expired);
JudgedItem ok(JudgedItem i) => JudgedItem(key: i.key, kind: i.kind, name: i.name, result: 'acceptable');

/// Simule l'examinateur : la décision proposée, puis le motif et l'explication de cette décision.
(String?, String, String) run(List<JudgedItem> items, [List<MissingItem> missing = const []]) {
  final action = proposeAction(items, missing) ?? 'request_correction';
  final reason = proposeReason(action, items, missing);
  return (proposeAction(items, missing), reason, proposeDetails(action, reason, items, missing));
}

final allPhotos = [for (final v in photoViews) photo(v)];
final allDocs = [for (final c in documentNames.keys) doc(c)];
final code = RegExp(r'^[A-Z][A-Z0-9_]{2,47}$');

void main() {
  test('chaque code proposé respecte le format que le serveur accepte, et le catalogue n’a pas de doublon', () {
    for (final o in reasonCatalog.values) {
      expect(code.hasMatch(o.code), isTrue, reason: o.code);
      expect(o.label, isNotEmpty);
    }
    for (final kind in ItemKind.values) {
      for (final key in [...photoViews, ...documentNames.keys]) {
        final options = itemOptions(kind, key);
        expect(options.map((o) => o.code).toSet(), hasLength(options.length), reason: '$kind $key sans doublon');
        expect(options.map((o) => o.code), contains(defaultItemReason(kind, key)), reason: 'le motif par défaut est dans la liste');
        for (final o in options) {
          expect(o.phrase, isNotEmpty, reason: 'le candidat lit une phrase pour ${o.code}');
        }
      }
    }
  });

  test('motifs filtrés selon l’élément : plaque pour l’arrière, permis, assurance du taxi, carte grise', () {
    expect(itemOptions(ItemKind.photo, 'PH02').first.code, 'PLATE_UNREADABLE');
    expect(itemOptions(ItemKind.photo, 'PH05').map((o) => o.code), isNot(contains('PLATE_UNREADABLE')));
    expect(itemOptions(ItemKind.photo, 'PH03').map((o) => o.code), isNot(contains('DOCUMENT_UNREADABLE')));
    expect(itemOptions(ItemKind.personDocument, 'DRIVING_LICENCE').map((o) => o.code), contains('LICENCE_CATEGORY_WRONG'));
    expect(itemOptions(ItemKind.personDocument, 'IDENTITY').map((o) => o.code), isNot(contains('LICENCE_CATEGORY_WRONG')));
    expect(itemOptions(ItemKind.personDocument, 'IDENTITY').map((o) => o.code), isNot(contains('VEHICLE_MISMATCH')));
    expect(itemOptions(ItemKind.vehicleDocument, 'INSURANCE').map((o) => o.code), contains('INSURANCE_NOT_COVERING'));
    expect(itemOptions(ItemKind.vehicleDocument, 'INSURANCE', category: 'private').map((o) => o.code),
        isNot(contains('INSURANCE_NOT_COVERING')), reason: 'une voiture personnelle peut avoir une assurance ordinaire');
    expect(itemOptions(ItemKind.vehicleDocument, 'REGISTRATION_CERTIFICATE').map((o) => o.code), contains('VEHICLE_NOT_ELIGIBLE'));
    expect(defaultItemReason(ItemKind.photo, 'PH02'), 'PLATE_UNREADABLE');
    expect(defaultItemReason(ItemKind.photo, 'PH04'), 'PHOTO_UNUSABLE');
    expect(defaultItemReason(ItemKind.personDocument, 'IDENTITY'), 'DOCUMENT_UNREADABLE');
    expect(defaultItemReason(ItemKind.vehicleDocument, 'INSURANCE', expired: true), 'DOCUMENT_EXPIRED');
  });

  test('rien de jugé ni de manquant : aucune proposition, rien de prérempli', () {
    final (action, reason, details) = run([...allPhotos, doc('IDENTITY')]);
    expect(action, isNull);
    expect(reason, '');
    expect(details, '');
  });

  test('une seule pièce à corriger : correction, son motif, l’explication la nomme', () {
    final (action, reason, details) = run([...allPhotos.map(ok), fix(doc('IDENTITY'))]);
    expect(action, 'request_correction');
    expect(reason, 'DOCUMENT_UNREADABLE');
    expect(details, contains('Un élément est à reprendre'));
    expect(details, contains('• Pièce d’identité (CNI ou passeport) : photo illisible ou floue.'));
    expect(details, contains('Corrige-le dans l’application'));
  });

  test('une seule photo : la plaque arrière', () {
    final (_, reason, details) = run([fix(photo('PH02'))]);
    expect(reason, 'PLATE_UNREADABLE');
    expect(details, contains('Photo « Arrière avec plaque lisible » : plaque d’immatriculation illisible.'));
  });

  test('plusieurs pièces avec le même problème : ce motif-là', () {
    final (_, reason, details) = run([fix(doc('INSURANCE'), 'DOCUMENT_EXPIRED'), fix(doc('TECHNICAL_INSPECTION'), 'DOCUMENT_EXPIRED')]);
    expect(reason, 'DOCUMENT_EXPIRED');
    expect(details, contains('2 éléments sont à reprendre'));
    expect(details, contains('Attestation d’assurance : date de validité dépassée.'));
    expect(details, contains('Visite technique : date de validité dépassée.'));
    expect(details, contains('Corrige-les'));
  });

  test('regroupements : photos seules, identité seule, véhicule seul, pièces mêlées, photos et pièces', () {
    expect(run([fix(photo('PH01')), fix(photo('PH02'))]).$2, 'PHOTOS_TO_CORRECT');
    expect(run([fix(doc('IDENTITY')), fix(doc('DRIVING_LICENCE'), 'LICENCE_CATEGORY_WRONG')]).$2, 'IDENTITY_DOCUMENTS_TO_CORRECT');
    expect(run([fix(doc('INSURANCE')), fix(doc('REGISTRATION_CERTIFICATE'), 'VEHICLE_MISMATCH')]).$2, 'VEHICLE_DOCUMENTS_TO_CORRECT');
    expect(run([fix(doc('IDENTITY')), fix(doc('INSURANCE'), 'DOCUMENT_EXPIRED')]).$2, 'DOCUMENTS_TO_CORRECT');
    expect(run([fix(photo('PH03')), fix(doc('INSURANCE'))]).$2, 'SEVERAL_ITEMS_TO_CORRECT');
  });

  test('éléments manquants : proposés dès l’ouverture, seuls ou avec des corrections', () {
    const missing = [MissingItem('Photo « Côté gauche »'), MissingItem('Véhicule : Immatriculation', information: true)];
    final (action, reason, details) = run([...allPhotos.take(5).map(ok)], missing);
    expect(action, 'request_correction');
    expect(reason, 'MISSING_ITEMS');
    expect(details, contains('• Photo « Côté gauche » : manquant, à envoyer.'));
    expect(details, contains('• Véhicule : Immatriculation : à compléter.'));
    expect(run([fix(doc('IDENTITY'))], missing).$2, 'SEVERAL_ITEMS_TO_CORRECT');
  });

  test('véhicule non éligible : refus définitif plutôt que correction, avec la nouvelle demande possible', () {
    final (action, reason, details) = run([fix(photo('PH01'), 'VEHICLE_NOT_ELIGIBLE'), fix(photo('PH02'))]);
    expect(action, 'refuse');
    expect(reason, 'VEHICLE_NOT_ELIGIBLE');
    expect(details, startsWith('Nous ne pouvons pas accepter ton dossier : le véhicule présenté'));
    expect(details, contains('Photo « Avant » : le véhicule ne remplit pas les conditions de Ouimoon.'));
    expect(details, contains('nouvelle demande avec un autre véhicule'));
  });

  test('pièce falsifiée : refus, ce motif passe avant le véhicule non éligible', () {
    final items = [fix(doc('REGISTRATION_CERTIFICATE'), 'VEHICLE_NOT_ELIGIBLE'), fix(doc('IDENTITY'), 'DOCUMENT_FALSIFIED')];
    final (action, reason, details) = run(items);
    expect(action, 'refuse');
    expect(reason, 'DOCUMENT_FALSIFIED');
    expect(details, contains('ne sont pas conformes'));
    expect(details, contains('assistance'));
  });

  test('refus choisi par l’examinateur : motif déduit des éléments marqués', () {
    expect(proposeReason('refuse', [fix(doc('IDENTITY'), 'NAME_MISMATCH')], const []), 'IDENTITY_MISMATCH');
    expect(proposeReason('refuse', [fix(doc('DRIVING_LICENCE'), 'LICENCE_CATEGORY_WRONG')], const []), 'DRIVER_NOT_ELIGIBLE');
    expect(proposeReason('refuse', [fix(photo('PH05'))], const []), 'VEHICLE_NOT_ELIGIBLE');
    expect(proposeReason('refuse', const [], const []), '', reason: 'rien de marqué : l’examinateur choisit dans la liste');
    expect(proposeDetails('refuse', 'DUPLICATE_APPLICATION', const [], const []), contains('un autre dossier existe déjà'));
    expect(decisionOptions('refuse', const [], const []).map((o) => o.code),
        ['VEHICLE_NOT_ELIGIBLE', 'DOCUMENT_FALSIFIED', 'IDENTITY_MISMATCH', 'DRIVER_NOT_ELIGIBLE', 'DUPLICATE_APPLICATION']);
  });

  test('tout acceptable : approbation, motif et mot de bienvenue ; avec dérogation, la pièce à envoyer est rappelée', () {
    final items = [...allPhotos.map(ok), ok(doc('INSURANCE')), doc('IDENTITY', acceptedBefore: true)];
    final (action, reason, details) = run(items);
    expect(action, 'approve');
    expect(reason, 'APPLICATION_COMPLETE');
    expect(details, contains('ton dossier est approuvé'));
    expect(proposeReason('approve', items, const [], waivers: true), 'APPROVED_WITH_WAIVER');
    expect(proposeDetails('approve', 'APPROVED_WITH_WAIVER', items, const [], waived: ['Carte bleue (transport public)']),
        allOf(contains('Envoie maintenant ces pièces depuis « Mes pièces »'), contains('• Carte bleue (transport public).'),
            isNot(contains('Garde ces pièces prêtes'))));
    expect(proposeAction([doc('INSURANCE', acceptedBefore: true, expired: true)], const []), isNull,
        reason: 'une pièce acceptée autrefois mais expirée doit être rejugée');
  });

  test('la liste du motif : la proposition d’abord, puis seulement les motifs pertinents', () {
    final items = [fix(photo('PH02')), fix(photo('PH03'), 'PHOTO_FRAMING')];
    final codes = decisionOptions('request_correction', items, const [], proposed: 'PHOTOS_TO_CORRECT').map((o) => o.code).toList();
    expect(codes.first, 'PHOTOS_TO_CORRECT');
    expect(codes, containsAll(['PLATE_UNREADABLE', 'PHOTO_FRAMING', 'SEVERAL_ITEMS_TO_CORRECT']));
    expect(codes, isNot(contains('IDENTITY_DOCUMENTS_TO_CORRECT')));
    expect(codes, isNot(contains('VEHICLE_NOT_ELIGIBLE')));
    expect(codes.toSet(), hasLength(codes.length));
    expect(decisionOptions('approve', const [], const [], waivers: true).first.code, 'APPROVED_WITH_WAIVER');
  });

  test('cas extrême : tout à corriger et tout manquant, l’explication tient toujours en 500 caractères', () {
    final items = [
      for (final (i, p) in allPhotos.indexed) fix(p, itemOptions(ItemKind.photo, p.key)[i % 4].code),
      for (final (i, d) in allDocs.indexed) fix(d, itemOptions(d.kind, d.key)[i % 5].code),
    ];
    final missing = [for (final f in ['Marque', 'Modèle', 'Année', 'Couleur', 'Immatriculation', 'Capacité totale autorisée',
      'Places passagers proposées', 'Droit d’utilisation']) MissingItem('Véhicule : $f', information: true)];
    for (final action in ['request_correction', 'refuse', 'approve']) {
      for (final m in [const <MissingItem>[], missing]) {
        final reason = proposeReason(action, items, m);
        final details = proposeDetails(action, reason, items, m, waived: documentNames.values.toList());
        expect(details.length, lessThanOrEqualTo(maxDetails), reason: '$action, ${m.length} manquants');
        expect(details, isNotEmpty);
        expect(details, endsWith('.'), reason: 'la phrase de fin est gardée, aucun mot coupé');
        expect(reason.isEmpty || code.hasMatch(reason), isTrue);
      }
    }
    // Trop long en entier : les six photos tiennent en trois mots, aucune pièce n'est oubliée.
    final details = proposeDetails('request_correction', 'SEVERAL_ITEMS_TO_CORRECT', items, const []);
    expect(details, contains('Les 6 photos'));
    for (final name in documentNames.values) {
      expect(details, contains(name));
    }
    expect(details, endsWith('Corrige-les dans l’application, puis renvoie ton dossier.'));
    final withMissing = proposeDetails('request_correction', 'SEVERAL_ITEMS_TO_CORRECT', items, missing);
    expect(withMissing, contains('informations du véhicule (marque, modèle, année'));
    expect(withMissing, contains('23 éléments'));
    // Quelques photos : regroupées sous un seul mot.
    final some = proposeDetails('request_correction', 'X', [
      for (final v in ['PH01', 'PH03', 'PH04']) fix(photo(v), 'PHOTO_FRAMING'),
      for (final c in documentNames.keys) fix(doc(c), 'DOCUMENT_INCOMPLETE'),
    ], const []);
    expect(some.length, lessThanOrEqualTo(maxDetails));
    expect(some, contains('hotos « Avant », « Côté gauche », « Côté droit »'));
  });

  test('un motif saisi à la main (« Autre code… ») garde une phrase neutre pour le candidat', () {
    final (_, reason, details) = run([fix(doc('INSURANCE'), 'COVER_NOT_SHOWN')]);
    expect(reason, 'COVER_NOT_SHOWN');
    expect(details, contains('Attestation d’assurance : à reprendre.'));
  });
}

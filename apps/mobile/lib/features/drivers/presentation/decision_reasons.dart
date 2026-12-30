import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../identity/data/driver_document_models.dart';

/// The reason of an examiner's decision, as the candidate reads it, instead of the code sent by the administration
/// (« motif : DOCUMENT_UNREADABLE »). The codes are those proposed in apps/admin/lib/src/review_reasons.dart; a test
/// fails when the administration gains one without its text here. A code typed by the examiner (« Autre code… ») means
/// nothing to the candidate: he reads « Autre motif », and the examiner's explanation below it (K82).
String decisionReasonLabel(String code) => switch (code) {
  'PHOTO_UNUSABLE' => tr('Photo floue ou trop sombre'),
  'PHOTO_FRAMING' => tr('Photo mal cadrée'),
  'PLATE_UNREADABLE' => tr('Plaque d’immatriculation illisible'),
  'PHOTO_VEHICLE_MISMATCH' => tr('Ce n’est pas le véhicule déclaré'),
  'VEHICLE_NOT_ELIGIBLE' => tr('Véhicule non éligible'),
  'DOCUMENT_UNREADABLE' => tr('Pièce illisible'),
  'DOCUMENT_INCOMPLETE' => tr('Pièce incomplète'),
  'DOCUMENT_EXPIRED' => tr('Pièce expirée'),
  'DOCUMENT_WRONG_TYPE' => tr('Ce n’est pas la pièce demandée'),
  'DOCUMENT_FALSIFIED' => tr('Pièce non conforme'),
  'NAME_MISMATCH' => tr('Nom différent de celui du compte'),
  'LICENCE_CATEGORY_WRONG' => tr('Catégorie de permis insuffisante'),
  'VEHICLE_MISMATCH' => tr('Pièce qui ne correspond pas au véhicule'),
  'INSURANCE_NOT_COVERING' => tr('Assurance qui ne couvre pas le transport de passagers'),
  'MISSING_ITEMS' => tr('Éléments manquants'),
  'PHOTOS_TO_CORRECT' => tr('Photos à refaire'),
  'IDENTITY_DOCUMENTS_TO_CORRECT' => tr('Pièce d’identité ou permis à refaire'),
  'VEHICLE_DOCUMENTS_TO_CORRECT' => tr('Pièces du véhicule à refaire'),
  'DOCUMENTS_TO_CORRECT' => tr('Pièces à refaire'),
  'SEVERAL_ITEMS_TO_CORRECT' => tr('Plusieurs éléments à reprendre'),
  'IDENTITY_MISMATCH' => tr('Identité qui ne correspond pas aux pièces'),
  'DRIVER_NOT_ELIGIBLE' => tr('Conditions pour conduire non remplies'),
  'DUPLICATE_APPLICATION' => tr('Un autre dossier existe déjà'),
  'APPLICATION_COMPLETE' => tr('Dossier complet et conforme'),
  'APPROVED_WITH_WAIVER' => tr('Approuvé, une pièce reste à envoyer'),
  _ => tr('Autre motif'),
};

/// What a candidate can do after a refusal, by reason, in plain words. A new file is always possible.
String refusalNextStep(String code) => switch (code) {
  'VEHICLE_NOT_ELIGIBLE' || 'PHOTO_VEHICLE_MISMATCH' || 'VEHICLE_MISMATCH' =>
    tr('Tu peux déposer un nouveau dossier avec un autre véhicule.'),
  'DOCUMENT_FALSIFIED' || 'IDENTITY_MISMATCH' || 'NAME_MISMATCH' =>
    tr('Dépose un nouveau dossier avec tes propres pièces, originales et lisibles. Si tu penses que c’est une erreur, écris à l’assistance.'),
  'DRIVER_NOT_ELIGIBLE' || 'LICENCE_CATEGORY_WRONG' =>
    tr('Tu pourras déposer un nouveau dossier quand tu rempliras ces conditions, par exemple avec le bon permis.'),
  'DUPLICATE_APPLICATION' => tr('Continue avec ton autre dossier. Si tu ne le retrouves pas, écris à l’assistance.'),
  _ => tr('Corrige ce qui est indiqué, puis dépose un nouveau dossier : un agent l’examinera.'),
};

/// What to say first about a correction asked: the examiner's explanation, or else the reason.
String correctionSummary(DecisionView decision) => decision.details ?? decisionReasonLabel(decision.reasonCode);

/// « Dernière décision », its reason in words, then the examiner's explanation (one line per item to fix).
class LastDecision extends StatelessWidget {
  const LastDecision(this.decision, {super.key});
  final DecisionView decision;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(tr('Dernière décision'), style: theme.textTheme.titleSmall),
      Text(tr('{decision} – motif : {reason}', {'decision': switch (decision.action) {
        'approve' => tr('Approuvé'),
        'refuse' => tr('Refusé'),
        _ => tr('Correction demandée'),
      }, 'reason': decisionReasonLabel(decision.reasonCode)})),
      if (decision.details != null) ...[
        const SizedBox(height: 4),
        Text(decision.details!, softWrap: true),
      ],
    ]);
  }
}

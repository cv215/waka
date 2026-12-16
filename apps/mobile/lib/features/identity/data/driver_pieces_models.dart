import '../../../core/presentation/language_choice.dart';
import 'driver_document_models.dart';
import 'login_models.dart';
import 'vehicle_photo_models.dart';

final _code = RegExp(r'^[A-Z][A-Z0-9_]{2,47}$');

/// K58 (founder, 16 December 2026): one document or photo of a driver already approved, as the server sees it. The
/// phone never decides what may be sent: [sendable] comes from the server, which checks it again.
class DriverPiece {
  const DriverPiece({required this.photo, required this.code, this.document, this.explanation, required this.state, this.reasonCode,
      this.validUntil, this.sentAt, required this.waiting, required this.sendable, required this.blocking, required this.needsRegistration});
  final bool photo;
  final String code;
  /// The server's own French texts, shown only for a document this version of the app does not know.
  final String? document, explanation;
  /// missing, received, to_correct, expired or accepted.
  final String state;
  final String? reasonCode;
  final DateTime? validUntil, sentAt;
  /// [waiting]: an examiner has it; [blocking]: new rides stay blocked until one is accepted.
  final bool waiting, sendable, blocking, needsRegistration;

  /// Its name, in the language of the app.
  /// « Avant » alone already means « before » elsewhere in the app: here it is the front of the car.
  String get name => photo ? (code == 'PH01' ? tr('Avant de la voiture') : vehiclePhotoLabels[code]!) : switch (code) {
    'IDENTITY' => tr('Pièce d’identité'),
    'DRIVING_LICENCE' => tr('Permis de conduire'),
    'REGISTRATION_CERTIFICATE' => tr('Carte grise'),
    'INSURANCE' => tr('Attestation d’assurance'),
    'TECHNICAL_INSPECTION' => tr('Visite technique'),
    'USE_AUTHORIZATION' => tr('Autorisation du propriétaire'),
    'TRANSPORT_LICENCE' => tr('Licence de transport'),
    'PUBLIC_TRANSPORT_CARD' => tr('Carte bleue du taxi'),
    _ => document ?? code,
  };

  /// What to photograph, in one line.
  String get hint => photo ? tr('Une photo nette, de jour, de la voiture de ton dossier.') : switch (code) {
    'IDENTITY' => tr('Ta carte nationale d’identité ou ton passeport, entier et lisible.'),
    'DRIVING_LICENCE' => tr('Ton permis en cours de validité, entier et lisible.'),
    'REGISTRATION_CERTIFICATE' => tr('La carte grise de la voiture de ton dossier.'),
    'INSURANCE' => tr('L’attestation en cours de validité de ta voiture.'),
    'TECHNICAL_INSPECTION' => tr('Le certificat en cours de validité.'),
    'USE_AUTHORIZATION' => tr('Le papier signé du propriétaire qui t’autorise à utiliser la voiture.'),
    'TRANSPORT_LICENCE' => tr('Celle de l’exploitant du taxi, première catégorie.'),
    'PUBLIC_TRANSPORT_CARD' => tr('La carte de transport public délivrée pour le taxi.'),
    _ => explanation ?? '',
  };
}

/// Every piece of the approved file: the documents of the driver's situation, then the six views of the car.
class DriverPieces {
  const DriverPieces(this.applicationId, this.pieces);
  final String applicationId;
  final List<DriverPiece> pieces;

  List<DriverPiece> get toSend => [for (final p in pieces) if (p.sendable || p.needsRegistration) p];
  List<DriverPiece> get examined => [for (final p in pieces) if (p.waiting && !p.sendable && !p.needsRegistration) p];
  List<DriverPiece> get accepted => [for (final p in pieces) if (p.state == 'accepted') p];
  bool get blocked => pieces.any((p) => p.blocking);

  static const _states = {'missing', 'received', 'to_correct', 'expired', 'accepted'};

  static DriverPieces parse(Object? value, String applicationId) {
    try {
      final m = exactObject(value, {'applicationId', 'category', 'pieces', 'serverTime'});
      final list = m['pieces'];
      if (m['applicationId'] != applicationId || (m['category'] != 'taxi' && m['category'] != 'private') ||
          list is! List || list.isEmpty || list.length > 30) {
        throw const FormatException();
      }
      utcDate(m['serverTime']);
      final seen = <String>{};
      return DriverPieces(applicationId, List.unmodifiable([for (final item in list) _piece(item, seen)]));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    } on LoginProblem {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    } on TypeError {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  static DriverPiece _piece(Object? item, Set<String> seen) {
    final m = exactObject(item, {'kind', 'code', 'document', 'explanation', 'state', 'reasonCode', 'validUntil', 'sentAt', 'waiting',
      'sendable', 'blocking', 'needsRegistration'});
    final photo = m['kind'] == 'photo', code = m['code'], state = m['state'], reason = m['reasonCode'];
    final waiting = m['waiting'] as bool, sendable = m['sendable'] as bool, blocking = m['blocking'] as bool;
    final needsRegistration = m['needsRegistration'] as bool;
    if ((!photo && m['kind'] != 'document') || code is! String || !_code.hasMatch('${code}X') || !seen.add(code) ||
        photo != vehiclePhotoViews.contains(code) || !_states.contains(state) ||
        (photo ? m['document'] != null || m['explanation'] != null || m['validUntil'] != null || blocking || needsRegistration
            : m['document'] is! String || m['explanation'] is! String) ||
        (reason != null && (reason is! String || !_code.hasMatch(reason) || state != 'to_correct')) ||
        // Never offer to replace an accepted piece, nor one an examiner is reading and that is still valid.
        (sendable && (state == 'accepted' || needsRegistration || (waiting && state != 'expired'))) ||
        waiting != (m['sentAt'] != null) || (waiting && state != 'received' && state != 'expired')) {
      throw const FormatException();
    }
    return DriverPiece(photo: photo, code: code, document: m['document'] as String?, explanation: m['explanation'] as String?,
        state: state as String, reasonCode: reason as String?, validUntil: parseDay(m['validUntil']),
        sentAt: waiting ? utcDate(m['sentAt']) : null, waiting: waiting, sendable: sendable, blocking: blocking,
        needsRegistration: needsRegistration);
  }
}

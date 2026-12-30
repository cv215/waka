import 'login_models.dart';
import '../../../core/presentation/language_choice.dart';

class PhotoProblem implements Exception {
  const PhotoProblem(this.failure, [this.code, this.retryAfter]);
  final PhotoFailure failure;
  /// The server's own code when it gave one (account deletion: what to finish first).
  final String? code;
  /// A 429 with a Retry-After header: how long the server asks to wait (null without the header).
  final Duration? retryAfter;
  @override
  String toString() => 'PhotoProblem(${failure.name})';
}

enum PhotoFailure {
  denied,
  /// City ride: a point is outside the launch area, or no road joins the two points (K31).
  outsideServiceArea,
  /// R15: the nearby client is more than 10 minutes of road away.
  tooFar,
  /// Road reports (10 December 2026): the driver is offline, or more than a kilometre from the place.
  tooFarFromReport,
  noRoute,
  /// City ride: the road is longer than a city ride allows (60 km of road, inside a city or between two towns, 21 December 2026).
  distanceOutOfRange,
  notFound,
  /// The server examined the file and refused it (format, size, dimensions).
  rejectedFile,
  keyReused,
  notEditable,
  tooLarge,
  unsupported,
  unavailable,
  uncertain,
  invalidResponse,
  invalid,
  /// The document does not apply to the declared category or use right.
  notApplicable,
  /// A vehicle document needs the registration to be filled in first.
  registrationRequired,
  /// The validity end date is already past.
  expired,
  /// Referral (K22): own code, unknown or inactive code, or another referrer already attached.
  selfReferral,
  codeNotRecognized,
  referrerAlreadySet,
  /// Voyages (K25): driver without effective access, section full, own voyage, too late, more seats than the car.
  driverNotAllowed,
  notEnoughSeats,
  ownVoyage,
  departed,
  tooManySeats,
  /// Boarding (K27): wrong code, reservation not paid, too many wrong codes on this voyage.
  wrongCode,
  notPaid,
  boardingLocked,
  /// R12: mutual referral, referral window closed, too many unknown codes, absent declared too early.
  mutualReferral,
  referralWindowClosed,
  tooManyAttempts,
  tooEarly,
  /// Money (K33): nothing to pay any more, not enough in the pocket, credit cap reached, not the account's number.
  notPayable,
  insufficientCredit,
  creditLimit,
  phoneNotAccount,
  /// Founder, 16 December 2026: the history of the money was touched; no withdrawal leaves until he has looked.
  withdrawalsPaused,
  /// The same day (« oui affiche le »): the payment provider has not activated the withdrawals of Ouimoon yet.
  withdrawalsSoon,
  /// Founder, 28 December 2026: under the smallest withdrawal he has set.
  withdrawalTooSmall,
  /// K108: a withdrawal costs more now than what the person has read; nothing left.
  withdrawalFeeChanged,
  /// Founder, 21 December 2026: he put this service on hold from the administration; nothing is wrong with the request.
  servicePaused,
  /// The subscription is switched off, or its first day has not come: nothing to buy.
  notOnSale,
  /// Founder, 22 December 2026: the road between two places cannot be read now (our engine silent): try again later.
  routeUnavailable,
  /// A place that is not, or no longer, in Ouimoon's list.
  unknownPlace,
}

const vehiclePhotoViews = ['PH01', 'PH02', 'PH03', 'PH04', 'PH05', 'PH06'];
Map<String, String> get vehiclePhotoLabels => {
  'PH01': tr('Avant'),
  'PH02': tr('Arrière avec plaque lisible'),
  'PH03': tr('Côté gauche'),
  'PH04': tr('Côté droit'),
  'PH05': tr('Habitacle avant'),
  'PH06': tr('Habitacle arrière'),
};
const maxPhotoBytes = 10 * 1024 * 1024;

/// JPEG or PNG recognized by their signature bytes; anything else is refused before sending.
String? photoContentType(List<int> bytes) {
  if (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return 'image/jpeg';
  const png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  if (bytes.length >= png.length && List.generate(png.length, (i) => bytes[i] == png[i]).every((same) => same)) {
    return 'image/png';
  }
  return null;
}

/// One required view: received (a file exists) or missing. Never an examination result.
class PhotoViewStatus {
  const PhotoViewStatus(this.view, this.received, this.fileId);
  final String view;
  final bool received;
  final String? fileId;

  static List<PhotoViewStatus> parseList(Object? value) {
    try {
      if (value is! List || value.length != vehiclePhotoViews.length) throw const FormatException();
      final result = <PhotoViewStatus>[];
      for (var i = 0; i < value.length; i++) {
        final m = exactObject(value[i], {'view', 'state', 'fileId', 'createdAt'});
        final received = m['state'] == 'received';
        if (m['view'] != vehiclePhotoViews[i] ||
            (m['state'] != 'received' && m['state'] != 'missing') ||
            (received != isLoginUuid(m['fileId'])) ||
            (!received && (m['fileId'] != null || m['createdAt'] != null))) {
          throw const FormatException();
        }
        if (received) utcDate(m['createdAt']);
        result.add(PhotoViewStatus(m['view'] as String, received, m['fileId'] as String?));
      }
      return List.unmodifiable(result);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    } on LoginProblem {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    } on TypeError {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

class PhotoUpload {
  const PhotoUpload(this.fileId, this.view, this.replay);
  final String fileId, view;
  final bool replay;

  factory PhotoUpload.parse(Object? value, String applicationId, String view) {
    try {
      final m = exactObject(value, {
        'fileId', 'applicationId', 'view', 'state', 'width', 'height', 'byteSize', 'createdAt', 'idempotentReplay',
      });
      if (!isLoginUuid(m['fileId']) ||
          m['applicationId'] != applicationId ||
          m['view'] != view ||
          (m['state'] != 'received' && m['state'] != 'replaced') ||
          m['width'] is! int || m['height'] is! int || m['byteSize'] is! int ||
          (m['width'] as int) < 320 || (m['height'] as int) < 240 ||
          (m['byteSize'] as int) < 1 ||
          m['idempotentReplay'] is! bool) {
        throw const FormatException();
      }
      utcDate(m['createdAt']);
      return PhotoUpload(m['fileId'] as String, view, m['idempotentReplay'] as bool);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    } on LoginProblem {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    } on TypeError {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

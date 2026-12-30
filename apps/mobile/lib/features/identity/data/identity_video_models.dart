import 'login_models.dart';
import 'vehicle_photo_models.dart';

/// Identity video (founder, 6 December 2026): the person films themself holding their national identity card. Required
/// in a driver's file, optional for a client. The server checks the file again and keeps it encrypted; it is erased
/// 30 days after the examiner's decision.
const identityVideoConsentVersion = 'identity-video-v1';
const maxIdentityVideoBytes = 10 * 1024 * 1024;
const minIdentityVideoSeconds = 4;
const maxIdentityVideoSeconds = 20;

/// The code the driver's file uses for the missing video (see the server's PersistentDriverApplicationService).
const identityVideoItem = 'IDENTITY_VIDEO';

/// MP4 (Android, browsers), QuickTime (iPhone) or WebM (some browsers), recognized by their first bytes; anything else
/// is never sent.
String? videoContentType(List<int> bytes) {
  if (bytes.length >= 12 && bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 && bytes[7] == 0x70) {
    final brand = String.fromCharCodes(bytes.sublist(8, 12));
    return brand == 'qt  ' ? 'video/quicktime' : 'video/mp4';
  }
  if (bytes.length >= 4 && bytes[0] == 0x1A && bytes[1] == 0x45 && bytes[2] == 0xDF && bytes[3] == 0xA3) return 'video/webm';
  return null;
}

/// The person's own verification: none, received (waiting for an examiner), accepted or refused (with its reason).
class IdentityVideoStatus {
  const IdentityVideoStatus({required this.state, this.videoId, this.reasonCode, this.reason, this.sentAt, this.decidedAt,
      required this.sendingsLeft, this.replay = false});
  final String state;
  final String? videoId, reasonCode, reason;
  final DateTime? sentAt, decidedAt;
  final int sendingsLeft;
  final bool replay;

  static const none = IdentityVideoStatus(state: 'none', sendingsLeft: 5);
  bool get accepted => state == 'accepted';
  bool get waiting => state == 'received';
  bool get refused => state == 'refused';
  /// What a driver's file counts as provided: a video waiting for an examiner or accepted.
  bool get provided => accepted || waiting;

  factory IdentityVideoStatus.parse(Object? value) {
    try {
      final m = exactObject(value, {'state', 'videoId', 'reasonCode', 'reason', 'sentAt', 'decidedAt', 'sendingsLeft', 'idempotentReplay'});
      final state = m['state'];
      final left = m['sendingsLeft'];
      if (!const ['none', 'received', 'accepted', 'refused'].contains(state) || left is! int || left < 0 || left > 5 ||
          m['idempotentReplay'] is! bool) {
        throw const FormatException();
      }
      final none = state == 'none';
      if (none != (m['videoId'] == null) || (!none && !isLoginUuid(m['videoId']))) throw const FormatException();
      final refused = state == 'refused';
      final reasonCode = m['reasonCode'], reason = m['reason'];
      if (refused != (reasonCode != null) || refused != (reason != null)) throw const FormatException();
      if (refused && (reasonCode is! String || !RegExp(r'^[A-Z_]{3,48}$').hasMatch(reasonCode) ||
          reason is! String || reason.isEmpty || reason.length > 300)) {
        throw const FormatException();
      }
      final decided = state == 'accepted' || refused;
      if (decided != (m['decidedAt'] != null) || none != (m['sentAt'] == null)) throw const FormatException();
      return IdentityVideoStatus(
        state: state as String,
        videoId: m['videoId'] as String?,
        reasonCode: reasonCode as String?,
        reason: reason as String?,
        sentAt: none ? null : utcDate(m['sentAt']),
        decidedAt: decided ? utcDate(m['decidedAt']) : null,
        sendingsLeft: left,
        replay: m['idempotentReplay'] as bool,
      );
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    } on LoginProblem {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    } on TypeError {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

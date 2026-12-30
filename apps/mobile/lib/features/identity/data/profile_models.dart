import 'dart:convert';

import 'login_models.dart';

class ProfileProblem implements Exception {
  const ProfileProblem(this.failure);
  final ProfileFailure failure;
  @override
  String toString() => 'ProfileProblem(${failure.name})';
}

enum ProfileFailure {
  denied,
  versionConflict,
  keyReused,
  replayExpired,
  unavailable,
  uncertain,
  invalidResponse,
  storage,
  invalid,
  /// The server refused the request itself (400, 413, 415): it was not applied.
  rejected,
}

/// Same local rules on input and on restore, so an accepted name can never make the
/// protected record unreadable. The server stays the authority (NFC, Unicode categories).
bool isAcceptableProfileName(String name) =>
    name.isNotEmpty &&
    name.trim() == name &&
    name.runes.length <= 80 &&
    utf8.encode(name).length <= 320 &&
    !name.runes.any(_unsafeNameCodePoint);

bool _unsafeNameCodePoint(int r) =>
    r < 32 ||
    (r >= 127 && r <= 159) ||
    r == 0x00ad ||
    r == 0x061c ||
    r == 0x180e ||
    (r >= 0x200b && r <= 0x200f) ||
    (r >= 0x2028 && r <= 0x202e) ||
    (r >= 0x2060 && r <= 0x206f) ||
    r == 0xfeff ||
    (r >= 0xfff9 && r <= 0xfffb) ||
    (r >= 0x1bca0 && r <= 0x1bca3) ||
    (r >= 0x1d173 && r <= 0x1d17a) ||
    (r >= 0xe0000 && r <= 0xe0fff);

class ProfileSnapshot {
  const ProfileSnapshot({
    required this.accountId,
    required this.version,
    required this.displayName,
    required this.updatedAt,
    required this.serverTime,
    required this.replay,
  });
  final String accountId;
  final int version;
  final String? displayName;
  final DateTime? updatedAt;
  final DateTime serverTime;
  final bool replay;

  factory ProfileSnapshot.parse(
    Object? value,
    LoginSession session, {
    int? expectedVersion,
  }) {
    try {
      final m = exactObject(value, {
        'accountId',
        'version',
        'displayName',
        'updatedAt',
        'serverTime',
        'idempotentReplay',
      });
      if (m['accountId'] != session.accountId ||
          m['version'] is! int ||
          (m['version'] as int) < 1 ||
          (m['version'] as int) > 9007199254740991 ||
          (m['displayName'] != null && m['displayName'] is! String) ||
          (m['updatedAt'] != null && m['updatedAt'] is! String) ||
          m['idempotentReplay'] is! bool) {
        throw const FormatException();
      }
      final name = m['displayName'] as String?;
      if (name != null && !isAcceptableProfileName(name)) {
        throw const FormatException();
      }
      final updatedAt = m['updatedAt'] == null ? null : utcDate(m['updatedAt']);
      final serverTime = utcDate(m['serverTime']);
      if (updatedAt != null && updatedAt.isAfter(serverTime)) {
        throw const FormatException();
      }
      final version = m['version'] as int;
      final replay = m['idempotentReplay'] as bool;
      if ((version == 1 && (name != null || updatedAt != null || replay)) ||
          (version >= 2 && updatedAt == null) ||
          (expectedVersion == null && replay) ||
          (expectedVersion != null && version != expectedVersion + 1)) {
        throw const FormatException();
      }
      return ProfileSnapshot(
        accountId: session.accountId,
        version: version,
        displayName: name,
        updatedAt: updatedAt,
        serverTime: serverTime,
        replay: replay,
      );
    } on LoginProblem {
      throw const ProfileProblem(ProfileFailure.invalidResponse);
    } on FormatException {
      throw const ProfileProblem(ProfileFailure.invalidResponse);
    } on TypeError {
      throw const ProfileProblem(ProfileFailure.invalidResponse);
    }
  }

  @override
  String toString() => 'ProfileSnapshot[REDACTED]';
}

class ProfileCommand {
  const ProfileCommand({
    required this.key,
    required this.expectedVersion,
    required this.displayName,
    required this.accountId,
  });
  final String key, accountId;
  final int expectedVersion;
  final String? displayName;
  Map<String, Object?> toJson() => {
    'key': key,
    'expectedVersion': expectedVersion,
    'displayName': displayName,
    'accountId': accountId,
  };
  factory ProfileCommand.parse(Object? value) {
    try {
      final m = exactObject(value, {
        'key',
        'expectedVersion',
        'displayName',
        'accountId',
      });
      if (!isLoginUuid(m['key']) ||
          !isLoginUuid(m['accountId']) ||
          m['expectedVersion'] is! int ||
          (m['expectedVersion'] as int) < 1 ||
          (m['expectedVersion'] as int) > 9007199254740991 ||
          (m['displayName'] != null && m['displayName'] is! String)) {
        throw const FormatException();
      }
      final name = m['displayName'] as String?;
      if (name != null && !isAcceptableProfileName(name)) {
        throw const FormatException();
      }
      return ProfileCommand(
        key: m['key'] as String,
        expectedVersion: m['expectedVersion'] as int,
        displayName: name,
        accountId: m['accountId'] as String,
      );
    } on ProfileProblem {
      rethrow;
    } on FormatException {
      throw const ProfileProblem(ProfileFailure.storage);
    } on LoginProblem {
      throw const ProfileProblem(ProfileFailure.storage);
    } on TypeError {
      throw const ProfileProblem(ProfileFailure.storage);
    }
  }

  @override
  String toString() => 'ProfileCommand[REDACTED]';
}

/// Founder, 12 December 2026: what a driver calls the client by. [nickname]: the one the client chose, or null;
/// [shown]: what a driver of his paid ride sees (the nickname, else the first word of his name), or null.
class NicknameView {
  const NicknameView({required this.nickname, required this.shown});
  final String? nickname;
  final String? shown;

  /// Exactly {nickname, shown}, each null or a short text; anything else is refused.
  static NicknameView parse(Object? body) {
    if (body is! Map || body.length != 2 || !body.containsKey('nickname') || !body.containsKey('shown')) {
      throw const FormatException('nickname');
    }
    String? text(Object? value, int max) {
      if (value == null) return null;
      if (value is! String || value.isEmpty || value.runes.length > max) throw const FormatException('nickname');
      return value;
    }
    return NicknameView(nickname: text(body['nickname'], nicknameMaxLength), shown: text(body['shown'], 80));
  }
}

/// The quick part of the server's rule (ProfileNickname), founder, 12 December 2026: free choice, 1 to 30 characters,
/// emojis welcome; no phone number, e-mail address or link. Swear words are refused by the server only.
const nicknameMaxLength = 30;
String? normalizeNickname(String input) {
  final text = input.replaceAll(RegExp(r'[\p{Z}\s]+', unicode: true), ' ').trim();
  if (text.isEmpty || text.runes.length > nicknameMaxLength) return null;
  // Invisible characters that reorder or hide text, or that show nothing; the joiner of emoji sequences (U+200D) stays.
  if (RegExp(r'[\p{Cc}\p{Co}\p{Cn}\u115F\u1160\u17B4\u17B5\u2800\u3164\uFFA0]|(?!\u200D)\p{Cf}', unicode: true).hasMatch(text)) return null;
  if (!RegExp(r'[^\s\p{M}\u200D]', unicode: true).hasMatch(text) || RegExp(r'\p{M}{4}', unicode: true).hasMatch(text)) return null;
  // The joiner only glues emojis: it never hides an address.
  final bare = text.replaceAll('\u200D', '');
  // No phone number (six digits or more, of any kind), e-mail address or link: decision of 9 December 2026, kept on 12 December.
  if (RegExp(r'\p{N}', unicode: true).allMatches(bare).length > 5 || RegExp(r'[@\uFF20]').hasMatch(bare)) return null;
  if (RegExp(r'(https?|www\s*\.|://|[\p{L}\p{N}]\.\p{L}{2,}|[\p{L}\p{N}]\s*\.\s*(com|net|org|cm|fr|info|biz|me|io|app|co|ly|link|site|online|xyz|gg|tv|dev|shop|ru|ai|tk)\b)',
      unicode: true, caseSensitive: false).hasMatch(bare)) {
    return null;
  }
  return text;
}

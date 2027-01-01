/// Strict readings of the administration responses. Anything unexpected is refused, never guessed.
library;

import 'dart:math' show min;

import 'review_reasons.dart' show documentNames;

final uuidPattern = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
final tokenPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');
final reasonPattern = RegExp(r'^[A-Z][A-Z0-9_]{2,47}$');
const photoViews = ['PH01', 'PH02', 'PH03', 'PH04', 'PH05', 'PH06'];
const photoLabels = {
  'PH01': 'Avant',
  'PH02': 'Arrière avec plaque lisible',
  'PH03': 'Côté gauche',
  'PH04': 'Côté droit',
  'PH05': 'Habitacle avant',
  'PH06': 'Habitacle arrière',
};

class ResponseShapeError implements Exception {
  const ResponseShapeError();
  @override
  String toString() => 'ResponseShapeError';
}

Map<String, dynamic> exact(Object? value, Set<String> fields) {
  if (value is! Map<String, dynamic> || value.length != fields.length || !value.keys.every(fields.contains)) {
    throw const ResponseShapeError();
  }
  return value;
}

String uuid(Object? value) {
  if (value is! String || !uuidPattern.hasMatch(value)) throw const ResponseShapeError();
  return value;
}

DateTime instant(Object? value) {
  if (value is! String || !value.endsWith('Z')) throw const ResponseShapeError();
  final parsed = DateTime.tryParse(value);
  if (parsed == null) throw const ResponseShapeError();
  return parsed.toUtc();
}

DateTime? day(Object? value) {
  if (value == null) return null;
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) throw const ResponseShapeError();
  return DateTime.parse('${value}T00:00:00Z');
}

/// The client session: necessary, never sufficient, for administration.
class ClientSession {
  const ClientSession(this.sessionId, this.accountId, this.token);
  final String sessionId, accountId, token;
  factory ClientSession.parse(Object? value) {
    final m = exact(value, {'sessionId', 'accountId', 'tokenType', 'token', 'absoluteExpiresAt', 'idleExpiresAt'});
    if (m['tokenType'] != 'Bearer' || m['token'] is! String || !tokenPattern.hasMatch(m['token'] as String)) {
      throw const ResponseShapeError();
    }
    instant(m['absoluteExpiresAt']);
    instant(m['idleExpiresAt']);
    return ClientSession(uuid(m['sessionId']), uuid(m['accountId']), m['token'] as String);
  }
  @override
  String toString() => 'ClientSession[REDACTED]';
}

class Enrollment {
  const Enrollment(this.secret, this.uri);
  final String secret, uri;
  factory Enrollment.parse(Object? value) {
    final m = exact(value, {'secret', 'otpauthUri'});
    if (m['secret'] is! String || !RegExp(r'^[A-Z2-7]{16,64}$').hasMatch(m['secret'] as String) ||
        m['otpauthUri'] is! String || !(m['otpauthUri'] as String).startsWith('otpauth://totp/')) {
      throw const ResponseShapeError();
    }
    return Enrollment(m['secret'] as String, m['otpauthUri'] as String);
  }
  @override
  String toString() => 'Enrollment[REDACTED]';
}

/// Every function the server can put in a session. K42 (4 December 2026) adds TEAM, STATISTICS and MEDIA: the
/// founder holds them all, so a session listing one this page does not know would be refused at sign-in. K43 adds
/// PROMOTIONS (launch offers). The founder's decision of 6 December 2026 adds EMAIL_BUDGET (« Budget d'e-mails »), which
/// only the super administrator holds and gives. The founder's decision of 7 December 2026 adds CONNECTION_ZONES
/// (« Connexions par ville »), given the same way. The founder's decision of 13 December 2026 adds STATISTICS_RESET
/// (« Remise à zéro des statistiques »), given the same way, and SUPPORT_MAIL (« Boîte assistance »), given by him or by the
/// chief of the customer service to the members of his service. The founder's decision of 16 December 2026 adds
/// PROMOTION_APPROVAL (« Accord des offres »), held by him, the deputy and the chief of finances. K119 (founder, 1 January 2027)
/// adds PROSPECTION (« Mes inscrits »), which comes with the post of prospector only.
const adminFunctions = {'ADMISSION', 'ASSISTANCE', 'FINANCE', 'AUDIT', 'HABILITATIONS', 'PRIVACY', 'TEAM', 'STATISTICS', 'MEDIA',
    'PROMOTIONS', 'EMAIL_BUDGET', 'CONNECTION_ZONES', 'STATISTICS_RESET', 'SUPPORT_MAIL', 'PROMOTION_APPROVAL',
    'CONTROLS', 'LIVE_RIDES', 'SETTINGS', 'MAPS', 'FOUNDER_NOTES', 'DIRECTION', 'PROSPECTION'};

/// K42 posts, as the server names them, with the words shown to the team.
const staffPosts = {
  'SUPPLEANT': 'Administrateur suppléant',
  'EXAMINATEUR': 'Examinateur',
  'SERVICE_CLIENT': 'Service client',
  'FINANCES': 'Finances',
  'RH': 'Ressources humaines',
  'MARKETING': 'Marketing',
  'PUBLICITAIRE': 'Publicité',
  'DESIGNER': 'Design',
  'GRAPHISTE': 'Graphisme',
  'AUDITEUR': 'Audit',
  'PROSPECTEUR': 'Prospecteur',
};
const staffLevels = {'CHEF', 'MEMBRE'};
final emailPattern = RegExp(r'^[^\s@]{1,64}@[^\s@]{1,190}\.[^\s@]{2,63}$');

String? _optionalEmail(Object? value) {
  if (value == null) return null;
  if (value is! String || value.length > 254 || !emailPattern.hasMatch(value)) throw const ResponseShapeError();
  return value;
}

/// One access of a member (K119). [fromPost]: it came with the post and leaves with it. On a break: one that comes back.
class TeamAccess {
  const TeamAccess(this.grantId, this.function, this.fromPost);
  final String grantId, function;
  final bool fromPost;
  factory TeamAccess.parse(Object? value) {
    final m = exact(value, {'grantId', 'function', 'fromPost'});
    if (!adminFunctions.contains(m['function']) || m['fromPost'] is! bool) throw const ResponseShapeError();
    return TeamAccess(uuid(m['grantId']), m['function'] as String, m['fromPost'] as bool);
  }
}

/// One person of the team. [post] is SUPER_ADMIN for the super administrator, who has no level and is never manageable, and
/// NONE for somebody who only holds accesses given one by one.
class TeamMember {
  const TeamMember(this.accountId, this.email, this.post, this.level, this.since, this.secondFactorActive,
      this.lastAdminSessionAt, this.you, this.manageable, this.emailBudgetGrantId,
      {this.name, this.pausedAt, this.resumable = false, this.accesses});
  /// Somebody who has nothing yet, to give a first access without a post.
  const TeamMember.stranger(String accountId)
      : this(accountId, null, noPost, null, null, false, null, false, false, null, accesses: const []);
  static const noPost = 'NONE';
  final String accountId, post;
  final String? email, level, name;
  /// K119: the accesses held, or those that come back after the break; null when the reader may not change them.
  final List<TeamAccess>? accesses;
  /// On a break since then: no access and no session until resumed. [resumable]: by this reader.
  final DateTime? pausedAt;
  final bool resumable;
  /// Review 5, L7: the member's active direct « Budget d'e-mails » grant, a UUID like a grant's id in GET /grants; null
  /// when there is none. The Team switch reads it here, so it no longer depends on the 200 newest grants.
  final String? emailBudgetGrantId;
  final DateTime? since, lastAdminSessionAt;
  final bool secondFactorActive, you, manageable;
  bool get superAdmin => post == 'SUPER_ADMIN';
  bool get withoutPost => post == noPost;
  bool get prospector => post == 'PROSPECTEUR';
  bool get paused => pausedAt != null;
  /// Who it is, in the clearest words known here.
  String get who => name ?? email ?? 'Compte ${accountId.substring(0, 8)}…';
  factory TeamMember.parse(Object? value) {
    final m = exact(value, {'accountId', 'email', 'post', 'level', 'since', 'secondFactorActive', 'lastAdminSessionAt', 'you',
      'manageable', 'emailBudgetGrantId', 'name', 'pausedAt', 'resumable', 'accesses'});
    final post = m['post'], level = m['level'], name = m['name'], accesses = m['accesses'];
    final superAdmin = post == 'SUPER_ADMIN', bare = superAdmin || post == noPost;
    if (!(bare || staffPosts.containsKey(post)) || (bare ? level != null : !staffLevels.contains(level)) ||
        (name != null && (name is! String || name.trim().isEmpty || name.length > 200)) || m['resumable'] is! bool ||
        (bare && m['pausedAt'] != null) || (m['resumable'] == true && m['pausedAt'] == null) ||
        (accesses != null && (superAdmin || accesses is! List || accesses.length > 100)) ||
        m['secondFactorActive'] is! bool || m['you'] is! bool || m['manageable'] is! bool ||
        (superAdmin && m['manageable'] == true)) {
      throw const ResponseShapeError();
    }
    return TeamMember(uuid(m['accountId']), _optionalEmail(m['email']), post as String, level as String?,
        optionalInstant(m['since']), m['secondFactorActive'] as bool, optionalInstant(m['lastAdminSessionAt']), m['you'] as bool,
        m['manageable'] as bool, m['emailBudgetGrantId'] == null ? null : uuid(m['emailBudgetGrantId']),
        name: name as String?, pausedAt: optionalInstant(m['pausedAt']), resumable: m['resumable'] as bool,
        accesses: accesses == null ? null : List.unmodifiable((accesses as List).map(TeamAccess.parse)));
  }
}

class TeamInvitation {
  const TeamInvitation(this.invitationId, this.email, this.post, this.level, this.createdAt, this.expiresAt, this.state,
      this.cancellable);
  final String invitationId, post, level, state;
  final String? email;
  final DateTime createdAt, expiresAt;
  final bool cancellable;
  factory TeamInvitation.parse(Object? value) {
    final m = exact(value, {'invitationId', 'email', 'post', 'level', 'createdAt', 'expiresAt', 'state', 'cancellable'});
    if (!staffPosts.containsKey(m['post']) || !staffLevels.contains(m['level']) || m['cancellable'] is! bool ||
        !{'pending', 'accepted', 'cancelled', 'expired'}.contains(m['state'])) {
      throw const ResponseShapeError();
    }
    return TeamInvitation(uuid(m['invitationId']), _optionalEmail(m['email']), m['post'] as String, m['level'] as String,
        instant(m['createdAt']), instant(m['expiresAt']), m['state'] as String, m['cancellable'] as bool);
  }
}

/// A post and level the viewer may give; the server decides the list.
class AssignablePost {
  const AssignablePost(this.post, this.level);
  final String post, level;
  /// The deputy and the prospector have a single level.
  bool get alone => post == 'SUPPLEANT' || post == 'PROSPECTEUR';
  String get label => alone ? staffPosts[post]! : '${staffPosts[post]} · ${level == 'CHEF' ? 'responsable' : 'membre'}';
  @override
  bool operator ==(Object other) => other is AssignablePost && other.post == post && other.level == level;
  @override
  int get hashCode => Object.hash(post, level);
}

List<String> _functionsOf(Object? value) {
  if (value is! List || value.length > adminFunctions.length || value.toSet().length != value.length
      || value.any((f) => !adminFunctions.contains(f) || f == 'HABILITATIONS')) {
    throw const ResponseShapeError();
  }
  return List<String>.unmodifiable(value);
}

/// What a post opens today (K119). [start]: what it opened before the founder changed it; [people]: how many have it.
class PostView {
  const PostView(this.post, this.functions, this.start, this.people);
  final AssignablePost post;
  final List<String> functions, start;
  final int people;
  bool get changed => functions.length != start.length || !start.every(functions.contains);
  factory PostView.parse(Object? value) {
    final m = exact(value, {'post', 'level', 'label', 'functions', 'start', 'people'});
    if (!staffPosts.containsKey(m['post']) || !staffLevels.contains(m['level']) || m['label'] is! String || m['people'] is! int || (m['people'] as int) < 0) {
      throw const ResponseShapeError();
    }
    return PostView(AssignablePost(m['post'] as String, m['level'] as String), _functionsOf(m['functions']), _functionsOf(m['start']), m['people'] as int);
  }
}

/// One access that a new setting of a post [opens] or closes, and for how many [people] at once.
class PostEffect {
  const PostEffect(this.function, this.opens, this.people);
  final String function;
  final bool opens;
  final int people;
  factory PostEffect.parse(Object? value) {
    final m = exact(value, {'function', 'opened', 'people'});
    if (!adminFunctions.contains(m['function']) || m['opened'] is! bool || m['people'] is! int || (m['people'] as int) < 0) throw const ResponseShapeError();
    return PostEffect(m['function'] as String, m['opened'] as bool, m['people'] as int);
  }
}

/// The answer to a setting; [saved] is false when it was only asked what it would do.
class PostSetting {
  const PostSetting(this.post, this.effects, this.saved);
  final PostView post;
  final List<PostEffect> effects;
  final bool saved;
  factory PostSetting.parse(Object? value) {
    final m = exact(value, {'post', 'effects', 'saved'});
    final effects = m['effects'];
    if (effects is! List || effects.length > adminFunctions.length || m['saved'] is! bool) throw const ResponseShapeError();
    return PostSetting(PostView.parse(m['post']), List.unmodifiable(effects.map(PostEffect.parse)), m['saved'] as bool);
  }
}

class TeamView {
  const TeamView(this.members, this.invitations, this.assignable, {this.giveable = const [], this.posts});
  /// The accesses this reader gives and takes back one by one; none for whoever does not.
  final List<String> giveable;
  /// What each post opens, for the founder only.
  final List<PostView>? posts;
  final List<TeamMember> members;
  final List<TeamInvitation> invitations;
  final List<AssignablePost> assignable;
  factory TeamView.parse(Object? value) {
    final m = exact(value, {'members', 'invitations', 'assignable', 'giveable', 'posts'});
    final members = m['members'], invitations = m['invitations'], assignable = m['assignable'], posts = m['posts'];
    if (members is! List || members.length > 500 || invitations is! List || invitations.length > 200 ||
        assignable is! List || assignable.length > 40 || (posts != null && (posts is! List || posts.length > 40))) {
      throw const ResponseShapeError();
    }
    return TeamView(
      List.unmodifiable(members.map(TeamMember.parse)),
      List.unmodifiable(invitations.map(TeamInvitation.parse)),
      List.unmodifiable(assignable.map((item) {
        final a = exact(item, {'post', 'level', 'label'});
        if (!staffPosts.containsKey(a['post']) || !staffLevels.contains(a['level']) || a['label'] is! String) {
          throw const ResponseShapeError();
        }
        return AssignablePost(a['post'] as String, a['level'] as String);
      })),
      giveable: _functionsOf(m['giveable']),
      posts: posts == null ? null : List.unmodifiable((posts as List).map(PostView.parse)),
    );
  }
}

/// A browser the agent trusted (« Mes appareils »). The label is written by the server from the browser's name.
class TrustedDevice {
  const TrustedDevice(this.deviceId, this.label, this.createdAt, this.lastUsedAt, this.expiresAt, this.current);
  final String deviceId, label;
  final DateTime createdAt, lastUsedAt, expiresAt;
  /// This very browser.
  final bool current;
  factory TrustedDevice.parse(Object? value) {
    final m = exact(value, {'deviceId', 'label', 'createdAt', 'lastUsedAt', 'expiresAt', 'current'});
    final label = m['label'];
    if (label is! String || label.isEmpty || label.length > 40 || m['current'] is! bool) throw const ResponseShapeError();
    return TrustedDevice(uuid(m['deviceId']), label, instant(m['createdAt']), instant(m['lastUsedAt']), instant(m['expiresAt']),
        m['current'] as bool);
  }
  static List<TrustedDevice> parseList(Object? value) {
    if (value is! List || value.length > 8) throw const ResponseShapeError();
    return List.unmodifiable(value.map(TrustedDevice.parse));
  }
}

class AdminSession {
  const AdminSession(this.token, this.functions);
  final String token;
  final List<String> functions;
  factory AdminSession.parse(Object? value) {
    final m = exact(value, {'adminSessionToken', 'adminSessionId', 'functions', 'idleExpiresAt', 'absoluteExpiresAt', 'serverTime'});
    final functions = m['functions'];
    if (m['adminSessionToken'] is! String || !tokenPattern.hasMatch(m['adminSessionToken'] as String) ||
        functions is! List || functions.isEmpty || !functions.every(adminFunctions.contains)) {
      throw const ResponseShapeError();
    }
    uuid(m['adminSessionId']);
    instant(m['idleExpiresAt']);
    instant(m['absoluteExpiresAt']);
    instant(m['serverTime']);
    return AdminSession(m['adminSessionToken'] as String, List.unmodifiable(functions.cast<String>()));
  }
  @override
  String toString() => 'AdminSession[REDACTED]';
}

class WorkItem {
  const WorkItem(this.applicationId, this.category, this.version, this.submittedAt);
  final String applicationId, category;
  final int version;
  final DateTime submittedAt;
  /// A page of the queue (founder, 13 December 2026: more than a million files): its files and the cursor of the next.
  static (List<WorkItem>, String?) parsePage(Object? value) {
    final m = exact(value, {'items', 'next'});
    return (parseList(m['items']), pageCursor(m['next']));
  }

  static List<WorkItem> parseList(Object? value) {
    if (value is! List || value.length > 50) throw const ResponseShapeError();
    return List.unmodifiable(value.map((item) {
      final m = exact(item, {'applicationId', 'requestedCategory', 'version', 'submittedAt'});
      if (!{'taxi', 'private'}.contains(m['requestedCategory']) || m['version'] is! int) throw const ResponseShapeError();
      return WorkItem(uuid(m['applicationId']), m['requestedCategory'] as String, m['version'] as int, instant(m['submittedAt']));
    }));
  }
}

/// The agent's own driver file, read as any candidate reads his (never through the administration). Only its state and
/// category are kept: the vehicle's fields are not for this page.
class OwnApplication {
  const OwnApplication(this.applicationId, this.category, this.state);
  final String applicationId, category, state;
  /// Sent, and waiting for a decision: the server hides it from its owner's queue, the founder excepted.
  bool get waiting => state == 'submitted';
  static OwnApplication parse(Object? value) {
    final m = exact(value, {'applicationId', 'accountId', 'requestedCategory', 'state', 'version', 'vehicleFields',
      'missingVehicleFields', 'createdAt', 'updatedAt', 'serverTime', 'idempotentReplay'});
    if (!{'taxi', 'private'}.contains(m['requestedCategory']) || m['state'] is! String) throw const ResponseShapeError();
    return OwnApplication(uuid(m['applicationId']), m['requestedCategory'] as String, m['state'] as String);
  }
}

class Requirement {
  const Requirement(this.code, this.document, this.established, this.documentId, this.reviewState, this.validUntil,
      this.expired, {this.requiredForSubmission = false});
  final String code, document;
  final bool established, expired, requiredForSubmission;
  final String? documentId, reviewState;
  final DateTime? validUntil;
  /// Catalogue v2: a vehicle document may be waived at approval; identity and licence (required to send) never.
  bool get waivable => established && !requiredForSubmission;
}

class Detail {
  const Detail({
    required this.applicationId,
    required this.category,
    required this.state,
    required this.version,
    required this.vehicle,
    required this.missingVehicleFields,
    required this.photos,
    required this.requirements,
    required this.decisionCount,
    this.declarations = const {},
    this.identityVideo,
    this.approvalLevel = 'examiner',
    this.own = false,
  });
  final String applicationId, category, state;
  /// How far this reader may approve an incomplete file (founder, 16 December 2026), as the server computed it:
  /// 'founder' (anything), 'chief' (anything but identity and licence; since K97, also an ordinary
  /// examiner in front of a file holding what is asked before its sending) or 'examiner' (a reason for each missing piece).
  final String approvalLevel;
  /// The reader's own file: only the founder ever gets it.
  final bool own;
  bool get freeApproval => approvalLevel != 'examiner';
  final int version;
  final Map<String, Object?> vehicle;
  final List<String> missingVehicleFields;
  /// view -> file id of the current photo.
  final Map<String, String> photos;
  final List<Requirement> requirements;
  final int decisionCount;
  /// What the candidate said about each missing piece when sending: 'absent' (he does not have it) or 'unable'.
  final Map<String, String> declarations;
  /// The candidate's video with their identity card (founder, 6 December 2026), null when none was sent.
  final FileIdentityVideo? identityVideo;

  bool get hasRequirementToConfirm => requirements.any((r) => !r.established);

  factory Detail.parse(Object? value) {
    // 'declarations' arrived on 4 December 2026; an older server answer without it is still read.
    final m = exact(value, {'application', 'submittedAt', 'photos', 'requirements', 'decisions',
        if (value is Map && value.containsKey('declarations')) 'declarations',
        // 'identityVideo' arrived on 6 December 2026 (null when none was sent); an older answer without it is still read.
        if (value is Map && value.containsKey('identityVideo')) 'identityVideo',
        // Both arrived on 16 December 2026; an older answer without them gives the ordinary examiner's page.
        if (value is Map && value.containsKey('approvalLevel')) 'approvalLevel',
        if (value is Map && value.containsKey('own')) 'own'});
    final level = m['approvalLevel'] ?? 'examiner', own = m['own'] ?? false;
    if (!{'founder', 'chief', 'examiner'}.contains(level) || own is! bool) throw const ResponseShapeError();
    final a = exact(m['application'], {
      'applicationId', 'accountId', 'requestedCategory', 'state', 'version', 'vehicleFields', 'missingVehicleFields',
      'createdAt', 'updatedAt', 'serverTime', 'idempotentReplay',
    });
    final vehicle = exact(a['vehicleFields'], {
      'brand', 'model', 'year', 'color', 'registration', 'authorizedTotalCapacity', 'offeredPassengerSeats', 'usageRight',
    });
    if (!{'taxi', 'private'}.contains(a['requestedCategory']) || a['version'] is! int || a['state'] is! String ||
        a['missingVehicleFields'] is! List || m['photos'] is! List || m['requirements'] is! List || m['decisions'] is! List) {
      throw const ResponseShapeError();
    }
    final photos = <String, String>{};
    for (final photo in m['photos'] as List) {
      final p = exact(photo, {'view', 'fileId'});
      if (!photoViews.contains(p['view']) || photos.containsKey(p['view'])) throw const ResponseShapeError();
      photos[p['view'] as String] = uuid(p['fileId']);
    }
    final declarations = <String, String>{};
    final declared = m['declarations'] ?? const [];
    if (declared is! List) throw const ResponseShapeError();
    for (final item in declared) {
      final d = exact(item, {'item', 'answer'});
      if (d['item'] is! String || !RegExp(r'^[A-Za-z][A-Za-z0-9_]{1,39}$').hasMatch(d['item'] as String) ||
          !{'absent', 'unable'}.contains(d['answer']) || declarations.containsKey(d['item'])) {
        throw const ResponseShapeError();
      }
      declarations[d['item'] as String] = d['answer'] as String;
    }
    final requirements = (m['requirements'] as List).map((item) {
      final r = exact(item, {
        'code', 'document', 'explanation', 'status', 'requiredForSubmission', 'documentId', 'reviewState', 'validUntil',
        'expired', 'satisfied',
      });
      if (r['code'] is! String || !reasonPattern.hasMatch(r['code'] as String) || r['document'] is! String ||
          !{'established', 'to_confirm'}.contains(r['status']) || r['expired'] is! bool || r['requiredForSubmission'] is! bool ||
          (r['requiredForSubmission'] == true && r['status'] != 'established') ||
          (r['reviewState'] != null && !{'received', 'accepted', 'to_correct'}.contains(r['reviewState']))) {
        throw const ResponseShapeError();
      }
      return Requirement(r['code'] as String, r['document'] as String, r['status'] == 'established',
          r['documentId'] == null ? null : uuid(r['documentId']), r['reviewState'] as String?, day(r['validUntil']),
          r['expired'] as bool, requiredForSubmission: r['requiredForSubmission'] as bool);
    }).toList();
    return Detail(
      applicationId: uuid(a['applicationId']),
      category: a['requestedCategory'] as String,
      state: a['state'] as String,
      version: a['version'] as int,
      vehicle: Map.unmodifiable(vehicle),
      missingVehicleFields: List.unmodifiable((a['missingVehicleFields'] as List).cast<String>()),
      photos: Map.unmodifiable(photos),
      requirements: List.unmodifiable(requirements),
      decisionCount: (m['decisions'] as List).length,
      declarations: Map.unmodifiable(declarations),
      identityVideo: m['identityVideo'] == null ? null : FileIdentityVideo.parse(m['identityVideo']),
      approvalLevel: level as String,
      own: own,
    );
  }
}

/// One element the agent judged: a photo view or a document.
/// Founder, 16 December 2026: identity and licence are accepted only with the end date read on them.
const endDateCodes = {'IDENTITY', 'DRIVING_LICENCE'};

/// What the examiner typed: a day, « none », or nothing complete yet. The server checks it again.
class EndDateEntry {
  String text = '';
  bool none = false;

  DateTime? get day {
    final m = RegExp(r'^([0-9]{2})/([0-9]{2})/([0-9]{4})$').firstMatch(text);
    if (m == null) return null;
    final d = int.parse(m[1]!), month = int.parse(m[2]!), year = int.parse(m[3]!), day = DateTime.utc(year, month, d);
    return day.year == year && day.month == month && day.day == d ? day : null;
  }

  /// Null while it is being typed, and when it is right.
  String? get problem {
    if (none || text.length < 10) return null;
    // The day in Cameroon (UTC+1 all year), like the server.
    final read = day, now = DateTime.now().toUtc().add(const Duration(hours: 1)), today = DateTime.utc(now.year, now.month, now.day);
    if (read == null) return 'Cette date n’existe pas.';
    if (read.isBefore(today)) return 'Cette date est passée : demande une correction, motif « Expirée ».';
    return read.isAfter(DateTime.utc(now.year + 50, now.month, now.day)) ? 'Vérifie l’année.' : null;
  }

  /// As the server reads it, or null when it is not complete and right.
  String? get wire => none ? 'none' : day == null || problem != null ? null : day!.toIso8601String().substring(0, 10);
}

class Review {
  Review({required this.label, required this.id, required this.isPhoto, this.view, this.asksEndDate = false});
  final String label, id;
  final bool isPhoto;
  final String? view;
  String? result;
  String reason = '';
  /// The examiner typed this reason themself (« Autre code… ») instead of choosing it in the list.
  bool customReason = false;
  final bool asksEndDate;
  final EndDateEntry endDate = EndDateEntry();

  bool get endDateMissing => asksEndDate && result == 'acceptable' && endDate.wire == null;
  /// The date just read replaces the driver's: the piece is no longer expired.
  bool get readValid => asksEndDate && result == 'acceptable' && endDate.wire != null;
  bool get valid => (result == 'acceptable' && !endDateMissing) || (result == 'to_correct' && reasonPattern.hasMatch(reason));
  Map<String, Object?> toJson() => isPhoto
      ? {'view': view, 'fileId': id, 'result': result, 'reasonCode': result == 'to_correct' ? reason : null}
      : {'documentId': id, 'result': result, 'reasonCode': result == 'to_correct' ? reason : null,
          if (asksEndDate && result == 'acceptable') 'endDate': endDate.wire};
}

DateTime? optionalInstant(Object? value) => value == null ? null : instant(value);

/// The cursor a page gives for the next one, exactly as the server writes it, or null at the end.
String? pageCursor(Object? value) {
  if (value == null) return null;
  if (value is! String || !RegExp(r'^[0-9]{1,17}_[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$').hasMatch(value)) {
    throw const ResponseShapeError();
  }
  return value;
}

String? optionalReason(Object? value) {
  if (value == null) return null;
  if (value is! String || !reasonPattern.hasMatch(value)) throw const ResponseShapeError();
  return value;
}

/// One grant, active or revoked; who granted it is an account reference or FOUNDER_BOOTSTRAP.
class GrantView {
  const GrantView(this.grantId, this.accountId, this.function, this.grantedAt, this.grantedBy, this.reasonCode,
      this.revokedAt, this.revokedBy, this.revokeReason);
  final String grantId, accountId, function, grantedBy, reasonCode;
  final DateTime grantedAt;
  final DateTime? revokedAt;
  final String? revokedBy, revokeReason;
  bool get active => revokedAt == null;
  factory GrantView.parse(Object? value) {
    final m = exact(value, {'grantId', 'accountId', 'function', 'grantedAt', 'grantedBy', 'reasonCode', 'revokedAt',
      'revokedBy', 'revokeReason', 'idempotentReplay'});
    final by = m['grantedBy'];
    if (!adminFunctions.contains(m['function']) || m['idempotentReplay'] is! bool ||
        !(by == 'FOUNDER_BOOTSTRAP' || by is String && uuidPattern.hasMatch(by))) {
      throw const ResponseShapeError();
    }
    final revokedAt = optionalInstant(m['revokedAt']);
    final revokedBy = m['revokedBy'] == null ? null : uuid(m['revokedBy']);
    final revokeReason = optionalReason(m['revokeReason']);
    if ((revokedAt == null) != (revokedBy == null) || (revokedAt == null) != (revokeReason == null)) {
      throw const ResponseShapeError();
    }
    return GrantView(uuid(m['grantId']), uuid(m['accountId']), m['function'] as String, instant(m['grantedAt']),
        by as String, optionalReason(m['reasonCode'])!, revokedAt, revokedBy, revokeReason);
  }
  /// Every open access is there, however many (K105): 200 lines in all, more only when the open ones are more.
  static List<GrantView> parseList(Object? value) {
    if (value is! List || value.length > 2000) throw const ResponseShapeError();
    return List.unmodifiable(value.map(GrantView.parse));
  }
}

/// A41 entry: opaque references and codes only, never content or secrets.
class AuditEntry {
  const AuditEntry(this.id, this.occurredAt, this.eventType, this.actorRef, this.actorScope, this.objectType,
      this.objectRef, this.reasonCode, this.outcome);
  final int id;
  final DateTime occurredAt;
  final String eventType, actorScope, objectType, reasonCode, outcome;
  final String? actorRef, objectRef;
  factory AuditEntry.parse(Object? value) {
    final m = exact(value, {'id', 'occurredAt', 'eventType', 'actorRef', 'actorScope', 'objectType', 'objectRef',
      'reasonCode', 'outcome'});
    final code = RegExp(r'^[A-Za-z0-9_.:-]{1,128}$');
    bool text(Object? v) => v is String && code.hasMatch(v);
    bool optional(Object? v) => v == null || text(v);
    if (m['id'] is! int || (m['id'] as int) < 1 || !text(m['eventType']) || !text(m['actorScope']) ||
        !text(m['objectType']) || !text(m['reasonCode']) || !text(m['outcome']) ||
        !optional(m['actorRef']) || !optional(m['objectRef'])) {
      throw const ResponseShapeError();
    }
    return AuditEntry(m['id'] as int, instant(m['occurredAt']), m['eventType'] as String, m['actorRef'] as String?,
        m['actorScope'] as String, m['objectType'] as String, m['objectRef'] as String?, m['reasonCode'] as String,
        m['outcome'] as String);
  }
  static List<AuditEntry> parseList(Object? value) {
    if (value is! List || value.length > 100) throw const ResponseShapeError();
    return List.unmodifiable(value.map(AuditEntry.parse));
  }
}

/// R12: a request about personal data, as the PRIVACY agent sees it (the text is shown and its reading audited).
class PrivacyItem {
  const PrivacyItem(this.requestId, this.kind, this.state, this.receivedAt, this.details, this.outcome, this.outcomeReason);
  final String requestId, kind, state;
  final DateTime receivedAt;
  final String? details, outcome, outcomeReason;
  bool get open => state == 'received';
  factory PrivacyItem.parse(Object? value) {
    final m = exact(value, {'requestId', 'kind', 'state', 'receivedAt', 'details', 'outcome', 'outcomeReason'});
    final details = m['details'];
    if (!{'access', 'deletion'}.contains(m['kind']) || !{'received', 'closed'}.contains(m['state']) ||
        (details != null && (details is! String || details.length > 2000)) ||
        !(m['outcome'] == null || {'completed', 'refused'}.contains(m['outcome'])) ||
        ((m['state'] == 'closed') != (m['outcome'] != null))) {
      throw const ResponseShapeError();
    }
    return PrivacyItem(uuid(m['requestId']), m['kind'] as String, m['state'] as String, instant(m['receivedAt']),
        details as String?, m['outcome'] as String?, optionalReason(m['outcomeReason']));
  }
  static List<PrivacyItem> parseList(Object? value) {
    if (value is! List || value.length > 100) throw const ResponseShapeError();
    return List.unmodifiable(value.map(PrivacyItem.parse));
  }
}

/// K46: a code is on its way to the address typed (or a note, when no account uses it: the agent cannot tell which).
class EmailDeletionStarted {
  const EmailDeletionStarted(this.requestId, this.expiresAt);
  final String requestId;
  final DateTime expiresAt;
  factory EmailDeletionStarted.parse(Object? value) {
    final m = exact(value, {'requestId', 'expiresAt'});
    return EmailDeletionStarted(uuid(m['requestId']), instant(m['expiresAt']));
  }
}

/// What comes before closing an account, as in the app (K46).
const deletionBlockers = {'STAFF', 'RIDE_IN_PROGRESS', 'VOYAGE_AHEAD', 'PAYMENT_IN_PROGRESS', 'MONEY_TO_WITHDRAW', 'MONEY_LEFT',
  'RENOUNCE_REQUIRED', 'SUSPENDED'};

/// K46: CLOSED (closed now) and ALREADY_CLOSING carry the deletion date; WAITING says what comes first, with the balance
/// left only when it is about money the person can withdraw or give up.
class EmailDeletionOutcome {
  const EmailDeletionOutcome(this.state, this.blocker, this.leftXaf, this.dueAt);
  final String state;
  final String? blocker;
  final int? leftXaf;
  final DateTime? dueAt;
  factory EmailDeletionOutcome.parse(Object? value) {
    final m = exact(value, {'state', 'blocker', 'leftXaf', 'dueAt'});
    final state = m['state'], blocker = m['blocker'], left = m['leftXaf'], due = m['dueAt'];
    final waiting = state == 'WAITING';
    final money = {'RENOUNCE_REQUIRED', 'MONEY_TO_WITHDRAW'}.contains(blocker);
    if (!{'CLOSED', 'ALREADY_CLOSING', 'WAITING'}.contains(state) || waiting != (blocker != null) ||
        (blocker != null && !deletionBlockers.contains(blocker)) || waiting == (due != null) ||
        (left == null ? money : (left is! int || left < 0 || !money))) {
      throw const ResponseShapeError();
    }
    return EmailDeletionOutcome(state as String, blocker as String?, left as int?, due == null ? null : instant(due));
  }
}

/// A voyage whose boarding is locked after too many wrong codes.
class LockedVoyage {
  const LockedVoyage(this.voyageId, this.departureAt, this.failures);
  final String voyageId;
  final DateTime departureAt;
  final int failures;
  factory LockedVoyage.parse(Object? value) {
    final m = exact(value, {'voyageId', 'departureAt', 'failures'});
    if (m['failures'] is! int || (m['failures'] as int) < 0) throw const ResponseShapeError();
    return LockedVoyage(uuid(m['voyageId']), instant(m['departureAt']), m['failures'] as int);
  }
  static List<LockedVoyage> parseList(Object? value) {
    if (value is! List || value.length > 100) throw const ResponseShapeError();
    return List.unmodifiable(value.map(LockedVoyage.parse));
  }
}
/// Founder, 15 December 2026 (« L'assistance décide »): a paid seat nobody settled a day after its planned arrival.
/// [startedAt] is null when the driver never started the voyage; [reported]: its passenger reported a problem.
/// Never an identity.
class UnsettledSeat {
  const UnsettledSeat(this.reservationId, this.voyageId, this.fromPlace, this.toPlace, this.arrivalAt, this.seats, this.totalXaf,
      this.startedAt, this.reported, {this.boardedAt});
  /// When the passenger gave his code (22 December 2026): part of the money is already with the driver. Null when he never did.
  final DateTime? boardedAt;
  final String reservationId, voyageId, fromPlace, toPlace;
  final DateTime arrivalAt;
  final int seats, totalXaf;
  final DateTime? startedAt;
  final bool reported;
  /// Started before the planned arrival: only the report holds the money.
  bool get startedInTime => startedAt?.isBefore(arrivalAt) ?? false;
  /// Audit of 21 December 2026: started in time and nothing reported, the server keeps the seat for one reason only: the
  /// driver wanted to declare its passenger absent without proof that his car was there.
  bool get absenceClaimed => startedInTime && !reported && boardedAt == null;
  factory UnsettledSeat.parse(Object? value) {
    final m = exact(value, {'reservationId', 'voyageId', 'fromPlace', 'toPlace', 'arrivalAt', 'seats', 'totalXaf', 'startedAt', 'reported',
      if (value is Map && value.containsKey('boardedAt')) 'boardedAt'});
    final from = m['fromPlace'], to = m['toPlace'], seats = m['seats'], total = m['totalXaf'], started = m['startedAt'], reported = m['reported'];
    if (from is! String || to is! String || seats is! int || seats < 1 || total is! int || total < 1 || reported is! bool) {
      throw const ResponseShapeError();
    }
    return UnsettledSeat(uuid(m['reservationId']), uuid(m['voyageId']), from, to, instant(m['arrivalAt']), seats, total,
        started == null ? null : instant(started), reported, boardedAt: m['boardedAt'] == null ? null : instant(m['boardedAt']));
  }
  static List<UnsettledSeat> parseList(Object? value) {
    if (value is! List || value.length > 100) throw const ResponseShapeError();
    return List.unmodifiable(value.map(UnsettledSeat.parse));
  }
}
/// « Écran de lecture » (founder, 9 December 2026): one message of the city ride a report is about, by role only.
class ReviewMessage {
  const ReviewMessage(this.messageId, this.by, this.kind, this.text, this.at);
  final String messageId;
  /// 'client' or 'driver'.
  final String by;
  /// 'text' or 'photo'.
  final String kind;
  final String? text;
  final DateTime at;
  static const maxText = 300, maxListed = 200;
  factory ReviewMessage.parse(Object? value) {
    final m = exact(value, {'messageId', 'by', 'kind', 'text', 'at'});
    final kind = m['kind'], text = m['text'];
    if (!{'client', 'driver'}.contains(m['by'])) throw const ResponseShapeError();
    if (!(kind == 'text' && text is String && text.length <= maxText) && !(kind == 'photo' && text == null)) {
      throw const ResponseShapeError();
    }
    return ReviewMessage(uuid(m['messageId']), m['by'] as String, kind as String, text as String?, instant(m['at']));
  }
  static List<ReviewMessage> parseList(Object? value) {
    if (value is! List || value.length > maxListed) throw const ResponseShapeError();
    return List.unmodifiable(value.map(ReviewMessage.parse));
  }
}

/// A voice call of the reported ride: who called, when, how it ended, how long the two talked. Never what was said.
class ReviewCall {
  const ReviewCall(this.at, this.by, this.outcome, this.seconds);
  final DateTime at;
  /// 'client' or 'driver'.
  final String by;
  final String outcome;
  final int seconds;
  factory ReviewCall.parse(Object? value) {
    final m = exact(value, {'at', 'by', 'outcome', 'seconds'});
    final outcome = m['outcome'], seconds = m['seconds'];
    if (!{'client', 'driver'}.contains(m['by']) || outcome is! String || outcome.isEmpty || outcome.length > 12 ||
        seconds is! int || seconds < 0 || seconds > 3600) {
      throw const ResponseShapeError();
    }
    return ReviewCall(instant(m['at']), m['by'] as String, outcome, seconds);
  }
  static List<ReviewCall> parseList(Object? value) {
    if (value is! List || value.length > 100) throw const ResponseShapeError();
    return List.unmodifiable(value.map(ReviewCall.parse));
  }
  String get said => switch (outcome) {
    _ when seconds > 0 => 'Appel vocal, ${seconds ~/ 60} min ${(seconds % 60).toString().padLeft(2, '0')} s',
    'missed' => 'Appel sans réponse',
    'unheard' => 'Appel sans réponse : un danger était signalé, le téléphone appelé n’a plus sonné',
    'declined' => 'Appel refusé',
    'cancelled' => 'Appel annulé avant la réponse',
    'hung_up' => 'Appel raccroché avant la conversation',
    _ => 'Appel vocal coupé, durée inconnue',
  };
}

const incidentDecisionLabels = {
  'no_action': 'Sans suite',
  'refund_review': 'Remboursement à étudier (finance)',
  'driver_warning': 'Avertissement au chauffeur',
  'account_review': 'Revue du compte',
};

/// What the agent reads instead of the server's codes. E1 (5 December 2026) adds the lost item and the delay.
const incidentCategoryLabels = {
  'no_show_dispute': 'Absence contestée',
  'safety': 'Sécurité',
  'behaviour': 'Comportement',
  'payment': 'Paiement',
  'vehicle': 'Véhicule',
  'lost_item': 'Objet oublié',
  'delay': 'Retard',
  'cash_request': 'Espèces demandées',
  'other': 'Autre',
};
/// The title of an incident in a work list: short enough for a small phone.
const incidentTitles = {
  'no_show_dispute': 'Absence contestée',
  'safety': 'Incident de sécurité',
  'behaviour': 'Comportement signalé',
  'payment': 'Problème de paiement',
  'vehicle': 'Problème de véhicule',
  'lost_item': 'Objet oublié',
  'delay': 'Retard signalé',
  'cash_request': 'Espèces demandées',
  'other': 'Autre incident',
};
/// Ready reasons for each kind of report (simulated ride, 11 December 2026): one touch fills the code, so the service client
/// does not invent one in capitals. The agent may still type another.
const incidentReasonSuggestions = {
  'lost_item': {'CHAUFFEUR_PREVENU': 'Chauffeur prévenu', 'OBJET_RENDU': 'Objet rendu', 'OBJET_NON_RETROUVE': 'Objet non retrouvé'},
  'payment': {'PRIX_CONFIRME': 'Prix confirmé', 'PAIEMENT_EN_DOUBLE': 'Payé deux fois', 'TRAJET_ECOURTE': 'Trajet écourté'},
  'cash_request': {'ESPECES_DEMANDEES': 'Espèces demandées', 'AUCUNE_PREUVE': 'Aucune preuve'},
  'delay': {'RETARD_CONFIRME': 'Retard confirmé', 'RETARD_EXCUSABLE': 'Retard excusable'},
  'behaviour': {'COMPORTEMENT_CONFIRME': 'Comportement confirmé', 'AUCUN_MANQUEMENT': 'Aucun manquement'},
  'safety': {'SECURITE_CONFIRMEE': 'Danger confirmé', 'AUCUN_MANQUEMENT': 'Aucun manquement'},
  'vehicle': {'VEHICULE_NON_CONFORME': 'Véhicule non conforme', 'PANNE_VEHICULE': 'Panne'},
  'no_show_dispute': {'ABSENCE_CONFIRMEE': 'Absence confirmée', 'ABSENCE_ANNULEE': 'Absence annulée'},
  'other': {'AUCUN_MANQUEMENT': 'Aucun manquement', 'REPONDU': 'Réponse donnée'},
};
const incidentStateLabels = {'open': 'À décider', 'decided': 'Décidé', 'contested': 'Contesté'};

/// Review 8, M-1 (founder, 6 December 2026, « 20e décision définitive »): ASSISTANCE's decisions in one incident, the last
/// one final.
const maxIncidentDecisions = 20;

/// E1 (5 December 2026): what an incident or a refund is about, a city ride or a voyage.
const reservationKindLabels = {'ride': 'Course en ville', 'voyage': 'Voyage'};

/// E5 (founder, 5 December 2026, « Du chauffeur s'il est en tort »): who pays a refund the service client grants.
const refundFaultLabels = {'driver': 'Le chauffeur', 'none': 'Personne (panne, erreur de Ouimoon)'};

/// An incident as ASSISTANCE sees it (K30): roles and texts, never the parties' identities.
class AdminIncident {
  const AdminIncident(this.incidentId, this.category, this.state, this.version, this.messages, this.createdAt,
      {this.reservationKind = 'voyage', this.paidXaf, this.alreadyRefundedXaf, this.decisionDueAt, this.decisionFinal = false, this.unseenByOther = false});
  final String incidentId, category, state;
  /// Founder, 31 December 2026: the other person reported a danger on that trip, so they neither read this report nor hear
  /// of it. The server writes it only when true.
  final bool unseenByOther;
  /// Review 8, M-1 (founder, 6 December 2026): closed by a final decision, the agent's or the twentieth; no contest,
  /// reply or decision follows. The server writes it only when true, on a decided incident.
  final bool decisionFinal;
  /// ASSISTANCE's decisions so far; the [maxIncidentDecisions]th is final whatever the agent chooses.
  int get decisions => messages.where((m) => m.$1 == 'assistance' && m.$2 == 'decision').length;
  final int version;
  final DateTime createdAt;
  /// (authorRole, kind, decision, text)
  final List<(String, String, String?, String?)> messages;
  /// 'ride' or 'voyage'; an answer without it is about a voyage, as before E1.
  final String reservationKind;
  /// Founder, 1 January 2027: opened by Ouimoon because the client did not answer « Es-tu bien arrivé ? », their phone
  /// elsewhere. They reported nothing. The words are the first of PersistentIncidentService.notArrivedLocked.
  bool get bySilence => messages.isNotEmpty && (messages.first.$4?.startsWith('Le client n’a pas répondu à la question « Es-tu bien arrivé ? ».') ?? false);
  /// What the client paid for the reservation and what was already given back; null when the server does not say.
  final int? paidXaf, alreadyRefundedXaf;
  /// Founder, 6 December 2026: a payment dispute is decided within 24 hours of its report. Null for the other kinds, and
  /// for an older server that does not say.
  final DateTime? decisionDueAt;
  /// Still waiting for a decision, and its deadline has passed.
  bool overdue(DateTime now) => state != 'decided' && decisionDueAt != null && !now.isBefore(decisionDueAt!);
  /// The most a new refund may be (REFUND_TOO_HIGH above it); null when unknown. Since the second review (6 December
  /// 2026) [paidXaf] counts only what the client's payment put in the reservation's hold: 0 when nothing was paid
  /// through Ouimoon, and then no refund is possible.
  int? get refundableXaf => paidXaf == null ? null : paidXaf! - alreadyRefundedXaf!;
  /// Second review (6 December 2026): only a payment dispute leads to a refund (REFUND_NOT_ALLOWED otherwise).
  bool get refundAllowed => category == 'payment';
  /// The last decision asked for a refund and FINANCE has not written since: that request may still wait, and a new
  /// decision replaces it (the server rejects it with SUPERSEDED).
  bool get refundMayWait {
    for (final m in messages.reversed) {
      if (m.$1 == 'finance') return false;
      if (m.$1 == 'assistance' && m.$2 == 'decision') return m.$3 == 'refund_review';
    }
    return false;
  }

  factory AdminIncident.parse(Object? value) {
    // E1 and E5 (5 December 2026): the kind of reservation, and the client's payment with what was already refunded,
    // which bound a refund. An older server's answer without them is still read.
    bool has(String key) => value is Map && value.containsKey(key);
    final m = exact(value, {'incidentId', 'reservationId', 'category', 'state', 'version', 'viewerRole', 'createdAt', 'messages',
      'idempotentReplay', if (has('reservationKind')) 'reservationKind', if (has('paidXaf')) 'paidXaf',
      if (has('alreadyRefundedXaf')) 'alreadyRefundedXaf', if (has('decisionDueAt')) 'decisionDueAt',
      if (has('decisionFinal')) 'decisionFinal', if (has('unseenByOther')) 'unseenByOther'});
    if (has('unseenByOther') && m['unseenByOther'] != true) throw const ResponseShapeError();
    // Review 8, M-1: only ever true, and only on a decided incident.
    if (has('decisionFinal') && (m['decisionFinal'] != true || m['state'] != 'decided')) throw const ResponseShapeError();
    final messages = m['messages'], kind = has('reservationKind') ? m['reservationKind'] : 'voyage';
    final paid = m['paidXaf'], refunded = m['alreadyRefundedXaf'];
    final amounts = paid == null && refunded == null ||
        paid is int && refunded is int && refunded >= 0 && refunded <= paid;
    if (!incidentCategoryLabels.containsKey(m['category']) ||
        !{'open', 'decided', 'contested'}.contains(m['state']) || m['version'] is! int || m['viewerRole'] != 'assistance' ||
        messages is! List || messages.isEmpty || !reservationKindLabels.containsKey(kind) ||
        has('paidXaf') != has('alreadyRefundedXaf') || !amounts) {
      throw const ResponseShapeError();
    }
    uuid(m['reservationId']);
    final createdAt = instant(m['createdAt']);
    // Contract of 6 December 2026: a deadline after the report for a payment dispute, none for any other kind.
    final due = optionalInstant(m['decisionDueAt']);
    if (m['category'] == 'payment' ? has('decisionDueAt') && (due == null || !due.isAfter(createdAt)) : due != null) {
      throw const ResponseShapeError();
    }
    return AdminIncident(uuid(m['incidentId']), m['category'] as String, m['state'] as String, m['version'] as int,
        List.unmodifiable(messages.map((item) {
          final x = exact(item, {'kind', 'authorRole', 'decision', 'reasonCode', 'text', 'at'});
          // 'finance': the message both parties read when a refund is credited or refused (E5).
          if (!{'client', 'driver', 'assistance', 'finance'}.contains(x['authorRole']) || x['kind'] is! String ||
              (x['text'] != null && x['text'] is! String) || (x['decision'] != null && !incidentDecisionLabels.containsKey(x['decision']))) {
            throw const ResponseShapeError();
          }
          return (x['authorRole'] as String, x['kind'] as String, x['decision'] as String?, x['text'] as String?);
        })), createdAt,
        reservationKind: kind as String, paidXaf: paid as int?, alreadyRefundedXaf: refunded as int?, decisionDueAt: due,
        decisionFinal: has('decisionFinal'), unseenByOther: has('unseenByOther'));
  }
  static List<AdminIncident> parseList(Object? value) {
    if (value is! List || value.length > 100) throw const ResponseShapeError();
    return List.unmodifiable(value.map(AdminIncident.parse));
  }
}

/// The three lists of refunds, as FINANCE filters them.
const refundStateLabels = {'pending': 'À étudier', 'approved': 'Accordés', 'rejected': 'Refusés'};

/// Reason codes the server writes itself on a refund. SUPERSEDED: a new decision on the same incident replaced the request
/// while it waited; it is rejected without any finance agent, and nothing was paid. An agent never types one: the server
/// answers 422 INVALID_REQUEST to a decision or a refusal that carries it.
const refundReasonLabels = {'SUPERSEDED': 'Remplacée par une autre demande sur la même réservation'};
String refundReasonLabel(String code) => refundReasonLabels[code] ?? code;
/// A code only the server writes: no reason field of an incident decision or a refund refusal accepts it.
bool reservedReason(String code) => refundReasonLabels.containsKey(code);
const reservedReasonMessage = 'Ce code est réservé à Ouimoon. Choisis-en un autre.';

/// E5 (founder, 5 December 2026): a refund the service client decided, waiting for FINANCE to credit or refuse it.
/// Amounts, codes and references only: never a name or a phone number. [decidedAt] and [decidedReasonCode] are the
/// service client's decision; [version] is sent back as expectedVersion (1 at least, as the server requires).
/// [settledReasonCode]: why a rejected request was refused (a finance code, or SUPERSEDED); read when the server gives it.
class RefundItem {
  const RefundItem(this.refundId, this.incidentId, this.reservationKind, this.reservationId, this.amountXaf, this.fault, this.state,
      this.decidedAt, this.decidedReasonCode, this.paidXaf, this.alreadyRefundedXaf, this.driverShareXaf, this.version,
      {this.settledReasonCode, this.decisionDueAt});
  final String refundId, incidentId, reservationKind, reservationId, fault, state, decidedReasonCode;
  final int amountXaf, paidXaf, alreadyRefundedXaf, driverShareXaf, version;
  final DateTime decidedAt;
  final String? settledReasonCode;
  /// The payment dispute's 24-hour deadline (6 December 2026), when the server gives it with the refund.
  final DateTime? decisionDueAt;
  /// Still waiting, and the dispute's deadline has passed.
  bool overdue(DateTime now) => state == 'pending' && decisionDueAt != null && !now.isBefore(decisionDueAt!);
  /// Replaced by a new decision on its incident: nothing can be credited or refused any more.
  bool get superseded => settledReasonCode == 'SUPERSEDED';

  /// What may still go back to the client. A pending request above it (another refund was credited since, or, since the
  /// second review of 6 December 2026, [paidXaf] counts only what really entered the reservation's hold and may be 0)
  /// can only be refused: the server checks the bound again when crediting.
  int get leftXaf => paidXaf - alreadyRefundedXaf;
  bool get creditable => state == 'pending' && amountXaf <= leftXaf;
  /// Who pays, as the ledger does: the driver's earnings up to his share when he is at fault, Ouimoon for the rest.
  int get fromDriverXaf => fault == 'driver' ? min(amountXaf, driverShareXaf) : 0;
  int get fromOuimoonXaf => amountXaf - fromDriverXaf;

  factory RefundItem.parse(Object? value) {
    final settled = value is Map && value.containsKey('settledReasonCode');
    final due = value is Map && value.containsKey('decisionDueAt');
    final m = exact(value, {'refundId', 'incidentId', 'reservationKind', 'reservationId', 'amountXaf', 'fault', 'state', 'decidedAt',
      'decidedReasonCode', 'paidXaf', 'alreadyRefundedXaf', 'driverShareXaf', 'version', if (settled) 'settledReasonCode',
      if (due) 'decisionDueAt'});
    final amount = m['amountXaf'], paid = m['paidXaf'], refunded = m['alreadyRefundedXaf'], share = m['driverShareXaf'];
    final version = m['version'], reason = optionalReason(m['settledReasonCode']);
    if (!reservationKindLabels.containsKey(m['reservationKind']) || !refundFaultLabels.containsKey(m['fault']) ||
        !refundStateLabels.containsKey(m['state']) || amount is! int || paid is! int || refunded is! int || share is! int ||
        // No « amount > paid » here: a request decided before the bound of 6 December 2026 may now be above what the
        // server counts as paid (0 for a reservation never paid through Ouimoon). It is read, shown as not creditable,
        // and refused, instead of hiding the whole list.
        version is! int || version < 1 || amount < 1 || paid < 0 || refunded < 0 || refunded > paid || share < 0 ||
        // Only a refused request has a reason for its refusal.
        (reason != null && m['state'] != 'rejected')) {
      throw const ResponseShapeError();
    }
    return RefundItem(uuid(m['refundId']), uuid(m['incidentId']), m['reservationKind'] as String, uuid(m['reservationId']), amount,
        m['fault'] as String, m['state'] as String, instant(m['decidedAt']), optionalReason(m['decidedReasonCode']) ??
        (throw const ResponseShapeError()), paid, refunded, share, version, settledReasonCode: reason,
        decisionDueAt: optionalInstant(m['decisionDueAt']));
  }

  /// [state]: the list asked; an item of another list is refused.
  static List<RefundItem> parseList(Object? value, {required String state}) {
    if (value is! List || value.length > 200) throw const ResponseShapeError();
    final items = List<RefundItem>.unmodifiable(value.map(RefundItem.parse));
    if (items.any((r) => r.state != state)) throw const ResponseShapeError();
    return items;
  }
}

/// The server's answer to a credit or a refusal (201, or 200 when the same key is sent again): what the ledger really
/// moved, from the driver's earnings and from Ouimoon's revenue (both 0 for a refusal).
class RefundOutcome {
  const RefundOutcome(this.refundId, this.state, this.amountXaf, this.driverTakenXaf, this.revenueTakenXaf, this.version,
      this.idempotentReplay);
  final String refundId, state;
  final int amountXaf, driverTakenXaf, revenueTakenXaf, version;
  final bool idempotentReplay;

  factory RefundOutcome.parse(Object? value) {
    final m = exact(value, {'refundId', 'state', 'amountXaf', 'driverTakenXaf', 'revenueTakenXaf', 'version', 'idempotentReplay'});
    final amount = m['amountXaf'], driver = m['driverTakenXaf'], revenue = m['revenueTakenXaf'], version = m['version'];
    final state = m['state'], replay = m['idempotentReplay'];
    if (!{'approved', 'rejected'}.contains(state) || amount is! int || driver is! int || revenue is! int || version is! int ||
        replay is! bool || amount < 1 || driver < 0 || revenue < 0 || version < 1 ||
        // A credit is paid in full by the two; a refusal moves nothing.
        (state == 'approved' ? driver + revenue != amount : driver + revenue != 0)) {
      throw const ResponseShapeError();
    }
    return RefundOutcome(uuid(m['refundId']), state as String, amount, driver, revenue, version, replay);
  }
}
/// FINANCE (K34): ledger totals and the money WAKA should find at the provider. No identity is shown.
class FinanceOverview {
  const FinanceOverview(this.creditXaf, this.earningsXaf, this.heldXaf, this.payoutsInFlightXaf, this.revenueXaf,
      this.expectedAtProviderXaf, this.openCases, {this.promotionsXaf = 0});
  final int creditXaf, earningsXaf, heldXaf, payoutsInFlightXaf, revenueXaf, expectedAtProviderXaf, openCases;
  /// K43: what the launch offers' account holds, minus what Ouimoon paid for discounts (never positive).
  final int promotionsXaf;
  factory FinanceOverview.parse(Object? value) {
    final m = exact(value, {'creditXaf', 'earningsXaf', 'heldXaf', 'payoutsInFlightXaf', 'revenueXaf', 'promotionsXaf',
      'expectedAtProviderXaf', 'openCases', 'at'});
    instant(m['at']);
    int n(String k) => m[k] is int ? m[k] as int : throw const ResponseShapeError();
    final o = FinanceOverview(n('creditXaf'), n('earningsXaf'), n('heldXaf'), n('payoutsInFlightXaf'), n('revenueXaf'),
        n('expectedAtProviderXaf'), n('openCases'), promotionsXaf: n('promotionsXaf'));
    // Every franc at the provider belongs to someone: a mismatch means the answer cannot be trusted.
    if (o.expectedAtProviderXaf != o.creditXaf + o.earningsXaf + o.heldXaf + o.payoutsInFlightXaf + o.revenueXaf + o.promotionsXaf ||
        o.openCases < 0 || o.promotionsXaf > 0) {
      throw const ResponseShapeError();
    }
    return o;
  }
}

/// R14: Ouimoon's balance at the payment provider, as its API reports it, against the balance the gauge started from.
/// Every number is checked against the others: an answer that does not add up is never shown.
class ProviderBalance {
  const ProviderBalance(this.provider, this.supported, this.fresh, this.availableXaf, this.pendingXaf, this.frozenXaf, this.frozen,
      this.referenceXaf, this.referenceAt, this.readAt, this.percent, this.low);
  final String provider;
  final bool supported, fresh, frozen, low;
  final int? availableXaf, pendingXaf, frozenXaf, percent;
  final int referenceXaf;
  final DateTime? referenceAt, readAt;
  static const lowPercent = 20;
  factory ProviderBalance.parse(Object? value) {
    final m = exact(value, {'provider', 'supported', 'fresh', 'availableXaf', 'pendingXaf', 'frozenXaf', 'frozen', 'referenceXaf',
      'referenceAt', 'readAt', 'percent', 'low'});
    final provider = m['provider'], supported = m['supported'], fresh = m['fresh'], frozen = m['frozen'], low = m['low'];
    final reference = m['referenceXaf'];
    if (provider is! String || !RegExp(r'^[a-z][a-z0-9_-]{0,31}$').hasMatch(provider) || supported is! bool || fresh is! bool
        || frozen is! bool || low is! bool || reference is! int || reference < 0) {
      throw const ResponseShapeError();
    }
    int? amount(String k) {
      final v = m[k];
      if (v == null) return null;
      if (v is! int || v < 0) throw const ResponseShapeError();
      return v;
    }
    final available = amount('availableXaf'), pending = amount('pendingXaf'), frozenXaf = amount('frozenXaf'), percent = amount('percent');
    final referenceAt = optionalInstant(m['referenceAt']), readAt = optionalInstant(m['readAt']);
    final read = readAt != null;
    final consistent = (read == (available != null) && read == (pending != null) && read == (frozenXaf != null))
        && (supported || (!read && !fresh && !frozen && !low && reference == 0))
        && (read || (!frozen && !low && reference == 0 && !fresh))
        && ((reference == 0) == (referenceAt == null))
        && (reference == 0 ? percent == null : percent == (available! * 100 ~/ reference).clamp(0, 999))
        && low == (frozen || (reference > 0 && available! * 100 < reference * lowPercent));
    if (!consistent) throw const ResponseShapeError();
    return ProviderBalance(provider, supported, fresh, available, pending, frozenXaf, frozen, reference, referenceAt, readAt, percent, low);
  }
}

/// A payment or a withdrawal that a person must settle after checking the provider's dashboard.
class FinanceCase {
  const FinanceCase(this.kind, this.id, this.state, this.method, this.amountXaf, this.createdAt);
  final String kind, id, state, method;
  final int amountXaf;
  final DateTime createdAt;
  factory FinanceCase.parse(Object? value) {
    final m = exact(value, {'kind', 'id', 'state', 'method', 'amountXaf', 'createdAt'});
    final kind = m['kind'], state = m['state'], method = m['method'], amount = m['amountXaf'];
    if (!{'payment', 'withdrawal'}.contains(kind) || !{'pending', 'sent', 'review', 'succeeded', 'failed'}.contains(state)
        || !{'cm.mtn', 'cm.orange', 'credit', 'earnings'}.contains(method) || amount is! int || amount <= 0) {
      throw const ResponseShapeError();
    }
    return FinanceCase(kind as String, uuid(m['id']), state as String, method as String, amount, instant(m['createdAt']));
  }
  static List<FinanceCase> parseList(Object? value) {
    if (value is! List || value.length > 200) throw const ResponseShapeError();
    return List.unmodifiable(value.map(FinanceCase.parse));
  }
}

/// The founder's private notebook, read by the super administrator only; plain text, never HTML.
class FounderNotes {
  const FounderNotes(this.present, this.text, this.updatedAt);
  final bool present;
  final String text;
  final DateTime? updatedAt;
  static const maxChars = 262144;
  factory FounderNotes.parse(Object? value) {
    final m = exact(value, {'present', 'text', 'updatedAt'});
    final present = m['present'], text = m['text'];
    if (present is! bool || text is! String || text.length > maxChars || (!present && text.isNotEmpty)) {
      throw const ResponseShapeError();
    }
    final updatedAt = optionalInstant(m['updatedAt']);
    if (present != (updatedAt != null)) throw const ResponseShapeError();
    return FounderNotes(present, text, updatedAt);
  }
}

/// E6 (founder, 5 December 2026): the periods the statistics can cover, in calendar days of Douala, today included.
const statisticsPeriods = [7, 30, 90];

/// The period totals, in the order the page shows them.
const statisticsTotals = ['newAccounts', 'newDriverApplications', 'approvedDrivers', 'ridesFinished', 'voyageSeatsBoarded',
  'activeClients', 'referralLinks', 'offersUsed', 'ridesCancelled', 'ridesClientAbsent'];

/// Founder, 13 December 2026: the categories a reset applies to, as the server names them; CONNECTIONS is the map's.
const statisticsCategories = ['ACCOUNTS', 'DRIVERS', 'RIDES', 'VOYAGES', 'REFERRALS', 'OFFERS', 'MAPS', 'CONNECTIONS'];

/// A category counted from [countFrom] (a reset), or with its full figures ([countFrom] null).
class StatisticsBaseline {
  const StatisticsBaseline(this.category, this.countFrom);
  final String category;
  final DateTime? countFrom;

  factory StatisticsBaseline.parse(Object? value) {
    final m = exact(value, {'category', 'countFrom'});
    final category = m['category'];
    if (category is! String || !statisticsCategories.contains(category)) throw const ResponseShapeError();
    return StatisticsBaseline(category, m['countFrom'] == null ? null : instant(m['countFrom']));
  }
}

/// Cost audit (11 December 2026, founder: « Réduire les appels »): the paid Google calls of the period, by kind, and
/// the calls refused because a day's allowance was spent.
const statisticsMaps = ['placeSuggest', 'placeDetails', 'placeRefused', 'routeQuote', 'routeTime', 'routePath', 'routeRefused'];

/// The daily counts of the series.
const statisticsDaily = ['newAccounts', 'ridesFinished', 'voyageSeatsBoarded', 'activeClients'];

/// One day of the series: counts only.
class StatisticsDay {
  const StatisticsDay(this.day, this.counts);
  final DateTime day;
  final Map<String, int> counts;
}

/// E6, STATISTICS: aggregate counts only, never a name, an id, a place, an amount of money or a phone number. Any other
/// field is refused, so nothing personal can slip in unnoticed.
class StatisticsView {
  const StatisticsView(this.days, this.from, this.to, this.totals, this.series, [this.maps = const {}, this.baselines = const {}]);
  final int days;
  final DateTime from, to;
  final Map<String, int> totals;
  final List<StatisticsDay> series;
  /// Empty when the server does not count them yet (an older server).
  final Map<String, int> maps;
  /// The categories reset (13 December 2026), with the moment they count from; empty for the full figures.
  final Map<String, DateTime> baselines;

  /// [days]: the period asked; an answer for another period is refused.
  factory StatisticsView.parse(Object? value, {required int days}) {
    final withMaps = value is Map && value.containsKey('maps');
    final m = exact(value, {'days', 'from', 'to', 'totals', 'series', if (withMaps) 'maps', 'baselines'});
    final rawBaselines = m['baselines'];
    if (rawBaselines is! List || rawBaselines.length > statisticsCategories.length) throw const ResponseShapeError();
    final baselines = <String, DateTime>{};
    for (final item in rawBaselines) {
      final b = StatisticsBaseline.parse(item);
      if (b.countFrom == null || b.category == 'CONNECTIONS' || baselines.containsKey(b.category)) throw const ResponseShapeError();
      baselines[b.category] = b.countFrom!;
    }
    final from = day(m['from']), to = day(m['to']), series = m['series'];
    if (m['days'] != days || !statisticsPeriods.contains(days) || from == null || to == null ||
        to.difference(from).inDays != days - 1 || series is! List || series.length != days) {
      throw const ResponseShapeError();
    }
    Map<String, int> counts(Object? value, List<String> fields, {Set<String> extra = const {}}) {
      final c = exact(value, {...fields, ...extra});
      return Map.unmodifiable({
        for (final f in fields) f: c[f] is int && (c[f] as int) >= 0 ? c[f] as int : throw const ResponseShapeError(),
      });
    }
    final parsed = <StatisticsDay>[];
    for (final (i, item) in series.indexed) {
      final daily = counts(item, statisticsDaily, extra: {'day'});
      // Oldest first, one entry per day with no gap: the chart's place of a bar is its date.
      final date = day((item as Map)['day']);
      if (date != from.add(Duration(days: i))) throw const ResponseShapeError();
      parsed.add(StatisticsDay(date!, daily));
    }
    return StatisticsView(days, from, to, counts(m['totals'], statisticsTotals), List.unmodifiable(parsed),
        withMaps ? counts(m['maps'], statisticsMaps) : const {}, Map.unmodifiable(baselines));
  }
}

/// E6, MEDIA: what the library accepts, as the server checks it again.
const mediaTypes = {'image/png': 'png', 'image/jpeg': 'jpg', 'application/pdf': 'pdf'};
const maxMediaBytes = 10 * 1024 * 1024;
const maxMediaPixels = 8000;

/// The type by the first bytes, never by the extension or a declared type: null for anything else (SVG, HTML...).
String? mediaTypeOf(List<int> bytes) {
  bool starts(List<int> signature) =>
      bytes.length >= signature.length && [for (var i = 0; i < signature.length; i++) bytes[i] == signature[i]].every((b) => b);
  if (starts(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) return 'image/png';
  if (starts(const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (starts(const [0x25, 0x50, 0x44, 0x46, 0x2D])) return 'application/pdf';
  return null;
}

/// Control characters and the marks that reverse the reading direction (« gpj.exe » shown as « exe.jpg ») are refused.
final _hiddenCharacters = RegExp('[\\u0000-\\u001F\\u007F-\\u009F\\u061C\\u200E\\u200F\\u202A-\\u202E\\u2066-\\u2069]');

/// A media name: 1 to 80 characters of plain text, without spaces around.
bool validMediaName(String name) =>
    name.isNotEmpty && name.length <= 80 && name.trim() == name && !_hiddenCharacters.hasMatch(name);

/// One file of the library. [width] and [height] are null for a PDF.
class MediaItem {
  const MediaItem(this.id, this.name, this.contentType, this.sizeBytes, this.width, this.height, this.uploadedBy, this.uploadedAt,
      this.mine);
  final String id, name, contentType, uploadedBy;
  final int sizeBytes;
  final int? width, height;
  final DateTime uploadedAt;
  final bool mine;
  bool get isImage => contentType != 'application/pdf';
  String get extension => mediaTypes[contentType]!;

  factory MediaItem.parse(Object? value) {
    final m = exact(value, {'id', 'name', 'contentType', 'sizeBytes', 'width', 'height', 'uploadedBy', 'uploadedAt', 'mine'});
    final name = m['name'], type = m['contentType'], size = m['sizeBytes'], width = m['width'], height = m['height'];
    final by = m['uploadedBy'], mine = m['mine'];
    final image = type == 'image/png' || type == 'image/jpeg';
    bool side(Object? v) => v is int && v >= 1 && v <= maxMediaPixels;
    if (name is! String || !validMediaName(name) || !mediaTypes.containsKey(type) || size is! int || size < 1 ||
        size > maxMediaBytes || (image ? !side(width) || !side(height) : width != null || height != null) ||
        by is! String || by.isEmpty || by.length > 254 || by.trim() != by || _hiddenCharacters.hasMatch(by) || mine is! bool) {
      throw const ResponseShapeError();
    }
    return MediaItem(uuid(m['id']), name, type as String, size, width as int?, height as int?, by, instant(m['uploadedAt']), mine);
  }

  static List<MediaItem> parseList(Object? value) {
    if (value is! List || value.length > 500) throw const ResponseShapeError();
    return List.unmodifiable(value.map(MediaItem.parse));
  }
}

/// K43: a launch offer as PROMOTIONS sees it. Ouimoon pays the discounts from [budgetXaf]; [spentXaf] counts those
/// reserved or used. Every number is checked against the others. Since 16 December 2026 an offer created by anyone but the
/// super administrator is « pending » until a second person accepts it: [createdBy] and [decidedBy] are posts, never names,
/// and [mayDecide] says whether this session may accept or refuse it. The server decides again on every click.
class PromotionView {
  const PromotionView(this.id, this.kind, this.code, this.label, this.discountKind, this.discountValue, this.maxDiscountXaf,
      this.ridesPerClient, this.maxUses, this.budgetXaf, this.spentXaf, this.uses, this.startsAt, this.endsAt, this.state,
      this.createdAt, this.createdBy, this.decidedBy, this.decidedAt, this.mayDecide);
  final String id, kind, label, discountKind, state;
  final String? code, createdBy, decidedBy;
  final DateTime? decidedAt;
  final bool mayDecide;
  final int discountValue, maxDiscountXaf, ridesPerClient, budgetXaf, spentXaf, uses;
  final int? maxUses;
  final DateTime startsAt, endsAt, createdAt;

  /// Still to come: a start chosen after the creation. One that starts at once bears the instant of its creation, by the
  /// server's clock: this device's clock, often a little late, never makes it look planned.
  bool scheduled(DateTime now) => startsAt.isAfter(createdAt) && startsAt.isAfter(now);

  static List<PromotionView> parseList(Object? value) {
    if (value is! List || value.length > 100) throw const ResponseShapeError();
    return List.unmodifiable(value.map(PromotionView.parse));
  }

  factory PromotionView.parse(Object? value) {
    final m = exact(value, {'id', 'kind', 'code', 'label', 'discountKind', 'discountValue', 'maxDiscountXaf', 'ridesPerClient',
      'maxUses', 'budgetXaf', 'spentXaf', 'uses', 'startsAt', 'endsAt', 'state', 'createdAt', 'createdBy', 'decidedBy', 'decidedAt',
      'mayDecide'});
    int n(String k) => m[k] is int ? m[k] as int : throw const ResponseShapeError();
    String? post(String k) => switch (m[k]) {
      null => null,
      final String label when label.isNotEmpty && label.length <= 80 => label,
      _ => throw const ResponseShapeError(),
    };
    final mayDecide = m['mayDecide'];
    if (mayDecide is! bool) throw const ResponseShapeError();
    final kind = m['kind'], code = m['code'], label = m['label'], discountKind = m['discountKind'], state = m['state'], maxUses = m['maxUses'];
    final p = PromotionView(uuid(m['id']), kind is String ? kind : '', code is String ? code : null, label is String ? label : '',
        discountKind is String ? discountKind : '', n('discountValue'), n('maxDiscountXaf'), n('ridesPerClient'),
        maxUses == null ? null : maxUses is int ? maxUses : throw const ResponseShapeError(), n('budgetXaf'), n('spentXaf'), n('uses'),
        instant(m['startsAt']), instant(m['endsAt']), state is String ? state : '', instant(m['createdAt']), post('createdBy'),
        post('decidedBy'), m['decidedAt'] == null ? null : instant(m['decidedAt']), mayDecide);
    if (!{'code', 'first_rides', 'referred'}.contains(p.kind) || (p.kind == 'referred' && (p.discountKind != 'amount' || p.maxUses != null)) || (p.kind == 'code') != (code is String && RegExp(r'^[A-Z0-9]{4,20}$').hasMatch(code)) ||
        (p.kind != 'code' && code != null) || p.label.isEmpty || p.label.length > 80 || !{'percent', 'amount'}.contains(p.discountKind) ||
        !{'pending', 'refused', 'active', 'paused', 'ended'}.contains(p.state) || (p.mayDecide && p.state != 'pending') ||
        (p.state == 'pending' && (p.decidedAt != null || p.spentXaf != 0)) || (p.state == 'refused' && p.decidedAt == null) ||
        p.ridesPerClient < 1 || p.ridesPerClient > 10 || p.spentXaf < 0 ||
        p.spentXaf > p.budgetXaf || p.uses < 0 || !p.endsAt.isAfter(p.startsAt)) {
      throw const ResponseShapeError();
    }
    return p;
  }
}

/// K88: one month of « Remise du mois, sur mesure », totals only. [people] had agreed and earned Ouimoon something; [offers] of them get
/// something. [offeredXaf] is the most the month may cost, never above a fifth of [earnedXaf] nor 500 000 F. A month nobody
/// answered ends without [decidedAt].
class MonthlyCampaign {
  const MonthlyCampaign(this.month, this.basedOn, this.id, this.state, this.people, this.offers, this.rides, this.earnedXaf, this.sharePercent,
      this.offeredXaf, this.largestXaf, this.spentXaf, this.uses, this.endsAt, this.computedAt, this.decidedAt, this.mayDecide);
  final String month, basedOn, state;
  final String? id;
  final int people, offers, rides, earnedXaf, sharePercent, offeredXaf, largestXaf, spentXaf, uses;
  final DateTime endsAt, computedAt;
  final DateTime? decidedAt;
  final bool mayDecide;

  factory MonthlyCampaign.parse(Object? value) {
    final m = exact(value, {'month', 'basedOn', 'id', 'state', 'people', 'offers', 'rides', 'earnedXaf', 'sharePercent', 'offeredXaf',
      'largestXaf', 'spentXaf', 'uses', 'endsAt', 'computedAt', 'decidedAt', 'mayDecide'});
    int n(String k) => switch (m[k]) { final int v when v >= 0 => v, _ => throw const ResponseShapeError() };
    String month(String k) => switch (m[k]) {
      final String v when RegExp(r'^20[0-9]{2}-(0[1-9]|1[0-2])$').hasMatch(v) => v, _ => throw const ResponseShapeError() };
    final state = m['state'], mayDecide = m['mayDecide'];
    if (state is! String || !{'none', 'pending', 'active', 'refused', 'ended'}.contains(state) || mayDecide is! bool) throw const ResponseShapeError();
    final c = MonthlyCampaign(month('month'), month('basedOn'), m['id'] == null ? null : uuid(m['id']), state, n('people'), n('offers'), n('rides'),
        n('earnedXaf'), n('sharePercent'), n('offeredXaf'), n('largestXaf'), n('spentXaf'), n('uses'), instant(m['endsAt']), instant(m['computedAt']),
        m['decidedAt'] == null ? null : instant(m['decidedAt']), mayDecide);
    final none = state == 'none', waits = state == 'pending';
    if (none != (c.id == null) || none != (c.offers == 0) || none != (c.offeredXaf == 0) || c.offers > c.people || c.rides < c.offers || c.rides > c.offers * 10 ||
        c.sharePercent > 20 || c.offeredXaf > 500000 || c.offeredXaf * 5 > c.earnedXaf || c.largestXaf > c.offeredXaf || c.spentXaf > c.offeredXaf ||
        c.uses > c.rides || (none || waits ? c.decidedAt != null : c.decidedAt == null && (state != 'ended' || c.uses != 0 || c.spentXaf != 0)) || (waits && c.spentXaf != 0) || (mayDecide && !waits)) {
      throw const ResponseShapeError();
    }
    return c;
  }
}

/// How many passengers agreed, when the next calculation comes, and the last months, newest first.
class MonthlyOffersView {
  const MonthlyOffersView(this.agreed, this.nextAt, this.months);
  final int agreed;
  final DateTime nextAt;
  final List<MonthlyCampaign> months;

  factory MonthlyOffersView.parse(Object? value) {
    final m = exact(value, {'agreed', 'nextAt', 'months'});
    final agreed = m['agreed'], months = m['months'];
    if (agreed is! int || agreed < 0 || months is! List || months.length > 12) throw const ResponseShapeError();
    return MonthlyOffersView(agreed, instant(m['nextAt']), List.unmodifiable(months.map(MonthlyCampaign.parse)));
  }
}

/// EMAIL_BUDGET (founder, 6 December 2026): how long a raise lasts, as the server names it, with the words shown.
const emailBudgetDurations = {'24h': '24 heures', '7d': '7 jours', '30d': '30 jours'};
const emailBudgetDurationDays = {'24h': 1, '7d': 7, '30d': 30};

/// A raise sets the day from 1 001 to 10 000 e-mails (« 10 000 par jour au plus »); the hour becomes the day divided by
/// 5, rounded down. The server checks it again (422 BUDGET_OUT_OF_RANGE).
const minRaisePerDay = 1001, maxRaisePerDay = 10000;
int hourlyLimitFor(int perDay) => perDay ~/ 5;

/// What the alert says: 80 % or more of the hour or the day, or the limit reached.
const emailBudgetAlerts = {'near', 'reached'};

/// The raise in force: who decided it is a post label (« Publicité (responsable) », « Suppléant », « Fondateur »), never
/// an e-mail address: the founder's own e-mail is the only place that names the member by address.
class EmailBudgetRaise {
  const EmailBudgetRaise(this.perHour, this.perDay, this.duration, this.until, this.by, this.at);
  final int perHour, perDay;
  final String duration, by;
  final DateTime until, at;
}

/// The e-mail budget as the server counts it, in its own sliding windows (the last hour, the last 24 hours). Every
/// number is checked against the others: an answer that does not add up is never shown.
class EmailBudgetView {
  const EmailBudgetView(this.defaultPerHour, this.defaultPerDay, this.perHour, this.perDay, this.maxPerDay, this.usedHour,
      this.usedDay, this.alert, this.raise, {this.ordinaryLeft24h});
  final int defaultPerHour, defaultPerDay, perHour, perDay, maxPerDay, usedHour, usedDay;
  /// null, 'near' or 'reached'.
  final String? alert;
  final EmailBudgetRaise? raise;
  /// Review 8 (L-3): what the server's hard 24-hour count still allows under [maxPerDay]; null from a server that does
  /// not send it yet. At 0, no raise helps until the oldest e-mails of the 24 hours leave the count.
  final int? ordinaryLeft24h;
  bool get ceilingReached => ordinaryLeft24h == 0;
  /// The higher of the two shares, in percent, for a short pill: 100 at most.
  int get percent {
    final hour = usedHour * 100 ~/ perHour, day = usedDay * 100 ~/ perDay;
    return (hour > day ? hour : day).clamp(0, 100);
  }

  factory EmailBudgetView.parse(Object? value) {
    // ordinaryLeft24h (review 8) is read when the server sends it, so that either side may go live first.
    final m = exact(value, {'defaultPerHour', 'defaultPerDay', 'perHour', 'perDay', 'maxPerDay', 'usedHour', 'usedDay', 'alert',
      'raise', if (value is Map && value.containsKey('ordinaryLeft24h')) 'ordinaryLeft24h'});
    int n(String k) => m[k] is int && (m[k] as int) >= 0 ? m[k] as int : throw const ResponseShapeError();
    final defaultHour = n('defaultPerHour'), defaultDay = n('defaultPerDay'), hour = n('perHour'), day = n('perDay');
    final most = n('maxPerDay'), usedHour = n('usedHour'), usedDay = n('usedDay'), alert = m['alert'];
    if (defaultHour < 1 || defaultDay < defaultHour || most <= defaultDay || most > maxRaisePerDay ||
        !(alert == null || emailBudgetAlerts.contains(alert))) {
      throw const ResponseShapeError();
    }
    EmailBudgetRaise? raise;
    if (m['raise'] == null) {
      // No raise: the limits of every day.
      if (hour != defaultHour || day != defaultDay) throw const ResponseShapeError();
    } else {
      final r = exact(m['raise'], {'perHour', 'perDay', 'duration', 'until', 'by', 'at'});
      final by = r['by'], duration = r['duration'];
      final until = instant(r['until']), at = instant(r['at']);
      if (r['perDay'] != day || r['perHour'] != hour || day <= defaultDay || day > most || hour != hourlyLimitFor(day) ||
          !emailBudgetDurations.containsKey(duration) || !until.isAfter(at) || by is! String || by.isEmpty || by.length > 80 ||
          by.trim() != by || by.contains('@') || _hiddenCharacters.hasMatch(by)) {
        throw const ResponseShapeError();
      }
      raise = EmailBudgetRaise(hour, day, duration as String, until, by, at);
    }
    final left = m.containsKey('ordinaryLeft24h') ? n('ordinaryLeft24h') : null;
    // The room left can never exceed the ceiling; at 0 the server already refuses the ordinary e-mails (« reached »).
    if (left != null && (left > most || (left == 0 && alert != 'reached'))) throw const ResponseShapeError();
    return EmailBudgetView(defaultHour, defaultDay, hour, day, most, usedHour, usedDay, alert as String?, raise,
        ordinaryLeft24h: left);
  }
}

/// A post label as the server writes it to say who did something: plain text of 1 to 80 characters, never an address.
bool _postLabel(Object? value) => value is String && value.isNotEmpty && value.length <= 80 && value.trim() == value &&
    !value.contains('@') && !_hiddenCharacters.hasMatch(value);

/// Founder, 6 December 2026: the time a client has to dispute a city ride's payment, in whole hours from 1 to 4. A ride
/// keeps the deadline set when it ends. [updatedAt] and [updatedBy] (a post label) are null until the first change.
class DisputeWindow {
  const DisputeWindow(this.hours, this.minHours, this.maxHours, this.updatedAt, this.updatedBy);
  final int hours, minHours, maxHours;
  final DateTime? updatedAt;
  final String? updatedBy;
  List<int> get choices => [for (var h = minHours; h <= maxHours; h++) h];

  factory DisputeWindow.parse(Object? value) {
    final m = exact(value, {'hours', 'minHours', 'maxHours', 'updatedAt', 'updatedBy'});
    final hours = m['hours'], low = m['minHours'], high = m['maxHours'], by = m['updatedBy'];
    final at = optionalInstant(m['updatedAt']);
    if (hours is! int || low is! int || high is! int || low < disputeWindowLowest || high > disputeWindowHighest || low > high ||
        hours < low || hours > high || (at == null) != (by == null) || (by != null && !_postLabel(by))) {
      throw const ResponseShapeError();
    }
    return DisputeWindow(hours, low, high, at, by as String?);
  }
}

/// The contract's bounds (6 December 2026): nothing outside them is sent or accepted.
const disputeWindowLowest = 1, disputeWindowHighest = 4;

/// Founder, 28 December 2026: the smallest withdrawal, from 500 to 10 000 F by hundreds. [updatedAt] and [updatedBy] (a
/// post label) are null until the first change.
class WithdrawalMinimum {
  const WithdrawalMinimum(this.xaf, this.lowest, this.updatedAt, this.updatedBy);
  final int xaf;
  /// 500 F, or more when the fees of the payment provider would leave nothing of it (K108).
  final int lowest;
  final DateTime? updatedAt;
  final String? updatedBy;

  static bool valid(int xaf) => xaf >= withdrawalMinimumLowest && xaf <= withdrawalMinimumHighest && xaf % withdrawalMinimumStep == 0;

  factory WithdrawalMinimum.parse(Object? value) {
    final m = exact(value, {'minimumXaf', 'lowestXaf', 'highestXaf', 'stepXaf', 'updatedAt', 'updatedBy'});
    final xaf = m['minimumXaf'], lowest = m['lowestXaf'], by = m['updatedBy'];
    final at = optionalInstant(m['updatedAt']);
    if (xaf is! int || !valid(xaf) || lowest is! int || !valid(lowest) || m['highestXaf'] != withdrawalMinimumHighest ||
        m['stepXaf'] != withdrawalMinimumStep || (at == null) != (by == null) || (by != null && !_postLabel(by))) {
      throw const ResponseShapeError();
    }
    return WithdrawalMinimum(xaf, lowest, at, by as String?);
  }
}

/// The contract's bounds (K104): nothing outside them is sent or accepted.
const withdrawalMinimumLowest = 500, withdrawalMinimumHighest = 10000, withdrawalMinimumStep = 100;

/// Founder, 20 December 2026 (« Bouton dans l'admin »): the two maps a public can be on, and the two publics.
const mapProviders = {'google', 'ouimoon'}, mapAudiences = {'passengers', 'drivers'};

/// Why a map cannot be chosen now, as the server says it.
const mapRefusals = {'MAPS_ENGINE_DOWN', 'MAPS_PLACES_MISSING', 'MAPS_GOOGLE_KEY_MISSING'};

/// At most this many changes of map in 24 hours (the server refuses the next one).
const mapChangesPerDay = 20;

/// One public's map: [previous] and [changedAt] are null until its first change; [refusedReason] says why the other map
/// cannot be chosen now, or null.
class MapChoice {
  const MapChoice(this.provider, this.previous, this.changedAt, this.refusedReason);
  final String provider;
  final String? previous, refusedReason;
  final DateTime? changedAt;
  String get other => provider == 'google' ? 'ouimoon' : 'google';

  factory MapChoice.parse(Object? value) {
    final m = exact(value, {'provider', 'previous', 'changedAt', 'refusedReason'});
    final provider = m['provider'], previous = m['previous'], refused = m['refusedReason'];
    final at = optionalInstant(m['changedAt']);
    if (provider is! String || !mapProviders.contains(provider) || (previous != null && !mapProviders.contains(previous)) ||
        (previous == null) != (at == null) || (refused != null && !mapRefusals.contains(refused))) {
      throw const ResponseShapeError();
    }
    return MapChoice(provider, previous as String?, at, refused as String?);
  }
}

/// Founder, 20 December 2026: the map of the passengers and the drivers' one, our engine, today's Google calls against
/// their ceilings and the changes left. Only numbers and the two words of each map: never a key.
class MapsSettings {
  const MapsSettings(this.passengers, this.drivers, this.engineAnswers, this.googleConfigured, this.googleRoutesUsed,
      this.googleRoutesLimit, this.googlePlacesUsed, this.googlePlacesLimit, this.changesLeftToday,
      {this.franceOpen = false, this.franceChangedAt});
  final MapChoice passengers, drivers;
  final bool engineAnswers, googleConfigured;
  final int googleRoutesUsed, googleRoutesLimit, googlePlacesUsed, googlePlacesLimit, changesLeftToday;
  /// Founder, 20 December 2026 (« permet moi de fermer cette possibilité moi meme depuis mon poste admin »): all of mainland
  /// France open, and since when (null while never changed).
  final bool franceOpen;
  final DateTime? franceChangedAt;
  MapChoice of(String audience) => audience == 'drivers' ? drivers : passengers;

  factory MapsSettings.parse(Object? value) {
    final m = exact(value, {'passengers', 'drivers', 'engineAnswers', 'googleConfigured', 'googleRoutesUsed', 'googleRoutesLimit',
      'googlePlacesUsed', 'googlePlacesLimit', 'changesLeftToday', 'franceOpen', 'franceChangedAt'});
    final engine = m['engineAnswers'], google = m['googleConfigured'], france = m['franceOpen'];
    final franceAt = optionalInstant(m['franceChangedAt']);
    final numbers = [m['googleRoutesUsed'], m['googleRoutesLimit'], m['googlePlacesUsed'], m['googlePlacesLimit'], m['changesLeftToday']];
    if (engine is! bool || google is! bool || france is! bool || (france && franceAt == null) || numbers.any((n) => n is! int || n < 0)
        || (m['changesLeftToday'] as int) > mapChangesPerDay) {
      throw const ResponseShapeError();
    }
    return MapsSettings(MapChoice.parse(m['passengers']), MapChoice.parse(m['drivers']), engine, google, numbers[0] as int,
        numbers[1] as int, numbers[2] as int, numbers[3] as int, numbers[4] as int, franceOpen: france, franceChangedAt: franceAt);
  }
}

/// Founder, 13 December 2026 (« 5 notifications minimum par jour »): how many activity notifications a person may receive
/// a day (0 stops them), between which hours of Douala, and from how many trips in a week a city's figure is told.
class ActivitySettings {
  const ActivitySettings(this.perDay, this.startHour, this.endHour, this.weeklyRidesMin, this.maxPerDay, this.earliestHour,
      this.latestHour, this.updatedAt, this.updatedBy);
  final int perDay, startHour, endHour, weeklyRidesMin, maxPerDay, earliestHour, latestHour;
  final DateTime? updatedAt;
  final String? updatedBy;

  /// The server's own rule: the window is at least two hours, inside its bounds.
  static bool valid(int perDay, int startHour, int endHour, int weeklyRidesMin) =>
      perDay >= 0 && perDay <= activityMaxPerDay && startHour >= activityEarliestHour && startHour <= activityLatestHour - 2 &&
      endHour >= activityEarliestHour + 2 && endHour <= activityLatestHour && endHour - startHour >= 2 &&
      weeklyRidesMin >= 1 && weeklyRidesMin <= 1000000;

  factory ActivitySettings.parse(Object? value) {
    final m = exact(value, {'perDay', 'startHour', 'endHour', 'weeklyRidesMin', 'maxPerDay', 'earliestHour', 'latestHour',
      'updatedAt', 'updatedBy'});
    final at = optionalInstant(m['updatedAt']), by = m['updatedBy'];
    final numbers = [m['perDay'], m['startHour'], m['endHour'], m['weeklyRidesMin'], m['maxPerDay'], m['earliestHour'], m['latestHour']];
    if (numbers.any((n) => n is! int) || m['maxPerDay'] != activityMaxPerDay || m['earliestHour'] != activityEarliestHour ||
        m['latestHour'] != activityLatestHour ||
        !valid(m['perDay'] as int, m['startHour'] as int, m['endHour'] as int, m['weeklyRidesMin'] as int) ||
        (at == null) != (by == null) || (by != null && !_postLabel(by))) {
      throw const ResponseShapeError();
    }
    return ActivitySettings(m['perDay'] as int, m['startHour'] as int, m['endHour'] as int, m['weeklyRidesMin'] as int,
        activityMaxPerDay, activityEarliestHour, activityLatestHour, at, by as String?);
  }
}

/// K90 (founder, 24 December 2026): the pieces the daily reminder of a driver file names first, in order. [known]: every
/// piece that can be chosen; [mayChange]: the founder, the deputy and the chief examiner, as the server says.
class KeyFilePieces {
  const KeyFilePieces(this.pieces, this.known, this.mayChange, this.updatedAt, this.updatedBy);
  final List<String> pieces, known;
  final bool mayChange;
  final DateTime? updatedAt;
  final String? updatedBy;

  static final _code = RegExp(r'^[A-Z_]{3,40}$');
  static bool valid(List<String> pieces) => pieces.length <= 20 && pieces.every(_code.hasMatch) && pieces.toSet().length == pieces.length;

  factory KeyFilePieces.parse(Object? value) {
    final m = exact(value, {'pieces', 'known', 'mayChange', 'updatedAt', 'updatedBy'});
    final at = optionalInstant(m['updatedAt']), by = m['updatedBy'];
    List<String> codes(Object? list) {
      if (list is! List || list.any((c) => c is! String) || !valid(list.cast<String>())) throw const ResponseShapeError();
      return List.unmodifiable(list.cast<String>());
    }
    final pieces = codes(m['pieces']), known = codes(m['known']);
    if (!known.toSet().containsAll(pieces) || m['mayChange'] is! bool || (at == null) != (by == null) || (by != null && !_postLabel(by))) {
      throw const ResponseShapeError();
    }
    return KeyFilePieces(pieces, known, m['mayChange'] as bool, at, by as String?);
  }
}

/// K94 (founder, 25 December 2026): what a driver gives before sending his file; the rest is asked afterwards. [known]:
/// everything that can be placed, in the order of the path; [locked]: always before; [mayChange]: the founder alone.
class DriverFileSteps {
  const DriverFileSteps(this.before, this.known, this.locked, this.mayChange, this.updatedAt, this.updatedBy);
  final List<String> before, known, locked;
  final bool mayChange;
  final DateTime? updatedAt;
  final String? updatedBy;

  static final _code = RegExp(r'^[A-Za-z][A-Za-z0-9_]{2,39}$');
  static bool valid(List<String> items) => items.length <= 60 && items.every(_code.hasMatch) && items.toSet().length == items.length;

  /// What the server adds by itself: the plate with a paper of the car, whose car it is with the owner's authorisation.
  static List<String> complete(Iterable<String> before, List<String> known) {
    final all = {...before};
    if (all.any(vehiclePapers.contains)) all.add('registration');
    if (all.contains('USE_AUTHORIZATION')) all.add('usageRight');
    return [for (final item in known) if (all.contains(item)) item];
  }
  static const vehiclePapers = {'REGISTRATION_CERTIFICATE', 'INSURANCE', 'TECHNICAL_INSPECTION', 'USE_AUTHORIZATION', 'TRANSPORT_LICENCE',
    'PUBLIC_TRANSPORT_CARD'};

  factory DriverFileSteps.parse(Object? value) {
    final m = exact(value, {'before', 'known', 'locked', 'mayChange', 'updatedAt', 'updatedBy'});
    final at = optionalInstant(m['updatedAt']), by = m['updatedBy'];
    List<String> codes(Object? list) {
      if (list is! List || list.any((c) => c is! String) || !valid(list.cast<String>())) throw const ResponseShapeError();
      return List.unmodifiable(list.cast<String>());
    }
    final before = codes(m['before']), known = codes(m['known']), locked = codes(m['locked']);
    if (!known.toSet().containsAll(before) || !before.toSet().containsAll(locked) || m['mayChange'] is! bool ||
        (at == null) != (by == null) || (by != null && !_postLabel(by))) {
      throw const ResponseShapeError();
    }
    return DriverFileSteps(before, known, locked, m['mayChange'] as bool, at, by as String?);
  }
}

/// The contract's bounds (13 December 2026): nothing outside them is sent or accepted.
const activityMaxPerDay = 10, activityEarliestHour = 7, activityLatestHour = 21;

/// The kinds, in the order the page shows them; « none »: notifications turned off without a kind (the switch).
const activityKinds = ['first_ride', 'voyage_seats', 'drivers_nearby', 'city_moment', 'weekly_rides', 'ride_wish', 'none'];

class ActivityKindCount {
  const ActivityKindCount(this.kind, this.sent, this.opened, this.turnedOff);
  final String kind;
  final int sent, opened, turnedOff;
}

/// Sent, opened and turned off, by kind, over the last 7 and 30 days: counts only, never a person.
class ActivityMetrics {
  const ActivityMetrics(this.lastSevenDays, this.lastThirtyDays, this.countedAt);
  final List<ActivityKindCount> lastSevenDays, lastThirtyDays;
  final DateTime countedAt;

  factory ActivityMetrics.parse(Object? value) {
    final m = exact(value, {'lastSevenDays', 'lastThirtyDays', 'countedAt'});
    return ActivityMetrics(_kinds(m['lastSevenDays']), _kinds(m['lastThirtyDays']), instant(m['countedAt']));
  }

  static List<ActivityKindCount> _kinds(Object? value) {
    if (value is! List || value.length != activityKinds.length) throw const ResponseShapeError();
    final out = <ActivityKindCount>[];
    for (var i = 0; i < value.length; i++) {
      final m = exact(value[i], {'kind', 'sent', 'opened', 'turnedOff'});
      final sent = m['sent'], opened = m['opened'], off = m['turnedOff'];
      if (m['kind'] != activityKinds[i] || sent is! int || opened is! int || off is! int || sent < 0 || opened < 0 || off < 0 ||
          sent > 100000000 || opened > 100000000 || off > 100000000) {
        throw const ResponseShapeError();
      }
      out.add(ActivityKindCount(activityKinds[i], sent, opened, off));
    }
    return List.unmodifiable(out);
  }
}


/// The states of an identity video: sent and waiting, accepted, refused (with a reason), replaced by a newer one.
const identityVideoStates = {'received', 'accepted', 'refused'};

/// Why an identity video is refused: the person reads the full sentence in the app; the agent picks one of these.
const identityVideoReasons = {
  'CARD_UNREADABLE': 'Carte illisible',
  'CARD_MISSING': 'Carte absente de la vidéo',
  'FACE_NOT_VISIBLE': 'Visage mal visible',
  'PERSON_MISMATCH': 'Le visage ne correspond pas à la photo de la carte',
  'CARD_EXPIRED': 'Carte plus valide',
  'NAME_MISMATCH': 'Nom différent de celui du dossier',
  'VIDEO_UNUSABLE': 'Vidéo inutilisable',
};

/// The identity video of a driver's file under examination.
class FileIdentityVideo {
  const FileIdentityVideo(this.videoId, this.state, this.reasonCode, this.contentAvailable);
  final String videoId, state;
  final String? reasonCode;
  /// False once erased (30 days after the decision): the decision stays, the images do not.
  final bool contentAvailable;
  bool get accepted => state == 'accepted';

  factory FileIdentityVideo.parse(Object? value) {
    final m = exact(value, {'videoId', 'state', 'reasonCode', 'contentAvailable'});
    final reason = m['reasonCode'];
    if (!identityVideoStates.contains(m['state']) || m['contentAvailable'] is! bool ||
        (m['state'] == 'refused') != (reason != null) || (reason != null && !identityVideoReasons.containsKey(reason))) {
      throw const ResponseShapeError();
    }
    return FileIdentityVideo(uuid(m['videoId']), m['state'] as String, reason as String?, m['contentAvailable'] as bool);
  }
}

/// A video waiting for an examiner: a driver's (their file was sent) or a client's (optional for them).
class IdentityVideoItem {
  const IdentityVideoItem(this.videoId, this.driver, this.applicationId, this.sentAt, this.durationMs, this.byteSize,
      this.width, this.height);
  final String videoId;
  final bool driver;
  final String? applicationId;
  final DateTime sentAt;
  final int durationMs, byteSize, width, height;

  static List<IdentityVideoItem> parseList(Object? value) {
    if (value is! List || value.length > 500) throw const ResponseShapeError();
    final seen = <String>{};
    return List.unmodifiable(value.map((item) {
      final m = exact(item, {'videoId', 'person', 'applicationId', 'sentAt', 'durationMs', 'byteSize', 'width', 'height'});
      final id = uuid(m['videoId']);
      int bounded(Object? v, int max) => v is int && v > 0 && v <= max ? v : throw const ResponseShapeError();
      final driver = m['person'] == 'driver';
      if (!{'driver', 'client'}.contains(m['person']) || (driver && m['applicationId'] == null) || !seen.add(id)) {
        throw const ResponseShapeError();
      }
      return IdentityVideoItem(id, driver, m['applicationId'] == null ? null : uuid(m['applicationId']), instant(m['sentAt']),
          bounded(m['durationMs'], 600000), bounded(m['byteSize'], 10485760), bounded(m['width'], 8192), bounded(m['height'], 8192));
    }));
  }
}

/// Founder, 11 December 2026: the driver classes the condition of his car (1 Correct, 2 Bon, 3 Excellent); examiners
/// (ADMISSION) validate it or refuse it with one of these reasons. Only the validated level is shown, to the client of a
/// ride; it changes nothing in prices, commissions or assignment.
const vehicleConditionNames = {1: 'Correct', 2: 'Bon', 3: 'Excellent'};
const vehicleConditionCriteria = {
  1: 'Propre, roule bien, quelques traces d’usure',
  2: 'Carrosserie et intérieur soignés, pneus en bon état',
  3: 'Comme neuve, aucune trace, climatisation qui marche',
};
const vehicleConditionReasons = {
  'LEVEL_TOO_HIGH': 'Niveau plus haut que ce que montrent les photos',
  'PHOTOS_UNCLEAR': 'Photos insuffisantes pour juger',
  'VEHICLE_MISMATCH': 'Les photos ne montrent pas cette voiture',
};

/// A declaration waiting for an examiner: the car of the approved file and its photos, never an account nor a plate.
class VehicleConditionItem {
  const VehicleConditionItem(this.declarationId, this.level, this.declaredAt, this.firstName, this.brand, this.model, this.color,
      this.year, this.validatedLevel, this.applicationId, this.photos);
  final String declarationId, applicationId;
  final int level;
  final int? year, validatedLevel;
  final DateTime declaredAt;
  final String? firstName, brand, model, color;
  /// (view, fileId), in the order of [photoViews].
  final List<(String, String)> photos;

  String get car => [brand, model, color, if (year != null) '$year'].whereType<String>().join(' · ');

  static List<VehicleConditionItem> parseList(Object? value) {
    if (value is! List || value.length > 50) throw const ResponseShapeError();
    final seen = <String>{};
    return List.unmodifiable(value.map((item) {
      final m = exact(item, {'declarationId', 'level', 'declaredAt', 'firstName', 'brand', 'model', 'color', 'year', 'validatedLevel',
          'applicationId', 'photos'});
      int? level(Object? v, {bool optional = false}) =>
          v == null && optional ? null : v is int && vehicleConditionNames.containsKey(v) ? v : throw const ResponseShapeError();
      String? text(Object? v) => v == null ? null : v is String && v.length <= 120 ? v : throw const ResponseShapeError();
      final year = m['year'];
      if (year != null && (year is! int || year < 1900 || year > 2100)) throw const ResponseShapeError();
      final photos = m['photos'];
      if (photos is! List || photos.length > photoViews.length) throw const ResponseShapeError();
      final views = <String>{};
      final pairs = [
        for (final p in photos)
          () {
            final pm = exact(p, {'view', 'fileId'});
            if (!photoViews.contains(pm['view']) || !views.add(pm['view'] as String)) throw const ResponseShapeError();
            return (pm['view'] as String, uuid(pm['fileId']));
          }(),
      ];
      final id = uuid(m['declarationId']);
      if (!seen.add(id)) throw const ResponseShapeError();
      return VehicleConditionItem(id, level(m['level'])!, instant(m['declaredAt']), text(m['firstName']), text(m['brand']),
          text(m['model']), text(m['color']), year as int?, level(m['validatedLevel'], optional: true), uuid(m['applicationId']),
          List.unmodifiable(pairs));
    }));
  }
}

/// K58 (founder, 16 December 2026): one piece sent by a driver already approved and waiting for an examiner. No account, no
/// plate, no telephone.
class DriverPieceItem {
  const DriverPieceItem(this.pieceId, this.isPhoto, this.code, this.document, this.fileId, this.validUntil, this.expired, this.sentAt,
      this.applicationId, this.category, this.firstName, this.brand, this.model, this.color, this.year, this.own);
  final String pieceId, code, fileId, applicationId, category;
  final bool isPhoto, expired;
  /// The founder's own piece: nobody else ever receives his own.
  final bool own;
  final String? document, firstName, brand, model, color;
  final int? year;
  final DateTime? validUntil;
  final DateTime sentAt;

  String get car => [brand, model, color, if (year != null) '$year'].whereType<String>().join(' · ');
  bool get asksEndDate => !isPhoto && endDateCodes.contains(code);
  String get name => isPhoto ? 'Photo « ${photoLabels[code]} »' : documentNames[code] ?? document ?? code;

  static (List<DriverPieceItem>, String?) parsePage(Object? value) {
    final m = exact(value, {'items', 'next'}), list = m['items'];
    if (list is! List || list.length > 50) throw const ResponseShapeError();
    final seen = <String>{};
    String? text(Object? v) => v == null ? null : v is String && v.length <= 300 ? v : throw const ResponseShapeError();
    return (List.unmodifiable(list.map((item) {
      final m = exact(item, {'pieceId', 'kind', 'code', 'document', 'fileId', 'validUntil', 'expired', 'sentAt', 'applicationId', 'category',
        'firstName', 'brand', 'model', 'color', 'year', 'own'});
      final photo = m['kind'] == 'photo', code = m['code'], year = m['year'], id = uuid(m['pieceId']);
      if ((!photo && m['kind'] != 'document') || code is! String || photo != photoViews.contains(code) ||
          (!photo && !reasonPattern.hasMatch(code)) || (photo && (m['document'] != null || m['validUntil'] != null)) ||
          m['expired'] is! bool || m['own'] is! bool || !{'taxi', 'private'}.contains(m['category']) ||
          (year != null && (year is! int || year < 1900 || year > 2100)) || !seen.add(id)) {
        throw const ResponseShapeError();
      }
      return DriverPieceItem(id, photo, code, text(m['document']), uuid(m['fileId']), day(m['validUntil']), m['expired'] as bool,
          instant(m['sentAt']), uuid(m['applicationId']), m['category'] as String, text(m['firstName']), text(m['brand']), text(m['model']),
          text(m['color']), year as int?, m['own'] as bool);
    })), pageCursor(m['next']));
  }
}

/// One city of « Clients actifs par ville » (founder, 6 December 2026).
class CityActivity {
  const CityActivity(this.city, this.label, this.active7, this.active30, this.active90, this.connected, this.connectedDrivers,
      this.connectedClients);
  final String city, label;
  final int active7, active30, active90, connected, connectedDrivers, connectedClients;

  factory CityActivity.parse(Object? value, {bool total = false}) {
    final m = exact(value, {'city', 'label', 'active7', 'active30', 'active90', 'connected', 'connectedDrivers', 'connectedClients'});
    int count(String f) => m[f] is int && (m[f] as int) >= 0 ? m[f] as int : throw const ResponseShapeError();
    final city = m['city'], label = m['label'];
    if (city is! String || !RegExp(r'^[A-Z]{3,12}$').hasMatch(city) || label is! String || label.isEmpty || label.length > 40) {
      throw const ResponseShapeError();
    }
    final row = CityActivity(city, label, count('active7'), count('active30'), count('active90'), count('connected'),
        count('connectedDrivers'), count('connectedClients'));
    if (row.active7 > row.active30 || row.active30 > row.active90 || row.connectedDrivers + row.connectedClients != row.connected) {
      throw const ResponseShapeError();
    }
    return row;
  }
}

class ActiveByCity {
  const ActiveByCity(this.generatedAt, this.cities, this.total);
  final DateTime generatedAt;
  final List<CityActivity> cities;
  final CityActivity total;

  factory ActiveByCity.parse(Object? value) {
    final m = exact(value, {'generatedAt', 'cities', 'total'});
    final cities = m['cities'];
    if (cities is! List || cities.length > 64) throw const ResponseShapeError();
    final rows = [for (final c in cities) CityActivity.parse(c)];
    if (rows.map((r) => r.city).toSet().length != rows.length) throw const ResponseShapeError();
    return ActiveByCity(instant(m['generatedAt']), List.unmodifiable(rows), CityActivity.parse(m['total'], total: true));
  }
}

/// Connections by town (founder, 7 December 2026): « juste la localisation (la ville) [...] bleu pour les chauffeurs et
/// vert pour les passagers ». How many drivers and passengers connected in each town over the last 30 days. Counts only:
/// no name, no identifier.
/// Blue: drivers who drove a trip in the last 30 days; green: clients who travelled in them; pink: everybody else.
class ConnectionCount {
  const ConnectionCount(this.drivers, this.passengers, this.inactive);
  final int drivers, passengers, inactive;
  int get people => drivers + passengers + inactive;

  factory ConnectionCount.parse(Object? value) {
    final m = exact(value, {'drivers', 'passengers', 'inactive'});
    final d = m['drivers'], p = m['passengers'], i = m['inactive'];
    if (d is! int || p is! int || i is! int || d < 0 || p < 0 || i < 0) throw const ResponseShapeError();
    return ConnectionCount(d, p, i);
  }
}

/// A town on the map: its centre in degrees (Cameroon), never empty.
class CityConnections {
  const CityConnections(this.code, this.label, this.lat, this.lng, this.count);
  final String code, label;
  final double lat, lng;
  final ConnectionCount count;
}

class ConnectionZonesView {
  const ConnectionZonesView(this.generatedAt, this.cities, this.elsewhere, this.unknown, this.total, [this.countFrom]);
  final DateTime generatedAt;
  /// Founder, 13 December 2026: null, or the moment the map was reset (then only the people seen since are counted).
  final DateTime? countFrom;
  final List<CityConnections> cities;
  /// [elsewhere]: in Cameroon, in none of the towns. [unknown]: no town ever sent.
  final ConnectionCount elsewhere, unknown, total;

  /// The server's list holds 27 towns; room to grow, never thousands.
  static const maxCities = 100;
  static final _code = RegExp(r'^[A-Z]{2,16}$');

  factory ConnectionZonesView.parse(Object? value) {
    final reset = value is Map && value.containsKey('countFrom');
    final m = exact(value, {'generatedAt', 'days', 'cities', 'elsewhere', 'unknown', 'total', if (reset) 'countFrom'});
    final cities = m['cities'];
    if (m['days'] != 30 || cities is! List || cities.length > maxCities) throw const ResponseShapeError();
    final seen = <String>{};
    final rows = [
      for (final c in cities) () {
        final f = exact(c, {'code', 'label', 'lat', 'lng', 'drivers', 'passengers', 'inactive'});
        final code = f['code'], label = f['label'], lat = f['lat'], lng = f['lng'];
        if (code is! String || !_code.hasMatch(code) || !seen.add(code) || label is! String || label.trim().isEmpty
            || label.length > 40 || lat is! num || lng is! num || lat < 1.5 || lat > 13.2 || lng < 8.3 || lng > 16.3) {
          throw const ResponseShapeError();
        }
        final count = ConnectionCount.parse({'drivers': f['drivers'], 'passengers': f['passengers'], 'inactive': f['inactive']});
        if (count.people == 0) throw const ResponseShapeError();
        return CityConnections(code, label, lat.toDouble(), lng.toDouble(), count);
      }(),
    ];
    final elsewhere = ConnectionCount.parse(m['elsewhere']), unknown = ConnectionCount.parse(m['unknown']);
    final total = ConnectionCount.parse(m['total']);
    // The total is everybody: the towns, elsewhere and no town.
    final drivers = rows.fold(0, (n, r) => n + r.count.drivers) + elsewhere.drivers + unknown.drivers;
    final passengers = rows.fold(0, (n, r) => n + r.count.passengers) + elsewhere.passengers + unknown.passengers;
    final inactive = rows.fold(0, (n, r) => n + r.count.inactive) + elsewhere.inactive + unknown.inactive;
    if (total.drivers != drivers || total.passengers != passengers || total.inactive != inactive) throw const ResponseShapeError();
    return ConnectionZonesView(instant(m['generatedAt']), List.unmodifiable(rows), elsewhere, unknown, total,
        reset ? instant(m['countFrom']) : null);
  }
}

/// « Places des voyages » (founder, 11 December 2026: « permet aux services d'ajouter le nombre de place d'un véhicule
/// mais c'est éligible que pour les transport transville »). One approved car able to carry more than five passengers:
/// [cityPassengers] are the seats of the approved file (city rides, and voyages while nothing is set), [voyageSeats] those
/// an examiner set for voyages (6 to [maxVoyageSeats], at most 30), or null. No plate, no account.
class VoyageSeatsItem {
  const VoyageSeatsItem(this.applicationId, this.firstName, this.brand, this.model, this.year, this.color,
      this.authorizedTotalCapacity, this.cityPassengers, this.voyageSeats, this.maxVoyageSeats, this.setAt);
  final String applicationId;
  final String? firstName, brand, model, color;
  final int? year, cityPassengers, voyageSeats;
  final int authorizedTotalCapacity, maxVoyageSeats;
  final DateTime? setAt;

  String get car => [brand, model, color, if (year != null) '$year'].whereType<String>().join(' · ');

  static const maxSeats = 30, minSet = 6;

  static VoyageSeatsItem parse(Object? item) {
    final m = exact(item, {'applicationId', 'firstName', 'brand', 'model', 'year', 'color', 'authorizedTotalCapacity',
        'cityPassengers', 'voyageSeats', 'maxVoyageSeats', 'setAt'});
    String? text(Object? v) => v == null ? null : v is String && v.length <= 120 ? v : throw const ResponseShapeError();
    int number(Object? v, int min, int max) => v is int && v >= min && v <= max ? v : throw const ResponseShapeError();
    final year = m['year'];
    if (year != null && (year is! int || year < 1900 || year > 2100)) throw const ResponseShapeError();
    final total = number(m['authorizedTotalCapacity'], 7, 99), max = number(m['maxVoyageSeats'], minSet, maxSeats);
    if (max != (total - 1 < maxSeats ? total - 1 : maxSeats)) throw const ResponseShapeError();
    final city = m['cityPassengers'] == null ? null : number(m['cityPassengers'], 1, 5);
    final voyage = m['voyageSeats'] == null ? null : number(m['voyageSeats'], minSet, max);
    final setAt = m['setAt'] == null ? null : instant(m['setAt']);
    if ((voyage == null) != (setAt == null)) throw const ResponseShapeError();
    return VoyageSeatsItem(uuid(m['applicationId']), text(m['firstName']), text(m['brand']), text(m['model']), year as int?,
        text(m['color']), total, city, voyage, max, setAt);
  }

  static List<VoyageSeatsItem> parseList(Object? value) {
    if (value is! List || value.length > 500) throw const ResponseShapeError();
    final seen = <String>{};
    return List.unmodifiable(value.map((v) {
      final item = parse(v);
      if (!seen.add(item.applicationId)) throw const ResponseShapeError();
      return item;
    }));
  }
}

/// Founder, 18 December 2026 (« Oui, le type seulement »): the six kinds of device, in the server's order
/// (AccountDevices.KINDS), with the words shown. Never a model, a number nor a point.
const deviceKindLabels = <String, String>{
  'iphone_home': 'iPhone, icône d’accueil',
  'iphone_browser': 'iPhone, navigateur',
  'android_store': 'Appli Android (Play Store)',
  'android_home': 'Android, icône d’accueil',
  'android_browser': 'Android, navigateur',
  'computer': 'Ordinateur',
};

/// One kind and how many people opened Ouimoon on it in the 30 days.
class DeviceKindCount {
  const DeviceKindCount(this.kind, this.people);
  final String kind;
  final int people;
  String get label => deviceKindLabels[kind]!;
}

/// The counts (STATISTICS): every kind once, in the server's order, and the people counted once in [people].
class DeviceTotals {
  const DeviceTotals(this.generatedAt, this.kinds, this.people);
  final DateTime generatedAt;
  final List<DeviceKindCount> kinds;
  final int people;

  factory DeviceTotals.parse(Object? value) {
    final m = exact(value, {'generatedAt', 'days', 'kinds', 'people'});
    final kinds = m['kinds'], people = m['people'];
    if (m['days'] != 30 || kinds is! List || kinds.length != deviceKindLabels.length || people is! int || people < 0) {
      throw const ResponseShapeError();
    }
    final rows = [
      for (final (i, k) in kinds.indexed) () {
        final f = exact(k, {'kind', 'people'});
        final n = f['people'];
        if (f['kind'] != deviceKindLabels.keys.elementAt(i) || n is! int || n < 0 || n > people) throw const ResponseShapeError();
        return DeviceKindCount(f['kind'] as String, n);
      }(),
    ];
    // Someone on two kinds counts in each and once in the total: never more than the sum, never less than the largest.
    final sum = rows.fold(0, (n, r) => n + r.people);
    if (people > sum) throw const ResponseShapeError();
    return DeviceTotals(instant(m['generatedAt']), List.unmodifiable(rows), people);
  }
}

/// One kind of an account found by its address, and when it last opened on it.
class DeviceSeen {
  const DeviceSeen(this.kind, this.lastOpenedAt);
  final String kind;
  final DateTime lastOpenedAt;
  String get label => deviceKindLabels[kind]!;
}

/// The search by address (HABILITATIONS): no account, or its kinds newest first (possibly none).
class DeviceSearch {
  const DeviceSearch(this.found, this.devices);
  final bool found;
  final List<DeviceSeen> devices;

  factory DeviceSearch.parse(Object? value) {
    final m = exact(value, {'found', 'devices'});
    final found = m['found'], devices = m['devices'];
    if (found is! bool || devices is! List || devices.length > deviceKindLabels.length || (!found && devices.isNotEmpty)) {
      throw const ResponseShapeError();
    }
    final seen = <String>{};
    final rows = [
      for (final d in devices) () {
        final f = exact(d, {'kind', 'lastOpenedAt'});
        final kind = f['kind'];
        if (kind is! String || !deviceKindLabels.containsKey(kind) || !seen.add(kind)) throw const ResponseShapeError();
        return DeviceSeen(kind, instant(f['lastOpenedAt']));
      }(),
    ];
    for (var i = 1; i < rows.length; i++) {
      if (rows[i].lastOpenedAt.isAfter(rows[i - 1].lastOpenedAt)) throw const ResponseShapeError();
    }
    return DeviceSearch(found, List.unmodifiable(rows));
  }
}

/// Founder, 19 December 2026 (« Les 4 corrections »): one decision on an account, newest first in [AccountSheet.history].
/// [by] is a post label (« Fondateur », « Service client »...), never an address; [reason] is null when it cannot be read.
class AccountDecision {
  const AccountDecision(this.action, this.at, this.by, this.reason);
  final String action, by;
  final DateTime at;
  final String? reason;
  bool get suspends => action == 'suspend';
  factory AccountDecision.parse(Object? value) {
    final m = exact(value, {'action', 'at', 'by', 'reason'});
    final action = m['action'], by = m['by'], reason = m['reason'];
    if (action is! String || !{'suspend', 'lift'}.contains(action) || by is! String || by.isEmpty || by.length > 80) {
      throw const ResponseShapeError();
    }
    if (reason != null && (reason is! String || reason.isEmpty || reason.runes.length > accountReasonMax)) throw const ResponseShapeError();
    return AccountDecision(action, instant(m['at']), by, reason as String?);
  }
}

/// The reason of a suspension or of its lifting: 1 to 300 characters, as the server counts them.
const accountReasonMax = 300;

/// Founder, 19 December 2026: the sheet of one account for the assistance. [state]: active, suspended or closing.
/// [blockedBy]: why this agent may neither suspend nor lift now (SELF, FOUNDER, FOUNDER_DECISION, CLOSING), null when he may.
/// K96: whether the account is the one of Google Play's examiner, or why it cannot be ([blockedBy]).
class ExaminerState {
  const ExaminerState(this.accountId, this.examiner, this.blockedBy, this.changedAt);
  final String accountId;
  final bool examiner;
  final String? blockedBy;
  final DateTime? changedAt;
  static const _blocks = {'SELF', 'TEAM', 'DRIVER', 'NOT_ACTIVE', 'BUSY', 'MONEY'};
  factory ExaminerState.parse(Object? value) {
    final m = exact(value, {'accountId', 'examiner', 'blockedBy', 'changedAt'});
    final on = m['examiner'], blocked = m['blockedBy'], at = m['changedAt'];
    if (on is! bool || (blocked != null && (on || !_blocks.contains(blocked)))) throw const ResponseShapeError();
    return ExaminerState(uuid(m['accountId']), on, blocked as String?, at == null ? null : instant(at));
  }
}

class AccountSheet {
  const AccountSheet(this.accountId, this.state, this.driver, this.team, this.suspension, this.rides, this.voyages, this.payments,
      this.blockedBy, this.history);
  final String accountId, state;
  final bool driver, team;
  final AccountDecision? suspension;
  final int rides, voyages, payments;
  final String? blockedBy;
  final List<AccountDecision> history;
  bool get suspended => state == 'suspended';
  bool get mayDecide => blockedBy == null && state != 'closing';
  factory AccountSheet.parse(Object? value) {
    final m = exact(value, {'accountId', 'state', 'driver', 'team', 'suspension', 'engagements', 'blockedBy', 'history'});
    final state = m['state'], driver = m['driver'], team = m['team'], blocked = m['blockedBy'], history = m['history'];
    if (state is! String || !{'active', 'suspended', 'closing'}.contains(state) || driver is! bool || team is! bool) {
      throw const ResponseShapeError();
    }
    if (blocked != null && (blocked is! String || !{'SELF', 'FOUNDER', 'FOUNDER_DECISION', 'CLOSING'}.contains(blocked))) {
      throw const ResponseShapeError();
    }
    final e = exact(m['engagements'], {'rides', 'voyages', 'payments'});
    int count(Object? n) => n is int && n >= 0 && n <= 100000 ? n : throw const ResponseShapeError();
    if (history is! List || history.length > 10) throw const ResponseShapeError();
    final decisions = List<AccountDecision>.unmodifiable(history.map(AccountDecision.parse));
    final suspension = m['suspension'] == null ? null : AccountDecision.parse(m['suspension']);
    // A decision in force only while suspended, and always a suspension.
    if ((suspension != null) != (state == 'suspended' && decisions.isNotEmpty && decisions.first.suspends)) throw const ResponseShapeError();
    if (suspension != null && !suspension.suspends) throw const ResponseShapeError();
    return AccountSheet(uuid(m['accountId']), state, driver, team, suspension, count(e['rides']), count(e['voyages']),
        count(e['payments']), blocked as String?, decisions);
  }
}

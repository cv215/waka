/// Strict readings of the administration responses. Anything unexpected is refused, never guessed.
library;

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
/// PROMOTIONS (launch offers).
const adminFunctions = {'ADMISSION', 'ASSISTANCE', 'FINANCE', 'AUDIT', 'HABILITATIONS', 'PRIVACY', 'TEAM', 'STATISTICS', 'MEDIA',
    'PROMOTIONS'};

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
};
const staffLevels = {'CHEF', 'MEMBRE'};
final emailPattern = RegExp(r'^[^\s@]{1,64}@[^\s@]{1,190}\.[^\s@]{2,63}$');

String? _optionalEmail(Object? value) {
  if (value == null) return null;
  if (value is! String || value.length > 254 || !emailPattern.hasMatch(value)) throw const ResponseShapeError();
  return value;
}

/// One person of the team. [post] is SUPER_ADMIN for the super administrator, who has no level and is never manageable.
class TeamMember {
  const TeamMember(this.accountId, this.email, this.post, this.level, this.since, this.secondFactorActive,
      this.lastAdminSessionAt, this.you, this.manageable);
  final String accountId, post;
  final String? email, level;
  final DateTime? since, lastAdminSessionAt;
  final bool secondFactorActive, you, manageable;
  bool get superAdmin => post == 'SUPER_ADMIN';
  factory TeamMember.parse(Object? value) {
    final m = exact(value, {'accountId', 'email', 'post', 'level', 'since', 'secondFactorActive', 'lastAdminSessionAt', 'you',
      'manageable'});
    final post = m['post'], level = m['level'];
    final superAdmin = post == 'SUPER_ADMIN';
    if (!(superAdmin || staffPosts.containsKey(post)) || (superAdmin ? level != null : !staffLevels.contains(level)) ||
        m['secondFactorActive'] is! bool || m['you'] is! bool || m['manageable'] is! bool ||
        (superAdmin && m['manageable'] == true)) {
      throw const ResponseShapeError();
    }
    return TeamMember(uuid(m['accountId']), _optionalEmail(m['email']), post as String, level as String?,
        optionalInstant(m['since']), m['secondFactorActive'] as bool, optionalInstant(m['lastAdminSessionAt']), m['you'] as bool,
        m['manageable'] as bool);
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
  String get label => post == 'SUPPLEANT' ? staffPosts[post]! : '${staffPosts[post]} · ${level == 'CHEF' ? 'responsable' : 'membre'}';
  @override
  bool operator ==(Object other) => other is AssignablePost && other.post == post && other.level == level;
  @override
  int get hashCode => Object.hash(post, level);
}

class TeamView {
  const TeamView(this.members, this.invitations, this.assignable);
  final List<TeamMember> members;
  final List<TeamInvitation> invitations;
  final List<AssignablePost> assignable;
  factory TeamView.parse(Object? value) {
    final m = exact(value, {'members', 'invitations', 'assignable'});
    final members = m['members'], invitations = m['invitations'], assignable = m['assignable'];
    if (members is! List || members.length > 500 || invitations is! List || invitations.length > 200 ||
        assignable is! List || assignable.length > 40) {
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
  static List<WorkItem> parseList(Object? value) {
    if (value is! List || value.length > 50) throw const ResponseShapeError();
    return List.unmodifiable(value.map((item) {
      final m = exact(item, {'applicationId', 'requestedCategory', 'version', 'submittedAt'});
      if (!{'taxi', 'private'}.contains(m['requestedCategory']) || m['version'] is! int) throw const ResponseShapeError();
      return WorkItem(uuid(m['applicationId']), m['requestedCategory'] as String, m['version'] as int, instant(m['submittedAt']));
    }));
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
  });
  final String applicationId, category, state;
  final int version;
  final Map<String, Object?> vehicle;
  final List<String> missingVehicleFields;
  /// view -> file id of the current photo.
  final Map<String, String> photos;
  final List<Requirement> requirements;
  final int decisionCount;
  /// What the candidate said about each missing piece when sending: 'absent' (he does not have it) or 'unable'.
  final Map<String, String> declarations;

  bool get hasRequirementToConfirm => requirements.any((r) => !r.established);

  factory Detail.parse(Object? value) {
    // 'declarations' arrived on 4 December 2026; an older server answer without it is still read.
    final m = exact(value, {'application', 'submittedAt', 'photos', 'requirements', 'decisions',
        if (value is Map && value.containsKey('declarations')) 'declarations'});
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
    );
  }
}

/// One element the agent judged: a photo view or a document.
class Review {
  Review({required this.label, required this.id, required this.isPhoto, this.view});
  final String label, id;
  final bool isPhoto;
  final String? view;
  String? result;
  String reason = '';

  bool get valid => result == 'acceptable' || (result == 'to_correct' && reasonPattern.hasMatch(reason));
  Map<String, Object?> toJson() => isPhoto
      ? {'view': view, 'fileId': id, 'result': result, 'reasonCode': result == 'to_correct' ? reason : null}
      : {'documentId': id, 'result': result, 'reasonCode': result == 'to_correct' ? reason : null};
}

DateTime? optionalInstant(Object? value) => value == null ? null : instant(value);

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
  static List<GrantView> parseList(Object? value) {
    if (value is! List || value.length > 200) throw const ResponseShapeError();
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
const incidentDecisionLabels = {
  'no_action': 'Sans suite',
  'refund_review': 'Remboursement à étudier (finance)',
  'driver_warning': 'Avertissement au chauffeur',
  'account_review': 'Revue du compte',
};

/// What the agent reads instead of the server's codes.
const incidentCategoryLabels = {
  'no_show_dispute': 'Absence contestée',
  'safety': 'Sécurité',
  'behaviour': 'Comportement',
  'payment': 'Paiement',
  'vehicle': 'Véhicule',
  'other': 'Autre',
};
/// The title of an incident in a work list: short enough for a small phone.
const incidentTitles = {
  'no_show_dispute': 'Absence contestée',
  'safety': 'Incident de sécurité',
  'behaviour': 'Comportement signalé',
  'payment': 'Problème de paiement',
  'vehicle': 'Problème de véhicule',
  'other': 'Autre incident',
};
const incidentStateLabels = {'open': 'À décider', 'decided': 'Décidé', 'contested': 'Contesté'};

/// An incident as ASSISTANCE sees it (K30): roles and texts, never the parties' identities.
class AdminIncident {
  const AdminIncident(this.incidentId, this.category, this.state, this.version, this.messages, this.createdAt);
  final String incidentId, category, state;
  final int version;
  final DateTime createdAt;
  /// (authorRole, kind, decision, text)
  final List<(String, String, String?, String?)> messages;
  factory AdminIncident.parse(Object? value) {
    final m = exact(value, {'incidentId', 'reservationId', 'category', 'state', 'version', 'viewerRole', 'createdAt', 'messages',
      'idempotentReplay'});
    final messages = m['messages'];
    if (!{'no_show_dispute', 'safety', 'behaviour', 'payment', 'vehicle', 'other'}.contains(m['category']) ||
        !{'open', 'decided', 'contested'}.contains(m['state']) || m['version'] is! int || m['viewerRole'] != 'assistance' ||
        messages is! List || messages.isEmpty) {
      throw const ResponseShapeError();
    }
    uuid(m['reservationId']);
    final createdAt = instant(m['createdAt']);
    return AdminIncident(uuid(m['incidentId']), m['category'] as String, m['state'] as String, m['version'] as int,
        List.unmodifiable(messages.map((item) {
          final x = exact(item, {'kind', 'authorRole', 'decision', 'reasonCode', 'text', 'at'});
          if (!{'client', 'driver', 'assistance'}.contains(x['authorRole']) || x['kind'] is! String ||
              (x['text'] != null && x['text'] is! String) || (x['decision'] != null && !incidentDecisionLabels.containsKey(x['decision']))) {
            throw const ResponseShapeError();
          }
          return (x['authorRole'] as String, x['kind'] as String, x['decision'] as String?, x['text'] as String?);
        })), createdAt);
  }
  static List<AdminIncident> parseList(Object? value) {
    if (value is! List || value.length > 100) throw const ResponseShapeError();
    return List.unmodifiable(value.map(AdminIncident.parse));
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

/// K43: a launch offer as PROMOTIONS sees it. Ouimoon pays the discounts from [budgetXaf]; [spentXaf] counts those
/// reserved or used. Every number is checked against the others.
class PromotionView {
  const PromotionView(this.id, this.kind, this.code, this.label, this.discountKind, this.discountValue, this.maxDiscountXaf,
      this.ridesPerClient, this.maxUses, this.budgetXaf, this.spentXaf, this.uses, this.startsAt, this.endsAt, this.state,
      this.createdAt);
  final String id, kind, label, discountKind, state;
  final String? code;
  final int discountValue, maxDiscountXaf, ridesPerClient, budgetXaf, spentXaf, uses;
  final int? maxUses;
  final DateTime startsAt, endsAt, createdAt;

  static List<PromotionView> parseList(Object? value) {
    if (value is! List || value.length > 100) throw const ResponseShapeError();
    return List.unmodifiable(value.map(PromotionView.parse));
  }

  factory PromotionView.parse(Object? value) {
    final m = exact(value, {'id', 'kind', 'code', 'label', 'discountKind', 'discountValue', 'maxDiscountXaf', 'ridesPerClient',
      'maxUses', 'budgetXaf', 'spentXaf', 'uses', 'startsAt', 'endsAt', 'state', 'createdAt'});
    int n(String k) => m[k] is int ? m[k] as int : throw const ResponseShapeError();
    final kind = m['kind'], code = m['code'], label = m['label'], discountKind = m['discountKind'], state = m['state'], maxUses = m['maxUses'];
    final p = PromotionView(uuid(m['id']), kind is String ? kind : '', code is String ? code : null, label is String ? label : '',
        discountKind is String ? discountKind : '', n('discountValue'), n('maxDiscountXaf'), n('ridesPerClient'),
        maxUses == null ? null : maxUses is int ? maxUses : throw const ResponseShapeError(), n('budgetXaf'), n('spentXaf'), n('uses'),
        instant(m['startsAt']), instant(m['endsAt']), state is String ? state : '', instant(m['createdAt']));
    if (!{'code', 'first_rides'}.contains(p.kind) || (p.kind == 'code') != (code is String && RegExp(r'^[A-Z0-9]{4,20}$').hasMatch(code)) ||
        (p.kind != 'code' && code != null) || p.label.isEmpty || p.label.length > 80 || !{'percent', 'amount'}.contains(p.discountKind) ||
        !{'active', 'paused', 'ended'}.contains(p.state) || p.ridesPerClient < 1 || p.ridesPerClient > 10 || p.spentXaf < 0 ||
        p.spentXaf > p.budgetXaf || p.uses < 0 || !p.endsAt.isAfter(p.startsAt)) {
      throw const ResponseShapeError();
    }
    return p;
  }
}

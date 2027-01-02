import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'chat_pictures.dart' show ChatPicture;
import 'commercials_models.dart';
import 'contact_number.dart' show ContactNumber;
import 'controls_models.dart';
import 'device_client_none.dart' if (dart.library.js_interop) 'device_client_web.dart' as device;
import 'driver_withdrawals.dart';
import 'expired_papers_page.dart' show ExpiredCarPaper;
import 'filed_documents.dart';
import 'incident_context.dart';
import 'lost_item_returns.dart' show AdminReturn;
import 'models.dart';
import 'money_controls.dart' show MoneyControls;
import 'overview_models.dart';
import 'provider_rates.dart';
import 'live_fleet.dart';
import 'people.dart';
import 'silent_arrivals.dart' show SilentRide;
import 'staff_notices.dart' show NoticeSettings, StaffNoticePage;
import 'support_mail.dart';
import 'team_chat.dart' show ChatHome, ChatMessage, ChatPage;

/// Refusal or failure of one call; [code] is the server's safe code when one was given.
class ApiProblem implements Exception {
  const ApiProblem(this.status, this.code, {this.retryAfter});
  final int status;
  final String? code;
  /// The wait the server asks for in Retry-After, in whole seconds; null when it gave none or one unreadable.
  final Duration? retryAfter;
  /// Network failure or unreadable answer: the outcome of a command is unknown.
  bool get uncertain => status == 0;
  @override
  String toString() => 'ApiProblem($status, $code)';
}

/// Calls the WAKA API from the browser. Proofs are sent in headers only; nothing is stored here.
class AdminApi {
  /// [deviceClient]: the browser client that carries the trusted-device cookie (tests give their own).
  AdminApi(this.baseUri, {http.Client? client, http.Client? deviceClient})
      : _client = client ?? http.Client(),
        _device = deviceClient ?? (client == null ? device.deviceClient() : null) {
    final local = baseUri.scheme == 'http' && {'localhost', '127.0.0.1'}.contains(baseUri.host);
    if (!(local || baseUri.scheme == 'https') || baseUri.path.isNotEmpty && baseUri.path != '/') {
      throw ArgumentError('ADMIN_API_BASE_REFUSED');
    }
  }
  final Uri baseUri;
  final http.Client _client;
  final http.Client? _device;
  /// « Rester connecté sur cet appareil » exists only in a browser.
  bool get remembersDevices => _device != null;
  static const _timeout = Duration(seconds: 10);

  /// E-mail address and password (K41, founder, 4 December 2026): the client session; the second factor still follows.
  /// No idempotency key: the password is sent once and never kept.
  Future<ClientSession> emailSession(String email, String password, String clientRef) async => ClientSession.parse(
      await _json('POST', '/api/v1/auth/email-sessions', 200,
          body: {'email': email, 'password': password, 'clientInstanceRef': clientRef}));

  /// « Mot de passe oublié » : a 6-digit code to the address; the same answer for an unknown address.
  Future<String> passwordReset(String email, String clientRef) async {
    final value = exact(await _json('POST', '/api/v1/auth/password-resets', 202,
        body: {'email': email, 'clientInstanceRef': clientRef}), {'resetId'});
    return uuid(value['resetId']);
  }

  /// The code and the new password together open the client session; every other session of the account ends.
  Future<ClientSession> confirmPasswordReset(String resetId, String code, String password, String clientRef) async =>
      ClientSession.parse(await _json('POST', '/api/v1/auth/password-resets/${uuid(resetId)}/verifications', 200,
          body: {'code': code, 'password': password, 'clientInstanceRef': clientRef}));

  /// Google sign-in (founder, 3 December 2026): the same client session as an e-mail sign-in; the second factor still follows.
  Future<ClientSession> googleSession(String idToken, String clientRef) async => ClientSession.parse(
      await _json('POST', '/api/v1/auth/google-sessions', 200, body: {'idToken': idToken, 'clientInstanceRef': clientRef}));

  Future<Enrollment> enroll(ClientSession session, String clientRef) async => Enrollment.parse(
      await _json('POST', '/api/v1/admin/second-factor/enrollments', 201, session: session, clientRef: clientRef));

  Future<void> confirmFactor(ClientSession session, String clientRef, String code) =>
      _json('POST', '/api/v1/admin/second-factor/confirmations', 204,
          session: session, clientRef: clientRef, body: {'code': code});

  Future<AdminSession> openAdmin(ClientSession session, String clientRef, String code) async => AdminSession.parse(
      await _json('POST', '/api/v1/admin/sessions', 201, session: session, clientRef: clientRef, body: {'code': code}));

  Future<void> closeAdmin(ClientSession session, String clientRef, AdminSession admin) =>
      _json('POST', '/api/v1/admin/sessions/current/revocations', 204, session: session, clientRef: clientRef, admin: admin);

  /// Ends the sign-in session itself, so a token left behind after logout is worthless.
  Future<void> closeClient(ClientSession session, String clientRef, String key) =>
      _json('POST', '/api/v1/auth/sessions/${uuid(session.sessionId)}/revocations', 204, session: session, clientRef: clientRef, key: key);

  /// Founder, 4 December 2026: « faut me laisser connecté depuis mes appareils de confiance ». Right after a full
  /// sign-in, this browser is trusted: the server sets an HttpOnly cookie that this page can neither read nor send
  /// anywhere else.
  Future<void> trustDevice(ClientSession session, String clientRef, AdminSession admin) async {
    final response = await _send('POST', _devices, session: session, clientRef: clientRef, admin: admin, through: _device);
    _empty(response, 201);
  }

  /// From the cookie alone: a new sign-in session and administrative session. 401: no trusted device here.
  Future<(ClientSession, AdminSession)> resumeDevice(String clientRef) async {
    final m = exact(await _json('POST', '$_devices/resumptions', 200, body: {'clientInstanceRef': clientRef}, through: _device),
        {'session', 'admin'});
    return (ClientSession.parse(m['session']), AdminSession.parse(m['admin']));
  }

  /// « Se déconnecter »: this browser is no longer trusted and its cookie is erased.
  Future<void> forgetDevice() async => _empty(await _send('POST', '$_devices/current/revocations', through: _device), 204);

  Future<List<TrustedDevice>> devices(ClientSession session, String clientRef, AdminSession admin) async =>
      TrustedDevice.parseList(await _json('GET', _devices, 200, session: session, clientRef: clientRef, admin: admin, through: _device));

  Future<void> untrustDevice(ClientSession session, String clientRef, AdminSession admin, String deviceId) async => _empty(
      await _send('POST', '$_devices/${uuid(deviceId)}/revocations', session: session, clientRef: clientRef, admin: admin, through: _device),
      204);

  static const _devices = '/api/v1/admin/trusted-devices';

  void _empty(http.Response response, int expected) {
    if (response.statusCode != expected) throw _problem(response);
    if (response.headers['cache-control'] != 'no-store') throw const ApiProblem(0, null);
  }

  /// The first page of the queue, oldest first.
  Future<List<WorkItem>> workItems(ClientSession session, String clientRef, AdminSession admin) async =>
      (await workItemsPage(session, clientRef, admin)).$1;

  /// A page of the queue; [after] is the cursor the previous page gave.
  Future<(List<WorkItem>, String?)> workItemsPage(ClientSession session, String clientRef, AdminSession admin,
      {String? after}) async {
    if (after != null) pageCursor(after);
    return WorkItem.parsePage(await _json('GET',
        '/api/v1/admin/work-items?category=admission${after == null ? '' : '&after=$after'}', 200,
        session: session, clientRef: clientRef, admin: admin));
  }

  /// The agent's own driver file, without the administrative proof: what any candidate may read of his own.
  Future<OwnApplication> ownApplication(ClientSession session, String clientRef) async => OwnApplication.parse(
      await _json('GET', '/api/v1/me/driver-application', 200, session: session, clientRef: clientRef));

  /// Founder, 13 December 2026: the approved drivers, a page at a time, or one driver by his account identifier.
  Future<ApprovedDriversPage> approvedDrivers(ClientSession session, String clientRef, AdminSession admin,
      {String? after, String? account}) async {
    if (after != null) pageCursor(after);
    if (account != null) uuid(account);
    final query = [if (after != null) 'after=$after', if (account != null) 'account=$account'].join('&');
    return ApprovedDriversPage.parse(await _json('GET', '/api/v1/admin/approved-drivers${query.isEmpty ? '' : '?$query'}', 200,
        session: session, clientRef: clientRef, admin: admin));
  }

  /// The withdrawal requests waiting, then the latest decided.
  Future<List<Withdrawal>> withdrawals(ClientSession session, String clientRef, AdminSession admin) async =>
      Withdrawal.parseList(await _json('GET', '/api/v1/admin/driver-withdrawals', 200,
          session: session, clientRef: clientRef, admin: admin, maxBytes: 262144));

  /// Asks to withdraw an approved driver; the same [key] makes a second click harmless.
  Future<Withdrawal> requestWithdrawal(ClientSession session, String clientRef, AdminSession admin, String applicationId,
      String key, String reasonCode, String details) async {
    uuid(applicationId); uuid(key);
    final text = details.trim();
    if (!withdrawalReasons.containsKey(reasonCode) || text.isEmpty || text.runes.length > 500) throw const ApiProblem(400, null);
    final response = await _send('POST', '/api/v1/admin/driver-withdrawals', session: session, clientRef: clientRef, admin: admin,
        body: {'applicationId': applicationId, 'key': key, 'reasonCode': reasonCode, 'details': text});
    final withdrawal = Withdrawal.parse(_accepted(response, {200}));
    if (withdrawal.applicationId != applicationId) throw const ResponseShapeError();
    return withdrawal;
  }

  /// Accepts ([refusal] null) or refuses a withdrawal with its reason.
  Future<Withdrawal> decideWithdrawal(ClientSession session, String clientRef, AdminSession admin, String withdrawalId,
      {String? refusal}) async {
    uuid(withdrawalId);
    if (refusal != null && !withdrawalRefusals.containsKey(refusal)) throw const ApiProblem(400, null);
    final response = await _send('POST', '/api/v1/admin/driver-withdrawals/$withdrawalId/${refusal == null ? 'accept' : 'refuse'}',
        session: session, clientRef: clientRef, admin: admin, body: refusal == null ? <String, Object?>{} : {'reason': refusal});
    final withdrawal = Withdrawal.parse(_accepted(response, {200}));
    if (withdrawal.withdrawalId != withdrawalId || withdrawal.state != (refusal == null ? 'accepted' : 'refused')) {
      throw const ResponseShapeError();
    }
    return withdrawal;
  }

  /// Founder, 13 December 2026, SUPPORT_MAIL: the conversations of assistance@ouimoon.com, the latest first, 50 at a time.
  Future<MailInbox> supportThreads(ClientSession session, String clientRef, AdminSession admin, {String? before}) async {
    if (before != null && !mailCursor.hasMatch(before)) throw const ApiProblem(400, null);
    return MailInbox.parse(await _json('GET', '/api/v1/admin/support-mail/threads${before == null ? '' : '?before=$before'}', 200,
        session: session, clientRef: clientRef, admin: admin, maxBytes: 262144));
  }

  /// One conversation; the server writes the reading to the journal. The texts are plain text, never HTML.
  Future<MailConversation> supportConversation(ClientSession session, String clientRef, AdminSession admin, String threadId) async {
    final conversation = MailConversation.parse(await _json('GET', '/api/v1/admin/support-mail/threads/${uuid(threadId)}', 200,
        session: session, clientRef: clientRef, admin: admin, maxBytes: 16 * 1024 * 1024));
    if (conversation.thread.id != threadId) throw const ResponseShapeError();
    return conversation;
  }

  /// Answers the conversation, always to the address it came from. The same [key] makes a second click harmless.
  Future<MailSent> supportReply(ClientSession session, String clientRef, AdminSession admin, String threadId, String key,
      String text) async {
    uuid(threadId); uuid(key);
    if (!mailTextAccepted(text)) throw const ApiProblem(400, null);
    final response = await _send('POST', '/api/v1/admin/support-mail/threads/$threadId/replies', session: session,
        clientRef: clientRef, admin: admin, body: {'key': key, 'text': text});
    final sent = MailSent.parse(_accepted(response, {200}));
    if (sent.threadId != threadId) throw const ResponseShapeError();
    return sent;
  }

  /// Writes first to an address; the server opens a new conversation for it.
  Future<MailSent> supportCompose(ClientSession session, String clientRef, AdminSession admin, String key, String to,
      String subject, String text) async {
    uuid(key);
    if (!mailAddressAccepted(to) || !mailSubjectAccepted(subject) || !mailTextAccepted(text)) throw const ApiProblem(400, null);
    final response = await _send('POST', '/api/v1/admin/support-mail/messages', session: session, clientRef: clientRef,
        admin: admin, body: {'key': key, 'to': to.trim(), 'subject': subject.trim(), 'text': text});
    return MailSent.parse(_accepted(response, {200}));
  }

  /// An attachment, read only on request (written to the journal): an image or a PDF whose first bytes match its type.
  Future<Uint8List> supportAttachment(ClientSession session, String clientRef, AdminSession admin, MailAttachment attachment) async {
    final response = await _send('GET', '/api/v1/admin/support-mail/attachments/${uuid(attachment.id)}', session: session,
        clientRef: clientRef, admin: admin, accept: '${attachment.type}, application/problem+json', timeout: const Duration(minutes: 1));
    if (response.statusCode != 200) throw _problem(response);
    final bytes = response.bodyBytes;
    if (response.headers['content-type'] != attachment.type || bytes.length != attachment.size || !mailBytesMatch(attachment.type, bytes)) {
      throw const ApiProblem(0, null);
    }
    return bytes;
  }

  /// Who reads the mailbox, as this person may change it (the founder: the whole team; the chief: his service).
  Future<MailAccess> supportAccess(ClientSession session, String clientRef, AdminSession admin) async =>
      MailAccess.parse(await _json('GET', '/api/v1/admin/support-mail/access', 200, session: session, clientRef: clientRef,
          admin: admin, maxBytes: 262144));

  Future<MailAccessMember> supportGrant(ClientSession session, String clientRef, AdminSession admin, String accountId) async {
    uuid(accountId);
    final response = await _send('POST', '/api/v1/admin/support-mail/access', session: session, clientRef: clientRef, admin: admin,
        body: {'accountId': accountId});
    final member = MailAccessMember.parse(_accepted(response, {200}));
    if (member.accountId != accountId || member.grantId == null) throw const ResponseShapeError();
    return member;
  }

  Future<void> supportRevoke(ClientSession session, String clientRef, AdminSession admin, String grantId) async => _empty(
      await _send('POST', '/api/v1/admin/support-mail/access/${uuid(grantId)}/revocations', session: session, clientRef: clientRef,
          admin: admin, body: <String, Object?>{}), 204);

  Future<Detail> detail(ClientSession session, String clientRef, AdminSession admin, String applicationId) async =>
      Detail.parse(await _json('GET', '/api/v1/admin/driver-applications/${uuid(applicationId)}', 200,
          session: session, clientRef: clientRef, admin: admin, maxBytes: 131072));

  /// A photo or document image of the file under examination; every read is audited by the server.
  Future<Uint8List> image(ClientSession session, String clientRef, AdminSession admin, {required bool photo,
      required String id}) async {
    final path = photo ? '/api/v1/admin/private-files/${uuid(id)}/content' : '/api/v1/admin/driver-documents/${uuid(id)}/content';
    final response = await _send('GET', path, session: session, clientRef: clientRef, admin: admin);
    if (response.statusCode != 200) throw _problem(response);
    final bytes = response.bodyBytes;
    if (response.headers['content-type'] != 'image/jpeg' || bytes.length < 3 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
      throw const ApiProblem(0, null);
    }
    return bytes;
  }

  /// A38: [key] stays the same when the agent retries after a lost answer.
  Future<Map<String, dynamic>> decide(ClientSession session, String clientRef, AdminSession admin, String applicationId,
      String key, Map<String, Object?> decision) async {
    final value = await _json('POST', '/api/v1/admin/driver-applications/${uuid(applicationId)}/decisions', 201,
        session: session, clientRef: clientRef, admin: admin, key: key, body: decision);
    if (value is! Map<String, dynamic> || value['applicationId'] != applicationId) throw const ApiProblem(0, null);
    return value;
  }

  Future<List<GrantView>> grants(ClientSession session, String clientRef, AdminSession admin) async =>
      GrantView.parseList(await _json('GET', '/api/v1/admin/grants', 200,
          session: session, clientRef: clientRef, admin: admin, maxBytes: 1048576));

  /// K19: an identical active grant comes back unchanged (200) instead of a second one (201).
  Future<GrantView> grant(ClientSession session, String clientRef, AdminSession admin, String accountId,
      String function, String reasonCode) async {
    if (!adminFunctions.contains(function) || !reasonPattern.hasMatch(reasonCode)) throw const ApiProblem(400, null);
    final response = await _send('POST', '/api/v1/admin/grants', session: session, clientRef: clientRef, admin: admin,
        body: {'accountId': uuid(accountId), 'function': function, 'reasonCode': reasonCode});
    return GrantView.parse(_accepted(response, {200, 201}));
  }

  Future<GrantView> revoke(ClientSession session, String clientRef, AdminSession admin, String grantId,
      String reasonCode) async {
    if (!reasonPattern.hasMatch(reasonCode)) throw const ApiProblem(400, null);
    return GrantView.parse(await _json('POST', '/api/v1/admin/grants/${uuid(grantId)}/revocations', 200,
        session: session, clientRef: clientRef, admin: admin, body: {'reasonCode': reasonCode}));
  }

  /// K42: the team as the viewer may see it, and the posts the viewer may give.
  Future<TeamView> team(ClientSession session, String clientRef, AdminSession admin) async =>
      TeamView.parse(await _json('GET', '/api/v1/admin/team', 200, session: session, clientRef: clientRef, admin: admin,
          maxBytes: 262144));

  /// The person opens an Ouimoon account with this address; the e-mail carries no link and no code. A prospector (K119) has his
  /// account already, and receives a code for the town [city] or the one of [commercialId], somebody who had none.
  Future<TeamInvitation> invite(ClientSession session, String clientRef, AdminSession admin, String email, AssignablePost post,
      {String? city, String? commercialId}) async {
    if (!emailPattern.hasMatch(email) || email.length > 254) throw const ApiProblem(400, 'EMAIL_INVALID');
    return TeamInvitation.parse(await _json('POST', '/api/v1/admin/team/invitations', 201, session: session, clientRef: clientRef,
        admin: admin, body: {'email': email, 'post': post.post, 'level': post.level, 'city': ?city,
          if (commercialId != null) 'commercialId': uuid(commercialId)}));
  }

  Future<TeamInvitation> cancelInvitation(ClientSession session, String clientRef, AdminSession admin, String invitationId) async =>
      TeamInvitation.parse(await _json('POST', '/api/v1/admin/team/invitations/${uuid(invitationId)}/cancellations', 200,
          session: session, clientRef: clientRef, admin: admin));

  Future<TeamMember> changePost(ClientSession session, String clientRef, AdminSession admin, String accountId,
      AssignablePost post, {String? city}) async => TeamMember.parse(await _json('POST', '/api/v1/admin/team/members/${uuid(accountId)}/post-changes',
      200, session: session, clientRef: clientRef, admin: admin, body: {'post': post.post, 'level': post.level, 'city': ?city}));

  /// K119: every access of the member ends at once with his session, or the same ones come back.
  Future<TeamMember> pauseMember(ClientSession session, String clientRef, AdminSession admin, String accountId, {required bool pause}) async =>
      TeamMember.parse(await _json('POST', '/api/v1/admin/team/members/${uuid(accountId)}/pauses', 200, session: session,
          clientRef: clientRef, admin: admin, body: {'action': pause ? 'pause' : 'resume'}));

  /// K119, the founder only: what a post opens from now on. Without [save], only who would gain or lose an access.
  Future<PostSetting> setPost(ClientSession session, String clientRef, AdminSession admin, AssignablePost post, Iterable<String> functions,
      {required bool save}) async {
    if (functions.isEmpty || !functions.every(adminFunctions.contains)) throw const ApiProblem(400, null);
    final setting = PostSetting.parse(await _json('POST', '/api/v1/admin/team/posts', 200, session: session, clientRef: clientRef, admin: admin,
        body: {'post': post.post, 'level': post.level, 'functions': functions.join(','), 'save': '$save'}));
    if (setting.post.post != post || setting.saved != save) throw const ResponseShapeError();
    return setting;
  }

  Future<TeamMember> removeMember(ClientSession session, String clientRef, AdminSession admin, String accountId) async =>
      TeamMember.parse(await _json('POST', '/api/v1/admin/team/members/${uuid(accountId)}/removals', 200,
          session: session, clientRef: clientRef, admin: admin));

  /// A41: newest first; [cursor] is the id of the last entry already shown.
  Future<List<AuditEntry>> audit(ClientSession session, String clientRef, AdminSession admin,
      {String? objectType, String? objectId, int? cursor, int limit = 50}) async {
    final safe = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
    if (objectType != null && !safe.hasMatch(objectType) || objectId != null && !safe.hasMatch(objectId) ||
        cursor != null && cursor < 1 || limit < 1 || limit > 100) {
      throw const ApiProblem(400, null);
    }
    final query = [
      if (objectType != null) 'objectType=$objectType',
      if (objectId != null) 'objectId=$objectId',
      if (cursor != null) 'cursor=$cursor',
      'limit=$limit',
    ].join('&');
    return AuditEntry.parseList(await _json('GET', '/api/v1/admin/audit?$query', 200,
        session: session, clientRef: clientRef, admin: admin, maxBytes: 131072));
  }

  Future<List<PrivacyItem>> privacyRequests(ClientSession session, String clientRef, AdminSession admin) async =>
      PrivacyItem.parseList(await _json('GET', '/api/v1/admin/privacy-requests', 200,
          session: session, clientRef: clientRef, admin: admin, maxBytes: 262144));

  /// Where to answer an open request (22 December 2026); null when the account has no address. The server writes the
  /// reading to the journal.
  Future<String?> privacyContact(ClientSession session, String clientRef, AdminSession admin, String requestId) async {
    final m = exact(await _json('GET', '/api/v1/admin/privacy-requests/${uuid(requestId)}/contact', 200,
        session: session, clientRef: clientRef, admin: admin), {'requestId', 'email'});
    final email = m['email'];
    if (m['requestId'] != requestId || (email != null && (email is! String || email.isEmpty || email.length > 254))) {
      throw const ResponseShapeError();
    }
    return email as String?;
  }

  Future<PrivacyItem> closePrivacyRequest(ClientSession session, String clientRef, AdminSession admin, String requestId,
      String outcome, String reasonCode) async {
    if (!{'completed', 'refused'}.contains(outcome) || !reasonPattern.hasMatch(reasonCode)) throw const ApiProblem(400, null);
    return PrivacyItem.parse(await _json('POST', '/api/v1/admin/privacy-requests/${uuid(requestId)}/closures', 200,
        session: session, clientRef: clientRef, admin: admin, body: {'outcome': outcome, 'reasonCode': reasonCode}));
  }

  /// K46 (founder, 5 December 2026): a deletion asked by e-mail, outside the app. Ouimoon sends a 6-digit code to the
  /// address typed, or, when no account uses it, a note saying so: the same answer here either way.
  Future<EmailDeletionStarted> startEmailDeletion(ClientSession session, String clientRef, AdminSession admin, String email) async {
    final address = email.trim();
    if (address.isEmpty || address.length > 254 || !address.contains('@')) throw const ApiProblem(400, 'EMAIL_INVALID');
    return EmailDeletionStarted.parse(await _json('POST', '/api/v1/admin/email-deletions', 202,
        session: session, clientRef: clientRef, admin: admin, body: {'email': address}));
  }

  /// The code the person sent back. Sending it back gives up the small balance written in its e-mail, never anything the
  /// agent types: the person's own proof (second review of 5 December 2026).
  Future<EmailDeletionOutcome> confirmEmailDeletion(ClientSession session, String clientRef, AdminSession admin, String requestId,
      String code) async {
    if (!RegExp(r'^[0-9]{6}$').hasMatch(code)) throw const ApiProblem(400, 'CODE_FORMAT');
    return EmailDeletionOutcome.parse(await _json('POST', '/api/v1/admin/email-deletions/${uuid(requestId)}/verifications', 200,
        session: session, clientRef: clientRef, admin: admin, body: {'code': code}));
  }

  Future<List<LockedVoyage>> lockedVoyages(ClientSession session, String clientRef, AdminSession admin) async =>
      LockedVoyage.parseList(await _json('GET', '/api/v1/admin/locked-voyages', 200, session: session, clientRef: clientRef, admin: admin));

  /// K86 (founder, 22 December 2026): who drives a blocked voyage, to open their sheet; each reading is in the journal.
  Future<String> lockedVoyageDriver(ClientSession session, String clientRef, AdminSession admin, String voyageId) async {
    final m = exact(await _json('GET', '/api/v1/admin/locked-voyages/${uuid(voyageId)}/driver', 200,
        session: session, clientRef: clientRef, admin: admin), {'voyageId', 'accountId'});
    if (m['voyageId'] != voyageId) throw const ResponseShapeError();
    return uuid(m['accountId']);
  }

  Future<LockedVoyage> unlockVoyage(ClientSession session, String clientRef, AdminSession admin, String voyageId, String reasonCode) async {
    if (!reasonPattern.hasMatch(reasonCode)) throw const ApiProblem(400, null);
    return LockedVoyage.parse(await _json('POST', '/api/v1/admin/voyages/${uuid(voyageId)}/boarding-unlocks', 200,
        session: session, clientRef: clientRef, admin: admin, body: {'reasonCode': reasonCode}));
  }

  /// Founder, 19 December 2026 (« Les 4 corrections »): the sheet of one account, for ASSISTANCE; each reading is in the
  /// journal. An account out of reach (the team for anybody but the founder, or unknown) is RESOURCE_NOT_FOUND.
  Future<AccountSheet> accountSheet(ClientSession session, String clientRef, AdminSession admin, String accountId) async {
    final sheet = AccountSheet.parse(await _json('GET', '/api/v1/admin/accounts/${uuid(accountId)}', 200, session: session,
        clientRef: clientRef, admin: admin, maxBytes: 65536));
    if (sheet.accountId != accountId) throw const ResponseShapeError();
    return sheet;
  }

  /// K96 (founder only): reads whether [accountId] is an examiner's account, or changes it when [on] is given. Asked twice
  /// for the same thing, the server changes nothing more.
  Future<ExaminerState> examiner(ClientSession session, String clientRef, AdminSession admin, String accountId, {bool? on}) async {
    final state = ExaminerState.parse(await _json(on == null ? 'GET' : 'PUT', '/api/v1/admin/accounts/${uuid(accountId)}/examiner', 200,
        session: session, clientRef: clientRef, admin: admin, body: on == null ? null : {'examiner': on}));
    if (state.accountId != accountId || (on != null && state.examiner != on)) throw const ResponseShapeError();
    return state;
  }

  /// Suspends the account ([lift] false) or lifts its suspension, with the agent's reason. The same [key] with the same
  /// reason is the same decision: a retry after a lost answer never decides twice.
  Future<AccountSheet> decideSuspension(ClientSession session, String clientRef, AdminSession admin, String accountId, String key,
      String reason, {required bool lift}) async {
    uuid(accountId); uuid(key);
    final text = reason.trim();
    if (text.isEmpty || text.runes.length > accountReasonMax) throw const ApiProblem(400, 'REASON_INVALID');
    final sheet = AccountSheet.parse(await _json('POST', '/api/v1/admin/accounts/$accountId/${lift ? 'suspension-lifts' : 'suspensions'}',
        200, session: session, clientRef: clientRef, admin: admin, key: key, body: {'reason': text}, maxBytes: 65536));
    if (sheet.accountId != accountId) throw const ResponseShapeError();
    return sheet;
  }

  /// ASSISTANCE (founder, 1 January 2027): the rides whose client does not say whether they arrived.
  Future<List<SilentRide>> silentArrivals(ClientSession session, String clientRef, AdminSession admin) async =>
      SilentRide.parseList(await _json('GET', '/api/v1/admin/silent-arrivals', 200, session: session, clientRef: clientRef, admin: admin));

  /// The number of that client, read on a press only, as long as the ride waits: the server writes each reading to the journal.
  Future<ContactNumber> silentArrivalContact(ClientSession session, String clientRef, AdminSession admin, String rideId) async =>
      ContactNumber.parse(await _json('GET', '/api/v1/admin/silent-arrivals/${uuid(rideId)}/contact', 200, session: session,
          clientRef: clientRef, admin: admin));

  Future<List<UnsettledSeat>> unsettledSeats(ClientSession session, String clientRef, AdminSession admin) async =>
      UnsettledSeat.parseList(await _json('GET', '/api/v1/admin/unsettled-voyage-seats', 200, session: session, clientRef: clientRef,
          admin: admin));

  /// [outcome]: 'driver' pays the driver, 'client' gives everything back, 'absent' keeps 30 %, as an absence declared. Asked twice, the second finds nothing to settle.
  Future<UnsettledSeat> settleSeat(ClientSession session, String clientRef, AdminSession admin, String reservationId,
      {required String outcome, required String reasonCode}) async {
    if (!reasonPattern.hasMatch(reasonCode)) throw const ApiProblem(400, null);
    return UnsettledSeat.parse(await _json('POST', '/api/v1/admin/voyage-reservations/${uuid(reservationId)}/settlements', 200,
        session: session, clientRef: clientRef, admin: admin, body: {'outcome': outcome, 'reasonCode': reasonCode}));
  }

  /// K116: the returns of something forgotten, those under way and those ended this week; never where anybody is.
  Future<List<AdminReturn>> returns(ClientSession session, String clientRef, AdminSession admin) async =>
      AdminReturn.parseList(await _json('GET', '/api/v1/admin/returns', 200, session: session, clientRef: clientRef, admin: admin, maxBytes: 262144));

  /// Asks the driver of a « lost_item » report for a return. One already open for this trip is given back unchanged.
  Future<AdminReturn> openReturn(ClientSession session, String clientRef, AdminSession admin, String incidentId, {required String reasonCode}) async {
    if (!reasonPattern.hasMatch(reasonCode)) throw const ApiProblem(400, null);
    return AdminReturn.parse(await _json('POST', '/api/v1/admin/incidents/${uuid(incidentId)}/returns', 200, session: session, clientRef: clientRef,
        admin: admin, body: {'reasonCode': reasonCode}));
  }

  /// What the driver said on the phone, given in his place. The position only when he has the object.
  Future<AdminReturn> answerReturn(ClientSession session, String clientRef, AdminSession admin, String returnId,
      {required bool found, double? latitude, double? longitude, required String reasonCode}) async {
    if (!reasonPattern.hasMatch(reasonCode) || (latitude == null) != (longitude == null) || latitude != null && !found) throw const ApiProblem(400, null);
    return AdminReturn.parse(await _json('POST', '/api/v1/admin/returns/${uuid(returnId)}/answers', 200, session: session, clientRef: clientRef,
        admin: admin, body: {'found': found, 'latitude': ?latitude, 'longitude': ?longitude, 'reasonCode': reasonCode}));
  }

  /// The money of a return that went wrong, once: the driver's share to him, or everything back to the client.
  Future<AdminReturn> decideReturn(ClientSession session, String clientRef, AdminSession admin, String returnId,
      {required bool toDriver, required String reasonCode}) async {
    if (!reasonPattern.hasMatch(reasonCode)) throw const ApiProblem(400, null);
    return AdminReturn.parse(await _json('POST', '/api/v1/admin/returns/${uuid(returnId)}/decisions', 200, session: session, clientRef: clientRef,
        admin: admin, body: {'outcome': toDriver ? 'driver' : 'client', 'reasonCode': reasonCode}));
  }

  /// The notebook may be long: up to 256 KB of text, so the answer may be larger than the usual limit.
  Future<FounderNotes> founderNotes(ClientSession session, String clientRef, AdminSession admin) async =>
      FounderNotes.parse(await _json('GET', '/api/v1/admin/founder-notes', 200, session: session, clientRef: clientRef, admin: admin,
          maxBytes: 1 << 20));

  Future<FinanceOverview> financeOverview(ClientSession session, String clientRef, AdminSession admin) async =>
      FinanceOverview.parse(await _json('GET', '/api/v1/admin/finance/overview', 200, session: session, clientRef: clientRef, admin: admin));

  Future<ProviderBalance> providerBalance(ClientSession session, String clientRef, AdminSession admin) async =>
      ProviderBalance.parse(await _json('GET', '/api/v1/admin/finance/provider-balance', 200, session: session, clientRef: clientRef, admin: admin));

  /// The balance read last becomes the gauge's starting balance (after a top-up, for instance). Audited.
  Future<ProviderBalance> resetProviderBalance(ClientSession session, String clientRef, AdminSession admin, String reasonCode) async {
    if (!reasonPattern.hasMatch(reasonCode)) throw const ApiProblem(400, null);
    return ProviderBalance.parse(await _json('POST', '/api/v1/admin/finance/provider-balance/resets', 200,
        session: session, clientRef: clientRef, admin: admin, body: {'reasonCode': reasonCode}));
  }

  /// Founder, 16 December 2026: the history of the money and the comparison with the provider.
  Future<MoneyControls> moneyControls(ClientSession session, String clientRef, AdminSession admin) async =>
      MoneyControls.parse(await _json('GET', '/api/v1/admin/finance/controls', 200, session: session, clientRef: clientRef, admin: admin,
          maxBytes: 131072));

  Future<MoneyControls> runMoneyControls(ClientSession session, String clientRef, AdminSession admin) async =>
      MoneyControls.parse(await _json('POST', '/api/v1/admin/finance/controls/runs', 200, session: session, clientRef: clientRef, admin: admin,
          body: const {}, maxBytes: 131072));

  /// [lines]: undo cancels the money added outside the application, keep leaves it. [read]: what was on the screen when
  /// deciding; the server refuses (AMOUNT_CHANGED) when another amount or another alarm waits. Super administrator, audited.
  Future<MoneyControls> reopenWithdrawals(ClientSession session, String clientRef, AdminSession admin, String lines, MoneyControls read,
      String reasonCode) async {
    if (!reasonPattern.hasMatch(reasonCode) || !{'undo', 'keep'}.contains(lines)) throw const ApiProblem(400, null);
    return MoneyControls.parse(await _json('POST', '/api/v1/admin/finance/controls/reopenings', 200, session: session, clientRef: clientRef,
        admin: admin, body: {'lines': lines, 'forgedXaf': '${read.forgedXaf}', 'lastAlarm': read.lastAlarm, 'reasonCode': reasonCode}, maxBytes: 131072));
  }

  Future<MoneyControls> closeProviderGap(ClientSession session, String clientRef, AdminSession admin, String gapId, String reasonCode) async {
    if (!reasonPattern.hasMatch(reasonCode)) throw const ApiProblem(400, null);
    return MoneyControls.parse(await _json('POST', '/api/v1/admin/finance/gaps/${uuid(gapId)}/closings', 200, session: session, clientRef: clientRef,
        admin: admin, body: {'reasonCode': reasonCode}, maxBytes: 131072));
  }

  Future<List<FinanceCase>> financeCases(ClientSession session, String clientRef, AdminSession admin) async =>
      FinanceCase.parseList(await _json('GET', '/api/v1/admin/finance/cases', 200, session: session, clientRef: clientRef, admin: admin,
          maxBytes: 131072));

  /// Payment: received (with the amount really received) or not_received. Withdrawal: sent or not_sent.
  Future<FinanceCase> resolveCase(ClientSession session, String clientRef, AdminSession admin, FinanceCase item, String outcome,
      int receivedXaf, String reasonCode) async {
    final payment = item.kind == 'payment';
    if (!reasonPattern.hasMatch(reasonCode) || !(payment ? {'received', 'not_received'} : {'sent', 'not_sent'}).contains(outcome)
        || (outcome == 'received' ? receivedXaf < 1 || receivedXaf > item.amountXaf : receivedXaf != 0)) {
      throw const ApiProblem(400, null);
    }
    return FinanceCase.parse(await _json('POST', '/api/v1/admin/${payment ? 'payments' : 'withdrawals'}/${uuid(item.id)}/resolutions', 200,
        session: session, clientRef: clientRef, admin: admin,
        body: payment ? {'outcome': outcome, 'receivedXaf': '$receivedXaf', 'reasonCode': reasonCode} : {'outcome': outcome, 'reasonCode': reasonCode}));
  }

  /// K43: the launch offers, newest first.
  Future<List<PromotionView>> promotions(ClientSession session, String clientRef, AdminSession admin) async =>
      PromotionView.parseList(await _json('GET', '/api/v1/admin/promotions', 200, session: session, clientRef: clientRef, admin: admin,
          maxBytes: 131072));

  /// [draft] holds every field as text, as the server reads it; its promotionId stays the same when the agent retries.
  Future<PromotionView> createPromotion(ClientSession session, String clientRef, AdminSession admin, Map<String, String> draft) async {
    if (!uuidPattern.hasMatch(draft['promotionId'] ?? '')) throw const ApiProblem(400, null);
    return PromotionView.parse(await _json('POST', '/api/v1/admin/promotions', 200, session: session, clientRef: clientRef, admin: admin,
        body: draft));
  }

  /// [action]: pause, resume or end (for good).
  Future<PromotionView> changePromotion(ClientSession session, String clientRef, AdminSession admin, String id, String action) async {
    if (!{'pause', 'resume', 'end'}.contains(action)) throw const ApiProblem(400, null);
    return PromotionView.parse(await _json('POST', '/api/v1/admin/promotions/${uuid(id)}/changes', 200, session: session,
        clientRef: clientRef, admin: admin, body: {'action': action}));
  }

  /// The second person's answer to an offer that waits (PROMOTION_APPROVAL), never its author's.
  Future<PromotionView> decidePromotion(ClientSession session, String clientRef, AdminSession admin, String id, {required bool accept}) async =>
      PromotionView.parse(await _json('POST', '/api/v1/admin/promotions/${uuid(id)}/decisions', 200, session: session,
          clientRef: clientRef, admin: admin, body: {'decision': accept ? 'accept' : 'refuse'}));

  /// K92, K119: the prospectors and what each brought in [month] (« 2026-12 »).
  Future<CommercialMonth> commercials(ClientSession session, String clientRef, AdminSession admin, String month) async {
    if (!RegExp(r'^20\d\d-(0[1-9]|1[0-2])$').hasMatch(month)) throw const ApiProblem(400, null);
    return CommercialMonth.parse(await _json('GET', '/api/v1/admin/commercials/months/$month', 200, session: session, clientRef: clientRef,
        admin: admin, maxBytes: 262144));
  }

  /// K119: « Mes inscrits », the prospector's own code and people. Nothing says whose: the server starts from the session.
  Future<MyPeople> myPeople(ClientSession session, String clientRef, AdminSession admin) async =>
      MyPeople.parse(await _json('GET', '/api/v1/admin/prospecting', 200, session: session, clientRef: clientRef, admin: admin, maxBytes: 262144));

  /// The founder only, for somebody of before without an account: the code stops working, or works again.
  Future<CommercialView> changeCommercial(ClientSession session, String clientRef, AdminSession admin, String id, {required bool active}) async =>
      CommercialView.parse(await _json('POST', '/api/v1/admin/commercials/${uuid(id)}/changes', 200, session: session, clientRef: clientRef,
          admin: admin, body: {'action': active ? 'resume' : 'stop'}));

  /// The names of one prospector's people, for the founder and the deputy; true when there are more than those listed.
  Future<(List<CommercialDriver>, bool)> commercialDrivers(ClientSession session, String clientRef, AdminSession admin, String id) async =>
      CommercialDriver.parseList(await _json('GET', '/api/v1/admin/commercials/${uuid(id)}/drivers', 200, session: session, clientRef: clientRef,
          admin: admin, maxBytes: 262144));

  /// K88: « Remise du mois, sur mesure », month by month, totals only.
  Future<MonthlyOffersView> monthlyOffers(ClientSession session, String clientRef, AdminSession admin) async =>
      MonthlyOffersView.parse(await _json('GET', '/api/v1/admin/monthly-offers', 200, session: session, clientRef: clientRef, admin: admin,
          maxBytes: 16384));

  /// [decision]: accept, refuse, or stop once accepted. The founder's alone.
  Future<MonthlyCampaign> decideMonthlyOffer(ClientSession session, String clientRef, AdminSession admin, String id, String decision) async {
    if (!{'accept', 'refuse', 'stop'}.contains(decision)) throw const ApiProblem(400, null);
    return MonthlyCampaign.parse(await _json('POST', '/api/v1/admin/monthly-offers/${uuid(id)}/decisions', 200, session: session,
        clientRef: clientRef, admin: admin, body: {'decision': decision}));
  }

  /// Review 7, H1: the server's worst cases (bilan-H1-tailles.md, 6 December 2026) × 1.25, rounded up. One assistance view
  /// of an incident is at most 136 110 bytes (40 party messages filling the 32 000 bytes of text with escaped quotes, 20
  /// decisions, 20 refunds with their two fixed sentences, 20 contests outside the total); the list holds 100 of them.
  static const incidentViewMaxBytes = 170138, incidentListMaxBytes = 17013877;

  /// Review 8, M-2: the list may weigh up to [incidentListMaxBytes], too much for the 10 s of other answers on a slow
  /// mobile connection. Its own wait: 8 s plus the cap read at 256 KiB/s, rounded up (73 s), as the app does for its list.
  static const incidentListTimeout = Duration(seconds: 8 + (incidentListMaxBytes + 262143) ~/ 262144);

  Future<List<AdminIncident>> incidents(ClientSession session, String clientRef, AdminSession admin) async =>
      AdminIncident.parseList(await _json('GET', '/api/v1/admin/incidents', 200, session: session, clientRef: clientRef, admin: admin,
          maxBytes: incidentListMaxBytes, timeout: incidentListTimeout));

  /// « Écran de lecture » (founder, 9 December 2026): the messages of the city ride this report is about. Every reading
  /// is written to the audit journal by the server. 200 messages of 300 characters, each at most a six-byte escape.
  Future<List<ReviewMessage>> rideMessages(ClientSession session, String clientRef, AdminSession admin, String incidentId) async =>
      ReviewMessage.parseList(await _json('GET', '/api/v1/admin/incidents/${uuid(incidentId)}/ride-messages', 200,
          session: session, clientRef: clientRef, admin: admin, maxBytes: 524288));

  /// The voice calls of that ride, written to the audit journal like its messages.
  Future<List<ReviewCall>> rideCalls(ClientSession session, String clientRef, AdminSession admin, String incidentId) async =>
      ReviewCall.parseList(await _json('GET', '/api/v1/admin/incidents/${uuid(incidentId)}/ride-calls', 200,
          session: session, clientRef: clientRef, admin: admin));

  /// K82 (audit of 21 December 2026): the « Urgence » alerts not closed for good; their reports are in [incidents] too.
  Future<List<EmergencyLine>> emergencyAlerts(ClientSession session, String clientRef, AdminSession admin) async =>
      EmergencyLine.parseList(await _json('GET', '/api/v1/admin/emergency-alerts', 200, session: session, clientRef: clientRef, admin: admin));

  /// K82: the trip and the two accounts of one report; every reading is written to the audit journal by the server.
  Future<IncidentContext> incidentContext(ClientSession session, String clientRef, AdminSession admin, String incidentId) async {
    final context = IncidentContext.parse(await _json('GET', '/api/v1/admin/incidents/${uuid(incidentId)}/context', 200,
        session: session, clientRef: clientRef, admin: admin));
    if (context.incidentId != incidentId) throw const ResponseShapeError();
    return context;
  }

  /// The « Non » of the report's client in thirty days.
  Future<ArrivalAnswers> arrivalAnswers(ClientSession session, String clientRef, AdminSession admin, String incidentId) async {
    final answers = ArrivalAnswers.parse(await _json('GET', '/api/v1/admin/incidents/${uuid(incidentId)}/arrival-answers', 200,
        session: session, clientRef: clientRef, admin: admin));
    if (answers.incidentId != incidentId) throw const ResponseShapeError();
    return answers;
  }

  /// One photo of those messages, audited like the list; only a JPEG is accepted.
  Future<Uint8List> rideMessagePhoto(ClientSession session, String clientRef, AdminSession admin, String incidentId,
      String messageId) async {
    final response = await _send('GET', '/api/v1/admin/incidents/${uuid(incidentId)}/ride-messages/${uuid(messageId)}/photo',
        session: session, clientRef: clientRef, admin: admin);
    if (response.statusCode != 200) throw _problem(response);
    final bytes = response.bodyBytes;
    if (response.headers['content-type'] != 'image/jpeg' || bytes.length < 3 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
      throw const ApiProblem(0, null);
    }
    return bytes;
  }

  /// A39: [key] stays the same when the agent retries after a lost answer. E5 (5 December 2026): « Remboursement à
  /// étudier » carries the amount, at most what the client paid minus what was already given back, and who is at fault.
  /// No money moves here: the request waits for FINANCE. Second review (6 December 2026): a refund only on a payment
  /// dispute (REFUND_NOT_ALLOWED otherwise), and SUPERSEDED is the server's own reason, never sent. Review 8, M-1
  /// (founder, 6 December 2026): [definitive] closes the incident with this decision (`"final": true`, sent only then);
  /// an incident already closed takes no decision (409 DECISION_FINAL).
  Future<AdminIncident> decideIncident(ClientSession session, String clientRef, AdminSession admin, String key, AdminIncident incident,
      String decision, String reasonCode, String? text, {int? refundXaf, String? fault, bool definitive = false}) async {
    if (incident.decisionFinal) throw const ApiProblem(409, 'DECISION_FINAL');
    final refund = decision == 'refund_review';
    if (!incidentDecisionLabels.containsKey(decision) || !reasonPattern.hasMatch(reasonCode) || reservedReason(reasonCode) ||
        refund != (refundXaf != null) || refund != (fault != null) ||
        (refund && (refundXaf! < 1 || !refundFaultLabels.containsKey(fault)))) {
      throw const ApiProblem(400, null);
    }
    if (refund && !incident.refundAllowed) throw const ApiProblem(422, 'REFUND_NOT_ALLOWED');
    final most = incident.refundableXaf;
    if (refund && most != null && refundXaf! > most) throw const ApiProblem(422, 'REFUND_TOO_HIGH');
    final response = await _send('POST', '/api/v1/admin/incidents/${uuid(incident.incidentId)}/decisions', session: session,
        clientRef: clientRef, admin: admin, key: key,
        body: {'expectedVersion': incident.version, 'decision': decision, 'reasonCode': reasonCode, 'text': text,
          if (refund) 'refundXaf': refundXaf, if (refund) 'fault': fault, if (definitive) 'final': true});
    return AdminIncident.parse(_accepted(response, {200, 201}, maxBytes: incidentViewMaxBytes));
  }

  /// E5: the refunds of one list, for FINANCE. The server takes exactly `?state=pending|approved|rejected`, nothing else.
  Future<List<RefundItem>> refunds(ClientSession session, String clientRef, AdminSession admin, String state) async {
    if (!refundStateLabels.containsKey(state)) throw const ApiProblem(400, null);
    return RefundItem.parseList(await _json('GET', '/api/v1/admin/refunds?state=$state', 200, session: session, clientRef: clientRef,
        admin: admin, maxBytes: 131072), state: state);
  }

  /// E5: credits the client. [key] stays the same when the agent retries after a lost answer, so nothing is paid twice.
  /// The answer says what was really taken from the driver's earnings and from Ouimoon.
  Future<RefundOutcome> approveRefund(ClientSession session, String clientRef, AdminSession admin, String key, RefundItem item) async {
    if (!uuidPattern.hasMatch(key) || item.state != 'pending' || item.superseded) throw const ApiProblem(400, null);
    final response = await _send('POST', '/api/v1/admin/refunds/${uuid(item.refundId)}/approvals', session: session,
        clientRef: clientRef, admin: admin, key: key, body: {'expectedVersion': item.version});
    return _refundSettled(_accepted(response, {200, 201}), item, 'approved');
  }

  /// E5: refuses with a reason code; [text], when given, is joined to the message the client reads. SUPERSEDED is the
  /// server's own code (a request replaced by a new decision): an agent never writes it.
  Future<RefundOutcome> rejectRefund(ClientSession session, String clientRef, AdminSession admin, String key, RefundItem item,
      String reasonCode, String? text) async {
    if (!uuidPattern.hasMatch(key) || item.state != 'pending' || item.superseded || !reasonPattern.hasMatch(reasonCode) ||
        reservedReason(reasonCode) || (text != null && (text.trim().isEmpty || text.length > 1000))) {
      throw const ApiProblem(400, null);
    }
    final response = await _send('POST', '/api/v1/admin/refunds/${uuid(item.refundId)}/rejections', session: session,
        clientRef: clientRef, admin: admin, key: key, body: {'expectedVersion': item.version, 'reasonCode': reasonCode, 'text': text});
    return _refundSettled(_accepted(response, {200, 201}), item, 'rejected');
  }

  /// The answer must be about this very request, now in [state], for its amount; nobody at fault means nothing taken from
  /// the driver. An answer that cannot be checked leaves the outcome unknown: the same action is sent again with the same key.
  static RefundOutcome _refundSettled(Object? value, RefundItem item, String state) {
    final RefundOutcome outcome;
    try {
      outcome = RefundOutcome.parse(value);
    } on ResponseShapeError {
      throw const ApiProblem(0, null);
    }
    if (outcome.refundId != item.refundId || outcome.state != state || outcome.amountXaf != item.amountXaf ||
        (item.fault == 'none' && outcome.driverTakenXaf != 0)) {
      throw const ApiProblem(0, null);
    }
    return outcome;
  }

  Object? _accepted(http.Response response, Set<int> expected, {int maxBytes = 32768}) {
    if (!expected.contains(response.statusCode)) throw _problem(response);
    if (response.headers['cache-control'] != 'no-store' ||
        !(response.headers['content-type'] ?? '').startsWith('application/json') || response.bodyBytes.length > maxBytes) {
      throw const ApiProblem(0, null);
    }
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const ApiProblem(0, null);
    }
  }

  Future<Object?> _json(String method, String path, int expected, {ClientSession? session, String? clientRef,
      AdminSession? admin, String? key, Map<String, Object?>? body, int maxBytes = 32768, http.Client? through,
      Duration? timeout}) async {
    final response = await _send(method, path, session: session, clientRef: clientRef, admin: admin, key: key, body: body,
        through: through, timeout: timeout);
    if (response.statusCode != expected) throw _problem(response);
    if (response.headers['cache-control'] != 'no-store') throw const ApiProblem(0, null);
    if (expected == 204) return null;
    if (response.bodyBytes.length > maxBytes || !(response.headers['content-type'] ?? '').startsWith('application/json')) {
      throw const ApiProblem(0, null);
    }
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const ApiProblem(0, null);
    }
  }

  Future<LiveFleet> liveRides(ClientSession session, String clientRef, AdminSession admin) async =>
      LiveFleet.parse(await _json('GET', '/api/v1/admin/live-rides', 200, session: session,
          clientRef: clientRef, admin: admin, maxBytes: 4194304, timeout: const Duration(seconds: 10)));

  /// K103: the figures at the top of the home page. The server sends each part only to who may read it.
  Future<PlatformOverview> overview(ClientSession session, String clientRef, AdminSession admin, OverviewPeriod period) async =>
      PlatformOverview.parse(await _json('GET', '/api/v1/admin/overview?period=${period.code}', 200, session: session, clientRef: clientRef,
          admin: admin), period: period);

  /// E6: aggregate counts over 7, 30 or 90 days (Douala time, today included).
  Future<StatisticsView> statistics(ClientSession session, String clientRef, AdminSession admin, int days) async {
    if (!statisticsPeriods.contains(days)) throw const ApiProblem(400, null);
    return StatisticsView.parse(await _json('GET', '/api/v1/admin/statistics?days=$days', 200, session: session, clientRef: clientRef,
        admin: admin, maxBytes: 65536), days: days);
  }

  /// Founder, 13 December 2026, STATISTICS_RESET: counts [category] again from now ([reset] true) or gives its full
  /// figures back. Nothing is deleted; the server writes both to the journal.
  Future<StatisticsBaseline> changeStatisticsBaseline(ClientSession session, String clientRef, AdminSession admin, String category,
      {required bool reset}) async {
    if (!statisticsCategories.contains(category)) throw const ApiProblem(400, null);
    final response = await _send('POST', '/api/v1/admin/statistics/baselines', session: session, clientRef: clientRef, admin: admin,
        body: {'category': category, 'action': reset ? 'reset' : 'restore'});
    final baseline = StatisticsBaseline.parse(_accepted(response, {200}));
    if (baseline.category != category || (baseline.countFrom == null) == reset) throw const ResponseShapeError();
    return baseline;
  }

  /// Founder, 6 December 2026: active clients and connected users by city of departure (7, 30 and 90 days).
  Future<ActiveByCity> activeByCity(ClientSession session, String clientRef, AdminSession admin) async =>
      ActiveByCity.parse(await _json('GET', '/api/v1/admin/statistics/cities', 200, session: session, clientRef: clientRef,
          admin: admin, maxBytes: 65536));

  /// CONNECTION_ZONES (founder, 7 December 2026): people connected by square of about 1 km, counts only. The server
  /// writes each reading to the journal.
  Future<ConnectionZonesView> connectionZones(ClientSession session, String clientRef, AdminSession admin) async =>
      ConnectionZonesView.parse(await _json('GET', '/api/v1/admin/statistics/zones', 200, session: session, clientRef: clientRef,
          admin: admin, maxBytes: 65536));

  /// STATISTICS (founder, 18 December 2026): people by kind of device over 30 days, counts only. Journalled by the server.
  Future<DeviceTotals> deviceTotals(ClientSession session, String clientRef, AdminSession admin) async =>
      DeviceTotals.parse(await _json('GET', '/api/v1/admin/statistics/devices', 200, session: session, clientRef: clientRef,
          admin: admin));

  /// DIRECTION only (K106): the kinds of device of one account, found by its address. The address goes in the body, never
  /// in the page's address; the server journals each search without it.
  Future<DeviceSearch> searchDevices(ClientSession session, String clientRef, AdminSession admin, String email) async {
    final address = email.trim();
    if (address.isEmpty || address.length > 254 || !address.contains('@')) throw const ApiProblem(400, 'EMAIL_INVALID');
    return DeviceSearch.parse(await _json('POST', '/api/v1/admin/devices/search', 200, session: session, clientRef: clientRef,
        admin: admin, body: {'email': address}));
  }

  /// Founder, 21 December 2026, the super administrator and ASSISTANCE: a page of the people, newest first, or a search by a
  /// whole address, an identifier or a part of a name. What is searched travels in the body, never in an address that a
  /// server or a history keeps. A search reads up to 20 000 names: it has more time than the other calls.
  Future<PeoplePageData> people(ClientSession session, String clientRef, AdminSession admin, {required String filter, String? search,
      String? cursor}) async {
    if (!peopleFilters.containsKey(filter) || (search?.length ?? 1) > 254) throw const ApiProblem(400, 'INVALID_REQUEST');
    if (cursor != null) pageCursor(cursor);
    return PeoplePageData.parse(await _json('POST', '/api/v1/admin/people', 200, session: session, clientRef: clientRef, admin: admin,
        body: {'filter': filter, 'search': ?search, 'cursor': ?cursor}, maxBytes: 131072, timeout: const Duration(seconds: 30)));
  }

  /// The whole sheet of one person; the server writes the reading to the journal.
  Future<PersonSheet> person(ClientSession session, String clientRef, AdminSession admin, String accountId) async {
    final sheet = PersonSheet.parse(await _json('GET', '/api/v1/admin/people/${uuid(accountId)}', 200, session: session,
        clientRef: clientRef, admin: admin, maxBytes: 131072));
    if (sheet.accountId != accountId) throw const ResponseShapeError();
    return sheet;
  }

  /// K119, the founder only: who would sponsor this person ([chosen]: a sponsor's code, or an account) and whether they may; with [give],
  /// gives them for good.
  Future<SponsorName> sponsor(ClientSession session, String clientRef, AdminSession admin, String accountId, String chosen, {required bool give}) async =>
      SponsorName.parse(await _json('POST', '/api/v1/admin/people/${uuid(accountId)}/${give ? 'sponsors' : 'sponsor-lookups'}', 200, session: session,
          clientRef: clientRef, admin: admin, body: {'sponsor': chosen}));

  /// ADMISSION: the identity videos waiting for a decision, oldest first.
  Future<List<IdentityVideoItem>> identityVideos(ClientSession session, String clientRef, AdminSession admin) async =>
      IdentityVideoItem.parseList(await _json('GET', '/api/v1/admin/identity-videos', 200, session: session, clientRef: clientRef,
          admin: admin, maxBytes: 262144));

  /// The video itself, read only on request: each viewing is written to the audit journal by the server. Only an MP4
  /// or a WebM of 10 MiB at most is kept, never anything the browser could run.
  Future<(Uint8List, String)> identityVideoContent(ClientSession session, String clientRef, AdminSession admin, String videoId) async {
    final response = await _send('GET', '/api/v1/admin/identity-videos/${uuid(videoId)}/content', session: session,
        clientRef: clientRef, admin: admin, accept: 'video/mp4, video/webm, application/problem+json', timeout: const Duration(minutes: 2));
    if (response.statusCode != 200) throw _problem(response);
    final bytes = response.bodyBytes;
    final type = (response.headers['content-type'] ?? '').split(';').first.trim().toLowerCase();
    final mp4 = bytes.length > 12 && String.fromCharCodes(bytes.sublist(4, 8)) == 'ftyp';
    final webm = bytes.length > 4 && bytes[0] == 0x1A && bytes[1] == 0x45 && bytes[2] == 0xDF && bytes[3] == 0xA3;
    if (!(response.headers['cache-control'] ?? '').contains('no-store') || bytes.length > maxIdentityVideoBytes ||
        !((type == 'video/mp4' && mp4) || (type == 'video/webm' && webm))) {
      throw const ApiProblem(0, null);
    }
    return (bytes, type);
  }

  /// [action]: 'accept', or 'refuse' with one of [identityVideoReasons]. [key] stays the same when the agent retries.
  Future<void> decideIdentityVideo(ClientSession session, String clientRef, AdminSession admin, String key, String videoId,
      String action, String? reasonCode) async {
    if (!uuidPattern.hasMatch(key) || !{'accept', 'refuse'}.contains(action) ||
        (action == 'accept') != (reasonCode == null) || (reasonCode != null && !identityVideoReasons.containsKey(reasonCode))) {
      throw const ApiProblem(400, null);
    }
    final value = await _json('POST', '/api/v1/admin/identity-videos/${uuid(videoId)}/decisions', 200, session: session,
        clientRef: clientRef, admin: admin, key: key, body: {'action': action, 'reasonCode': reasonCode ?? ''});
    if (value is! Map || value['videoId'] != videoId || value['state'] != (action == 'accept' ? 'accepted' : 'refused')) {
      throw const ApiProblem(0, null);
    }
  }

  static const maxIdentityVideoBytes = 10485760;

  /// ADMISSION (founder, 11 December 2026): the car conditions declared by drivers and waiting, oldest first. The photos
  /// are read with [image] (photo: true), each read written to the audit journal by the server.
  Future<List<VehicleConditionItem>> vehicleConditions(ClientSession session, String clientRef, AdminSession admin) async =>
      VehicleConditionItem.parseList(await _json('GET', '/api/v1/admin/vehicle-conditions', 200, session: session,
          clientRef: clientRef, admin: admin, maxBytes: 131072));

  /// [action]: 'validate', or 'refuse' with one of [vehicleConditionReasons]. [key] stays the same when the agent retries.
  Future<void> decideVehicleCondition(ClientSession session, String clientRef, AdminSession admin, String key, String declarationId,
      String action, String? reasonCode) async {
    if (!uuidPattern.hasMatch(key) || !{'validate', 'refuse'}.contains(action) ||
        (action == 'validate') != (reasonCode == null) || (reasonCode != null && !vehicleConditionReasons.containsKey(reasonCode))) {
      throw const ApiProblem(400, null);
    }
    final value = await _json('POST', '/api/v1/admin/vehicle-conditions/${uuid(declarationId)}/decisions', 200, session: session,
        clientRef: clientRef, admin: admin, key: key, body: {'action': action, 'reasonCode': reasonCode ?? ''});
    if (value is! Map || value['declarationId'] != declarationId || value['state'] != (action == 'validate' ? 'validated' : 'refused')) {
      throw const ApiProblem(0, null);
    }
  }

  /// ADMISSION (K58): the pieces sent by drivers already approved, oldest first; [after] is the cursor of the previous page.
  Future<(List<DriverPieceItem>, String?)> driverPieces(ClientSession session, String clientRef, AdminSession admin, {String? after}) async {
    if (after != null) pageCursor(after);
    return DriverPieceItem.parsePage(await _json('GET', '/api/v1/admin/driver-pieces${after == null ? '' : '?after=$after'}', 200,
        session: session, clientRef: clientRef, admin: admin, maxBytes: 131072));
  }

  /// ADMISSION (K99): the expired papers of the cars approved drivers work with, the oldest first.
  Future<List<ExpiredCarPaper>> expiredCarPapers(ClientSession session, String clientRef, AdminSession admin) async =>
      ExpiredCarPaper.parseList(await _json('GET', '/api/v1/admin/expired-car-papers', 200, session: session, clientRef: clientRef,
          admin: admin, maxBytes: 131072));

  /// ADMISSION (founder, 26 December 2026): the number to call a person back, of a driver's file or of an account. Read only
  /// on a press: the server writes each reading to the journal and limits them.
  Future<ContactNumber> contactNumber(ClientSession session, String clientRef, AdminSession admin, {String? applicationId, String? accountId}) async {
    if ((applicationId == null) == (accountId == null)) throw const ApiProblem(400, null);
    final path = applicationId != null ? 'driver-applications/${uuid(applicationId)}' : 'people/${uuid(accountId)}';
    return ContactNumber.parse(await _json('GET', '/api/v1/admin/$path/contact-number', 200, session: session, clientRef: clientRef, admin: admin));
  }

  /// ADMISSION (founder, 26 December 2026): the documents filed by lot and town, then by person. Their content is read with
  /// [image] and [identityVideoContent].
  Future<List<FiledFolder>> filedFolders(ClientSession session, String clientRef, AdminSession admin) async =>
      FiledFolder.parseList(await _json('GET', _filed, 200, session: session, clientRef: clientRef, admin: admin, maxBytes: 131072));

  Future<FiledPeople> filedPeople(ClientSession session, String clientRef, AdminSession admin, String lot, String city) async {
    if (!filedLots.containsKey(lot) || !filedCityPattern.hasMatch(city)) throw const ApiProblem(400, null);
    return FiledPeople.parse(await _json('GET', '$_filed/$lot/$city', 200, session: session, clientRef: clientRef, admin: admin, maxBytes: 524288));
  }

  Future<FiledSheet> filedOf(ClientSession session, String clientRef, AdminSession admin, String accountId) async {
    final sheet = FiledSheet.parse(await _json('GET', '/api/v1/admin/people/${uuid(accountId)}/filed-documents', 200, session: session,
        clientRef: clientRef, admin: admin, maxBytes: 524288));
    if (sheet.accountId != accountId) throw const ResponseShapeError();
    return sheet;
  }
  static const _filed = '/api/v1/admin/filed-documents';

  /// [action]: 'accept', or 'request_correction' with a reason. [key] stays the same when the agent retries.
  Future<void> decideDriverPiece(ClientSession session, String clientRef, AdminSession admin, String key, DriverPieceItem piece,
      String action, String? reasonCode, {String? endDate}) async {
    if (!uuidPattern.hasMatch(key) || !{'accept', 'request_correction'}.contains(action) ||
        (endDate != null) != (action == 'accept' && piece.asksEndDate) || (action == 'accept') != (reasonCode == null) ||
        (reasonCode != null && !reasonPattern.hasMatch(reasonCode))) {
      throw const ApiProblem(400, null);
    }
    final value = await _json('POST', '/api/v1/admin/driver-pieces/${uuid(piece.pieceId)}/decisions', 200, session: session,
        clientRef: clientRef, admin: admin, key: key, body: {'action': action, 'reasonCode': reasonCode ?? '', 'endDate': ?endDate});
    if (value is! Map || value['pieceId'] != piece.pieceId || value['state'] != (action == 'accept' ? 'accepted' : 'to_correct')) {
      throw const ApiProblem(0, null);
    }
  }

  /// « Places des voyages »: the approved cars able to carry more than five passengers (ADMISSION).
  Future<List<VoyageSeatsItem>> voyageSeats(ClientSession session, String clientRef, AdminSession admin) async =>
      VoyageSeatsItem.parseList(await _json('GET', '/api/v1/admin/voyage-seats', 200, session: session,
          clientRef: clientRef, admin: admin, maxBytes: 262144));

  /// Sets the voyage seats of an approved car ([seats] 6 to 30), or removes them ([seats] null: back to the file's seats).
  /// Setting the same number again changes nothing on the server.
  Future<VoyageSeatsItem> setVoyageSeats(ClientSession session, String clientRef, AdminSession admin, String applicationId,
      int? seats) async {
    if (seats != null && (seats < VoyageSeatsItem.minSet || seats > VoyageSeatsItem.maxSeats)) throw const ApiProblem(400, null);
    final item = VoyageSeatsItem.parse(await _json('POST', '/api/v1/admin/voyage-seats/${uuid(applicationId)}', 200,
        session: session, clientRef: clientRef, admin: admin, body: {'seats': seats == null ? '' : '$seats'}));
    if (item.applicationId != applicationId || item.voyageSeats != seats) throw const ApiProblem(0, null);
    return item;
  }

  /// E6: the media library, newest first, 500 files at most.
  Future<List<MediaItem>> media(ClientSession session, String clientRef, AdminSession admin) async =>
      MediaItem.parseList(await _json('GET', '/api/v1/admin/media', 200, session: session, clientRef: clientRef, admin: admin,
          maxBytes: 524288));

  /// [key] stays the same when the agent retries after a lost answer, so the file is never stored twice. The type is
  /// checked here by the first bytes only to answer at once; the server checks everything again. The local file name
  /// is never sent: the server names the file from [name].
  Future<MediaItem> uploadMedia(ClientSession session, String clientRef, AdminSession admin, String key, String name,
      Uint8List bytes) async {
    if (!uuidPattern.hasMatch(key) || !validMediaName(name)) throw const ApiProblem(400, null);
    if (bytes.length > maxMediaBytes) throw const ApiProblem(413, 'MEDIA_TOO_LARGE');
    final type = mediaTypeOf(bytes);
    if (type == null) throw const ApiProblem(415, 'UNSUPPORTED_MEDIA');
    final request = http.MultipartRequest('POST', baseUri.resolve('/api/v1/admin/media'))
      ..followRedirects = false
      ..fields['name'] = name
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: 'fichier.${mediaTypes[type]}'));
    _authorize(request, accept: 'application/json, application/problem+json', session: session, clientRef: clientRef, admin: admin,
        key: key);
    final http.Response response;
    try {
      // 10 MB over a slow mobile connection: more time than the other calls.
      response = await Future(() async => http.Response.fromStream(await _client.send(request))).timeout(_uploadTimeout);
    } on Exception {
      throw const ApiProblem(0, null);
    }
    // 201 for a new file; the same file again when the key was already used (a replay after a lost answer).
    return MediaItem.parse(_accepted(response, {200, 201}));
  }

  static const _uploadTimeout = Duration(minutes: 3);

  /// The bytes of a file, for a thumbnail or a download. The bytes must be of the file's own type; a PDF is never shown,
  /// only saved.
  Future<Uint8List> mediaContent(ClientSession session, String clientRef, AdminSession admin, MediaItem item) async {
    final response = await _send('GET', '/api/v1/admin/media/${uuid(item.id)}/content', session: session, clientRef: clientRef,
        admin: admin, accept: '${item.contentType}, application/octet-stream, application/problem+json');
    if (response.statusCode != 200) throw _problem(response);
    final bytes = response.bodyBytes;
    final type = (response.headers['content-type'] ?? '').split(';').first.trim().toLowerCase();
    if (!{item.contentType, 'application/octet-stream'}.contains(type) || !(response.headers['cache-control'] ?? '').contains('no-store') ||
        bytes.isEmpty || bytes.length > maxMediaBytes || mediaTypeOf(bytes) != item.contentType) {
      throw const ApiProblem(0, null);
    }
    return bytes;
  }

  /// Allowed to whoever sent the file, a chief holding MEDIA, the deputy and the super administrator; the server decides.
  Future<void> deleteMedia(ClientSession session, String clientRef, AdminSession admin, String id) =>
      _json('DELETE', '/api/v1/admin/media/${uuid(id)}', 204, session: session, clientRef: clientRef, admin: admin);

  /// EMAIL_BUDGET (founder, 6 December 2026): the limits in force, what the budget counts and the raise, if any.
  Future<EmailBudgetView> emailBudget(ClientSession session, String clientRef, AdminSession admin) async =>
      EmailBudgetView.parse(await _json('GET', _emailBudget, 200, session: session, clientRef: clientRef, admin: admin));

  /// A raise from 1 001 to 10 000 e-mails a day for 24 hours, 7 days or 30 days; it replaces the one in force. [key] stays
  /// the same when the agent retries after a lost answer, so the founder is never alerted twice for one raise. The answer
  /// must carry the very raise asked: one that cannot be checked leaves the outcome unknown; a readable one carrying another
  /// raise, or none, is [budgetChanged] (a replay gives today's state: someone ended or replaced the raise meanwhile), so the
  /// key is dropped instead of being retried forever.
  Future<EmailBudgetView> raiseEmailBudget(ClientSession session, String clientRef, AdminSession admin, String key, int perDay,
      String duration) async {
    if (!uuidPattern.hasMatch(key) || !emailBudgetDurations.containsKey(duration)) throw const ApiProblem(400, null);
    if (perDay < minRaisePerDay || perDay > maxRaisePerDay) throw const ApiProblem(422, 'BUDGET_OUT_OF_RANGE');
    final response = await _send('POST', '$_emailBudget/raises', session: session, clientRef: clientRef, admin: admin, key: key,
        body: {'perDay': perDay, 'duration': duration});
    final value = _accepted(response, {200, 201});
    final EmailBudgetView view;
    try {
      view = EmailBudgetView.parse(value);
    } on ResponseShapeError {
      throw const ApiProblem(0, null);
    }
    final raise = view.raise;
    if (raise == null || raise.perDay != perDay || raise.duration != duration) {
      throw ApiProblem(response.statusCode, budgetChanged);
    }
    return view;
  }

  /// Set by this client when a raise answer is readable but is not the raise asked.
  static const budgetChanged = 'BUDGET_CHANGED';

  /// « Revenir à la normale »: 204 even when no raise is in force, so sending it again changes nothing.
  Future<void> endEmailBudgetRaise(ClientSession session, String clientRef, AdminSession admin) =>
      _json('DELETE', '$_emailBudget/raises/current', 204, session: session, clientRef: clientRef, admin: admin);

  static const _emailBudget = '/api/v1/admin/email-budget';

  /// Founder, 6 December 2026: how long a client may dispute a city ride's payment. The super administrator only.
  Future<DisputeWindow> disputeWindow(ClientSession session, String clientRef, AdminSession admin) async =>
      DisputeWindow.parse(await _json('GET', _disputeWindow, 200, session: session, clientRef: clientRef, admin: admin));

  /// Sets the window for rides that end from now on; a finished ride keeps its own deadline. [key] stays the same when the
  /// agent retries after a lost answer. The answer must carry the hours asked: one that cannot be read leaves the outcome
  /// unknown; a readable one with other hours is [windowChanged].
  Future<DisputeWindow> setDisputeWindow(ClientSession session, String clientRef, AdminSession admin, String key, int hours) async {
    if (!uuidPattern.hasMatch(key)) throw const ApiProblem(400, null);
    if (hours < disputeWindowLowest || hours > disputeWindowHighest) throw const ApiProblem(422, 'WINDOW_OUT_OF_RANGE');
    final response = await _send('PUT', _disputeWindow, session: session, clientRef: clientRef, admin: admin, key: key,
        body: {'hours': hours});
    final value = _accepted(response, {200});
    final DisputeWindow window;
    try {
      window = DisputeWindow.parse(value);
    } on ResponseShapeError {
      throw const ApiProblem(0, null);
    }
    if (window.hours != hours) throw ApiProblem(response.statusCode, windowChanged);
    return window;
  }

  /// Set by this client when the window's answer is readable but does not carry the hours asked.
  static const windowChanged = 'WINDOW_CHANGED';

  /// Founder, 28 December 2026: the smallest withdrawal. The super administrator only.
  Future<WithdrawalMinimum> withdrawalMinimum(ClientSession session, String clientRef, AdminSession admin) async =>
      WithdrawalMinimum.parse(await _json('GET', _withdrawalMinimum, 200, session: session, clientRef: clientRef, admin: admin));

  /// Changes it, at once for everybody. [key] stays the same when the agent retries after a lost answer. An answer with
  /// another sum is [settingChanged]; one that cannot be read leaves the outcome unknown.
  Future<WithdrawalMinimum> setWithdrawalMinimum(ClientSession session, String clientRef, AdminSession admin, String key, int xaf) async {
    if (!uuidPattern.hasMatch(key)) throw const ApiProblem(400, null);
    if (!WithdrawalMinimum.valid(xaf)) throw const ApiProblem(422, 'SETTING_OUT_OF_RANGE');
    final response = await _send('PUT', _withdrawalMinimum, session: session, clientRef: clientRef, admin: admin, key: key,
        body: {'minimumXaf': xaf});
    final value = _accepted(response, {200});
    final WithdrawalMinimum minimum;
    try {
      minimum = WithdrawalMinimum.parse(value);
    } on ResponseShapeError {
      throw const ApiProblem(0, null);
    }
    if (minimum.xaf != xaf) throw ApiProblem(response.statusCode, settingChanged);
    return minimum;
  }
  static const _withdrawalMinimum = '/api/v1/admin/settings/withdrawal-minimum';

  /// Founder, 20 December 2026 (« Bouton dans l'admin »): the map of the passengers and the drivers' one. The super
  /// administrator only.
  Future<MapsSettings> maps(ClientSession session, String clientRef, AdminSession admin) async =>
      MapsSettings.parse(await _json('GET', _maps, 200, session: session, clientRef: clientRef, admin: admin));

  /// Puts [audience] (passengers or drivers) on [provider] (google or ouimoon). [key] stays the same when the agent retries
  /// after a lost answer. An answer that does not carry the map asked is [mapChanged]; one that cannot be read leaves the
  /// outcome unknown.
  Future<MapsSettings> setMap(ClientSession session, String clientRef, AdminSession admin, String key, String audience,
      String provider) async {
    if (!uuidPattern.hasMatch(key) || !mapAudiences.contains(audience) || !mapProviders.contains(provider)) {
      throw const ApiProblem(400, null);
    }
    final response = await _send('PUT', '$_maps/$audience', session: session, clientRef: clientRef, admin: admin, key: key,
        body: {'provider': provider});
    final value = _accepted(response, {200});
    final MapsSettings maps;
    try {
      maps = MapsSettings.parse(value);
    } on ResponseShapeError {
      throw const ApiProblem(0, null);
    }
    if (maps.of(audience).provider != provider) throw ApiProblem(response.statusCode, mapChanged);
    return maps;
  }

  /// Set by this client when the maps' answer is readable but does not carry the map asked.
  static const mapChanged = 'MAP_CHANGED';

  /// Founder, 20 December 2026 (« permet moi de fermer cette possibilité moi meme depuis mon poste admin »): opens or closes
  /// all of mainland France. [key] stays the same when the agent retries after a lost answer. An answer that does not carry
  /// the state asked is [franceChanged]; one that cannot be read leaves the outcome unknown.
  Future<MapsSettings> setFrance(ClientSession session, String clientRef, AdminSession admin, String key, bool open) async {
    if (!uuidPattern.hasMatch(key)) throw const ApiProblem(400, null);
    final response = await _send('PUT', '$_maps/france', session: session, clientRef: clientRef, admin: admin, key: key,
        body: {'open': open});
    final value = _accepted(response, {200});
    final MapsSettings maps;
    try {
      maps = MapsSettings.parse(value);
    } on ResponseShapeError {
      throw const ApiProblem(0, null);
    }
    if (maps.franceOpen != open) throw ApiProblem(response.statusCode, franceChanged);
    return maps;
  }

  /// Set by this client when the answer is readable but does not carry the opening asked.
  static const franceChanged = 'FRANCE_CHANGED';
  static const _maps = '/api/v1/admin/maps';

  /// Founder, 21 December 2026 (« une main mise total sur l'app »): the services, the subscription, the Android versions and
  /// the messages to everyone; then the prices on sale. The super administrator only.
  Future<ControlsView> controls(ClientSession session, String clientRef, AdminSession admin) async =>
      ControlsView.parse(await _json('GET', _controls, 200, session: session, clientRef: clientRef, admin: admin,
          maxBytes: _controlsBytes));
  Future<PricesView> prices(ClientSession session, String clientRef, AdminSession admin) async =>
      PricesView.parse(await _json('GET', '$_controls/prices', 200, session: session, clientRef: clientRef, admin: admin));

  /// What these percentages would sell, without selling it.
  Future<PricesPreview> previewPrices(ClientSession session, String clientRef, AdminSession admin, String from, int seatPercent,
      int vipPercent) async {
    if ([seatPercent, vipPercent].any((n) => n < priceMinPercent || n > priceMaxPercent)) {
      throw const ApiProblem(422, 'SETTING_OUT_OF_RANGE');
    }
    final preview = PricesPreview.parse(await _json('POST', '$_controls/prices/preview', 200, session: session, clientRef: clientRef,
        admin: admin, body: {'from': from, 'seatPercent': seatPercent, 'vipPercent': vipPercent}));
    if (preview.from != from || preview.seatPercent != seatPercent || preview.vipPercent != vipPercent) throw const ResponseShapeError();
    return preview;
  }

  /// K108: what the payment provider takes, and what waits for an answer.
  Future<RatesView> providerRates(ClientSession session, String clientRef, AdminSession admin) async =>
      RatesView.parse(await _json('GET', '$_controls/provider-rates', 200, session: session, clientRef: clientRef, admin: admin));

  /// What these rates would make of the withdrawals and of the rides, without applying them.
  Future<RatesPreview> previewRates(ClientSession session, String clientRef, AdminSession admin, String code) async {
    final preview = RatesPreview.parse(await _json('POST', '$_controls/provider-rates/preview', 200, session: session, clientRef: clientRef,
        admin: admin, body: {'rates': code}));
    if (preview.rates.code != code) throw const ResponseShapeError();
    return preview;
  }

  /// Sends a change the founder confirmed. Its key stays the same when he sends it again after a lost answer; an answer that
  /// cannot be read leaves the outcome unknown.
  Future<(ControlsView?, PricesView?, RatesView?)> change(ClientSession session, String clientRef, AdminSession admin,
      ControlChange change) async {
    if (!uuidPattern.hasMatch(change.key)) throw const ApiProblem(400, null);
    final response = await _send(change.method, '$_controls${change.path}', session: session, clientRef: clientRef, admin: admin,
        key: change.key, body: change.body);
    final value = _accepted(response, {200}, maxBytes: _controlsBytes);
    try {
      return change.prices ? (null, PricesView.parse(value), null) : change.rates ? (null, null, RatesView.parse(value))
          : (ControlsView.parse(value), null, null);
    } on ResponseShapeError {
      throw const ApiProblem(0, null);
    }
  }
  static const _controls = '/api/v1/admin/controls';
  /// Twenty messages in two languages.
  static const _controlsBytes = 98304;

  /// Founder, 13 December 2026: the activity notifications' setting (SETTINGS since K106).
  Future<ActivitySettings> activitySettings(ClientSession session, String clientRef, AdminSession admin) async =>
      ActivitySettings.parse(await _json('GET', _activitySettings, 200, session: session, clientRef: clientRef, admin: admin));

  /// Changes it; [key] stays the same when the agent retries after a lost answer. An answer that does not carry the
  /// values asked is [settingChanged]; one that cannot be read leaves the outcome unknown.
  Future<ActivitySettings> setActivitySettings(ClientSession session, String clientRef, AdminSession admin, String key, int perDay,
      int startHour, int endHour, int weeklyRidesMin) async {
    if (!uuidPattern.hasMatch(key)) throw const ApiProblem(400, null);
    if (!ActivitySettings.valid(perDay, startHour, endHour, weeklyRidesMin)) throw const ApiProblem(422, 'SETTING_OUT_OF_RANGE');
    final response = await _send('PUT', _activitySettings, session: session, clientRef: clientRef, admin: admin, key: key,
        body: {'perDay': perDay, 'startHour': startHour, 'endHour': endHour, 'weeklyRidesMin': weeklyRidesMin});
    final value = _accepted(response, {200});
    final ActivitySettings settings;
    try {
      settings = ActivitySettings.parse(value);
    } on ResponseShapeError {
      throw const ApiProblem(0, null);
    }
    if (settings.perDay != perDay || settings.startHour != startHour || settings.endHour != endHour ||
        settings.weeklyRidesMin != weeklyRidesMin) {
      throw ApiProblem(response.statusCode, settingChanged);
    }
    return settings;
  }

  /// Sent, opened and turned off, by kind (STATISTICS).
  Future<ActivityMetrics> activityMetrics(ClientSession session, String clientRef, AdminSession admin) async =>
      ActivityMetrics.parse(await _json('GET', '/api/v1/admin/statistics/activity-notifications', 200, session: session,
          clientRef: clientRef, admin: admin));

  /// K90 (founder, 24 December 2026): the pieces the daily reminder of a driver file names first (ADMISSION to read).
  Future<KeyFilePieces> keyFilePieces(ClientSession session, String clientRef, AdminSession admin) async =>
      KeyFilePieces.parse(await _json('GET', _keyFilePieces, 200, session: session, clientRef: clientRef, admin: admin));

  /// The whole list, in order; [key] stays the same when the agent retries after a lost answer. An answer that does not
  /// carry the list asked is [settingChanged]; one that cannot be read leaves the outcome unknown.
  Future<KeyFilePieces> setKeyFilePieces(ClientSession session, String clientRef, AdminSession admin, String key, List<String> pieces) async {
    if (!uuidPattern.hasMatch(key) || !KeyFilePieces.valid(pieces)) throw const ApiProblem(400, null);
    final response = await _send('PUT', _keyFilePieces, session: session, clientRef: clientRef, admin: admin, key: key, body: {'pieces': pieces});
    final value = _accepted(response, {200});
    final KeyFilePieces settings;
    try {
      settings = KeyFilePieces.parse(value);
    } on ResponseShapeError {
      throw const ApiProblem(0, null);
    }
    if (settings.pieces.join(',') != pieces.join(',')) throw ApiProblem(response.statusCode, settingChanged);
    return settings;
  }
  static const _keyFilePieces = '/api/v1/admin/settings/key-file-pieces';

  /// K94 (founder, 25 December 2026): what a driver gives before sending his file (ADMISSION to read, founder to change).
  Future<DriverFileSteps> driverFileSteps(ClientSession session, String clientRef, AdminSession admin) async =>
      DriverFileSteps.parse(await _json('GET', _driverFileSteps, 200, session: session, clientRef: clientRef, admin: admin));

  /// The whole list; [key] stays the same after a lost answer. The server puts it back in the order of the path.
  Future<DriverFileSteps> setDriverFileSteps(ClientSession session, String clientRef, AdminSession admin, String key, List<String> before) async {
    if (!uuidPattern.hasMatch(key) || !DriverFileSteps.valid(before)) throw const ApiProblem(400, null);
    final response = await _send('PUT', _driverFileSteps, session: session, clientRef: clientRef, admin: admin, key: key, body: {'before': before});
    final value = _accepted(response, {200});
    final DriverFileSteps settings;
    try {
      settings = DriverFileSteps.parse(value);
    } on ResponseShapeError {
      throw const ApiProblem(0, null);
    }
    if (settings.before.join(',') != DriverFileSteps.complete(before, settings.known).join(',')) {
      throw ApiProblem(response.statusCode, settingChanged);
    }
    return settings;
  }
  static const _driverFileSteps = '/api/v1/admin/settings/driver-file-steps';

  static const settingChanged = 'SETTING_CHANGED';
  static const _activitySettings = '/api/v1/admin/settings/activity-notifications';
  static const _disputeWindow = '/api/v1/admin/settings/payment-dispute-window';

  // K61 (founder, 16 December 2026): what waits in the person's own work, and the phones told about it.

  static const _notices = '/api/v1/admin/notices';

  /// The number on the bell, and whether something urgent is among them.
  Future<(int, bool)> unreadNotices(ClientSession session, String clientRef, AdminSession admin) async {
    final m = exact(await _json('GET', '$_notices/unread', 200, session: session, clientRef: clientRef, admin: admin), {'count', 'urgent'});
    final count = m['count'], urgent = m['urgent'];
    if (count is! int || count < 0 || urgent is! bool) throw const ResponseShapeError();
    return (count, urgent);
  }

  Future<StaffNoticePage> notices(ClientSession session, String clientRef, AdminSession admin) async =>
      StaffNoticePage.parse(await _json('GET', _notices, 200, session: session, clientRef: clientRef, admin: admin, maxBytes: 65536));

  /// [asOf]: the moment the list itself gave. What arrived since stays unread.
  Future<void> readNotices(ClientSession session, String clientRef, AdminSession admin, String asOf) =>
      _json('POST', '$_notices/read', 204, session: session, clientRef: clientRef, admin: admin, body: {'asOf': asOf});

  Future<NoticeSettings> noticeSettings(ClientSession session, String clientRef, AdminSession admin) async =>
      NoticeSettings.parse(await _json('GET', '$_notices/settings', 200, session: session, clientRef: clientRef, admin: admin));

  Future<NoticeSettings> chooseNoticeSubject(ClientSession session, String clientRef, AdminSession admin, String code,
      {required bool on}) async {
    if (!RegExp(r'^[a-z]{3,16}$').hasMatch(code)) throw const ApiProblem(400, null);
    return NoticeSettings.parse(await _json('PUT', '$_notices/subjects/$code', 200, session: session, clientRef: clientRef,
        admin: admin, body: {'state': on ? 'on' : 'off'}));
  }

  /// This browser's subscription. With [confirm] the server sends one notification at once: the second value says whether
  /// the push service took it.
  Future<(String, bool?)> addNoticeDevice(ClientSession session, String clientRef, AdminSession admin, String token,
      {required bool confirm}) async {
    final m = exact(await _json('POST', '$_notices/devices', 200, session: session, clientRef: clientRef, admin: admin,
        body: {'token': token, 'confirm': confirm ? 'yes' : 'no'}, timeout: const Duration(seconds: 30)), {'id', 'reached'});
    final reached = m['reached'];
    if (reached is! bool?) throw const ResponseShapeError();
    return (uuid(m['id']), reached);
  }

  Future<void> removeNoticeDevice(ClientSession session, String clientRef, AdminSession admin, String id) =>
      _json('DELETE', '$_notices/devices/${uuid(id)}', 204, session: session, clientRef: clientRef, admin: admin);

  // ---- The messages of the team (K114, 31 December 2026) ----

  static const _chat = '/api/v1/admin/team-chat';

  Future<int> unreadChat(ClientSession session, String clientRef, AdminSession admin) async {
    final count = exact(await _json('GET', '$_chat/unread', 200, session: session, clientRef: clientRef, admin: admin), {'count'})['count'];
    return count is int && count >= 0 ? count : throw const ResponseShapeError();
  }

  Future<ChatHome> chatHome(ClientSession session, String clientRef, AdminSession admin) async =>
      ChatHome.parse(await _json('GET', _chat, 200, session: session, clientRef: clientRef, admin: admin, maxBytes: 1048576));

  /// The latest messages, or those before [before]. Null when nothing changed since [known].
  Future<ChatPage?> chatMessages(ClientSession session, String clientRef, AdminSession admin, String conversation, {int? before, String? known}) async {
    final query = before != null ? '?before=$before' : known != null ? '?known=$known' : '';
    final response = await _send('GET', '$_chat/${uuid(conversation)}/messages$query', session: session, clientRef: clientRef, admin: admin);
    if (response.statusCode == 204 && before == null && known != null) return null;
    return ChatPage.parse(_accepted(response, {200}, maxBytes: 1048576));
  }

  /// [key] stays the same when the person tries again: one message only.
  Future<ChatMessage> sendChat(ClientSession session, String clientRef, AdminSession admin, String conversation, String key, String text) async =>
      ChatMessage.parse(await _json('POST', '$_chat/${uuid(conversation)}/messages', 201, session: session, clientRef: clientRef, admin: admin, key: key,
          body: {'text': text}, maxBytes: 65536));

  Future<ChatMessage> sendChatPicture(ClientSession session, String clientRef, AdminSession admin, String conversation, String key,
      ChatPicture picture) async {
    final request = http.Request('POST', baseUri.resolve('$_chat/${uuid(conversation)}/pictures'))..followRedirects = false;
    _authorize(request, accept: 'application/json, application/problem+json', session: session, clientRef: clientRef, admin: admin, key: key);
    request.headers['Content-Type'] = picture.type;
    request.bodyBytes = picture.bytes;
    final http.Response response;
    try {
      // A few hundred kilobytes: 8 KB a second is a very slow connection already.
      response = await Future(() async => http.Response.fromStream(await _client.send(request)))
          .timeout(Duration(seconds: (45 + picture.bytes.length ~/ 8192).clamp(45, 180)));
    } on Exception {
      throw const ApiProblem(0, null);
    }
    return ChatMessage.parse(_accepted(response, {201}));
  }

  Future<ChatMessage> removeChat(ClientSession session, String clientRef, AdminSession admin, String conversation, String message) async =>
      ChatMessage.parse(await _json('POST', '$_chat/${uuid(conversation)}/messages/${uuid(message)}/removals', 200, session: session,
          clientRef: clientRef, admin: admin));

  Future<void> readChat(ClientSession session, String clientRef, AdminSession admin, String conversation, int upTo) =>
      _json('POST', '$_chat/${uuid(conversation)}/reads', 204, session: session, clientRef: clientRef, admin: admin, body: {'upTo': '$upTo'});

  /// Only a JPEG is accepted: the server makes every picture again.
  Future<Uint8List> chatPicture(ClientSession session, String clientRef, AdminSession admin, String conversation, String message) async {
    final response = await _send('GET', '$_chat/${uuid(conversation)}/messages/${uuid(message)}/picture', session: session, clientRef: clientRef, admin: admin);
    if (response.statusCode != 200) throw _problem(response);
    final bytes = response.bodyBytes;
    if (response.headers['content-type'] != 'image/jpeg' || bytes.length < 3 || bytes[0] != 0xFF || bytes[1] != 0xD8) throw const ApiProblem(0, null);
    return bytes;
  }

  Future<http.Response> _send(String method, String path, {ClientSession? session, String? clientRef,
      AdminSession? admin, String? key, Map<String, Object?>? body, http.Client? through, String? accept,
      Duration? timeout}) async {
    final request = http.Request(method, baseUri.resolve(path))..followRedirects = false;
    _authorize(request, accept: accept ?? 'application/json, application/problem+json, image/jpeg', session: session,
        clientRef: clientRef, admin: admin, key: key);
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }
    try {
      return await http.Response.fromStream(await (through ?? _client).send(request)).timeout(timeout ?? _timeout);
    } on Exception {
      throw const ApiProblem(0, null);
    }
  }

  /// The proofs travel in headers only, the same for every kind of request.
  static void _authorize(http.BaseRequest request, {required String accept, ClientSession? session, String? clientRef,
      AdminSession? admin, String? key}) {
    request.headers['Accept'] = accept;
    if (session != null) request.headers['Authorization'] = 'Bearer ${session.token}';
    if (clientRef != null) request.headers['X-Waka-Client-Instance'] = clientRef;
    if (admin != null) request.headers['X-Waka-Admin-Session'] = admin.token;
    if (key != null) request.headers['Idempotency-Key'] = key;
  }

  static ApiProblem _problem(http.Response response) {
    String? code;
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is Map && body['code'] is String && reasonPattern.hasMatch(body['code'] as String)) code = body['code'] as String;
    } on Exception {
      code = null;
    }
    return ApiProblem(response.statusCode, code, retryAfter: _retryAfter(response.headers['retry-after']));
  }

  /// Retry-After in seconds only (1 to 2 days); an HTTP date or anything else is ignored.
  static Duration? _retryAfter(String? value) {
    if (value == null || !RegExp(r'^[0-9]{1,6}$').hasMatch(value.trim())) return null;
    final seconds = int.parse(value.trim());
    return seconds < 1 || seconds > 172800 ? null : Duration(seconds: seconds);
  }

  void close() {
    _client.close();
    _device?.close();
  }
}

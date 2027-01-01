import 'package:waka_admin/src/agent_session.dart' show randomKey;
import 'package:waka_admin/src/models.dart';

/// The server's answers about the team (K119), as the contract writes them.
String _now() => DateTime.now().toUtc().toIso8601String();

Map<String, Object?> access(String function, {String? grantId, bool fromPost = true}) => {'grantId': grantId ?? randomKey(), 'function': function, 'fromPost': fromPost};

Map<String, Object?> member(String post, String? level, {String? accountId, String? email, String? name, bool you = false, bool manageable = false,
    String? budgetGrant, List<Map<String, Object?>>? accesses, String? pausedAt, bool resumable = false, bool code = true}) => {
  'accountId': accountId ?? randomKey(), 'email': email, 'name': name, 'post': post, 'level': level,
  'since': post == 'SUPER_ADMIN' || post == 'NONE' ? null : _now(), 'secondFactorActive': code, 'lastAdminSessionAt': _now(), 'you': you,
  'manageable': manageable, 'emailBudgetGrantId': budgetGrant, 'pausedAt': pausedAt, 'resumable': resumable,
  'accesses': accesses ?? (budgetGrant == null ? null : [access('EMAIL_BUDGET', grantId: budgetGrant, fromPost: false)]),
};

Map<String, Object?> post(String post, String level, List<String> functions, {List<String>? start, int people = 0}) =>
    {'post': post, 'level': level, 'label': post, 'functions': functions, 'start': start ?? functions, 'people': people};

Map<String, Object?> assignable(String post, [String level = 'MEMBRE']) => {'post': post, 'level': level, 'label': post};

Map<String, Object?> team(List<Object?> members, {List<Object?> invitations = const [], List<Object?> assignable = const [], List<String> giveable = const [], List<Object?>? posts}) =>
    {'members': members, 'invitations': invitations, 'assignable': assignable, 'giveable': giveable, 'posts': posts};

/// Every access the founder gives one by one, as the server lists them.
final everyGiveable = [for (final f in adminFunctions) if (!const {'HABILITATIONS', 'TEAM', 'PROSPECTION'}.contains(f)) f];

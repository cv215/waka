import 'package:flutter/material.dart';

import '../../../core/presentation/waka_page.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../data/notification_models.dart';
import '../data/phone_notifications.dart';
import '../../../core/presentation/language_choice.dart';

/// « Notifications » in the account (K45): a reminder on this phone, a reminder by e-mail, each with its own switch.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key, required this.login, this.phone = const FirebasePhoneNotifications()});
  final LoginFlow login;
  final PhoneNotifications phone;
  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  NotificationGateway get _gateway => widget.login.gateway as NotificationGateway;
  NotificationPreferences? _preferences;
  bool _phoneReady = false, _busy = false;
  PhotoFailure? _failure;
  String? _message;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  Future<void> _load() async {
    final (session, client) = _context();
    final preferences = await _gateway.notificationPreferences(session, client);
    final token = await widget.phone.currentToken();
    if (token != null) await _gateway.registerPushDevice(session, client, token);
    if (mounted) setState(() { _preferences = preferences; _phoneReady = token != null; });
  }

  Future<void> _phone(bool on) => _run(() async {
    final (session, client) = _context();
    if (on) {
      final token = await widget.phone.enable();
      if (token == null) {
        _message = tr('Les notifications sont bloquées sur ce téléphone. Autorise-les dans les réglages du téléphone : Applications, Ouimoon, Notifications.');
        return;
      }
      await _gateway.registerPushDevice(session, client, token);
      await rememberNotificationsAsked();
      _phoneReady = true;
    }
    final preferences = await _gateway.changeNotifications(session, client, push: on);
    if (mounted) setState(() => _preferences = preferences);
  });

  Future<void> _email(bool on) => _run(() async {
    final (session, client) = _context();
    final preferences = await _gateway.changeNotifications(session, client, email: on);
    if (mounted) setState(() => _preferences = preferences);
  });

  (LoginSession, String) _context() {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.denied);
    return (session, client);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _failure = null; _message = null; });
    try {
      await action();
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _failure = problem.failure);
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? get _error => switch (_failure) {
    null => null,
    PhotoFailure.unavailable || PhotoFailure.uncertain => tr('Ouimoon ne répond pas pour le moment. Réessaie dans un instant.'),
    _ => tr('Ce choix n’a pas pu être enregistré. Réessaie.'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final preferences = _preferences;
    return WakaPage(
      busy: _busy,
      title: tr('Notifications'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('Un petit rappel de temps en temps quand tu n’as pas ouvert Ouimoon depuis une semaine. Jamais la nuit, au plus un tous les dix jours, et plus rien après trois rappels sans retour.'), style: muted),
        const SizedBox(height: 12),
        if (preferences == null && _error == null) const LinearProgressIndicator(),
        if (preferences != null) ...[
          if (widget.phone.available)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Rappels sur ce téléphone')),
              subtitle: Text(tr('Une notification, comme un message.')),
              value: preferences.pushReminders && _phoneReady,
              onChanged: _busy ? null : _phone,
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Rappels par e-mail')),
            subtitle: Text(preferences.emailVerified
                ? tr('Chaque e-mail a un lien pour ne plus en recevoir, en un clic.')
                : tr('Ton adresse n’est pas encore vérifiée : les rappels partiront une fois qu’elle le sera.')),
            value: preferences.emailReminders,
            onChanged: _busy ? null : _email,
          ),
          const SizedBox(height: 8),
          Text(tr('Les e-mails importants (codes, sécurité du compte) arrivent toujours, quel que soit ce choix.'), style: muted),
        ],
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 16),
            child: Semantics(liveRegion: true, child: Text(_message!))),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: theme.colorScheme.error))),
          if (preferences == null) TextButton(onPressed: _busy ? null : () => _run(_load), child: Text(tr('Réessayer'))),
        ])),
      ]),
    );
  }
}

/// Asked once on this phone, after the account opens: a short sheet, « Activer » or « Plus tard ». Nothing is asked
/// when the phone cannot receive notifications or the question was already answered.
Future<void> offerPhoneNotifications(BuildContext context, LoginFlow login,
    {PhoneNotifications phone = const FirebasePhoneNotifications()}) async {
  final session = login.session, client = login.clientInstance, found = login.gateway;
  if (!phone.available || found is! NotificationGateway || session == null || client == null) return;
  final NotificationGateway gateway = found as NotificationGateway;
  final existing = await phone.currentToken();
  if (existing != null) {
    // Already allowed: this phone is (again) tied to the account now signed in.
    try { await gateway.registerPushDevice(session, client, existing); } on PhotoProblem catch (_) {}
    return;
  }
  if (await notificationsAsked() || !context.mounted) return;
  await rememberNotificationsAsked();
  if (!context.mounted) return;
  final yes = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Un rappel de temps en temps ?'), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(tr('Ouimoon te fait signe quand tu ne l’as pas ouvert depuis une semaine. Jamais la nuit, et tu peux l’arrêter à tout moment dans Compte, Notifications.')),
        const SizedBox(height: 20),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Activer les rappels'))),
        const SizedBox(height: 8),
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Plus tard'))),
      ],
    ))),
  );
  if (yes != true) return;
  final token = await phone.enable();
  if (token == null) return;
  try {
    await gateway.registerPushDevice(session, client, token);
  } on PhotoProblem catch (_) {}
}

/// Signing out: this phone stops receiving this account's reminders (best effort, never blocks the sign-out).
Future<void> forgetThisPhone(LoginFlow login, {PhoneNotifications phone = const FirebasePhoneNotifications()}) async {
  final session = login.session, client = login.clientInstance, found = login.gateway;
  if (!phone.available || found is! NotificationGateway || session == null || client == null) return;
  final NotificationGateway gateway = found as NotificationGateway;
  try {
    final token = await phone.currentToken().timeout(const Duration(seconds: 3));
    if (token != null) await gateway.forgetPushDevice(session, client, token).timeout(const Duration(seconds: 5));
  } catch (_) {}
}

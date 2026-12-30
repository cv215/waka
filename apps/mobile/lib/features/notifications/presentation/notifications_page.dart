import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../../core/presentation/waka_page.dart';
import '../../home/presentation/permission_help.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/presentation/contact_number_page.dart' show contactNumberOpen;
import '../../rides/presentation/arrival_question.dart' show arrivalQuestionOpen;
import '../data/notification_models.dart';
import '../data/phone_notifications.dart';
import '../data/web_push.dart' show webPushUnsubscribe;
import '../../../core/app_variant.dart';
import '../../../core/presentation/language_choice.dart';

/// « Notifications » in the account (K45): « Activité et bons plans » on this phone or browser (founder, 13 December
/// 2026), a reminder by e-mail, each with its own switch. The alerts of the person's rides are not behind either.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key, required this.login, this.phone = const DevicePhoneNotifications()});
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
    await prepareWebPush(widget.login);
    final preferences = await _gateway.notificationPreferences(session, client);
    final token = await widget.phone.currentToken();
    if (token != null) await _gateway.registerPushDevice(session, client, token);
    if (mounted) setState(() { _preferences = preferences; _phoneReady = token != null; });
  }

  /// Once allowed again, the choice he had made is finished for him.
  Future<void> _repair() async {
    if (await openNotificationHelp(context, () async => await widget.phone.enable() != null) && mounted) await _phone(true);
  }

  Future<void> _phone(bool on) => _run(() async {
    final (session, client) = _context();
    if (on) {
      final token = await widget.phone.enable();
      if (token == null) {
        _message = notificationsBlockedText;
        return;
      }
      await _gateway.registerPushDevice(session, client, token);
      await rememberNotificationsAsked();
      _phoneReady = true;
    }
    final preferences = await _gateway.changeNotifications(session, client, push: on);
    if (mounted) setState(() => _preferences = preferences);
  });

  /// Founder, 14 December 2026 (« fais un test réel pour que je puisse vérifier »): one real notification, now, here.
  Future<void> _trial() => _run(() async {
    final (session, client) = _context();
    final token = await widget.phone.currentToken();
    if (token == null) {
      _phoneReady = false;
      _message = notificationsBlockedText;
      return;
    }
    try {
      await _gateway.sendTrialNotification(session, client, token);
      _message = kIsWeb
          ? tr('Envoyée : elle arrive dans quelques secondes sur ce navigateur.')
          : tr('Envoyée : elle arrive dans quelques secondes sur ce téléphone.');
    } on PhotoProblem catch (problem) {
      switch (problem.failure) {
        case PhotoFailure.notFound:
          _phoneReady = false;
          _message = kIsWeb
              ? tr('Ce navigateur n’est plus inscrit. Réactive « Activité et bons plans », puis réessaie.')
              : tr('Ce téléphone n’est plus inscrit. Réactive « Activité et bons plans », puis réessaie.');
        case PhotoFailure.tooManyAttempts:
          _message = tr('Trois essais par heure au plus. Réessaie un peu plus tard.');
        case PhotoFailure.unavailable:
          _message = tr('L’envoi n’a pas abouti. Réessaie dans un instant.');
        default:
          rethrow;
      }
    }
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
        Text(!appVariant.rides ? tr('Nouvelles courses, messages et demandes de voyage : Ouimoon te prévient. Les rappels sont rares, jamais la nuit.')
            : tr('Ouimoon te fait signe quand c’est utile : des chauffeurs près de toi, des places libres sur un trajet que tu as cherché, la pluie qui arrive. Quelques notifications par jour, jamais la nuit.'), style: muted),
        const SizedBox(height: 12),
        if (preferences == null && _error == null) const LinearProgressIndicator(),
        if (preferences != null) ...[
          if (widget.phone.available)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Activité et bons plans')),
              subtitle: Text(kIsWeb ? tr('Sur ce navigateur, comme un message.') : tr('Sur ce téléphone, comme un message.')),
              value: preferences.pushReminders && _phoneReady,
              onChanged: _busy ? null : _phone,
            ),
          if (widget.phone.available && preferences.pushReminders && _phoneReady)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: _busy ? null : _trial,
                icon: const Icon(Icons.notifications_active_outlined),
                label: Text(tr('M’envoyer une notification maintenant')),
              ),
            ),
          const SizedBox(height: 8),
          // Founder, 22 December 2026 (« pas de fonctionnalité inutile »): the server sends no reminder by e-mail, so the
          // switch « Rappels par e-mail » is gone; and a device that can receive nothing is told so.
          Text(widget.phone.available
              ? tr('Les alertes de tes courses et de tes voyages arrivent toujours, comme les e-mails importants (codes, sécurité du compte), quels que soient ces choix.')
              : tr('Cet appareil ne peut pas recevoir de notifications. Garde Ouimoon ouvert tant que tu attends ou suis une course ou un voyage : tout s’affiche à l’écran.'),
              style: widget.phone.available ? muted : theme.textTheme.bodyLarge),
        ],
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 16),
            child: Semantics(liveRegion: true, child: Text(_message!))),
        if (_message == notificationsBlockedText) Padding(padding: const EdgeInsets.only(top: 8), child: FilledButton(
            onPressed: _busy ? null : _repair, child: Text(tr('Voir comment les autoriser')))),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: theme.colorScheme.error))),
          if (preferences == null) TextButton(onPressed: _busy ? null : () => _run(_load), child: Text(tr('Réessayer'))),
        ])),
      ]),
    );
  }
}

bool _offering = false;

/// Where to allow the notifications that this phone or browser refuses.
String get notificationsBlockedText => kIsWeb
    ? tr('Les notifications sont bloquées pour ce site. Autorise-les dans les réglages du navigateur, puis réessaie.')
    : tr('Les notifications sont bloquées sur ce téléphone. Autorise-les dans les réglages du téléphone : Applications, Ouimoon, Notifications.');

/// A short sheet, « Activer » or « Plus tard » (founder, 14 December 2026: « Dès l'ouverture »): a few seconds after the
/// app opens ([atOpening]), and once more at the first useful action after a « Plus tard » ([NotificationsOffer]).
/// Nothing is asked when it cannot receive notifications (an iPhone only from its home screen) or the question was
/// answered. A phone already allowed (Android 12 and older never ask) is tied again to the account for the ride
/// alerts, and still sees the sheet: the activity notifications leave only after « Activer » (security review of
/// 13 December 2026). Never two sheets at once.
Future<void> offerPhoneNotifications(BuildContext context, LoginFlow login,
    {PhoneNotifications phone = const DevicePhoneNotifications(), bool atOpening = false}) async {
  if (_offering) return;
  _offering = true;
  try {
    await _offerPhoneNotifications(context, login, phone, atOpening);
  } finally {
    _offering = false;
  }
}

Future<void> _offerPhoneNotifications(BuildContext context, LoginFlow login, PhoneNotifications phone, bool atOpening) async {
  final session = login.session, client = login.clientInstance, found = login.gateway;
  await prepareWebPush(login);
  if (!phone.available || found is! NotificationGateway || session == null || client == null) return;
  final NotificationGateway gateway = found as NotificationGateway;
  final existing = await phone.currentToken();
  if (existing != null) {
    // Already allowed: this phone is (again) tied to the account now signed in, for the ride alerts.
    try { await gateway.registerPushDevice(session, client, existing); } on PhotoProblem catch (_) {}
  }
  final offer = await notificationsOffer();
  // After « Plus tard », the opening asks nothing more: the next price does, once.
  if (offer == NotificationsOffer.done || (atOpening && offer == NotificationsOffer.later) || !context.mounted) return;
  try {
    // Already said yes (in Compte, or on another phone): nothing to ask.
    if ((await gateway.notificationPreferences(session, client)).pushReminders) {
      await rememberNotificationsAsked();
      return;
    }
  } on PhotoProblem catch (_) {
    return; // asked another time, when Ouimoon answers
  }
  // Never over the question about a ride (founder, 16 December 2026) or the number to give: asked another time, not counted.
  if (!context.mounted || arrivalQuestionOpen || contactNumberOpen) return;
  // Remembered before the sheet shows: closing it any other way counts as « Plus tard ».
  await (offer == NotificationsOffer.open ? rememberNotificationsLater() : rememberNotificationsAsked());
  if (!context.mounted) return;
  final yes = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    // Scrolls on a small phone held sideways: the sheet never cuts the buttons.
    builder: (context) => SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Recevoir les bons plans de Ouimoon ?'), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(tr('Des chauffeurs près de toi, des places libres sur tes trajets, la pluie qui arrive : Ouimoon te fait signe, quelques fois par jour et jamais la nuit. Tu peux l’arrêter à tout moment dans Compte, Notifications.')),
        const SizedBox(height: 20),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Activer les notifications'))),
        const SizedBox(height: 8),
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Plus tard'))),
      ],
    ))),
  );
  if (yes != true) return;
  await rememberNotificationsAsked();
  // His yes counts even if the page closed meanwhile: _turnOn looks at the page itself before showing anything.
  // ignore: use_build_context_synchronously
  await _turnOn(context, gateway, session, client, phone, existing);
}

/// The person said yes: this phone is registered and the activity notifications start, or he is shown how to allow them.
Future<void> _turnOn(BuildContext context, NotificationGateway gateway, LoginSession session, String client, PhoneNotifications phone,
    String? existing) async {
  final token = existing ?? await phone.enable();
  if (token == null) {
    // Founder, 16 December 2026: a refusal is always told, here and in the driver's « En ligne ».
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(persist: false, duration: const Duration(seconds: 10), content: Text(notificationsBlockedText),
          action: SnackBarAction(label: tr('Les autoriser'), onPressed: () async {
            if (!context.mounted) return;
            final on = await openNotificationHelp(context, () async => await phone.enable() != null);
            if (on && context.mounted) await _turnOn(context, gateway, session, client, phone, null);
          })));
    }
    return;
  }
  try {
    if (existing == null) await gateway.registerPushDevice(session, client, token);
    // The person's yes: only now do the activity notifications start.
    await gateway.changeNotifications(session, client, push: true);
  } on PhotoProblem catch (_) {
    await forgetNotificationsAsked(); // the yes did not reach Ouimoon: asked again another time, never lost
  }
}

/// Founder, 15 December 2026 (« que ça fonctionne téléphone éteint »): no browser keeps the driver's page alive on a
/// locked phone or behind Waze, but it still shows Ouimoon's notifications, which ring for a ride (push-sw.js). Asked when
/// he touches « En ligne »; refused, he is online all the same. The activity notifications keep their own « Activer ».
/// False when the phone could ring and the person, or the phone, refused: he is then told what he misses.
Future<bool> ringForRides(LoginFlow login, {PhoneNotifications phone = const DevicePhoneNotifications()}) async {
  final session = login.session, client = login.clientInstance, found = login.gateway;
  await prepareWebPush(login);
  if (!phone.available || found is! NotificationGateway || session == null || client == null) return true;
  final token = await phone.enable();
  if (token == null) return false;
  try {
    await (found as NotificationGateway).registerPushDevice(session, client, token);
  } on PhotoProblem catch (_) {} // tried again the next time he goes online
  return true;
}

/// What this phone can hear about a ride while it is locked.
enum LockedPhone {
  /// Its notifications are allowed and Ouimoon knows it: the client is told.
  told,
  /// It could be told: the person has not allowed it yet, or Ouimoon could not be reached.
  couldBeTold,
  /// No notification can come here (an iPhone's browser before the home screen, an old one).
  never,
}

/// Audit of 21 December 2026: during a search, « you may lock your phone » is said only when it is true. Asks the person
/// nothing; ties this phone to the account again, for that is what makes the alert arrive.
Future<LockedPhone> lockedPhone(LoginFlow login, {PhoneNotifications phone = const DevicePhoneNotifications()}) async {
  final session = login.session, client = login.clientInstance, found = login.gateway;
  await prepareWebPush(login);
  if (!phone.available || found is! NotificationGateway || session == null || client == null) return LockedPhone.never;
  final token = await phone.currentToken();
  if (token == null) return LockedPhone.couldBeTold;
  try {
    await (found as NotificationGateway).registerPushDevice(session, client, token);
    return LockedPhone.told;
  } on PhotoProblem catch (_) {
    return LockedPhone.couldBeTold;
  }
}

/// The Android app has its own service and its own ringing (stay_online_io.dart).
Future<bool> websiteRideAlerts(LoginFlow login) => kIsWeb ? ringForRides(login) : Future.value(true);

/// Signing out: this phone stops receiving this account's reminders (best effort, never blocks the sign-out).
Future<void> forgetThisPhone(LoginFlow login, {PhoneNotifications phone = const DevicePhoneNotifications()}) async {
  final session = login.session, client = login.clientInstance, found = login.gateway;
  try {
    if (phone.available && found is NotificationGateway && session != null && client != null) {
      final token = await phone.currentToken().timeout(const Duration(seconds: 3));
      if (token != null) await (found as NotificationGateway).forgetPushDevice(session, client, token).timeout(const Duration(seconds: 5));
    }
  } catch (_) {}
  // Second security review of 13 December 2026: on a shared computer the browser's subscription ends even when the
  // server's key could not be read at start or the server cannot be told.
  if (kIsWeb) await webPushUnsubscribe().timeout(const Duration(seconds: 3), onTimeout: () {});
}

/// The website: the server's public Web Push key, read once (best effort; without it the website asks nothing).
Future<void> prepareWebPush(LoginFlow login) async {
  if (!kIsWeb || WebPhoneNotifications.publicKey != null) return;
  final session = login.session, client = login.clientInstance, found = login.gateway;
  if (found is! ActivityGateway || session == null || client == null) return;
  try {
    WebPhoneNotifications.publicKey = await (found as ActivityGateway).webPushKey(session, client).timeout(const Duration(seconds: 8));
  } catch (_) {}
}

String? _languageTold;

/// The language of the notification texts follows the app's (best effort, once per language and per run).
Future<void> reportNotificationLanguage(LoginFlow login) async {
  final session = login.session, client = login.clientInstance, found = login.gateway;
  final language = appLanguage.value.name;
  if (found is! ActivityGateway || session == null || client == null || _languageTold == language) return;
  try {
    await (found as ActivityGateway).notificationLanguage(session, client, language);
    _languageTold = language;
  } catch (_) {}
}

/// An activity notification was opened: the founder's counts by kind (best effort).
Future<void> reportNotificationOpened(LoginFlow login, String id) async {
  final session = login.session, client = login.clientInstance, found = login.gateway;
  if (found is! ActivityGateway || session == null || client == null) return;
  try { await (found as ActivityGateway).notificationOpened(session, client, id); } catch (_) {}
}

final Set<String> _routesTold = {};

/// An intercity route looked for, as two town codes (best effort, once per route and per run).
Future<void> rememberVoyageRoute(LoginFlow login, String fromCity, String toCity) async {
  final session = login.session, client = login.clientInstance, found = login.gateway;
  final route = '$fromCity>$toCity';
  if (found is! ActivityGateway || session == null || client == null || fromCity == toCity || _routesTold.contains(route)) return;
  _routesTold.add(route);
  try { await (found as ActivityGateway).voyageInterest(session, client, fromCity, toCity); } catch (_) { _routesTold.remove(route); }
}

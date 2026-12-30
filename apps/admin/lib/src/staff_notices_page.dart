import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'shell.dart' show sectionIcon;
import 'staff_notices.dart';
import 'staff_push.dart';
import 'tasks.dart';

/// What the bell opens: what waits in the person's work and what is done, this phone, and the choice of subjects. Gives
/// back the section of the line that was touched, or nothing. A whole page on a phone, a panel on a computer.
class NoticesView extends StatefulWidget {
  const NoticesView({super.key, required this.session, required this.bell});
  final AgentSession session;
  final NoticeBell bell;
  @override
  State<NoticesView> createState() => _NoticesViewState();
}

class _NoticesViewState extends State<NoticesView> {
  List<StaffNotice>? _notices;
  NoticeSettings? _settings;
  PhoneState? _phone;
  String? _listProblem, _settingsProblem, _message;
  bool _loading = false, _busy = false, _choosing = false;
  final Set<String> _changing = {};
  AgentSession get s => widget.session;
  String get _here => s.push.phone ? 'ce téléphone' : 'cet ordinateur';

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// The session ended: this page goes with it, the administration opens again or asks to sign in.
  bool _lost(Object problem) {
    s.handleSessionLoss(problem);
    if (s.admin != null || !mounted) return false;
    // Once only: the list and the settings are refused together, and the second one must not close the page underneath.
    if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.of(context).pop();
    return true;
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() { _loading = true; _message = null; });
    await Future.wait([_loadNotices(), _loadSettings()]);
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadNotices() async {
    final client = s.client, admin = s.admin;
    if (client == null || admin == null) return;
    final StaffNoticePage page;
    try {
      page = await s.api.notices(client, s.clientRef, admin);
      if (!mounted) return;
      setState(() { _notices = page.notices; _listProblem = null; });
    } on Object catch (problem) {
      if (_lost(problem) || !mounted) return;
      // Said even with a list on the screen: it is an old one.
      setState(() => _listProblem = messageFor(problem));
      return;
    }
    try {
      await s.api.readNotices(client, s.clientRef, admin, page.asOf);
      widget.bell.seen();
    } on Object catch (problem) {
      // The list is there: only the number on the bell stays.
      _lost(problem);
    }
  }

  Future<void> _loadSettings() async {
    final client = s.client, admin = s.admin;
    if (client == null || admin == null) return;
    try {
      final settings = await s.api.noticeSettings(client, s.clientRef, admin);
      final phone = await phoneState(s, settings);
      if (mounted) setState(() { _settings = settings; _phone = phone; _settingsProblem = null; });
    } on Object catch (problem) {
      if (_lost(problem) || !mounted) return;
      setState(() {
        _settingsProblem = messageFor(problem);
        // What is on the screen is the old answer: said, unless something more useful already is.
        if (_settings != null) _message ??= _settingsProblem;
      });
    }
  }

  String _words(Object problem) => problem is ApiProblem && {'TOO_MANY_REQUESTS', 'RATE_LIMITED'}.contains(problem.code)
      ? 'Trop d’essais en une heure. Réessaie un peu plus tard.' : messageFor(problem);

  /// « Activer » and « Réactiver »: the browser asks its question, then one notification leaves at once.
  Future<void> _turnOn() async {
    final client = s.client, admin = s.admin, key = _settings?.publicKey, push = s.push;
    if (client == null || admin == null || key == null || _busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      final before = push.owner == client.accountId ? push.device : null;
      // Refused by the push service: the old subscription is dead, the browser makes a new one.
      if (_phone == PhoneState.refused) await push.unsubscribe();
      final token = await push.token(key, ask: true);
      if (token == null) {
        _message = push.reach == PushReach.blocked ? null
            : 'Les notifications n’ont pas été autorisées sur $_here. Touche à nouveau le bouton, puis « Autoriser ».';
      } else {
        final (id, reached) = await s.api.addNoticeDevice(client, s.clientRef, admin, token, confirm: true);
        push.remember(client.accountId, id);
        if (before != null && before != id) {
          try {
            await s.api.removeNoticeDevice(client, s.clientRef, admin, before);
          } on ApiProblem {
            // Already forgotten by the server.
          }
        }
        // Silent, and the page is open: on an iPhone it goes straight to the list (founder, 16 December 2026: « rien reçu »).
        _message = reached == true ? (push.phone
                ? 'C’est activé. Une première notification arrive, sans son : si tu ne la vois pas, balaie depuis le haut de l’écran.'
                : 'C’est activé. Une première notification arrive, sans son, dans les notifications de cet ordinateur.')
            : 'C’est enregistré, mais la première notification n’est pas partie. Réessaie dans quelques minutes.';
      }
      await _loadSettings();
    } on PushUnreachable {
      _message = 'C’est autorisé, mais le service de notifications de ton navigateur ne répond pas. Vérifie ta connexion, puis '
          'touche à nouveau le bouton. Si cela continue, essaie avec un autre navigateur.';
    } on Object catch (problem) {
      if (_lost(problem)) return;
      _message = _words(problem);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(NoticeDevice device) async {
    final client = s.client, admin = s.admin, push = s.push;
    if (client == null || admin == null || _busy) return;
    setState(() { _busy = true; _message = null; });
    final here = device.id == push.device;
    try {
      await s.api.removeNoticeDevice(client, s.clientRef, admin, device.id);
      if (here) {
        push.remember(null, null);
        await push.unsubscribe();
      }
      _message = here ? 'Plus aucune notification sur $_here. La cloche continue.' : '${device.label} ne reçoit plus rien.';
      await _loadSettings();
    } on Object catch (problem) {
      if (_lost(problem)) return;
      _message = _words(problem);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choose(NoticeSubject subject, bool on) async {
    final client = s.client, admin = s.admin;
    if (client == null || admin == null || _changing.contains(subject.code)) return;
    setState(() { _changing.add(subject.code); _message = null; });
    try {
      final settings = await s.api.chooseNoticeSubject(client, s.clientRef, admin, subject.code, on: on);
      if (mounted) setState(() => _settings = settings);
      widget.bell.refresh();
    } on Object catch (problem) {
      if (_lost(problem)) return;
      _message = _words(problem);
    } finally {
      if (mounted) setState(() => _changing.remove(subject.code));
    }
  }

  void _openLine(NoticeLine line) => Navigator.of(context).pop(line.section);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: !_choosing,
      onPopInvokedWithResult: (popped, _) { if (!popped) setState(() => _choosing = false); },
      child: Material(color: AdminColors.paper, child: SafeArea(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(4, 6, 8, 6), child: Row(children: [
          IconButton(tooltip: _choosing ? 'Retour aux notifications' : 'Fermer',
              onPressed: () => Navigator.of(context).maybePop(), icon: Icon(_choosing ? Icons.arrow_back : Icons.close)),
          const SizedBox(width: 4),
          Expanded(child: Text(_choosing ? 'Réglages' : 'Notifications', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: text.titleLarge)),
          if (!_choosing) ...[
            IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
            IconButton(tooltip: 'Réglages des notifications', onPressed: () => setState(() { _choosing = true; _message = null; }),
                icon: const Icon(Icons.tune)),
          ],
        ])),
        SizedBox(height: 2, child: _loading || _busy ? const LinearProgressIndicator(minHeight: 2) : null),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: _choosing ? _choices(context) : _list(context))),
      ]))),
    );
  }

  Widget _title(BuildContext context, String title) => Padding(padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleMedium)));

  Widget _note(String text) => Padding(padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(liveRegion: true, child: Text(text)));

  List<Widget> _list(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final notices = _notices;
    final lines = notices == null ? const <NoticeLine>[] : NoticeLine.of(notices);
    final waiting = lines.where((line) => !line.done).toList(), done = lines.where((line) => line.done).toList();
    return [
      if (_message != null) _note(_message!),
      if (_listProblem != null) ...[
        _note('Les notifications n’ont pas pu être lues. ${_listProblem!}'),
        Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: _loading ? null : _load, child: const Text('Réessayer'))),
      ],
      if (notices == null && _listProblem == null) const LoadingRows(),
      if (notices != null && waiting.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 28), child: Column(children: [
        Icon(Icons.notifications_none, size: 36, color: AdminColors.mute),
        const SizedBox(height: 12),
        Text('Rien ne t’attend', style: text.titleMedium, textAlign: TextAlign.center),
        const SizedBox(height: 4),
        Text('Dès que quelque chose arrive dans ton travail, c’est écrit ici.', style: text.bodySmall, textAlign: TextAlign.center),
      ])),
      if (waiting.isNotEmpty) ...[
        AdminHeading('En attente', count: '${waiting.length}', icon: Icons.inbox_outlined),
        const SizedBox(height: 8),
        AdminPanel(padding: 2, gap: 0, children: [
          for (final (index, line) in waiting.indexed) ...[
            if (index > 0) const Divider(indent: 12, endIndent: 12),
            _row(line),
          ],
        ]),
        const SizedBox(height: 14),
      ],
      if (_phone != null && _phone != PhoneState.on) ...[_phoneCard(context), const SizedBox(height: 12)],
      if (done.isNotEmpty) ...[_title(context, 'Déjà traité'), for (final line in done) _row(line)],
    ];
  }

  Widget _row(NoticeLine line) {
    final section = AdminSection.values.asNameMap()[line.section];
    final when = waited(line.since, DateTime.now());
    return TaskRow(
      key: ValueKey('notice-${line.key}'),
      icon: section == null ? Icons.notifications_none : sectionIcon(section),
      title: line.text,
      detail: line.count > 1 ? 'Le plus récent : $when' : '${when[0].toUpperCase()}${when.substring(1)}',
      pill: line.urgent ? 'Urgent' : line.unread ? 'Nouveau' : null,
      urgency: line.urgent ? Urgency.urgent : Urgency.normal,
      onTap: section == null ? null : () => _openLine(line),
    );
  }

  /// This phone, with the button that repairs whatever is wrong.
  Widget _phoneCard(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final here = s.push.phone ? 'Ce téléphone' : 'Cet ordinateur';
    final (String title, String words, String? button) = switch (_phone!) {
      PhoneState.on => ('$here te prévient', 'Même quand l’administration est fermée.', null),
      PhoneState.off => ('Reçois-les sur $_here',
          'Ce qui attend dans ton travail arrive ici, même écran verrouillé. Fais-le seulement sur un appareil à toi.',
          'Activer les notifications'),
      PhoneState.refused => ('$here ne reçoit plus rien', 'Les notifications ont cessé d’y arriver. Un bouton suffit à réparer.',
          'Réactiver les notifications'),
      PhoneState.homeScreen => ('Sur iPhone, il faut d’abord l’icône',
          'Touche Partager, puis « Sur l’écran d’accueil ». Ouvre ensuite Ouimoon admin avec sa nouvelle icône et reviens ici.', null),
      PhoneState.blocked => ('Les notifications sont bloquées ici', s.push.apple
          ? 'Ouvre Réglages, puis Notifications, puis Ouimoon admin, et autorise-les. Reviens ensuite ici et actualise.'
          : 'Touche l’icône à gauche de l’adresse du site, puis Notifications, puis Autoriser. Recharge ensuite la page.', null),
      PhoneState.unable => ('Pas de notification sur $_here', _settings?.publicKey == null
          ? 'Le serveur ne peut pas encore prévenir les téléphones. La cloche fonctionne quand même.'
          : 'Ce navigateur n’en reçoit pas. Ouvre l’administration avec Chrome, ou avec Safari sur iPhone. La cloche fonctionne quand même.',
          null),
    };
    return Container(
      key: ValueKey('notices-phone-${_phone!.name}'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(color: _phone == PhoneState.refused ? AdminColors.amberWash : AdminColors.wash, borderRadius: AdminRadii.tile),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AdminHeading(title, icon: s.push.phone ? Icons.phone_iphone : Icons.desktop_windows_outlined),
        const SizedBox(height: 4),
        Text(words, style: text.bodySmall?.copyWith(color: AdminColors.soft)),
        if (button != null) ...[
          const SizedBox(height: 12),
          FilledButton(onPressed: _busy ? null : _turnOn, child: Text(button, textAlign: TextAlign.center)),
        ],
      ]),
    );
  }

  List<Widget> _choices(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final settings = _settings;
    if (settings == null) {
      return [
        if (_settingsProblem != null) ...[
          _note('Les réglages n’ont pas pu être lus. ${_settingsProblem!}'),
          Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: _loading ? null : _load, child: const Text('Réessayer'))),
        ] else const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
      ];
    }
    return [
      if (_message != null) _note(_message!),
      if (_phone != null) _phoneCard(context),
      _title(context, 'Ce que tu reçois'),
      for (final subject in settings.subjects)
        if (subject.always)
          ListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 4), title: Text(subject.label),
              subtitle: const Text('Jour et nuit, avec un son court'),
              trailing: Text('Toujours', style: text.labelMedium?.copyWith(color: AdminColors.mute)))
        else
          SwitchListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 4), title: Text(subject.label), value: subject.on,
              onChanged: _changing.contains(subject.code) ? null : (on) => _choose(subject, on)),
      const SizedBox(height: 8),
      Text('Sauf les urgences, tout arrive sans son, de 7 h à 21 h (heure de Douala). Ce qui tombe la nuit est regroupé en une '
          'seule notification le matin.', style: text.bodySmall),
      if (settings.devices.isNotEmpty) ...[
        _title(context, 'Appareils prévenus (${settings.devices.length} sur ${settings.maxDevices})'),
        for (final device in settings.devices)
          ListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: Text(device.id == s.push.device ? '${device.label} ($_here)' : device.label),
              subtitle: Text(device.refusedSince == null ? 'Depuis le ${dayMonth(device.since)}'
                  : 'Ne reçoit plus rien depuis le ${dayMonth(device.refusedSince!)}'),
              trailing: TextButton(onPressed: _busy ? null : () => _remove(device), child: const Text('Retirer'))),
      ],
    ];
  }
}

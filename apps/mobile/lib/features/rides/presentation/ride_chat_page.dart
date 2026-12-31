import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../calls/presentation/call_button.dart';
import '../../calls/application/voice_calls.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../drivers/presentation/driver_application_page.dart' show PhotoPicker, pickWithDevice;
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../incidents/presentation/incident_forms.dart';
import '../application/after_rides.dart';
import '../application/screen_changes.dart';

/// Founder, 9 December 2026: the ride's client and driver write to each other inside Ouimoon, so that no phone number
/// has to circulate. Ready-made messages, free text (the server refuses numbers, links and e-mail addresses) and photos
/// to show where one stands. Open from the driver's acceptance to 30 minutes after the end of the ride.
class RideChatPage extends StatefulWidget {
  RideChatPage({super.key, required this.login, required CityRideView ride, this.pickPhoto = pickWithDevice,
      this.pollEvery = const Duration(seconds: 4), this.onSeen})
      : rideId = ride.reservationId, viewerRole = ride.viewerRole, after = false,
        otherName = ride.viewerRole == 'client' ? ride.driver?.firstName : ride.clientFirstName;

  /// Founder, 30 December 2026: the ride is over, something may have been left in the car. The client also makes the driver's
  /// phone ring.
  RideChatPage.after({super.key, required this.login, required AfterRideView ride, this.pickPhoto = pickWithDevice,
      this.pollEvery = const Duration(seconds: 4), this.onSeen})
      : rideId = ride.reservationId, viewerRole = ride.viewerRole, otherName = ride.otherFirstName, after = true;

  final LoginFlow login;
  final String rideId, viewerRole;
  final String? otherName;
  final bool after;
  final PhotoPicker pickPhoto;
  /// Null in tests: the list refreshes after each sending only.
  final Duration? pollEvery;
  /// How many messages of the other party this screen has shown (the ride's panel no longer calls them new).
  final ValueChanged<int>? onSeen;
  @override
  State<RideChatPage> createState() => _RideChatPageState();
}

/// « Messages » and, once the ride is paid, « Appeler »: the two ways to reach the other person, on the ride's panel.
class ContactRow extends StatelessWidget {
  const ContactRow({super.key, required this.login, required this.ride, required this.seen, required this.onChat});
  final LoginFlow login;
  final CityRideView ride;
  final int seen;
  final VoidCallback onChat;
  @override
  Widget build(BuildContext context) {
    final unseen = ride.messagesFromOther - seen;
    return Padding(padding: const EdgeInsets.only(top: 6), child: LayoutBuilder(builder: (context, room) => Row(children: [
      Expanded(child: OutlinedButton.icon(onPressed: onChat, icon: const Icon(Icons.chat_bubble_outline), label: Text(rideChatLabel(unseen)))),
      CallButton(login: login, rideId: ride.reservationId, drives: ride.viewerRole == 'driver', short: unseen > 0 || room.maxWidth < 300),
    ])));
  }
}

/// The ride panel's button: how many messages of the other party were not shown yet.
String rideChatLabel(int unseen) => unseen > 0 ? tr('Messages · {count} nouveau(x)', {'count': unseen}) : tr('Messages');

/// Ready-made messages, the most useful at a pickup, then about something left in the car.
List<String> rideChatPresets(String viewerRole, {bool after = false}) => after
    ? viewerRole == 'client'
        ? [tr('J’ai oublié quelque chose'), tr('Regarde sur la banquette arrière'), tr('Où se retrouver ?')]
        : [tr('Je regarde tout de suite'), tr('Je l’ai trouvé'), tr('Je ne vois rien'), tr('Tu as oublié quelque chose')]
    : viewerRole == 'client'
    ? [tr('J’arrive'), tr('Je suis devant'), tr('Où es-tu exactement ?')]
    : [tr('J’arrive'), tr('Je suis devant'), tr('Je suis là dans 2 minutes')];

String rideChatMessage(PhotoProblem problem) => switch (problem.code) {
  'CONTACT_BLOCKED' => tr('Pas de numéro, de lien ni d’adresse e-mail dans les messages : tout passe par Ouimoon.'),
  'TOO_MANY_ATTEMPTS' => tr('Trop de messages d’un coup : attends un peu.'),
  'NOT_EDITABLE' => tr('La course est terminée : les messages sont fermés.'),
  _ => switch (problem.failure) {
    PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie : le message ne sera envoyé qu’une fois.'),
    PhotoFailure.rejectedFile || PhotoFailure.invalid => tr('Cette photo n’a pas pu être envoyée : choisis une photo JPEG ou PNG.'),
    PhotoFailure.tooLarge => tr('Cette photo est trop lourde (10 Mo au plus).'),
    _ => tr('Le message n’est pas parti. Réessaie.'),
  },
};

class _RideChatPageState extends State<RideChatPage> {
  RideChatGateway get _gateway => widget.login.gateway as RideChatGateway;
  final _text = TextEditingController();
  final _scroll = ScrollController();
  List<RideMessageView> _messages = const [];
  List<PastCallView> _calls = const [];
  final Map<String, Future<List<int>>> _photos = {};
  /// A resend of the same text keeps its key: the server records it once.
  final Map<String, String> _keys = {};
  String? _photoKey;
  List<int>? _photoSent;
  String? _message;
  bool _busy = false;
  /// Whether the messages were read once, or could not be.
  bool _read = false, _unread = false;
  /// Read again when the server tells of a new message (a send still reads the list again at once).
  LiveRefresh? _live;
  /// Without a network for as long as the contact lasts after a ride: it may be over, and nobody could say so. Nothing of the
  /// other person stays meanwhile; the first answer brings it back if the ride goes on.
  Timer? _unheard;
  bool _silent = false;
  void _heard() {
    _silent = false;
    _unheard?.cancel();
    _unheard = Timer(const Duration(minutes: 30), () {
      if (mounted) setState(() { _messages = const []; _calls = const []; _photos.clear(); _read = false; _unread = _silent = true; });
    });
  }
  /// The ride was asked for less than a minute ago ([_rideOver]).
  Timer? _rideAsked;

  bool get _client => widget.viewerRole == 'client';

  /// The 30 minutes after the ride, as the server gives them; null during the ride and once they are over.
  late final _after = AfterRides.of(widget.login);
  AfterRideView? get _open => _after.ride(widget.rideId);
  /// The ride is over: opened so, or ended while this page was on the screen.
  late bool _ended = widget.after;
  late final int _from = _after.readings;
  /// The server alone closes the contact, once it has answered: a phone set to the wrong time changes nothing.
  bool get _over => _ended && _open == null && _after.readings > _from;
  /// The answer to the last ring, and the key of one whose answer was lost: it rings once.
  String? _ringText, _ringKey, _reported;
  bool _ringRefused = false;
  /// What was said of the last ring holds until it may ring again.
  Timer? _ringSaid;

  @override
  void initState() {
    super.initState();
    _from;
    _after.addListener(_afterChanged);
    if (widget.after) _readAfter();
    _refresh();
    if (widget.pollEvery case final every?) {
      _heard();
      _live = LiveRefresh(login: widget.login, parts: const {'rides', 'calls'}, every: every, read: (_) => _refresh())..start();
    }
  }

  @override
  void dispose() {
    _after.removeListener(_afterChanged);
    _live?.stop();
    _ringSaid?.cancel();
    _unheard?.cancel();
    _rideAsked?.cancel();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  (LoginSession, String) _context() {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.denied);
    return (session, client);
  }

  void _afterChanged() {
    if (!mounted) return;
    if (_open != null) _ended = true;
    _after.seen(widget.rideId);
    setState(() {
      // Founder, 31 December 2026: nothing of the other person stays once the contact is over.
      if (_over) { _messages = const []; _calls = const []; _photos.clear(); _message = null; }
    });
  }

  Future<Reading> _refresh() async {
    try {
      final (session, client) = _context();
      final list = await _gateway.rideMessages(session, client, widget.rideId);
      if (mounted && _unheard != null) _heard();
      if (!_ended && list.isEmpty && (_messages.isNotEmpty || await _rideOver(session, client))) await _end();
      final calls = await _pastCalls(session, client);
      if (!mounted || _over) return Reading.answered;
      final grew = list.length != _messages.length || calls.length != _calls.length, answered = list.skip(_messages.length).any((m) => !m.mine);
      setState(() { _messages = list; _calls = calls; _read = true; _unread = false; });
      widget.onSeen?.call(list.where((m) => !m.mine).length);
      // Somebody answered: the ring did its work.
      if (answered) _ringOver();
      if (grew) _toEnd();
      return Reading.answered;
    } on PhotoProblem catch (problem) {
      // The list stays as it was; the next refresh tries again. Never read yet, the page says so rather than « empty ».
      if (mounted && !_read) setState(() => _unread = true);
      return Reading.of(problem.failure);
    }
  }

  /// Opened during the ride, put away and opened again long after: the thirty minutes went by without this page. The server
  /// empties the messages only once the contact is over; without any message, the ride itself is asked, once a minute.
  Future<bool> _rideOver(LoginSession session, String client) async {
    if (_rideAsked?.isActive ?? false) return false;
    _rideAsked = Timer(const Duration(minutes: 1), () {});
    final gateway = widget.login.gateway;
    try {
      return switch (gateway) {
        RideGateway() => !(await (gateway as RideGateway).cityRide(session, client, widget.rideId)).active,
        DriverRideGateway() => !(await (gateway as DriverRideGateway).cityRide(session, client, widget.rideId)).active,
        _ => false,
      };
    } on PhotoProblem {
      return false;
    }
  }

  /// The ride is over: the server says whether the contact still is open.
  Future<void> _end() {
    _ended = true;
    return _readAfter();
  }

  /// The calls that are over stand among the messages. Not read, the messages are shown all the same.
  Future<List<PastCallView>> _pastCalls(LoginSession session, String client) async {
    final gateway = widget.login.gateway;
    if (gateway is! CallGateway || !VoiceCalls.of(widget.login).ready) return _calls;
    try {
      return await (gateway as CallGateway).pastCalls(session, client, widget.rideId);
    } on PhotoProblem {
      return _calls;
    }
  }

  /// Then [_after] reads it again by itself, as long as the contact is open.
  Future<void> _readAfter() async {
    await _after.read();
    _afterChanged();
  }

  void _ringOver() {
    _ringSaid?.cancel();
    if (mounted && _ringText != null) setState(() => _ringText = null);
  }

  /// Said to the minute, rounded up: never refused at the time that was read here.
  static String _minute(DateTime at) => clockTime(at.toLocal().add(const Duration(seconds: 59)));

  Future<void> _ring() async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      final (session, client) = _context();
      final ring = await (widget.login.gateway as AfterRideGateway).ringDriver(session, client, widget.rideId, _ringKey ??= randomLoginId());
      _ringKey = null;
      if (!mounted) return;
      setState(() {
        _ringRefused = !ring.phoneReady;
        _ringText = !ring.phoneReady ? tr('Le téléphone de ton chauffeur n’accepte pas les sonneries. Ton appel s’affichera à la prochaine ouverture de Ouimoon : écris aussi un message.')
            : ring.next == null ? tr('Sonnerie envoyée. C’était la dernière fois : écris aussi un message.')
            : tr('Sonnerie envoyée. Sans réponse, tu pourras refaire sonner à {time}.', {'time': _minute(ring.next!)});
      });
      _ringSaid?.cancel();
      if (ring.next case final next?) _ringSaid = Timer(next.difference(ring.at), _ringOver);
    } on PhotoProblem catch (problem) {
      if (problem.failure != PhotoFailure.uncertain) _ringKey = null;
      if (!mounted) return;
      final next = _open?.nextRingAt;
      setState(() {
        _ringRefused = true;
        _ringText = switch (problem.code) {
          'TOO_MANY_ATTEMPTS' => next == null ? null : tr('Tu pourras refaire sonner à {time}.', {'time': _minute(next)}),
          'NOT_EDITABLE' => null,
          _ => problem.failure == PhotoFailure.uncertain ? tr('La réponse n’est pas arrivée. Touche encore : ça ne sonnera qu’une fois.')
              : tr('La sonnerie n’est pas partie. Réessaie.'),
        };
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _readAfter();
  }

  Future<void> _askAssistance() async {
    final sent = await reportLostItem(context, widget.login, 'ride', widget.rideId, driver: !_client);
    if (sent != null && mounted) setState(() => _reported = sent);
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  });

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await action();
      await _refresh();
      if (_ended) await _readAfter();
    } on PhotoProblem catch (problem) {
      // Closed meanwhile: the page says it by itself as soon as the server has answered.
      if (problem.code == 'NOT_EDITABLE') await _end();
      if (mounted) setState(() => _message = _over ? null : rideChatMessage(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send(String text) => _run(() async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    final (session, client) = _context();
    await _gateway.sendRideMessage(session, client, widget.rideId, _keys.putIfAbsent(clean, randomLoginId), clean);
    _keys.remove(clean);
    if (mounted && _text.text.trim() == clean) _text.clear();
  });

  Future<void> _photo() async {
    final camera = await showModalBottomSheet<bool>(context: context, showDragHandle: true, isScrollControlled: true,
        builder: (sheet) => SafeArea(child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.photo_camera_outlined), title: Text(tr('Prendre une photo')),
            onTap: () => Navigator.of(sheet).pop(true)),
        ListTile(leading: const Icon(Icons.photo_library_outlined), title: Text(tr('Choisir une photo')),
            onTap: () => Navigator.of(sheet).pop(false)),
      ]))));
    if (camera == null || !mounted) return;
    final bytes = await widget.pickPhoto(camera: camera);
    if (bytes == null || !mounted) return;
    await _run(() async {
      final type = photoContentType(bytes);
      if (type == null || bytes.length > maxPhotoBytes) throw const PhotoProblem(PhotoFailure.invalid);
      final (session, client) = _context();
      // The same photo keeps its key (its answer was lost, perhaps); another one gets its own, or it would be refused.
      if (_photoKey == null || !listEquals(_photoSent, bytes)) { _photoKey = randomLoginId(); _photoSent = bytes; }
      await _gateway.sendRidePhoto(session, client, widget.rideId, _photoKey!, bytes, type);
      _photoKey = null;
      _photoSent = null;
    });
  }

  /// What the 30 minutes after the ride offer, above the messages. One line only while the keyboard is open.
  Widget _afterCard(ThemeData theme, AfterRideView open, bool typing) {
    final scheme = theme.colorScheme, next = open.nextRingAt;
    final help = next == null ? open.ringsLeft == 0 ? tr('Tu as fait sonner 3 fois. Sans réponse, l’assistance peut t’aider.') : tr('Il est trop tard pour faire sonner : écris un message.')
        : tr('Sans réponse à ton message, fais sonner : 3\u00a0fois au plus.');
    final said = _ringText;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Icon(Icons.schedule, size: 20, color: scheme.onSurface),
        const SizedBox(width: 8),
        Expanded(child: Text(tr(typing ? 'Ouvert jusqu’à {time}' : 'Vous pouvez encore vous joindre jusqu’à {time}.', {'time': clockTime(open.openUntil.toLocal())}),
            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700))),
      ]),
      if (_client && !typing) ...[
        if (next != null) Padding(padding: const EdgeInsets.only(top: 10), child: FilledButton.icon(key: const Key('faire-sonner'),
            onPressed: _busy ? null : _ring, icon: const Icon(Icons.notifications_active_outlined), label: Text(tr('Faire sonner son téléphone')))),
        Padding(padding: const EdgeInsets.only(top: 6), child: Semantics(liveRegion: said != null, child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (said != null) Padding(padding: const EdgeInsets.only(right: 8, top: 1), child: Icon(
              _ringRefused ? Icons.notifications_off_outlined : Icons.check_circle_outline, size: 18, color: _ringRefused ? scheme.error : successColor(scheme))),
          Expanded(child: Text(said ?? help, style: theme.textTheme.bodyMedium)),
        ]))),
        if (open.ringsLeft == 0) _assistance(),
      ],
      if (!_client && !typing && open.lastRingAt != null) Padding(padding: const EdgeInsets.only(top: 6),
          child: Text(tr('Ton client cherche un objet : regarde sur les sièges, sous les sièges et dans le coffre, puis réponds.'), style: theme.textTheme.bodyMedium)),
      if (!typing) Padding(padding: const EdgeInsets.only(top: 8), child: _privacy(theme)),
    ]);
  }

  Widget _privacy(ThemeData theme) => Text([
        tr('Ne partage jamais ton numéro : les numéros, liens et adresses e-mail sont bloqués. Les messages sont gardés 90 jours pour l’assistance en cas de litige.'),
        if (VoiceCalls.of(widget.login).can(widget.rideId)) tr('L’appel passe par internet : gratuit, et jamais enregistré.'),
      ].join(' '),
      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant));

  /// « Demander à l'assistance », then what became of it.
  Widget _assistance({bool main = false}) {
    if (!IncidentSender(widget.login).available) return const SizedBox.shrink();
    if (_reported != null) return Padding(padding: const EdgeInsets.only(top: 8), child: Semantics(liveRegion: true, child: Text(_reported!)));
    final label = Text(tr('Demander à l’assistance'));
    return Padding(padding: const EdgeInsets.only(top: 8), child: main ? FilledButton(onPressed: _askAssistance, child: label)
        : OutlinedButton(onPressed: _askAssistance, child: label));
  }

  /// Messages and calls, in the order they came.
  List<Widget> _said(ThemeData theme) {
    final all = <(DateTime, Widget)>[
      for (final m in _messages) (m.at, _bubble(theme, m)),
      for (final c in _calls) (c.at, _callLine(theme, c)),
    ];
    mergeSort(all, compare: (a, b) => a.$1.compareTo(b.$1));
    return [for (final (_, line) in all) line];
  }

  /// A call is not a message: a line of its own in the middle, with its sign.
  Widget _callLine(ThemeData theme, PastCallView c) {
    final scheme = theme.colorScheme, mine = c.by == widget.viewerRole, missed = !mine && const {'missed', 'cancelled'}.contains(c.outcome);
    final talked = c.seconds > 0;
    final text = talked ? tr('Appel · {time}', {'time': callTime(Duration(seconds: c.seconds))})
        : missed ? tr('Appel manqué')
        : c.outcome == 'declined' ? tr('Appel refusé')
        : const {'lost', 'hung_up', 'time_over'}.contains(c.outcome) ? tr('Appel coupé') : tr('Appel sans réponse');
    final colour = missed ? scheme.error : scheme.onSurfaceVariant;
    return Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(missed ? Icons.phone_missed : talked ? mine ? Icons.call_made : Icons.call_received : Icons.phone_disabled, size: 18, color: colour),
      const SizedBox(width: 8),
      Flexible(child: Text('$text · ${clockTime(c.at.toLocal())}', style: theme.textTheme.bodyMedium?.copyWith(color: colour, fontWeight: missed ? FontWeight.w600 : null))),
    ]));
  }

  Widget _bubble(ThemeData theme, RideMessageView m) {
    final scheme = theme.colorScheme;
    final colour = m.mine ? scheme.primary : scheme.surfaceContainerHigh;
    final ink = m.mine ? scheme.onPrimary : scheme.onSurface;
    final time = clockTime(m.at.toLocal());
    return Align(
      alignment: m.mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: m.kind == 'photo' ? const EdgeInsets.all(4) : const EdgeInsets.fromLTRB(12, 8, 12, 6),
          decoration: BoxDecoration(color: colour, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
            if (m.kind == 'photo')
              ClipRRect(borderRadius: BorderRadius.circular(OuimoonRadius.small), child: FutureBuilder<List<int>>(
                future: _photos.putIfAbsent(m.messageId, () {
                  final (session, client) = _context();
                  return _gateway.ridePhoto(session, client, widget.rideId, m.messageId);
                }),
                builder: (context, shot) => shot.hasData
                    ? Image.memory(Uint8List.fromList(shot.data!), width: 240, fit: BoxFit.cover,
                        semanticLabel: m.mine ? tr('Ta photo') : tr('Photo reçue'))
                    : SizedBox(width: 240, height: 160, child: Center(child: shot.hasError
                        ? Text(tr('Photo indisponible'), style: TextStyle(color: ink))
                        : const CircularProgressIndicator())),
              ))
            else
              Text(m.text ?? '', style: theme.textTheme.bodyLarge?.copyWith(color: ink)),
            Padding(padding: const EdgeInsets.only(top: 2), child: Text(time,
                style: theme.textTheme.bodySmall?.copyWith(color: ink.withValues(alpha: 0.75)))),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final other = (_over || _silent ? null : widget.otherName) ?? (_client ? tr('Ton chauffeur') : tr('Ton client'));
    final open = _open, after = _ended || open != null, typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      appBar: AppBar(title: Text(other), actions: [CallButton(login: widget.login, rideId: widget.rideId, drives: !_client, bar: true)]),
      body: SafeArea(child: LayoutBuilder(builder: (context, room) => Column(children: [
        // Never more than its share: with large letters or the keyboard, the messages and the field keep their room.
        if (!_over) ConstrainedBox(constraints: BoxConstraints(maxHeight: room.maxHeight * (typing ? 0.3 : 0.45)), child: Container(
          width: double.infinity,
          color: open == null ? scheme.surfaceContainerHigh : null,
          child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(ouimoonEdge, 10, ouimoonEdge, 10),
              child: open == null ? _privacy(theme) : _afterCard(theme, open, typing)),
        )),
        Expanded(child: _messages.isEmpty && _calls.isEmpty
            ? !_over && !_read && !_unread ? const Center(child: CircularProgressIndicator()) : Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: Text(
                _over ? tr('Les messages ne sont plus affichés. En cas de litige, l’assistance peut les relire.')
                    : !_read ? tr('Messages pas encore lus : nouvel essai dans un instant…')
                    : after ? _client ? tr('Dis à ton chauffeur ce que tu as oublié, et où.') : tr('Écris à ton client ce que tu as trouvé dans ta voiture.')
                    : _client ? tr('Écris à ton chauffeur, ou envoie une photo de l’endroit où tu es.')
                    : tr('Écris à ton client, ou envoie une photo de l’endroit où tu es.'),
                textAlign: TextAlign.center, style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant))))
            : ListView(controller: _scroll, padding: const EdgeInsets.symmetric(horizontal: ouimoonEdge, vertical: 8),
                children: _said(theme))),
        if (_message != null)
          Padding(padding: const EdgeInsets.fromLTRB(ouimoonEdge, 4, ouimoonEdge, 0), child: Semantics(liveRegion: true,
              child: Text(_message!, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.error)))),
        if (_over) ConstrainedBox(constraints: BoxConstraints(maxHeight: room.maxHeight * 0.75), child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(ouimoonEdge, 12, ouimoonEdge, 16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('Vous ne pouvez plus vous joindre : le contact direct dure 30 minutes au plus après la course.'), style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
          _assistance(main: true),
        ]))),
        if (!_over) SizedBox(height: 52, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: ouimoonEdge - 4),
          children: [
            for (final preset in rideChatPresets(widget.viewerRole, after: after))
              Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: ActionChip(label: Text(preset), onPressed: _busy ? null : () => _send(preset))),
          ])),
        if (!_over) Padding(
          padding: const EdgeInsets.fromLTRB(ouimoonEdge - 8, 0, ouimoonEdge - 4, 8),
          child: Row(children: [
            IconButton(tooltip: tr('Envoyer une photo'), onPressed: _busy ? null : _photo, icon: const Icon(Icons.add_a_photo_outlined)),
            Expanded(child: TextField(
              controller: _text,
              maxLength: maxRideMessage,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.send,
              onSubmitted: _busy ? null : _send,
              decoration: InputDecoration(hintText: tr('Écris un message'), counterText: '', isDense: true),
            )),
            // Part of the field (simulated ride, 11 December 2026): in a phone's browser, a touch outside the field closes the
            // keyboard first, the page shrinks back, the button moves and the touch is lost. The keyboard stays open instead.
            TextFieldTapRegion(child: IconButton(key: const Key('envoyer-message'), tooltip: tr('Envoyer'),
                onPressed: _busy ? null : () => _send(_text.text), icon: const Icon(Icons.send))),
          ]),
        ),
      ]))),
    );
  }
}

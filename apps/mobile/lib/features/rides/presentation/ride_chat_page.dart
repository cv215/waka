import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../drivers/presentation/driver_application_page.dart' show PhotoPicker, pickWithDevice;
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../application/screen_changes.dart';

/// Founder, 9 December 2026: the ride's client and driver write to each other inside Ouimoon, so that no phone number
/// has to circulate. Ready-made messages, free text (the server refuses numbers, links and e-mail addresses) and photos
/// to show where one stands. Open from the driver's acceptance to the end of the ride.
class RideChatPage extends StatefulWidget {
  const RideChatPage({super.key, required this.login, required this.ride, this.pickPhoto = pickWithDevice,
      this.pollEvery = const Duration(seconds: 4), this.onSeen});
  final LoginFlow login;
  final CityRideView ride;
  final PhotoPicker pickPhoto;
  /// Null in tests: the list refreshes after each sending only.
  final Duration? pollEvery;
  /// How many messages of the other party this screen has shown (the ride's panel no longer calls them new).
  final ValueChanged<int>? onSeen;
  @override
  State<RideChatPage> createState() => _RideChatPageState();
}

/// The ride panel's button: how many messages of the other party were not shown yet.
String rideChatLabel(int unseen) => unseen > 0 ? tr('Messages · {count} nouveau(x)', {'count': unseen}) : tr('Messages');

/// Ready-made messages, the most useful at a pickup.
List<String> rideChatPresets(String viewerRole) => viewerRole == 'client'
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

  bool get _client => widget.ride.viewerRole == 'client';

  @override
  void initState() {
    super.initState();
    _refresh();
    if (widget.pollEvery case final every?) {
      _live = LiveRefresh(login: widget.login, parts: const {'rides'}, every: every, read: (_) => _refresh())..start();
    }
  }

  @override
  void dispose() {
    _live?.stop();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  (LoginSession, String) _context() {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.denied);
    return (session, client);
  }

  Future<Reading> _refresh() async {
    try {
      final (session, client) = _context();
      final list = await _gateway.rideMessages(session, client, widget.ride.reservationId);
      if (!mounted) return Reading.answered;
      final grew = list.length != _messages.length;
      setState(() { _messages = list; _read = true; _unread = false; });
      widget.onSeen?.call(list.where((m) => !m.mine).length);
      if (grew) _toEnd();
      return Reading.answered;
    } on PhotoProblem catch (problem) {
      // The list stays as it was; the next refresh tries again. Never read yet, the page says so rather than « empty ».
      if (mounted && !_read) setState(() => _unread = true);
      return Reading.of(problem.failure);
    }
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
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _message = rideChatMessage(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send(String text) => _run(() async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    final (session, client) = _context();
    await _gateway.sendRideMessage(session, client, widget.ride.reservationId, _keys.putIfAbsent(clean, randomLoginId), clean);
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
      await _gateway.sendRidePhoto(session, client, widget.ride.reservationId, _photoKey!, bytes, type);
      _photoKey = null;
      _photoSent = null;
    });
  }

  Widget _bubble(ThemeData theme, RideMessageView m) {
    final scheme = theme.colorScheme;
    final colour = m.mine ? scheme.primary : scheme.surfaceContainerHigh;
    final ink = m.mine ? scheme.onPrimary : scheme.onSurface;
    final time = TimeOfDay.fromDateTime(m.at.toLocal()).format(context);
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
                  return _gateway.ridePhoto(session, client, widget.ride.reservationId, m.messageId);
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
    final other = _client ? (widget.ride.driver?.firstName ?? tr('Ton chauffeur')) : (widget.ride.clientFirstName ?? tr('Ton client'));
    return Scaffold(
      appBar: AppBar(title: Text(other)),
      body: SafeArea(child: Column(children: [
        Container(
          width: double.infinity,
          color: scheme.surfaceContainerHigh,
          padding: const EdgeInsets.fromLTRB(ouimoonEdge, 10, ouimoonEdge, 10),
          child: Text(tr('Ne partage jamais ton numéro : les numéros, liens et adresses e-mail sont bloqués. Les messages sont gardés 90 jours pour l’assistance en cas de litige.'),
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        ),
        Expanded(child: _messages.isEmpty
            ? !_read && !_unread ? const Center(child: CircularProgressIndicator()) : Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(
                !_read ? tr('Messages pas encore lus : nouvel essai dans un instant…') : _client ? tr('Écris à ton chauffeur, ou envoie une photo de l’endroit où tu es.')
                    : tr('Écris à ton client, ou envoie une photo de l’endroit où tu es.'),
                textAlign: TextAlign.center, style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant))))
            : ListView(controller: _scroll, padding: const EdgeInsets.symmetric(horizontal: ouimoonEdge, vertical: 8),
                children: [for (final m in _messages) _bubble(theme, m)])),
        if (_message != null)
          Padding(padding: const EdgeInsets.fromLTRB(ouimoonEdge, 4, ouimoonEdge, 0), child: Semantics(liveRegion: true,
              child: Text(_message!, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.error)))),
        SizedBox(height: 52, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: ouimoonEdge - 4),
          children: [
            for (final preset in rideChatPresets(widget.ride.viewerRole))
              Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: ActionChip(label: Text(preset), onPressed: _busy ? null : () => _send(preset))),
          ])),
        Padding(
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
      ])),
    );
  }
}

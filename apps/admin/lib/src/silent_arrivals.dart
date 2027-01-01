import 'dart:async';

import 'package:flutter/gestures.dart' show PointerEvent, GestureBinding;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HardwareKeyboard, KeyEvent;

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'contact_number.dart';
import 'link_opener_none.dart' if (dart.library.js_interop) 'link_opener_web.dart' as links;
import 'models.dart';

/// Founder, 1 January 2027: a ride ended a quarter of an hour ago and its client still does not say whether they arrived.
/// [elsewhere]: their phone was [clientMetres] from the arrival, so the assistance will decide at [answerBefore]; otherwise
/// its place is unknown and the driver is paid then. [contact]: how the client may be reached, never the number itself.
/// [contactedBy]: 'auto' (Ouimoon wrote) or 'team' (somebody of the team opened the number). Never an identity.
class SilentRide {
  const SilentRide(this.rideId, this.endedAt, this.answerBefore, this.elsewhere, this.clientMetres, this.driverMetres,
      this.closedBySystem, this.contact, this.contactedAt, this.contactedBy);
  final String rideId, contact;
  final DateTime endedAt, answerBefore;
  final bool elsewhere, closedBySystem;
  final int? clientMetres, driverMetres;
  final DateTime? contactedAt;
  final String? contactedBy;

  factory SilentRide.parse(Object? value) {
    final m = exact(value, {'rideId', 'endedAt', 'answerBefore', 'elsewhere', 'clientMetres', 'driverMetres', 'closedBySystem', 'contact',
      'contactedAt', 'contactedBy'});
    final elsewhere = m['elsewhere'], closed = m['closedBySystem'], contact = m['contact'], at = m['contactedAt'], by = m['contactedBy'];
    int? metres(Object? read) => read == null || read is int && read >= 0 ? read as int? : throw const ResponseShapeError();
    if (elsewhere is! bool || closed is! bool || !{'whatsapp', 'phone', 'none'}.contains(contact) || (at == null) != (by == null) ||
        (by != null && !{'auto', 'team'}.contains(by))) {
      throw const ResponseShapeError();
    }
    return SilentRide(uuid(m['rideId']), instant(m['endedAt']), instant(m['answerBefore']), elsewhere, metres(m['clientMetres']),
        metres(m['driverMetres']), closed, contact as String, at == null ? null : instant(at), by as String?);
  }
  static List<SilentRide> parseList(Object? value) {
    if (value is! List || value.length > 100) throw const ResponseShapeError();
    return List.unmodifiable(value.map(SilentRide.parse));
  }
}

/// « 15:42 », at Douala's time.
String doualaClock(DateTime value) {
  final d = value.toUtc().add(const Duration(hours: 1));
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String distanceText(int metres) =>
    metres < 1000 ? '$metres\u202fm' : '${(metres / 1000).toStringAsFixed(1).replaceAll('.', ',')}\u202fkm';

/// What WhatsApp is opened with, for the agent to change or send: nothing about the ride, its places or its price. A « oui »
/// written there changes nothing: it says so. The template Ouimoon sends by itself has the same words (K118).
const silentArrivalMessage = 'Bonjour, ici l’équipe Ouimoon. Ta course est terminée : es-tu bien arrivé ? Ouvre Ouimoon et réponds '
    '« Oui » ou « Non » : seule cette réponse compte. Un problème ? Écris-nous ici. https://ouimoon.com';

/// ASSISTANCE: the clients to write to now. Nothing shows while there are none; the list is read again every minute, as each
/// ride leaves it within the hour, while somebody is at this page: each reading keeps the session open, and nobody's empty
/// desk may do that (same rule as the bell, staff_notices.dart).
class SilentArrivals extends StatefulWidget {
  const SilentArrivals({super.key, required this.session, this.opener});
  final AgentSession session;
  final LinkOpener? opener;
  @override
  State<SilentArrivals> createState() => _SilentArrivalsState();
}

class _SilentArrivalsState extends State<SilentArrivals> with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  @override
  bool get wantKeepAlive => true;
  List<SilentRide> _rides = const [];
  final Map<String, ContactNumber> _numbers = {};
  String? _message, _unread;
  bool _busy = false;
  Timer? _again;
  /// Minutes since somebody last touched a key, the mouse or the screen.
  static const _inUse = 2;
  int _idle = 0;
  bool _front = true, _visible = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointed);
    HardwareKeyboard.instance.addHandler(_typed);
    final state = WidgetsBinding.instance.lifecycleState;
    _front = state == null || state == AppLifecycleState.resumed;
    _again = Timer.periodic(const Duration(minutes: 1), (_) {
      _idle++;
      if (_visible && _front && _idle <= _inUse) _load(byPerson: false);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && !_visible) { _idle = 0; _load(); }
    _visible = visible;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final back = !_front && state == AppLifecycleState.resumed;
    _front = state == AppLifecycleState.resumed;
    if (back) _touched(back: true);
  }

  void _pointed(PointerEvent _) => _touched();
  bool _typed(KeyEvent _) { _touched(); return false; }

  /// Somebody is back: what they see is read again at once.
  void _touched({bool back = false}) {
    final away = back || _idle > _inUse;
    _idle = 0;
    if (away && _visible && _front) _load(byPerson: false);
  }

  @override
  void dispose() {
    _again?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointed);
    HardwareKeyboard.instance.removeHandler(_typed);
    super.dispose();
  }

  /// [byPerson]: they opened the page or pressed a button; a refusal then closes the workspace. Read by itself, it is only said.
  Future<void> _load({bool byPerson = true}) async {
    if (s.admin == null) return;
    try {
      final rides = await s.api.silentArrivals(s.client!, s.clientRef, s.admin!);
      // What was said about a press is over a minute later: no title stays above an empty list.
      if (mounted) setState(() { _rides = rides; _unread = null; if (!byPerson) _message = null; });
    } on Object catch (problem) {
      if (byPerson) s.handleSessionLoss(problem);
      if (mounted) setState(() => _unread = 'Clients sans réponse : ${messageFor(problem)}');
    }
  }

  /// Read on a press only: each reading is written to the journal, and tells the others that somebody takes care of it.
  Future<void> _show(SilentRide ride) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      final number = await s.api.silentArrivalContact(s.client!, s.clientRef, s.admin!, ride.rideId);
      if (mounted) setState(() => _numbers[ride.rideId] = number);
      await _load();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      await _load();
      if (mounted) {
        setState(() => _message = switch (problem) {
          ApiProblem(code: 'RESOURCE_NOT_FOUND') => 'Cette course n’attend plus : le client a répondu, ou elle est réglée.',
          ApiProblem(code: 'TOO_MANY_REQUESTS') => 'Tu as lu trop de numéros aujourd’hui. Un collègue peut prendre la suite.',
          _ => messageFor(problem),
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _open(String url, {required bool newTab}) => (widget.opener ?? links.openLink)(url, newTab: newTab);

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_rides.isEmpty && _message == null && _unread == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(padding: const EdgeInsets.only(bottom: 24), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AdminHeading('Clients sans réponse', icon: Icons.mark_chat_unread_outlined, count: _rides.isEmpty ? null : '${_rides.length}',
          subtitle: _rides.isEmpty ? null : 'Course terminée, et le client ne dit pas s’il est arrivé. Écris-lui maintenant.'),
      AdminHelp(title: 'Que se passe-t-il s’il ne répond pas ?', child: const Text(
          'Une heure après la fin de la course, le chauffeur est payé. Une seule exception : le téléphone du client était loin du point '
          'd’arrivée. L’argent reste alors bloqué et la course passe dans « Incidents », où l’assistance décide.\n\n'
          'Le client te répond « oui » ou « non » sur WhatsApp ou au téléphone ? Demande-lui de le dire dans Ouimoon : seule cette '
          'réponse compte. « Oui » paie le chauffeur, « Non » bloque l’argent tout de suite.')),
      if (_unread != null) Padding(padding: const EdgeInsets.only(top: 12), child: AdminNotice(_unread!, urgent: true)),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 12),
          child: Semantics(liveRegion: true, child: AdminNotice(_message!))),
      const SizedBox(height: 12),
      for (final ride in _rides)
        Padding(padding: const EdgeInsets.only(bottom: 12), child: AdminPanel(children: [
          Text('Course terminée à ${doualaClock(ride.endedAt)}', style: theme.textTheme.titleSmall),
          AdminNotice(
              ride.elsewhere ? 'Téléphone du client ${ride.clientMetres == null ? 'loin' : 'à ${distanceText(ride.clientMetres!)}'} de l’arrivée. '
                  'Sans réponse à ${doualaClock(ride.answerBefore)}, l’assistance décide.'
                  : 'Position du client inconnue. Sans réponse à ${doualaClock(ride.answerBefore)}, le chauffeur est payé.',
              icon: ride.elsewhere ? Icons.wrong_location_outlined : Icons.location_disabled_outlined, urgent: ride.elsewhere),
          Text(ride.closedBySystem ? 'Le chauffeur a oublié de terminer : Ouimoon a fermé la course.'
              : ride.driverMetres == null ? 'Position du chauffeur à la fin inconnue.'
              : 'Terminée par le chauffeur à ${distanceText(ride.driverMetres!)} de l’arrivée.'),
          if (ride.contactedAt != null)
            Text('${ride.contactedBy == 'auto' ? 'Ouimoon lui a écrit sur WhatsApp' : 'Un membre de l’équipe a ouvert son numéro'} '
                'à ${doualaClock(ride.contactedAt!)}.'),
          Text('Course ${ride.rideId.substring(0, 8)} · heures de Douala', style: theme.textTheme.bodySmall),
          ..._reach(theme, ride),
        ])),
    ]));
  }

  List<Widget> _reach(ThemeData theme, SilentRide ride) {
    final read = _numbers[ride.rideId], number = read?.number;
    if (ride.contact == 'none' || (read != null && number == null)) {
      return [Text('Ce client n’a pas donné de numéro : Ouimoon lui a déjà posé la question dans l’application.', style: theme.textTheme.bodyMedium)];
    }
    if (number == null) {
      return [
        // The number first, then WhatsApp: a phone blocks a page opened after a wait.
        FilledButton.tonalIcon(onPressed: _busy ? null : () => _show(ride),
            icon: Icon(ride.contact == 'whatsapp' ? Icons.chat_outlined : Icons.call_outlined),
            label: Text(ride.contact == 'whatsapp' ? 'Lui écrire sur WhatsApp' : 'L’appeler')),
        Text('La lecture du numéro est inscrite au journal.', style: theme.textTheme.bodySmall),
      ];
    }
    return [
      Semantics(liveRegion: true, child: SelectableText(spacedNumber(number),
          style: theme.textTheme.titleLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]))),
      if (read!.whatsapp) ...[
        FilledButton.icon(onPressed: () => _open(whatsappLink(number, silentArrivalMessage), newTab: true),
            icon: const Icon(Icons.chat_outlined), label: const Text('Ouvrir WhatsApp')),
        Text('Message prêt : « $silentArrivalMessage »', style: theme.textTheme.bodySmall),
      ] else
        FilledButton.icon(onPressed: () => _open(callLink(number), newTab: false), icon: const Icon(Icons.call_outlined), label: const Text('Appeler')),
    ];
  }
}

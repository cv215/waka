import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/platform/ringtone.dart' as ringtone;
import '../../../core/platform/stay_online.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/ouimoon_glass.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../home/application/new_version.dart';
import '../../identity/application/login_flow.dart';
import '../../rides/application/after_rides.dart';
import '../../rides/presentation/driving_bar.dart' show SizeReporter;
import '../application/voice_calls.dart';

/// Holds the call card over every page of the signed-in app, and makes the phone ring. A card and not a whole screen: the driver
/// keeps the road in sight, and the client looks at the map while saying where they are.
class CallHost extends StatefulWidget {
  const CallHost({super.key, required this.login, required this.child, this.playRingtone = ringtone.playRingtone, this.stay = const PhoneStayOnline()});
  final LoginFlow login;
  final Widget child;
  final void Function(int index) playRingtone;
  final StayOnline stay;
  @override
  State<CallHost> createState() => _CallHostState();
}

class _CallHostState extends State<CallHost> with WidgetsBindingObserver {
  late final _calls = VoiceCalls.of(widget.login);
  late final _after = AfterRides.of(widget.login);
  OverlayEntry? _card;
  Timer? _ring;
  String? _rang;
  bool _held = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _calls.addListener(_changed);
    _after.addListener(_afterChanged);
    _calls.read();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _afterChanged();
      final overlay = Navigator.maybeOf(context, rootNavigator: true)?.overlay;
      if (overlay != null) overlay.insert(_card = OverlayEntry(builder: (_) => CallCard(calls: _calls)));
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _after.removeListener(_afterChanged);
    _calls.removeListener(_changed);
    _ring?.cancel();
    newVersion.busy(this, false);
    _card?.remove();
    _card?.dispose();
    super.dispose();
  }

  /// Opened from the notification: what rings is shown at once.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_calls.read());
  }

  void _afterChanged() => _calls.rides(this, {for (final ride in _after.open) ride.reservationId});

  void _changed() {
    // A new version of the site never cuts a call.
    newVersion.busy(this, _calls.busy);
    final rings = _calls.ringsHere ? _calls.call : null;
    // Over: a notification that came after the answer goes too.
    if (_held && !_calls.busy) widget.stay.callGone();
    _held = _calls.busy;
    if (rings?.callId == _rang) return;
    final before = _rang;
    _rang = rings?.callId;
    _ring?.cancel();
    if (before != null) widget.stay.callGone();
    if (rings == null) return;
    _sound(rings.otherRole);
    _ring = Timer.periodic(const Duration(seconds: 4), (_) {
      // Behind another app the phone's own notification goes on ringing by itself.
      final life = WidgetsBinding.instance.lifecycleState;
      if (life == null || life == AppLifecycleState.resumed) _sound(rings.otherRole);
    });
  }

  void _sound(String from) {
    if (ringtone.ringtonesPlay) {
      try { widget.playRingtone(ringtone.ringtoneChoice.value); } on Object { /* the card says it */ }
    }
    // No first name outside the app: its owner typed it.
    widget.stay.newRide(from == 'client' ? tr('Ton client t’appelle') : tr('Ton chauffeur t’appelle'), tr('Touche pour répondre dans Ouimoon.'),
        const Duration(seconds: 45), call: true);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The call itself: who, since when, and the two or three buttons that matter. Under the title bar, so that « back » stays free.
class CallCard extends StatefulWidget {
  const CallCard({super.key, required this.calls});
  final VoiceCalls calls;
  @override
  State<CallCard> createState() => _CallCardState();
}

class _CallCardState extends State<CallCard> {
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: widget.calls, builder: (context, _) {
    final calls = widget.calls;
    if (calls.talking) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    } else {
      _tick?.cancel();
      _tick = null;
    }
    final notice = calls.notice;
    if (!calls.busy && notice == null) return const SizedBox.shrink();
    final screen = MediaQuery.sizeOf(context).height, bars = MediaQuery.paddingOf(context), height = screen - bars.vertical;
    // « Urgence » floats just above the panel, which takes the two lower thirds: the tall card stays only where both fit.
    final low = height < 760 || screen * 0.34 < bars.top + 262;
    return Positioned(top: 0, left: 0, right: 0, child: SafeArea(bottom: false, child: ValueListenableBuilder(valueListenable: calls.guide, builder: (context, guide, child) => Padding(
      // On a low screen « Urgence » floats high above the panel: the card keeps to one line, right under the title bar.
      padding: EdgeInsets.fromLTRB(12, math.max(height < 480 ? 8 : kToolbarHeight + (low ? -4 : 8), guide), 12, 0), child: child),
      child: Align(alignment: Alignment.topCenter, heightFactor: 1, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480),
        child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: OuimoonGlass(key: const Key('carte-appel'), radius: 22, child: Material(type: MaterialType.transparency,
          child: Padding(padding: EdgeInsets.symmetric(horizontal: 12, vertical: low ? 8 : 12), child: calls.busy ? _call(context, calls, low) : _said(context, calls, notice!, low)))))))),
    ));
  });

  Widget _sign(ColorScheme scheme, IconData icon, Color ground) => Container(width: 44, height: 44, alignment: Alignment.center,
      decoration: BoxDecoration(color: ground, shape: BoxShape.circle), child: Icon(icon, size: 24, color: _on(scheme, ground)));
  static Color _on(ColorScheme scheme, Color ground) => ground == scheme.surfaceContainerHighest ? scheme.onSurface
      : ThemeData.estimateBrightnessForColor(ground) == Brightness.dark ? Colors.white : Colors.black;

  Widget _call(BuildContext context, VoiceCalls calls, bool low) {
    final theme = Theme.of(context), scheme = theme.colorScheme, green = successColor(scheme), call = calls.call, rings = calls.ringsHere;
    final role = call == null ? null : call.otherRole == 'driver' ? tr('Ton chauffeur') : tr('Ton client');
    final name = call?.otherFirstName ?? role ?? tr('Appel');
    final left = calls.left;
    final state = rings ? tr('{who} t’appelle', {'who': role!})
        : calls.starting ? tr('Ouverture du micro…')
        : calls.talking ? left < const Duration(minutes: 1) ? tr('{time} · fin dans {left} s', {'time': callTime(calls.talked), 'left': left.inSeconds.clamp(0, 60)})
            : callTime(calls.talked)
        : calls.connecting ? tr('Connexion…') : tr('Ça sonne…');
    Widget who({bool sign = true}) => Row(children: [
      if (sign) ...[_sign(scheme, rings ? Icons.ring_volume : Icons.call, green), const SizedBox(width: 12)],
      Expanded(child: Semantics(liveRegion: !calls.talking, child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        Text(state, maxLines: 2, overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
      ]))),
    ]);
    Widget wide(Key key, String label, IconData icon, Color ground, VoidCallback act) => Expanded(child: FilledButton.icon(key: key, onPressed: act,
        style: FilledButton.styleFrom(backgroundColor: ground, foregroundColor: _on(scheme, ground), minimumSize: const Size(64, 52),
            padding: const EdgeInsets.symmetric(horizontal: 8)), icon: Icon(icon), label: FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1))));
    if (rings && !low) {
      return Column(mainAxisSize: MainAxisSize.min, children: [who(), const SizedBox(height: 12), Row(children: [
        wide(const Key('refuser-appel'), tr('Refuser'), Icons.call_end, scheme.error, calls.hangUp),
        const SizedBox(width: 12),
        wide(const Key('repondre-appel'), tr('Décrocher'), Icons.call, green, calls.answer),
      ])]);
    }
    Widget round(Key key, String label, IconData icon, {required VoidCallback act, bool on = false, Color? ground}) {
      final colour = ground ?? (on ? scheme.inverseSurface : scheme.surfaceContainerHighest);
      return Padding(padding: const EdgeInsets.only(left: 8), child: IconButton(key: key, tooltip: label, onPressed: act, isSelected: ground == null ? on : null,
          style: IconButton.styleFrom(backgroundColor: colour, foregroundColor: ground == null && on ? scheme.onInverseSurface : _on(scheme, colour),
              fixedSize: const Size(48, 48)), icon: Icon(icon)));
    }
    final buttons = rings ? [
      round(const Key('refuser-appel'), tr('Refuser'), Icons.call_end, ground: scheme.error, act: calls.hangUp),
      const SizedBox(width: 8),
      round(const Key('repondre-appel'), tr('Décrocher'), Icons.call, ground: green, act: calls.answer),
    ] : [
      if (!calls.starting) round(const Key('micro'), calls.muted ? tr('Remettre mon micro') : tr('Couper mon micro'), calls.muted ? Icons.mic_off : Icons.mic,
          on: calls.muted, act: calls.mute),
      if (calls.hasSpeaker && !calls.starting) round(const Key('haut-parleur'), calls.loud ? tr('Couper le haut-parleur') : tr('Mettre le haut-parleur'),
          Icons.volume_up, on: calls.loud, act: calls.speaker),
      round(const Key('raccrocher'), tr('Raccrocher'), Icons.call_end, ground: scheme.error, act: calls.hangUp),
    ];
    // Narrow, the green sign leaves its place to the name: the buttons say what this is.
    return LayoutBuilder(builder: (context, room) => Row(children: [Expanded(child: who(sign: room.maxWidth >= 300)), ...buttons]));
  }

  Widget _said(BuildContext context, VoiceCalls calls, CallNotice notice, bool low) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    return LayoutBuilder(builder: (context, room) => Row(children: [
      if (room.maxWidth >= 300) ...[
        _sign(scheme, notice.missed ? Icons.phone_missed : notice.refused ? Icons.phone_disabled : Icons.call_end,
            notice.missed ? scheme.error : scheme.surfaceContainerHighest),
        const SizedBox(width: 12),
      ],
      Expanded(child: Semantics(liveRegion: true, child: Text(notice.text, style: (low ? theme.textTheme.bodyMedium : theme.textTheme.bodyLarge)?.copyWith(fontWeight: FontWeight.w600)))),
      IconButton(tooltip: tr('Fermer'), onPressed: calls.dismiss, icon: const Icon(Icons.close)),
    ]));
  }
}

/// Around what the driver reads at the top while he drives: a call never covers it.
class CallCardBelow extends StatefulWidget {
  const CallCardBelow({super.key, required this.login, required this.top, required this.child});
  final LoginFlow login;
  /// The room above [child].
  final double top;
  final Widget child;
  @override
  State<CallCardBelow> createState() => _CallCardBelowState();
}

class _CallCardBelowState extends State<CallCardBelow> {
  /// The last one to have written it: one guide may leave as the next one comes.
  static Object? _writer;
  late final _guide = VoiceCalls.of(widget.login).guide;
  @override
  void dispose() {
    scheduleMicrotask(() { if (identical(_writer, this)) _guide.value = 0; });
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => SizeReporter(onSize: (size) {
    if (!mounted) return;
    _writer = this;
    _guide.value = widget.top + size.height + 8;
  }, child: widget.child);
}

import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/ouimoon_glass.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/ride_models.dart';
import '../application/after_rides.dart';
import 'ride_chat_page.dart';

/// Something left in the car: the same sign everywhere (founder, 30 December 2026).
const lostItemIcon = Icons.backpack_outlined;

/// Who is at the other end, in words that hold without a first name.
String afterRideWho(AfterRideView r) => r.otherFirstName ?? (r.isClient ? tr('ton chauffeur') : tr('ton client'));

/// What the other person did that waits for an answer: the ring, else the messages; null when nothing does.
String? afterRideCall(AfterRides rides, AfterRideView r) {
  if (rides.newRing(r)) {
    return r.otherFirstName == null ? tr('Ton client a oublié quelque chose dans ta voiture')
        : tr('{who} a oublié quelque chose dans ta voiture', {'who': r.otherFirstName});
  }
  final count = rides.newMessages(r);
  if (count == 0) return null;
  final who = afterRideWho(r);
  return withElision(count == 1 ? tr('1 message de {who}', {'who': who}) : tr('{count} messages de {who}', {'count': count, 'who': who}), who);
}

Future<void> openAfterRide(BuildContext context, LoginFlow login, AfterRideView ride) =>
    Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => RideChatPage.after(login: login, ride: ride)));

/// The other person calls after the ride: said above the tabs, whatever the tab. No room at all the rest of the time.
class AfterRideBar extends StatefulWidget {
  const AfterRideBar({super.key, required this.login, this.padding = EdgeInsets.zero});
  final LoginFlow login;
  final EdgeInsets padding;
  @override
  State<AfterRideBar> createState() => _AfterRideBarState();
}

class _AfterRideBarState extends State<AfterRideBar> with WidgetsBindingObserver {
  late final _rides = AfterRides.of(widget.login);

  @override
  void initState() {
    super.initState();
    _rides.addListener(_changed);
    _rides.read();
    WidgetsBinding.instance.addObserver(this);
  }

  /// Opened from the notification: the bar is there at once, and nothing rings a second time.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _rides.back();
  }

  void _changed() { if (mounted) setState(() {}); }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _rides.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ride = _rides.waiting, call = ride == null ? null : afterRideCall(_rides, ride);
    if (ride == null || call == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme, ring = _rides.newRing(ride);
    // A call is dark on a clear page, clear on a dark one: never taken for the grey bars of a new version or a pause.
    final ground = ring ? scheme.inverseSurface : scheme.surfaceContainerHigh, ink = ring ? scheme.onInverseSurface : scheme.onSurface;
    return Padding(padding: widget.padding, child: Center(heightFactor: 1, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 608), child: OuimoonGlass(
      radius: 22,
      child: ColoredBox(color: ground, child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.4, child: Material(type: MaterialType.transparency,
          child: InkWell(key: const Key('appel-apres-course'), onTap: () => openAfterRide(context, widget.login, ride), child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10), child: Row(children: [
            Icon(ring ? lostItemIcon : Icons.chat_bubble_outline, color: ink, size: 22),
            const SizedBox(width: 12),
            Expanded(child: Semantics(liveRegion: true, child: Text(call, style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w600, color: ink)))),
            const SizedBox(width: 12),
            Text(tr('Répondre'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: ink)),
            Icon(Icons.chevron_right, color: ink, size: 20),
          ])))))),
    ))));
  }
}

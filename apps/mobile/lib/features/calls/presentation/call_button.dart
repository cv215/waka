import 'package:flutter/material.dart';

import '../../../core/platform/ringtone.dart' as ringtone;
import '../../../core/presentation/language_choice.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/ride_models.dart';
import '../application/voice_calls.dart';

/// Paid and under way: the two may call each other. Not before: nobody settles a ride outside Ouimoon by voice.
Set<String> callableRides(Iterable<CityRideView?> rides) =>
    {for (final ride in rides) if (const {'confirmed', 'driver_arrived', 'boarded'}.contains(ride?.state)) ride!.reservationId};

/// « Appeler », where the server allows it for this ride; no room at all otherwise.
class CallButton extends StatefulWidget {
  const CallButton({super.key, required this.login, required this.rideId, required this.drives, this.bar = false, this.short = false});
  final LoginFlow login;
  final String rideId;
  /// This person is the ride's driver.
  final bool drives;
  /// In a page's title bar.
  final bool bar;
  /// The sign alone: the button beside it needs the room.
  final bool short;
  @override
  State<CallButton> createState() => _CallButtonState();
}

class _CallButtonState extends State<CallButton> {
  late final _calls = VoiceCalls.of(widget.login);

  void _call() {
    // Safari lets this page ring later only after a touch.
    ringtone.prepareRingtone();
    _calls
      ..driving = widget.drives
      ..place(widget.rideId);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: _calls, builder: (context, _) {
    if (!_calls.can(widget.rideId)) return const SizedBox.shrink();
    final act = _calls.busy ? null : _call;
    if (widget.bar) return Padding(padding: const EdgeInsets.only(right: 8), child: TextButton.icon(onPressed: act, icon: const Icon(Icons.call), label: Text(tr('Appeler'))));
    return Padding(padding: const EdgeInsets.only(left: 8), child: widget.short
        ? Semantics(label: tr('Appeler'), button: true, excludeSemantics: true, onTap: act, child: OutlinedButton(onPressed: act,
            style: OutlinedButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(56, 48)), child: const Icon(Icons.call)))
        : OutlinedButton.icon(onPressed: act, icon: const Icon(Icons.call), label: Text(tr('Appeler'))));
  });
}

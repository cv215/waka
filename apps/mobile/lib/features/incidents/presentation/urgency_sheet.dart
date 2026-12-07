import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/presentation/ouimoon_glass.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../../core/presentation/language_choice.dart';

/// Founder, 5 December 2026: in danger during a ride, call the forces of order from the app; 6 December 2026: the fire
/// brigade too. The three numbers of Cameroon.
const policeNumber = '117', gendarmerieNumber = '113', fireBrigadeNumber = '118';

/// The ride is paid and not over: the Urgence button shows, for the client and for the driver.
const urgencyRideStates = {'confirmed', 'driver_arrived', 'boarded'};

/// Calls a number; false when nothing could open the call.
typedef DialNumber = Future<bool> Function(String number);

/// Opens the phone's dialer on [number] with a tel: link: no permission is needed and the dialer itself is the
/// confirmation (the person presses its call button). In a browser, the same link, in this tab, so that no empty tab
/// stays open behind the phone app.
Future<bool> dialEmergency(String number) async {
  try {
    return await launchUrl(Uri(scheme: 'tel', path: number),
        mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication, webOnlyWindowName: kIsWeb ? '_self' : null);
  } catch (_) {
    return false; // the sheet then shows the number in big, to dial by hand
  }
}

/// The red « Urgence » button, one touch away during the ride. It floats over the map, never over the ride panel.
class UrgencyButton extends StatelessWidget {
  const UrgencyButton({super.key, this.dial = dialEmergency});
  final DialNumber dial;

  @override
  Widget build(BuildContext context) => MapShield(child: FilledButton.icon(
    key: const Key('urgence'),
    style: FilledButton.styleFrom(
      backgroundColor: ouimoonError,
      foregroundColor: Colors.white,
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      elevation: 4,
      shadowColor: const Color(0x66000000),
      shape: const StadiumBorder(),
    ),
    onPressed: () => showUrgencySheet(context, dial: dial),
    icon: const Icon(Icons.sos),
    label: Text(tr('Urgence')),
  ));
}

/// The short sheet of the Urgence button: three large buttons, police, gendarmerie and fire brigade.
Future<void> showUrgencySheet(BuildContext context, {DialNumber dial = dialEmergency}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _UrgencySheet(dial: dial),
);

class _UrgencySheet extends StatefulWidget {
  const _UrgencySheet({required this.dial});
  final DialNumber dial;
  @override
  State<_UrgencySheet> createState() => _UrgencySheetState();
}

class _UrgencySheetState extends State<_UrgencySheet> {
  /// The number whose call could not open: shown in big, to dial by hand.
  String? _failed;

  Future<void> _call(String number) async {
    final opened = await widget.dial(number);
    if (mounted) setState(() => _failed = opened ? null : number);
  }

  static final _bigStyle = FilledButton.styleFrom(
    backgroundColor: ouimoonError,
    foregroundColor: Colors.white,
    minimumSize: const Size.fromHeight(64),
    textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
  );

  /// A full-width button; side by side ([tile]), the icon goes above the words.
  Widget _big(String label, String number, IconData icon, {bool tile = false}) => tile
      ? FilledButton(
          style: _bigStyle.copyWith(padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8, vertical: 10))),
          onPressed: () => _call(number),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 26),
            const SizedBox(height: 6),
            Text(label, textAlign: TextAlign.center),
          ]),
        )
      : FilledButton.icon(
          style: _bigStyle,
          onPressed: () => _call(number),
          icon: Icon(icon, size: 26),
          label: Text(label, textAlign: TextAlign.center),
        );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final failed = _failed;
    // A phone held sideways (568 × 320 at the smallest) has room for three buttons in a row, not in a column: the
    // three numbers stay in view together, without scrolling.
    final size = MediaQuery.sizeOf(context);
    final sideways = size.width > size.height && size.width >= 480;
    final calls = [
      (tr('Appeler la police ({policeNumber})', {'policeNumber': policeNumber}), policeNumber, Icons.local_police_outlined),
      (tr('Appeler la gendarmerie ({gendarmerieNumber})', {'gendarmerieNumber': gendarmerieNumber}), gendarmerieNumber, Icons.shield_outlined),
      (tr('Appeler les pompiers ({fireBrigadeNumber})', {'fireBrigadeNumber': fireBrigadeNumber}), fireBrigadeNumber, Icons.local_fire_department_outlined),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(ouimoonEdge, 0, ouimoonEdge, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(tr('Urgence'), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(tr('Ton téléphone prépare l’appel : appuie ensuite sur son bouton d’appel.'),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 16),
        if (sideways)
          IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (i, (label, number, icon)) in calls.indexed) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(child: _big(label, number, icon, tile: true)),
            ],
          ]))
        else
          for (final (i, (label, number, icon)) in calls.indexed) ...[
            if (i > 0) const SizedBox(height: 10),
            _big(label, number, icon),
          ],
        if (failed != null) ...[
          const SizedBox(height: 16),
          Semantics(liveRegion: true, child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
            child: Column(children: [
              Text(tr('L’appel n’a pas pu s’ouvrir. Compose ce numéro sur ton téléphone :'), textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge),
              const SizedBox(height: 6),
              SelectableText(failed, key: const Key('numero-urgence'), textAlign: TextAlign.center,
                  style: theme.textTheme.displayMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: 6)),
            ]),
          )),
        ],
        const SizedBox(height: 8),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Fermer'))),
      ]),
    );
  }
}

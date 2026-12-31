import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/presentation/ouimoon_glass.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../../core/presentation/language_choice.dart';
import '../../calls/application/voice_calls.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../application/team_alert.dart';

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
  const UrgencyButton({super.key, this.dial = dialEmergency, this.trip});
  final DialNumber dial;
  /// The paid trip under way (K82): the team is told at the same moment. Without it, the numbers only.
  final EmergencyTrip? trip;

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
    onPressed: () => showUrgencySheet(context, dial: dial, trip: trip),
    icon: const Icon(Icons.sos),
    label: Text(tr('Urgence')),
  ));
}

/// The short sheet of the Urgence button: three large buttons, police, gendarmerie and fire brigade; on a paid trip, the
/// Ouimoon team below them.
Future<void> showUrgencySheet(BuildContext context, {DialNumber dial = dialEmergency, EmergencyTrip? trip}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _UrgencySheet(dial: dial, trip: trip),
);

/// Why the team is not told, in words that always send back to the numbers first.
String teamAlertFailure(PhotoProblem problem, {required bool retrying}) => switch (problem.failure) {
  _ when retrying => tr('L’équipe Ouimoon n’est pas encore prévenue : pas de réponse. On réessaie tout seul. N’attends pas : appelle un des numéros ci-dessus.'),
  PhotoFailure.denied => tr('L’équipe Ouimoon n’est pas prévenue : tu n’es plus connecté. Appelle un des numéros ci-dessus.'),
  PhotoFailure.tooManyAttempts => tr('Beaucoup d’appuis en peu de temps : attends un peu avant de prévenir encore l’équipe. En danger, appelle un des numéros ci-dessus.'),
  PhotoFailure.unavailable || PhotoFailure.uncertain || PhotoFailure.invalidResponse when problem.code == null =>
    tr('L’équipe Ouimoon n’est pas prévenue : pas de réponse. Appelle un des numéros ci-dessus, puis réessaie.'),
  _ => tr('L’équipe Ouimoon n’a pas été prévenue : ce trajet n’est plus en cours. En danger, appelle un des numéros ci-dessus.'),
};

class _UrgencySheet extends StatefulWidget {
  const _UrgencySheet({required this.dial, this.trip});
  final DialNumber dial;
  final EmergencyTrip? trip;
  @override
  State<_UrgencySheet> createState() => _UrgencySheetState();
}

class _UrgencySheetState extends State<_UrgencySheet> {
  /// The number whose call could not open: shown in big, to dial by hand.
  String? _failed;
  late final TeamAlert? _team = TeamAlert.of(widget.trip);
  final _teamWords = GlobalKey();

  @override
  void initState() {
    super.initState();
    _team?.addListener(_teamMoved);
  }

  @override
  void dispose() {
    _team?.removeListener(_teamMoved);
    super.dispose();
  }

  /// The answer must be read, on a small phone or one held sideways too.
  void _teamMoved() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final words = _teamWords.currentContext;
      if (words != null && words.mounted) {
        Scrollable.ensureVisible(words, duration: const Duration(milliseconds: 200), alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      }
    });
  }

  /// The other person of the ride must not hear what follows, and the emergency call needs the microphone.
  void _endVoiceCall() {
    final trip = widget.trip, calls = trip == null ? null : VoiceCalls.of(trip.login);
    if (calls?.busy ?? false) calls!.hangUp();
  }

  /// The call first, always: the team is told beside it, whatever the network does.
  Future<void> _call(String number) async {
    _endVoiceCall();
    final opening = widget.dial(number);
    _team?.tell(called: number);
    final opened = await opening;
    if (mounted) setState(() => _failed = opened ? null : number);
  }

  List<Widget> _teamPart(ThemeData theme, TeamAlert team) {
    final problem = team.problem, told = team.toldAt;
    final (icon, colour, text) = problem != null
        ? (Icons.error_outline, ouimoonError, teamAlertFailure(problem, retrying: team.sending))
        : team.sending ? (Icons.sync, theme.colorScheme.onSurfaceVariant, tr('On prévient l’équipe Ouimoon…'))
        : told != null ? (Icons.check_circle_outline, theme.colorScheme.primary, [
            tr('L’équipe Ouimoon est prévenue ({hour}).', {'hour': clockTime(told.toLocal())}),
            if (team.located) tr('Elle a reçu ta position.') else if (!team.locating) tr('Elle n’a pas ta position : ton téléphone ne l’a pas donnée.'),
          ].join(' '))
        : (null, null, null);
    return [
      const SizedBox(height: 16),
      OutlinedButton.icon(
        key: const Key('prevenir-equipe'),
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        onPressed: () {
          _endVoiceCall();
          team.tell(ask: true);
        },
        icon: const Icon(Icons.support_agent),
        label: Text(problem == null ? tr('Prévenir l’équipe Ouimoon') : tr('Réessayer de prévenir l’équipe'), textAlign: TextAlign.center),
      ),
      const SizedBox(height: 8),
      Column(key: _teamWords, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (text != null)
          Semantics(liveRegion: true, child: Padding(padding: const EdgeInsets.only(bottom: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 22, color: colour),
            const SizedBox(width: 8),
            Expanded(child: Text(text, key: const Key('equipe-etat'), style: theme.textTheme.bodyLarge)),
          ]))),
        Text(tr('En danger, appelle d’abord un de ces numéros : Ouimoon n’envoie pas de secours. Quand tu appelles, l’équipe est prévenue en même temps. Personne d’autre n’est prévenu.'),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ]),
    ];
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
        if (_team case final team?) ..._teamPart(theme, team),
        const SizedBox(height: 8),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Fermer'))),
      ]),
    );
  }
}

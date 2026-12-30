import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../core/presentation/waka_page.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../home/presentation/permission_help.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../data/recent_places.dart';
import 'city_ride_page.dart';
import 'place_sources.dart';
import '../../../core/presentation/language_choice.dart';

/// K44, « Voir, puis compte rapide » (founder, 4 December 2026): before any account, where from, where to, and the two
/// prices computed by the server. Ordering needs an account; the destination is kept on this phone so that, once the
/// account is open, it is one touch away on the map.
class PricePreviewPage extends StatefulWidget {
  const PricePreviewPage({super.key, required this.gateway, required this.onAccount, this.readPosition = devicePosition,
      this.typingDelay = const Duration(milliseconds: 350)});
  final PreviewGateway gateway;
  /// [signUp]: create an account (true) or sign in (false). The page is closed by the caller.
  final void Function({required bool signUp}) onAccount;
  final ReadPosition readPosition;
  final Duration typingDelay;

  @override
  State<PricePreviewPage> createState() => _PricePreviewPageState();
}

enum _Side { origin, destination }

class _PricePreviewPageState extends State<PricePreviewPage> {
  final _originText = TextEditingController(), _destinationText = TextEditingController();
  RidePoint? _origin, _destination;
  String? _destinationLabel;
  _Side _active = _Side.destination;
  List<PlaceSuggestion> _suggestions = const [];
  /// What was written when the search answered no place at all.
  String? _nothingFor;
  List<RecentPlace> _recents = const [];
  String _placeSession = randomLoginId();
  int _people = 1;
  PricePreview? _prices;
  PhotoFailure? _failure;
  bool _busy = false, _locating = false;
  Timer? _typing;

  @override
  void initState() {
    super.initState();
    loadRecentPlaces().then((list) { if (mounted) setState(() => _recents = list); });
  }

  @override
  void dispose() {
    _typing?.cancel();
    _originText.dispose();
    _destinationText.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, {bool quiet = false}) async {
    if (_busy && !quiet) return;
    if (!quiet) setState(() { _busy = true; _failure = null; });
    try {
      await action();
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _failure = problem.failure);
    } finally {
      if (mounted && !quiet) setState(() => _busy = false);
    }
  }

  void _typed(_Side side, String text) {
    _active = side;
    _typing?.cancel();
    setState(() {
      if (side == _Side.origin) { _origin = null; } else { _destination = null; }
      _prices = null;
      if (text.trim().length < 3) _suggestions = const [];
    });
    if (text.trim().length < 3) return;
    _typing = Timer(widget.typingDelay, () => _run(() async {
      final list = await widget.gateway.previewSuggestions(text.trim(), _placeSession, near: _origin ?? _destination);
      if (mounted && side == _active) setState(() { _suggestions = list; _nothingFor = list.isEmpty ? text.trim() : null; _failure = null; });
    }, quiet: true));
  }

  Future<void> _choose(PlaceSuggestion place) => _run(() async {
    final point = await widget.gateway.previewLocation(place.placeId, _placeSession);
    _placeSession = randomLoginId(); // one billed session per chosen place
    if (mounted) await _set(_active, point, place.mainText);
  });

  /// Asks again what was lost: the prices when both points are known, else the place being written.
  void _retry() {
    setState(() => _failure = null);
    if (_origin != null && _destination != null) {
      _changePeople(_people);
    } else if ((_active == _Side.origin ? _origin : _destination) == null) {
      _typed(_active, (_active == _Side.origin ? _originText : _destinationText).text);
    }
  }

  Future<void> _allowPosition() async {
    if (await openLocationHelp(context) && mounted) await _here();
  }

  Future<void> _here() async {
    setState(() { _locating = true; _failure = null; });
    final point = await widget.readPosition();
    if (!mounted) return;
    setState(() => _locating = false);
    if (point == null) {
      setState(() => _failure = PhotoFailure.notFound);
      return;
    }
    await _run(() => _set(_Side.origin, point, tr('Ma position')));
  }

  Future<void> _set(_Side side, RidePoint point, String label) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _suggestions = const [];
      _prices = null;
      if (side == _Side.origin) {
        _origin = point;
        _originText.text = label;
      } else {
        _destination = point;
        _destinationLabel = label;
        _destinationText.text = label;
      }
      _active = _origin == null ? _Side.origin : _Side.destination;
    });
    await _ask();
  }

  Future<void> _ask() async {
    final origin = _origin, destination = _destination;
    if (origin == null || destination == null) return;
    final prices = await widget.gateway.previewPrices(_people, origin, destination);
    if (mounted) setState(() => _prices = prices);
  }

  void _changePeople(int people) {
    setState(() { _people = people; _prices = null; });
    if (_origin != null && _destination != null) _run(_ask);
  }

  /// The destination is kept on this phone (as a recent place) before the account is created.
  Future<void> _order() async {
    final destination = _destination, label = _destinationLabel;
    if (destination != null && label != null && label != 'Ma position') {
      await rememberPlace(_recents, RecentPlace(label, destination));
    }
    widget.onAccount(signUp: true);
  }

  String? get _error => switch (_failure) {
    null => null,
    PhotoFailure.notFound => tr('Ta position n’est pas disponible. Autorise la localisation, ou écris ton point de départ.'),
    PhotoFailure.tooManyAttempts => tr('Beaucoup de recherches en peu de temps. Crée ton compte pour continuer : c’est rapide.'),
    final failure => rideMessage(failure),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final prices = _prices;
    return WakaPage(
      busy: _busy || _locating,
      title: tr('Prix d’une course'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('Où vas-tu ?'), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(tr('Sans compte : le prix exact de ton trajet, calculé par Ouimoon.'), style: muted),
        const SizedBox(height: 20),
        TextField(
          controller: _originText,
          readOnly: _busy,
          onChanged: (text) => _typed(_Side.origin, text),
          onTap: () => setState(() => _active = _Side.origin),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            labelText: tr('Départ'),
            prefixIcon: const Icon(Icons.trip_origin, size: 18),
            suffixIcon: IconButton(
              tooltip: tr('Utiliser ma position'),
              onPressed: _busy || _locating ? null : _here,
              icon: const Icon(Icons.my_location),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _destinationText,
          readOnly: _busy,
          onChanged: (text) => _typed(_Side.destination, text),
          onTap: () => setState(() => _active = _Side.destination),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(labelText: tr('Destination'), prefixIcon: Icon(Icons.place_outlined, size: 20)),
        ),
        if (_suggestions.isEmpty && _nothingFor != null
            && _nothingFor == (_active == _Side.origin ? _originText : _destinationText).text.trim())
          Padding(padding: const EdgeInsets.only(top: 8), child: Semantics(liveRegion: true,
              child: Text(tr('Aucun lieu trouvé. Vérifie l’écriture, ou essaie un quartier ou un lieu connu.')))),
        if (_suggestions.isEmpty && _active == _Side.origin && _nothingFor != null && _nothingFor == _originText.text.trim())
          Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(onPressed: _busy || _locating ? null : _here,
              icon: const Icon(Icons.my_location), label: Text(tr('Utiliser ma position')))),
        for (final place in _suggestions)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.location_on_outlined),
            title: Text(place.mainText),
            subtitle: place.secondaryText.isEmpty ? null : Text(place.secondaryText),
            onTap: _busy ? null : () => _choose(place),
          ),
        if (PlaceSources.due(_suggestions)) const PlaceSources(),
        if (_suggestions.isEmpty && _destination == null && _recents.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final recent in _recents)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.history),
              title: Text(recent.label),
              onTap: _busy ? null : () => _run(() => _set(_Side.destination, recent.point, recent.label)),
            ),
        ],
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: Text(_people == 1 ? tr('Une personne') : tr('{n} personnes', {'n': _people}), style: theme.textTheme.titleMedium)),
          IconButton.outlined(
            tooltip: tr('Une personne de moins'),
            onPressed: _busy || _people <= 1 ? null : () => _changePeople(_people - 1),
            icon: const Icon(Icons.remove),
          ),
          const SizedBox(width: 8),
          IconButton.outlined(
            tooltip: tr('Une personne de plus'),
            onPressed: _busy || _people >= cityPeopleMax ? null : () => _changePeople(_people + 1),
            icon: const Icon(Icons.add),
          ),
        ]),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)))),
        if (_failure == PhotoFailure.notFound) Align(alignment: AlignmentDirectional.centerStart, child: TextButton(
            onPressed: _busy || _locating ? null : _allowPosition, child: Text(tr('Autoriser ma position')))),
        if (_failure == PhotoFailure.uncertain || _failure == PhotoFailure.unavailable)
          Align(alignment: AlignmentDirectional.centerStart, child: TextButton(onPressed: _busy ? null : _retry, child: Text(tr('Réessayer')))),
        if (prices != null) ...[
          const SizedBox(height: 20),
          Semantics(liveRegion: true, child: Text(tr('{km} km de route', {'km': decimalText(prices.distanceMetres / 1000, 1)}),
              style: muted)),
          const SizedBox(height: 10),
          if (prices.sharedXaf case final shared?)
            _price(theme, vip: false, shared,
                prices.passengerCount == 1 ? tr('Partagé · une place')
                    : tr('Partagé · {count} places', {'count': prices.passengerCount}),
                tr('Tu partages la voiture sur le trajet.'))
          else Text(tr('Le partagé prend {n} personnes au plus.', {'n': citySharedMax}), style: muted),
          const SizedBox(height: 10),
          _price(theme, vip: true, prices.vipXaf, tr('VIP · voiture entière'),
              // Founder, 30 December 2026: « il faut mettre en petit qu'il peuvent etre un groupe de 4 ».
              prices.passengerCount == 1 ? tr('Rien que pour toi, ou un groupe de {n} au plus.', {'n': cityPeopleMax})
                  : prices.vipXaf < (prices.sharedXaf ?? 0) ? tr('Moins cher pour ton groupe, {n} personnes au plus.', {'n': cityPeopleMax})
                      : tr('Rien que pour ton groupe, {n} personnes au plus.', {'n': cityPeopleMax})),
          const SizedBox(height: 12),
          Text(tr('Même prix avec un taxi ou un particulier. Il est confirmé au moment de commander.'), style: muted),
        ],
        const SizedBox(height: 28),
        FilledButton(
          onPressed: _busy ? null : _order,
          child: Text(prices == null ? tr('Créer mon compte') : tr('Commander : créer mon compte')),
        ),
        const SizedBox(height: 8),
        TextButton(onPressed: _busy ? null : () => widget.onAccount(signUp: false), child: Text(tr('J’ai déjà un compte'))),
      ]),
    );
  }

  Widget _price(ThemeData theme, int amount, String title, String detail, {required bool vip}) {
    final dark = theme.brightness == Brightness.dark;
    return Semantics(
      container: true,
      label: '$title : ${francs(amount)}. $detail',
      child: ExcludeSemantics(child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(OuimoonRadius.medium),
        ),
        child: Row(children: [
          CustomPaint(size: const Size(62, 30), painter: CarSilhouette(
              body: vip ? (dark ? const Color(0xFFE8E8E8) : const Color(0xFF111111)) : (dark ? const Color(0xFF6A6A6A) : const Color(0xFFD4D4D4)),
              window: vip && !dark ? const Color(0xB3A0BED2) : const Color(0x73000000))),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(detail, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ])),
          const SizedBox(width: 8),
          Text(francs(amount), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700,
              fontFeatures: const [ui.FontFeature.tabularFigures()])),
        ]),
      )),
    );
  }
}

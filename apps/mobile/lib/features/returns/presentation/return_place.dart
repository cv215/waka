import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_page.dart';
import '../../home/presentation/permission_help.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../rides/data/recent_places.dart';
import '../../rides/presentation/city_ride_page.dart' show ReadPosition, RideMapBuilder, yaoundeCentre;
import '../../rides/presentation/meeting_point.dart';
import '../../rides/presentation/place_sources.dart';
import 'return_words.dart';

/// Where the client wants his thing back: where he is, a place he knows, a place looked for, or a point on the map. Nothing is
/// asked to the server before he has chosen.
class ReturnPlace extends StatefulWidget {
  const ReturnPlace({super.key, required this.login, required this.mapBuilder, required this.readPosition, required this.onChosen,
      required this.busy, this.typingDelay = const Duration(milliseconds: 400)});
  final LoginFlow login;
  final RideMapBuilder mapBuilder;
  final ReadPosition readPosition;
  final void Function(RidePoint point, String label) onChosen;
  final bool busy;
  final Duration typingDelay;
  @override
  State<ReturnPlace> createState() => _ReturnPlaceState();
}

class _ReturnPlaceState extends State<ReturnPlace> {
  final _text = TextEditingController();
  SavedPlaces _saved = const SavedPlaces();
  List<RecentPlace> _recent = const [];
  List<PlaceSuggestion> _found = const [];
  String _session = randomLoginId();
  String? _nothingFor, _problem;
  Timer? _typing;
  RidePoint? _here;
  bool _busy = false;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    Future.wait([loadSavedPlaces(), loadRecentPlaces()]).then((places) {
      if (mounted) setState(() { _saved = places[0] as SavedPlaces; _recent = places[1] as List<RecentPlace>; });
    });
  }

  @override
  void dispose() {
    _typing?.cancel();
    _text.dispose();
    super.dispose();
  }

  (LoginSession, String, RideGateway) _context() {
    final session = widget.login.session, client = widget.login.clientInstance, gateway = widget.login.gateway;
    if (session == null || client == null || gateway is! RideGateway) throw const PhotoProblem(PhotoFailure.denied);
    return (session, client, gateway as RideGateway);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _problem = null; });
    try {
      await action();
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _problem = returnMessage(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _typed(String text) {
    _typing?.cancel();
    final wanted = text.trim(), asked = ++_asked;
    setState(() { _problem = null; _nothingFor = null; if (wanted.length < 3) _found = const []; });
    if (wanted.length < 3) return;
    _typing = Timer(widget.typingDelay, () async {
      try {
        final (session, client, gateway) = _context();
        final list = await gateway.placeSuggestions(session, client, wanted, _session, near: _here ?? _recent.firstOrNull?.point);
        if (mounted && asked == _asked) setState(() { _found = list; _nothingFor = list.isEmpty ? wanted : null; });
      } on PhotoProblem catch (problem) {
        if (mounted && asked == _asked) setState(() => _problem = returnMessage(problem));
      }
    });
  }

  Future<void> _choose(PlaceSuggestion place) => _run(() async {
    final (session, client, gateway) = _context();
    final point = await gateway.placeLocation(session, client, place.placeId, _session);
    _session = randomLoginId(); // one billed session per chosen place
    if (mounted) widget.onChosen(point, place.mainText);
  });

  Future<void> _mine() async {
    await _run(() async => _here = await widget.readPosition());
    if (!mounted) return;
    if (_here case final here?) return widget.onChosen(here, tr('Ma position'));
    setState(() => _problem = tr('Ta position n’a pas pu être lue. Autorise-la, ou choisis un lieu.'));
    await openLocationHelp(context);
  }

  Future<void> _onMap() async {
    final from = _here ?? _recent.firstOrNull?.point ?? _saved.home?.point ?? yaoundeCentre;
    final point = await Navigator.of(context).push<RidePoint>(MaterialPageRoute<RidePoint>(builder: (_) => MeetingPointPage(
        mapBuilder: widget.mapBuilder, point: from, choose: true, title: tr('Où le retrouver ?'),
        help: tr('Fais glisser la carte : ton chauffeur te rejoint au repère.'), act: tr('Choisir ce lieu'))));
    if (point != null && mounted) widget.onChosen(point, tr('Lieu choisi sur la carte'));
  }

  Widget _line(IconData icon, String title, String detail, VoidCallback action, {Key? key}) => ListTile(
    key: key, contentPadding: EdgeInsets.zero, leading: Icon(icon), title: Text(title), enabled: !_busy && !widget.busy,
    subtitle: detail.isEmpty ? null : Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis),
    trailing: const Icon(Icons.chevron_right), onTap: action);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), searching = _text.text.trim().length >= 3;
    final known = {for (final r in _recent) r.label: r}.values.take(3);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      TextField(key: const Key('retour-recherche'), controller: _text, onChanged: _typed, textInputAction: TextInputAction.search,
          decoration: InputDecoration(labelText: tr('Chercher un lieu'), prefixIcon: const Icon(Icons.search))),
      if (_problem != null) Padding(padding: const EdgeInsets.only(top: 8), child: Semantics(liveRegion: true,
          child: Text(_problem!, style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w600)))),
      BusyNotice(busy: _busy),
      if (searching) ...[
        for (final place in _found) _line(Icons.place_outlined, place.mainText, place.secondaryText, () => _choose(place)),
        if (PlaceSources.due(_found)) const PlaceSources(),
        if (_nothingFor case final text?) Padding(padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(tr('Rien trouvé pour « {text} ». Choisis le lieu sur la carte.', {'text': text}))),
      ] else ...[
        _line(Icons.my_location, tr('Là où je suis'), '', _mine, key: const Key('retour-ici')),
        if (_saved.home case final home?) _line(Icons.home_outlined, tr('Maison'), home.label, () => widget.onChosen(home.point, tr('Maison'))),
        if (_saved.work case final work?) _line(Icons.work_outline, tr('Travail'), work.label, () => widget.onChosen(work.point, tr('Travail'))),
        for (final r in known) _line(Icons.history, r.label, r.detail, () => widget.onChosen(r.point, r.label)),
      ],
      _line(Icons.map_outlined, tr('Choisir sur la carte'), '', _onMap, key: const Key('retour-carte')),
    ]);
  }
}

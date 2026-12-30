import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'live_fleet.dart';
import 'live_fleet_map.dart';

/// Real, read-only transport activity. The administrator's ordinary session is
/// the only credential. No demonstration data, passenger identity or trip log.
class LiveFleetPage extends StatefulWidget {
  const LiveFleetPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<LiveFleetPage> createState() => _LiveFleetPageState();
}

String _localHour(DateTime at) {
  final date = at.toUtc().add(const Duration(hours: 1));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
}

class _LiveFleetPageState extends State<LiveFleetPage> with WidgetsBindingObserver {
  static const _period = Duration(seconds: 5);
  static const _maxIdle = Duration(minutes: 2);
  static const _modes = {'all': 'Toutes', 'shared': 'Partagé', 'vip': 'VIP', 'voyage': 'Voyage'};
  final _codes = FleetCodes();
  final _scroll = ScrollController();
  final _list = ScrollController();
  Timer? _timer, _expiry, _idle;
  DateTime _used = DateTime.now();
  DateTime? _notBefore;
  int _epoch = 0, _recenter = 0;
  bool _active = false, _front = true, _visible = false;
  bool _busy = false, _paused = false, _denied = false;
  LiveFleet? _snapshot;
  String? _error, _selected, _city;
  String _mode = 'all';
  AgentSession get _session => widget.session;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session.addListener(_rights);
    final state = WidgetsBinding.instance.lifecycleState;
    _front = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didUpdateWidget(LiveFleetPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != _session) {
      oldWidget.session.removeListener(_rights);
      _session.addListener(_rights);
      _stop();
      _active = false;
      _denied = false;
      _notBefore = null;
      _activity();
    }
  }

  void _rights() {
    if (!mounted) return;
    if (!_session.canFollowRides || _session.admin == null || _session.client == null) {
      setState(() {
        _denied = true;
        _stop();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    _activity();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _front = state == AppLifecycleState.resumed;
    if (mounted) setState(_activity);
  }

  void _activity() {
    final active = _visible && _front && _session.canFollowRides;
    if (_active == active) return;
    _active = active;
    _stop();
    if (active && !_denied) {
      _used = DateTime.now();
      _armIdle();
      final epoch = _epoch;
      scheduleMicrotask(() {
        if (mounted && _epoch == epoch) _read();
      });
    }
  }

  // The workspace keeps hidden tabs alive. Empty the map and invalidate any
  // request still in flight before a page can go offstage.
  void _stop() {
    _epoch++;
    _timer?.cancel();
    _expiry?.cancel();
    _idle?.cancel();
    _snapshot = null;
    _codes.clear();
    _selected = null;
    _city = null;
    _error = null;
    _paused = false;
    _busy = false;
  }

  void _armIdle() {
    _idle?.cancel();
    _idle = Timer(_maxIdle, () {
      if (!mounted || !_active) return;
      final left = _maxIdle - DateTime.now().difference(_used);
      if (left > Duration.zero) {
        _idle = Timer(left, _pause);
      } else {
        _pause();
      }
    });
  }

  void _pause() {
    if (!mounted || !_active) return;
    setState(() {
      _stop();
      _paused = true;
    });
  }

  void _touch() {
    if (!_active || _paused || _denied) return;
    final now = DateTime.now();
    if (now.difference(_used) < const Duration(seconds: 1)) return;
    _used = now;
    _armIdle();
  }

  void _resume() {
    if (!_active || _denied) return;
    _used = DateTime.now();
    _armIdle();
    _paused = false;
    _read();
  }

  void _expire(LiveFleet view, DateTime now) {
    _expiry?.cancel();
    DateTime? first;
    for (final car in view.vehicles) {
      final at = car.position?.at;
      if (at != null && (first == null || at.isBefore(first))) first = at;
    }
    if (first == null) return;
    final due = first.add(const Duration(seconds: 60));
    _expiry = Timer(due.difference(now), () {
      if (!mounted || _snapshot != view) return;
      final next = LiveFleet(
        generatedAt: view.generatedAt,
        vehicles: [for (final car in view.vehicles) car.at(due, car.code)],
      );
      setState(() => _snapshot = next);
      _expire(next, due);
    });
  }

  Future<void> _read() async {
    if (!_active || _paused || _denied || _busy) return;
    final session = _session;
    final client = session.client, admin = session.admin;
    if (client == null || admin == null || !session.canFollowRides) return;
    _timer?.cancel();
    final delay = _notBefore?.difference(DateTime.now());
    if (delay != null && delay > Duration.zero) {
      _timer = Timer(delay, _read);
      if (mounted) setState(() => _error = 'Prochaine mise à jour dans quelques instants.');
      return;
    }
    final epoch = _epoch;
    bool current() =>
        mounted && epoch == _epoch && session.admin == admin && session.client == client && session.canFollowRides;
    final watch = Stopwatch()..start();
    var next = _period;
    setState(() => _busy = true);
    try {
      final raw = await session.api.liveRides(client, session.clientRef, admin);
      if (!current()) return;
      // Use the server clock even when the browser runs in another time zone
      // or has an inaccurate clock. Err on the side of hiding an old marker.
      final now = raw.generatedAt.add(watch.elapsed);
      final received = _codes.assign(raw);
      final view = LiveFleet(
        generatedAt: received.generatedAt,
        vehicles: [for (final car in received.vehicles) car.at(now, car.code)],
      );
      setState(() {
        _snapshot = view;
        _notBefore = null;
        _error = null;
        if (!view.vehicles.any((v) => v.id == _selected)) _selected = null;
        if (_city != null && !view.vehicles.any((v) => v.city == _city)) _city = null;
      });
      _expire(view, now);
    } on Object catch (problem) {
      if (!current()) return;
      _expiry?.cancel();
      setState(() {
        _snapshot = null;
        _selected = null;
        _city = null;
        _codes.clear();
        _denied = problem is ApiProblem && (problem.status == 401 || problem.status == 403);
        if (_denied) {
          _idle?.cancel();
        } else {
          next = problem is ApiProblem && problem.retryAfter != null
              ? problem.retryAfter!
              : const Duration(seconds: 10);
          if (next < _period) next = _period;
          if (problem is ApiProblem && problem.status == 429) _notBefore = DateTime.now().add(next);
          _error = 'Suivi momentanément indisponible. Nouvelle tentative automatique.';
        }
      });
      session.handleSessionLoss(problem);
    } finally {
      if (current()) {
        setState(() => _busy = false);
        if (!_denied) {
          final wait = next == _period ? next - watch.elapsed : next;
          _timer = Timer(wait < const Duration(seconds: 1) ? const Duration(seconds: 1) : wait, _read);
        }
      }
    }
  }

  @override
  void dispose() {
    _stop();
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_rights);
    _scroll.dispose();
    _list.dispose();
    super.dispose();
  }

  void _filter({String? mode, String? city}) {
    setState(() {
      if (mode != null) _mode = mode;
      if (city != null) _city = city.isEmpty ? null : city;
      _selected = null;
      _recenter++;
    });
    if (_list.hasClients) _list.jumpTo(0);
  }

  void _select(String id, {bool fromMap = false}) {
    setState(() => _selected = id);
    if (fromMap && _list.hasClients) _list.jumpTo(0);
    if (!fromMap && _scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_denied || !_session.canFollowRides) {
      return const Center(child: Text('Ton compte n’a pas l’accès « Suivi des courses ».'));
    }
    if (!_active) return const SizedBox.shrink();
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _touch(),
      onPointerHover: (_) => _touch(),
      onPointerSignal: (_) => _touch(),
      child: LayoutBuilder(
        builder: (context, box) {
          final small = box.maxWidth < 630;
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final wide = box.maxWidth >= 940 && scale <= 1.4;
          final pad = small ? 12.0 : 24.0;
          final fleet = _snapshot;
          final all = fleet?.vehicles ?? const <FleetVehicle>[];
          final vehicles = all
              .where((v) => (_mode == 'all' || v.mode == _mode) && (_city == null || v.city == _city))
              .toList();
          final selected = vehicles.where((v) => v.id == _selected).firstOrNull;
          if (selected != null) {
            vehicles.remove(selected);
            vehicles.insert(0, selected);
          }
          final cities = all.map((v) => v.city).whereType<String>().toSet().toList()..sort();
          final width = box.maxWidth - 2 * pad;
          final height = wide
              ? (box.maxHeight - 237 * scale).clamp(406.0, 920.0)
              : (box.maxHeight * .52).clamp(320.0, 550.0);
          final map = _map(vehicles, selected, height);
          final rows = vehicles.isEmpty ? 1 : vehicles.length;
          Widget row(int i) => vehicles.isEmpty
              ? _empty(all.isEmpty)
              : _VehicleRow(car: vehicles[i], chosen: selected == vehicles[i], onTap: () => _select(vehicles[i].id));
          final details = _tableHeading(vehicles.length);
          return CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, small ? 10 : 18, pad, 0),
                sliver: SliverToBoxAdapter(child: _top(context, width, scale)),
              ),
              if (fleet == null)
                SliverFillRemaining(hasScrollBody: false, child: _absent())
              else ...[
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(pad, 12, pad, 0),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _figures(vehicles, width, scale),
                        const SizedBox(height: 12),
                        _filters(cities, width, scale),
                        const SizedBox(height: 12),
                        if (wide)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: map),
                              const SizedBox(width: 14),
                              SizedBox(
                                width: math.min(390.0, width * .36),
                                height: height,
                                child: _box(
                                  Column(
                                    children: [
                                      details,
                                      Expanded(
                                        child: ListView.builder(
                                          controller: _list,
                                          padding: EdgeInsets.zero,
                                          itemCount: rows,
                                          itemBuilder: (_, i) => row(i),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          )
                        else ...[
                          map,
                          const SizedBox(height: 12),
                          details,
                        ],
                      ],
                    ),
                  ),
                ),
                if (!wide)
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: pad),
                    sliver: SliverList.builder(itemCount: rows, itemBuilder: (_, i) => row(i)),
                  ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(pad, 12, pad, 20),
                  sliver: SliverToBoxAdapter(
                    child: Text(
                      'Positions reçues depuis moins d’une minute. Les places à bord correspondent aux montées confirmées, déposes déduites.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AdminColors.mute),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _top(BuildContext context, double width, double scale) {
    final at = _snapshot?.generatedAt;
    final ok = at != null;
    final title = Text(
      'Suivi des courses',
      style: Theme.of(context).textTheme.headlineSmall
          ?.copyWith(fontSize: width < 500 ? 22 : 26, fontWeight: FontWeight.w800, letterSpacing: -.7),
    );
    final status = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.circle, size: 9, color: ok ? AdminColors.green : AdminColors.amber),
        const SizedBox(width: 7),
        Flexible(
          child: Text(
            _paused
                ? 'En pause'
                : ok
                ? 'En direct  ·  ${_localHour(at)}'
                : _error != null
                ? 'Interrompu'
                : 'Connexion…',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13,
              color: ok ? AdminColors.green : AdminColors.mute,
            ),
          ),
        ),
      ],
    );
    final refresh = IconButton(
      tooltip: 'Actualiser',
      onPressed: _busy ? null : _resume,
      icon: const Icon(Icons.refresh_rounded, size: 21),
      style: IconButton.styleFrom(backgroundColor: AdminColors.chip, foregroundColor: AdminColors.ink),
    );
    if (width < 530 * scale) {
      return Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [title, const SizedBox(height: 4), status],
            ),
          ),
          refresh,
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: title),
        Flexible(
          fit: FlexFit.loose,
          child: Align(alignment: Alignment.centerRight, child: status),
        ),
        const SizedBox(width: 12),
        refresh,
      ],
    );
  }

  Widget _absent() {
    if (!_paused && _error == null) {
      return const Center(child: SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 2)));
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_paused ? Icons.pause_circle_outline : Icons.cloud_off_outlined, size: 36, color: AdminColors.mute),
            const SizedBox(height: 12),
            Text(_paused ? 'Suivi en pause après deux minutes sans activité.' : _error!, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _resume,
              icon: const Icon(Icons.refresh),
              label: Text(_paused ? 'Reprendre le suivi' : 'Réessayer'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _box(Widget child) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: AdminColors.paper,
      borderRadius: AdminRadii.sheet,
      border: Border.all(color: AdminColors.line),
    ),
    child: child,
  );

  Widget _figures(List<FleetVehicle> cars, double width, double scale) {
    final visible = cars.where((v) => v.position != null).length;
    final onboard = cars.fold(0, (n, v) => n + (v.onboard ?? 0));
    final waiting = cars.fold(0, (n, v) => n + v.waiting);
    final columns = width < 510 * scale ? 2 : 4;
    final figures = [
      ('${cars.length}', 'Véhicules', Icons.directions_car_outlined, AdminColors.ink),
      (
        '${cars.any((v) => v.onboard == null) ? '≥ ' : ''}$onboard',
        'À bord',
        Icons.people_alt_outlined,
        AdminColors.green,
      ),
      ('$waiting', 'À récupérer', Icons.person_pin_circle_outlined, AdminColors.amber),
      ('$visible', 'Sur la carte', Icons.location_on_outlined, AdminColors.ink),
    ];
    return _box(
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Wrap(
          children: [
            for (final (i, stat) in figures.indexed)
              SizedBox(
                width: (width - 3) / columns,
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  padding: EdgeInsets.symmetric(horizontal: width < 600 ? 12 : 18),
                  decoration: BoxDecoration(
                    border: i % columns == 0 ? null : Border(left: BorderSide(color: AdminColors.line)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              stat.$1,
                              style: TextStyle(
                                color: stat.$4,
                                fontSize: 23,
                                height: 1.18,
                                fontFeatures: const [FontFeature.tabularFigures()],
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          if (scale < 1.35) Icon(stat.$3, size: 19, color: stat.$4),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        stat.$2,
                        style: TextStyle(fontSize: 12.5, color: AdminColors.mute, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _filters(List<String> cities, double width, double scale) {
    final choices = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final entry in _modes.entries)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: _mode == entry.key ? AdminColors.paper : AdminColors.ink,
                  backgroundColor: _mode == entry.key ? AdminColors.ink : AdminColors.wash,
                  padding: EdgeInsets.symmetric(horizontal: width < 400 ? 11 : 15),
                  minimumSize: const Size(44, 41),
                  shape: const StadiumBorder(),
                ),
                onPressed: () => _filter(mode: entry.key),
                // The same sign as on the map: this row is its key.
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (entry.key != 'all') ...[Icon(fleetSign(entry.key), size: 16), const SizedBox(width: 5)],
                  Text(entry.value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
        ],
      ),
    );
    final towns = PopupMenuButton<String>(
      tooltip: 'Filtrer par ville',
      initialValue: _city ?? '',
      itemBuilder: (_) => [
        const PopupMenuItem(value: '', child: Text('Toutes les villes')),
        for (final city in cities) PopupMenuItem(value: city, child: Text(city)),
      ],
      onSelected: (value) => _filter(city: value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: AdminRadii.tile,
          border: Border.all(color: AdminColors.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.place_outlined, size: 18),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                _city ?? 'Toutes les villes',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.keyboard_arrow_down, size: 18),
          ],
        ),
      ),
    );
    if (width < 610 * scale) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [choices, const SizedBox(height: 5), towns],
      );
    }
    return Row(
      children: [
        Expanded(child: choices),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width * .36),
          child: towns,
        ),
      ],
    );
  }

  Widget _map(List<FleetVehicle> cars, FleetVehicle? selected, double height) {
    return SizedBox(
      height: height,
      child: _box(
        Column(
          children: [
            Expanded(
              child: LiveFleetMap(
                vehicles: cars,
                selectedId: selected?.id,
                onSelect: (id) => _select(id, fromMap: true),
                recenter: _recenter,
              ),
            ),
            if (selected != null)
              Container(
                color: AdminColors.wash,
                padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            [selected.code, selected.type, ?selected.city].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                          ),
                          Text(
                            '${selected.onboard ?? '—'} à bord · ${selected.waiting} à récupérer',
                            style: TextStyle(fontSize: 12, color: AdminColors.soft),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Voir toute la flotte',
                      onPressed: () => setState(() {
                        _selected = null;
                        _recenter++;
                      }),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _empty(bool idle) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 26),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.directions_car_outlined, color: AdminColors.mute, size: 32),
        const SizedBox(height: 10),
        Text(
          idle ? 'Aucune course en cours' : 'Aucun véhicule pour ces filtres',
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        if (idle)
          Text(
            'Les véhicules apparaîtront dès la première prise en charge.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AdminColors.mute, fontSize: 13),
          )
        else
          TextButton(
            onPressed: () => _filter(mode: 'all', city: ''),
            child: const Text('Effacer les filtres'),
          ),
      ],
    ),
  );

  Widget _tableHeading(int n) => Container(
    padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: AdminColors.line)),
    ),
    child: Row(
      children: [
        Expanded(
          child: Text('Véhicules ($n)', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        ),
        const SizedBox(width: 8),
        Text(
          'À bord',
          style: TextStyle(color: AdminColors.mute, fontSize: 12, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );
}

class _VehicleRow extends StatelessWidget {
  const _VehicleRow({required this.car, required this.chosen, required this.onTap});
  final FleetVehicle car;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fix = car.position;
    final seats = car.onboard;
    final capacity = car.capacity;
    final located = fix != null;
    final color = located ? AdminColors.green : AdminColors.amber;
    final time = located ? 'Reçue à ${_localHour(fix.at)}' : 'Sans position récente';
    return Material(
      color: chosen ? AdminColors.chip : AdminColors.paper,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: AdminColors.line)),
          ),
          padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Icon(fleetSign(car.mode), size: 16, color: AdminColors.ink),
                          const SizedBox(width: 5),
                          Flexible(child: Text(
                            [car.code, car.type].join('  ·  '),
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                          )),
                        ]),
                        if (car.city != null)
                          Text(
                            car.city!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: AdminColors.soft),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    flex: 1,
                    child: Text(
                      capacity == null ? '${seats ?? '—'}' : '${seats ?? '—'} / $capacity',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AdminColors.ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
              if (capacity != null && seats != null) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (seats / capacity).clamp(0, 1).toDouble(),
                    minHeight: 4,
                    color: AdminColors.green,
                    backgroundColor: chosen ? AdminColors.line : AdminColors.chip,
                  ),
                ),
              ],
              const SizedBox(height: 9),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        located ? Icons.location_on_outlined : Icons.location_off_outlined,
                        color: color,
                        size: 15,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          time,
                          style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  if (car.waiting > 0)
                    Text(
                      '+${car.waiting} à récupérer',
                      style: TextStyle(fontWeight: FontWeight.w700, color: AdminColors.amber, fontSize: 12),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';

import '../../identity/application/login_flow.dart';
import '../../identity/data/login_gateways.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/ride_models.dart';

typedef NearbyCarsRequest = ({
  NearbyCarsGateway gateway,
  LoginSession session,
  String client,
  String reference,
  bool searching,
  DateTime expiresAt,
});

/// A separate optional read. Failure or an older server must never delay the order or the search.
NearbyCarsRequest? nearbyCarsRequest(LoginFlow login, {RideQuoteView? quote, RideSearchView? search}) {
  final gateway = login.gateway, session = login.session, client = login.clientInstance;
  if (gateway is! NearbyCarsGateway || session == null || client == null) return null;
  if (search != null && (search.ride != null || search.state != 'searching')) return null;
  if (search == null && quote == null) return null;
  return (
    gateway: gateway as NearbyCarsGateway, session: session, client: client,
    reference: search?.searchId ?? quote!.quoteId, searching: search != null,
    expiresAt: search?.expiresAt ?? quote!.expiresAt,
  );
}

/// Only occupied, approximate cells. No history, link between positions or effect on the map camera.
class NearbyCarsLayer extends StatefulWidget {
  const NearbyCarsLayer({super.key, required this.request, required this.child});
  final NearbyCarsRequest? request;
  final Widget child;

  static List<RidePoint> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_NearbyCars>()?.points ?? const [];

  @override
  State<NearbyCarsLayer> createState() => _NearbyCarsLayerState();
}

class _NearbyCarsLayerState extends State<NearbyCarsLayer> with WidgetsBindingObserver {
  Timer? _timer, _expiry;
  int _generation = 0;
  bool _visible = false;
  List<RidePoint> _points = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = Visibility.of(context) && TickerMode.valuesOf(context).enabled;
    if (visible == _visible) return;
    _visible = visible;
    _restart();
  }

  @override
  void didUpdateWidget(NearbyCarsLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.request != oldWidget.request) _restart();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (mounted) setState(_restart);
  }

  void _clear() {
    _timer?.cancel();
    _expiry?.cancel();
    _generation++;
    _points = const [];
  }

  void _restart() {
    _clear();
    final request = widget.request;
    final state = WidgetsBinding.instance.lifecycleState;
    if (request == null || !_visible || (state != null && state != AppLifecycleState.resumed)) return;
    final left = request.expiresAt.difference(DateTime.now());
    if (left <= Duration.zero) return;
    _expiry = Timer(left, () { if (mounted) setState(_clear); });
    unawaited(_read(request, _generation));
  }

  Future<void> _read(NearbyCarsRequest request, int generation) async {
    List<RidePoint> points;
    try {
      points = await request.gateway.nearbyCars(request.session, request.client, request.reference,
          searching: request.searching);
    } on Exception {
      points = const [];
    }
    if (!mounted || generation != _generation) return;
    if (!listEquals(points, _points)) setState(() => _points = points);
    _timer = Timer(const Duration(seconds: 20), () => _read(request, generation));
  }

  @override
  void dispose() {
    _clear();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _NearbyCars(points: _points, child: widget.child);
}

class _NearbyCars extends InheritedWidget {
  const _NearbyCars({required this.points, required super.child});
  final List<RidePoint> points;

  @override
  bool updateShouldNotify(_NearbyCars oldWidget) => !listEquals(points, oldWidget.points);
}

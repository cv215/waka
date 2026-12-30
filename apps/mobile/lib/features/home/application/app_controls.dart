import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../../core/app_variant.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/preference_store.dart';

/// What the founder may put on hold from the administration (21 December 2026: « une main mise total sur l'app »).
enum AppService {
  rides('rides'),
  vip('vip'),
  voyages('voyages'),
  signUps('sign_ups'),
  topUps('top_ups'),
  withdrawals('withdrawals');

  const AppService(this.wire);
  final String wire;
}

/// His message to everybody, to the passengers or to the drivers, in both languages.
class AppNotice {
  const AppNotice({required this.id, required this.fr, required this.en, required this.important});
  final String id, fr, en;
  final bool important;
  String get text => appLanguage.value == AppLanguage.en ? en : fr;
}

/// The subscription of the private drivers: off until he turns it on, at the price and with the trial he chose. While it is
/// [active], [startsAt] is its first day and [trialUntil] the end of the trial he gives to everyone.
class SubscriptionTerms {
  const SubscriptionTerms({required this.active, this.startsAt, this.trialUntil, required this.priceXaf, required this.trialDays});
  final bool active;
  final DateTime? startsAt, trialUntil;
  final int priceXaf, trialDays;

  static SubscriptionTerms? parse(Object? value) {
    if (value is! Map) return null;
    final active = value['active'], price = value['priceXaf'], days = value['trialDays'];
    DateTime? day(Object? text) => text is String ? DateTime.tryParse(text)?.toUtc() : null;
    final starts = day(value['startsAt']), until = day(value['trialUntil']);
    if (active is! bool || price is! int || days is! int || (active && (starts == null || until == null))) return null;
    return SubscriptionTerms(active: active, startsAt: starts, trialUntil: until, priceXaf: price, trialDays: days);
  }
}

class ControlsView {
  const ControlsView({this.minimumBuild = 0, this.latestBuild = 0, this.paused = const {}, this.notices = const [], this.subscription});
  final int minimumBuild, latestBuild;
  final Set<AppService> paused;
  /// His messages for this app, the newest first.
  final List<AppNotice> notices;
  /// Null until the server has answered: no price is shown then.
  final SubscriptionTerms? subscription;

  /// The server's answer for this app; null when it cannot be read. A service this app does not know changes nothing.
  static ControlsView? parse(Object? body) {
    if (body is! Map) return null;
    final android = body['android'], paused = body['paused'], notices = body['announcements'];
    final terms = SubscriptionTerms.parse(body['subscription']);
    final mine = android is Map ? android[appVariant == AppVariant.driver ? 'driver' : 'client'] : null;
    if (mine is! Map || paused is! List || notices is! List || terms == null) return null;
    final minimum = mine['minimum'], latest = mine['latest'];
    if (minimum is! int || latest is! int) return null;
    final read = <AppNotice>[];
    for (final notice in notices) {
      if (notice is! Map) return null;
      final id = notice['id'], fr = notice['fr'], en = notice['en'], audience = notice['audience'];
      if (id is! String || fr is! String || en is! String || audience is! String) return null;
      final forMe = audience == 'everyone' || (audience == 'passengers' && appVariant.rides) || (audience == 'drivers' && appVariant.drives);
      if (forMe) read.add(AppNotice(id: id, fr: fr, en: en, important: notice['tone'] == 'important'));
    }
    return ControlsView(
      minimumBuild: minimum,
      latestBuild: latest,
      paused: {for (final s in AppService.values) if (paused.contains(s.wire)) s},
      notices: List.unmodifiable(read),
      subscription: terms,
    );
  }
}

/// The server's answer to GET /api/v1/public/app: no key, no account.
abstract interface class ControlsGateway {
  Future<Object?> publicControls();
}

class _NoServer implements ControlsGateway {
  const _NoServer();
  @override
  Future<Object?> publicControls() => Future.error(StateError('no server'));
}

/// Asked when the app opens and each time the person comes back, once a minute at most. Without an answer, what was known
/// stays; at first nothing is on hold and no version is refused. The server applies each rule itself: this only says it.
class AppControls extends ChangeNotifier with WidgetsBindingObserver {
  AppControls(this._gateway, {DateTime Function()? now, Future<String?> Function(String)? read, Future<void> Function(String, String)? write})
      : _now = now ?? DateTime.now, _read = read ?? readPreference, _write = write ?? writePreference;
  final ControlsGateway _gateway;
  final DateTime Function() _now;
  final Future<String?> Function(String) _read;
  final Future<void> Function(String, String) _write;
  ControlsView _view = const ControlsView();
  DateTime? _askedAt;
  Future<void>? _asking;
  bool _started = false;
  /// The messages this person closed, kept on the phone: a message shown for a week is closed once, not at each opening.
  final _closed = <String>[];
  static const _closedKey = 'ouimoon_messages_fermes', _closedKept = 20;

  ControlsView get view => _view;

  /// The message to show, one at a time: the newest this person has not closed.
  AppNotice? get notice => _view.notices.where((n) => !_closed.contains(n.id)).firstOrNull;

  void close(AppNotice notice) {
    if (_closed.contains(notice.id)) return;
    _closed.add(notice.id);
    if (_closed.length > _closedKept) _closed.removeAt(0);
    notifyListeners();
    unawaited(_write(_closedKey, _closed.join(',')));
  }

  /// What was closed is known before the first message shows.
  late final Future<void> _remembered = _read(_closedKey).then((kept) {
    _closed.insertAll(0, (kept ?? '').split(',').where((id) => id.isNotEmpty && !_closed.contains(id)));
  }, onError: (Object _) { });

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    unawaited(refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh());
  }

  /// Never throws.
  Future<void> refresh({bool force = false}) {
    final asking = _asking;
    if (asking != null) return asking;
    final at = _askedAt, now = _now();
    if (!force && at != null && now.difference(at) < const Duration(minutes: 1)) return Future.value();
    _askedAt = now;
    return _asking = _ask().whenComplete(() => _asking = null);
  }

  Future<void> _ask() async {
    try {
      final read = ControlsView.parse(await _gateway.publicControls().timeout(const Duration(seconds: 5)));
      if (read == null) return;
      if (read.notices.isNotEmpty) await _remembered;
      _view = read;
      notifyListeners();
    } on Object {
      // No answer: what was known stays.
    }
  }
}

/// The app's one; main() gives it the server. Before that (a screen built alone) nothing is asked.
AppControls appControls = AppControls(const _NoServer());

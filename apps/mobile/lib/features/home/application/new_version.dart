import 'package:flutter/widgets.dart';

import '../../../core/app_build.dart';
import '../../../core/platform/site_version.dart';
import 'app_controls.dart';

/// Founder, 17 December 2026 (« Oui, ajoute-la »): a tab kept open for days never learnt that Ouimoon had changed, and showed
/// messages of a former version. Each time the person comes back, the site is asked whether it holds another version
/// than the one this page opened with; [NewVersionBar] then offers it. Nothing is ever reloaded without a touch.
class NewVersion extends ChangeNotifier with WidgetsBindingObserver {
  NewVersion({this.read = siteMark, this.reload = reloadSite, this.now = DateTime.now});
  final Future<String?> Function() read;
  final VoidCallback reload;
  final DateTime Function() now;

  /// Coming back ten times in a row asks once.
  static const spacing = Duration(minutes: 5);

  String? _opened;
  DateTime? _askedAt;
  bool _other = false, _started = false;
  final _busy = <Object>{};

  /// Another version is there, and nothing is going on that a page opened again would disturb.
  bool get offered => _other && _busy.isEmpty;

  /// Nothing is under way that a new page would disturb (a ride, a search, a driver online).
  bool get quiet => _busy.isEmpty;

  /// Once, when the app opens: the version it opened with, asked to the site or [opened] when the app knows it.
  Future<void> start({String? opened}) async {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _opened = opened ?? await read();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) check();
  }

  Future<void> check() async {
    final at = now();
    if (_askedAt != null && at.difference(_askedAt!) < spacing) return;
    _askedAt = at;
    final held = await read();
    if (held == null) { _askedAt = null; return; }
    // The first question had no answer (no network at the opening): this one counts as the opening.
    final opened = _opened ??= held;
    final other = held != opened;
    if (other == _other) return;
    _other = other;
    notifyListeners();
  }

  /// [who] (a ride, a search, a driver online) starts or ends: the bar stays away meanwhile. May be called while a screen is
  /// being built or removed: the bar follows after the frame.
  void busy(Object who, bool on) {
    if (!(on ? _busy.add(who) : _busy.remove(who))) return;
    WidgetsBinding.instance..addPostFrameCallback((_) => notifyListeners())..ensureVisualUpdate();
  }

  /// Opens the new version. Without an answer from the site the page stays: the browser would replace it by its own
  /// « no connection » page. False then.
  Future<bool> open() async {
    if (await read() == null) return false;
    reload();
    return true;
  }
}

/// The Android app: the newest build the administration announces against its own, and the Play Store to get it.
NewVersion androidVersion({required VoidCallback open, DateTime Function() now = DateTime.now}) => NewVersion(now: now, reload: open, read: () async {
  await appControls.refresh();
  final latest = appControls.view.latestBuild;
  return '${latest > appBuild ? latest : appBuild}';
});

/// The one of this page (tests make their own).
NewVersion newVersion = NewVersion();

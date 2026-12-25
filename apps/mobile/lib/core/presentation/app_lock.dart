import 'dart:async';

import 'package:flutter/material.dart';

import '../platform/device_lock.dart';
import 'language_choice.dart';
import 'preference_store.dart';
import 'waka_logo.dart';

const _preference = 'ouimoon_verrou';

/// The lock at the opening (founder, 25 December 2026: « Retraits et ouverture »): kept on this phone only, off until the
/// person switches it on in Compte.
class AppLock extends ValueNotifier<bool> {
  AppLock() : super(false);

  Future<void> load() async => value = await readPreference(_preference) == 'oui';

  /// On or off, once the phone has recognised its owner: whoever borrows an open phone cannot take the lock off.
  Future<DeviceLockAnswer> change(bool on) async {
    final answer = await deviceLock.confirm(tr('Verrou de l’application'),
        on ? tr('Confirme que c’est toi pour allumer le verrou.') : tr('Confirme que c’est toi pour éteindre le verrou.'));
    if (answer == DeviceLockAnswer.confirmed || (answer == DeviceLockAnswer.none && !on)) await _set(on);
    return answer;
  }

  /// Signed out: the next person on this phone chooses for themselves.
  Future<void> forget() async {
    if (value) await _set(false);
  }

  Future<void> _set(bool on) async {
    value = on;
    await writePreference(_preference, on ? 'oui' : 'non');
  }
}

AppLock appLock = AppLock();

/// The switch of Compte. Not shown on the website, nor on a phone without a face, a fingerprint or a code to ask for.
class AppLockSwitch extends StatefulWidget {
  const AppLockSwitch({super.key});

  @override
  State<AppLockSwitch> createState() => _AppLockSwitchState();
}

class _AppLockSwitchState extends State<AppLockSwitch> {
  bool _ready = false, _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(deviceLock.ready().then((ready) {
      if (mounted) setState(() => _ready = ready);
    }));
  }

  Future<void> _change(bool on) async {
    setState(() => _busy = true);
    final answer = await appLock.change(on);
    if (!mounted) return;
    setState(() => _busy = false);
    if (answer == DeviceLockAnswer.confirmed) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(answer == DeviceLockAnswer.none
        ? tr('Ton téléphone n’a ni empreinte, ni visage, ni code. Ajoutes-en un dans ses réglages.')
        : tr('Non confirmé : le verrou n’a pas changé.'))));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: appLock,
    builder: (context, on, _) => !_ready && !on ? const SizedBox.shrink() : SwitchListTile(
      contentPadding: EdgeInsets.zero,
      secondary: const Icon(Icons.lock_outline),
      title: Text(tr('Verrou de l’application')),
      subtitle: Text(tr('Ton visage, ton empreinte ou le code du téléphone à l’ouverture')),
      value: on,
      onChanged: _busy ? null : _change,
    ),
  );
}

/// Covers the app until the phone confirms: at the opening, then after five minutes elsewhere. Never while a ride, a search
/// or a driver online would be disturbed ([quiet]): a ride proposed leaves thirty seconds to answer.
class AppLockGate extends StatefulWidget {
  const AppLockGate({super.key, required this.child, required this.quiet, this.clock});
  final Widget child;
  final bool Function() quiet;
  /// The checks give their own time.
  final DateTime Function()? clock;

  static const away = Duration(minutes: 5);

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  late bool _locked = appLock.value;
  bool _asking = false;
  DateTime? _left;

  DateTime get _now => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_locked) WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_ask()));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _left ??= _now;
    if (state != AppLifecycleState.resumed) return;
    final left = _left;
    _left = null;
    // Android's own question also passes in front of the app.
    if (left == null || _asking || _locked || !appLock.value || !widget.quiet()) return;
    final gone = _now.difference(left);
    if (!gone.isNegative && gone < AppLockGate.away) return;
    setState(() => _locked = true);
    unawaited(_ask());
  }

  Future<void> _ask() async {
    if (_asking || !_locked) return;
    _asking = true;
    final answer = await deviceLock.confirm(tr('Ouvrir Ouimoon'), tr('Confirme que c’est toi.'));
    _asking = false;
    // A phone whose lock was taken off since: only its owner could do that, and nobody is kept outside.
    if (mounted && answer != DeviceLockAnswer.refused) setState(() => _locked = false);
  }

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
    // Kept as it is behind, but out of reach of a finger, the keyboard and a screen reader.
    ExcludeSemantics(excluding: _locked, child: ExcludeFocus(excluding: _locked, child: widget.child)),
    if (_locked) _page(context),
  ]);

  Widget _page(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(body: SafeArea(child: LayoutBuilder(builder: (context, box) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
      child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 480, minHeight: (box.maxHeight - 56).clamp(0, double.infinity)),
        child: IntrinsicHeight(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Align(alignment: Alignment.centerLeft, child: WakaInfinityMark()),
          const SizedBox(height: 40),
          Semantics(header: true, child: Text(tr('Ouimoon est verrouillé'),
              style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700))),
          const SizedBox(height: 8),
          Text(tr('Utilise ton visage, ton empreinte ou le code de ton téléphone.'), style: theme.textTheme.bodyLarge),
          const Spacer(),
          const SizedBox(height: 32),
          FilledButton(onPressed: () => unawaited(_ask()), child: Text(tr('Déverrouiller'))),
        ])),
      )),
    ))));
  }
}

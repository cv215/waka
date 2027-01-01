import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/material.dart';

import '../../../core/app_variant.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/ouimoon_glass.dart';
import '../../../core/presentation/preference_store.dart';
import '../../home/application/app_controls.dart';
import '../../home/application/new_version.dart';
import '../../home/presentation/control_bar.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/referral_models.dart';
import '../../identity/presentation/invitation_code.dart' show openSession;
import '../../returns/application/object_returns.dart';
import '../../returns/presentation/return_bar.dart';
import '../../rides/application/after_rides.dart';
import '../../rides/presentation/arrival_question.dart' show arrivalAnswers, arrivalQuestionGone, arrivalQuestionOpen;
import 'referral_advantage.dart';

/// Each account of a shared phone is invited once.
String yourTurnKey(String account) => 'ouimoon.yourTurn.$account';

/// What the invitation of an account holds while the app is open: the home takes its tabs away during a search, and this card
/// with them, which comes back as it was.
class _Turn {
  ReferralAdvantage? advantage;
  /// Read before the button shows: a browser opens WhatsApp only from the touch itself.
  String? code;
  DateTime? askedAt;
  bool reading = false, shown = false, over = false;
  void forget() { advantage = null; code = null; }
}

class _Turns extends ChangeNotifier {
  static final _all = Expando<_Turns>();
  static _Turns of(LoginFlow login) => _all[login] ??= _Turns();
  final _byAccount = <String, _Turn>{};
  _Turn at(String account) => _byAccount.putIfAbsent(account, _Turn.new);
  void changed() => notifyListeners();
}

/// « À ton tour » (founder, 1 January 2027, by form: « Après sa 1re course », once, then gone): a first ride is over, the
/// offer of the referred runs and nobody gave this person's code yet. Above the tabs of « Où vas-tu ? » only: never over a
/// ride nor its end, and after every other message (a driver about something left in the car, the team, a new version).
/// No room at all the rest of the time.
class YourTurnBar extends StatefulWidget {
  const YourTurnBar({super.key, required this.login, this.here = true, this.room = double.infinity, this.padding = EdgeInsets.zero, this.openLink = openWhatsApp, this.clock = DateTime.now});
  final LoginFlow login;
  /// « Où vas-tu ? » is on the screen with nothing under way nor just ended: an invitation has no place anywhere else.
  final bool here;
  /// The height free between « Où vas-tu ? » and the tabs: the card never covers that field. Without enough of it (a phone
  /// lying down), it waits.
  final double room;
  final EdgeInsets padding;
  /// Opens WhatsApp; tests replace it.
  final Future<bool> Function(Uri link) openLink;
  final DateTime Function() clock;
  @override
  State<YourTurnBar> createState() => _YourTurnBarState();
}

class _YourTurnBarState extends State<YourTurnBar> with WidgetsBindingObserver {
  static const _every = Duration(minutes: 10);
  static const _least = 240.0, _most = 380.0;
  late final _after = AfterRides.of(widget.login);
  late final _returns = ObjectReturns.of(widget.login);
  late final _turns = _Turns.of(widget.login);
  late final _controls = appControls;
  final _scroll = ScrollController();
  bool _unopened = false;

  _Turn? get _turn {
    final account = widget.login.session?.accountId;
    return account == null ? null : _turns.at(account);
  }
  /// Too old to be shown for the first time: the team may have stopped the offer since.
  bool _old(_Turn turn) => turn.askedAt == null || widget.clock().difference(turn.askedAt!).abs() >= _every;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    arrivalAnswers.addListener(_rideOver);
    arrivalQuestionGone.addListener(_changed);
    newVersion.addListener(_changed);
    _after.addListener(_changed);
    _returns.addListener(_changed);
    _controls.addListener(_changed);
    _turns.addListener(_changed);
    unawaited(_read());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    arrivalAnswers.removeListener(_rideOver);
    arrivalQuestionGone.removeListener(_changed);
    newVersion.removeListener(_changed);
    _after.removeListener(_changed);
    _returns.removeListener(_changed);
    _controls.removeListener(_changed);
    _turns.removeListener(_changed);
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_read());
  }

  void _changed() { if (mounted) setState(() {}); }

  /// The person just said they arrived: their first ride may be this one.
  void _rideOver() { _turn?.askedAt = null; unawaited(_read()); }

  Future<void> _read() async {
    final gateway = widget.login.gateway, account = widget.login.session?.accountId, turn = _turn;
    if (!appVariant.rides || gateway is! ReferralAdvantageGateway || gateway is! ReferralGateway || account == null || turn == null) return;
    if (turn.reading || turn.over || !_old(turn)) return;
    turn..reading = true..askedAt = widget.clock();
    try {
      // Seen at another opening, or in another page of the browser.
      if (!turn.shown && await readPreference(yourTurnKey(account)) != null) { turn..over = true..forget(); return; }
      final advantage = await readAdvantage(widget.login);
      if (advantage == null || !advantage.invite) { turn.forget(); return; }
      final (session, client) = openSession(widget.login);
      final code = turn.code ?? (await (gateway as ReferralGateway).referral(session, client)).code;
      if (widget.login.session?.accountId != account) return;
      turn..advantage = advantage..code = code;
    } on Exception {
      // No answer: another time.
    } finally {
      turn.reading = false;
      _turns.changed();
    }
  }

  bool get _free => widget.here && widget.room >= _least && newVersion.quiet && !newVersion.offered && !ControlBar.speaking && !arrivalQuestionOpen && _after.waiting == null
      && returnToSay(_returns.all.where(returnHere)) == null;

  /// Really seen, not under another page: not again at the next opening, whatever the person does with it.
  void _keepShown() {
    final account = widget.login.session?.accountId, turn = _turn;
    if (!mounted || !_free || account == null || turn == null || turn.code == null || turn.shown) return;
    turn.shown = true;
    unawaited(writePreference(yourTurnKey(account), '1').catchError((Object _) {}));
  }

  void _close() {
    _turn?..over = true..forget();
    _turns.changed();
  }

  Future<void> _share() async {
    final turn = _turn;
    if (turn?.code == null) return;
    final opened = await widget.openLink(sponsorMessage(turn!.code!, turn.advantage)).catchError((Object _) => false);
    if (!mounted) return;
    opened ? _close() : setState(() => _unopened = true);
  }

  @override
  Widget build(BuildContext context) {
    final turn = _turn, advantage = turn?.advantage;
    if (!_free || turn == null || advantage == null) return const SizedBox.shrink();
    if (!turn.shown && (turn.reading || _old(turn))) {
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) unawaited(_read()); });
      return const SizedBox.shrink();
    }
    if (!turn.shown && (ModalRoute.of(context)?.isCurrent ?? true)) WidgetsBinding.instance.addPostFrameCallback((_) => _keepShown());
    final scheme = Theme.of(context).colorScheme, amount = francs(advantage.discountXaf!);
    // Only the sentence scrolls when room is short, with a bar that says so: the limit, the button and « Fermer » always stay
    // whole on the screen. A WhatsApp that does not open is said in its place, next to the button that failed.
    final words = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Flexible(child: Scrollbar(controller: _scroll, thumbVisibility: true, child: SingleChildScrollView(controller: _scroll, primary: false,
        padding: const EdgeInsets.only(right: 8),
        child: _unopened ? Semantics(liveRegion: true, child: Text(tr('WhatsApp n’a pas pu s’ouvrir. Ton lien est dans Compte, Parrainage.'),
            style: TextStyle(fontSize: 14, height: 1.35, color: scheme.error)))
        : Text(advantage.rides == 1
            ? tr('Partage ton lien et gagne un bonus sur chaque course en ville de tes proches, pendant 12 mois. Eux paient {amount} de moins sur leur première course en ville.', {'amount': amount})
            : tr('Partage ton lien et gagne un bonus sur chaque course en ville de tes proches, pendant 12 mois. Eux paient {amount} de moins sur leurs {rides} premières courses en ville.',
                {'amount': amount, 'rides': advantage.rides}),
            style: TextStyle(fontSize: 14, height: 1.35, color: scheme.onSurface))))),
      const SizedBox(height: 4),
      Text(theirAdvantageUntil(advantage), key: const Key('a-ton-tour-limite'), style: TextStyle(fontSize: 13, height: 1.35, color: scheme.onSurfaceVariant)),
    ]);
    return Padding(padding: widget.padding, child: Center(heightFactor: 1, child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 608, maxHeight: min(widget.room, _most)),
      child: OuimoonGlass(radius: 22, child: ColoredBox(color: scheme.surfaceContainerHigh, child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.4,
        child: Material(type: MaterialType.transparency, child: Padding(
          key: const Key('a-ton-tour'),
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 14),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(Icons.card_giftcard_outlined, size: 22, color: scheme.onSurface),
              const SizedBox(width: 12),
              Expanded(child: Semantics(header: true, liveRegion: true, child: Text(tr('À ton tour'),
                  style: TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w700, color: scheme.onSurface)))),
              IconButton(tooltip: tr('Fermer'), onPressed: _close, icon: const Icon(Icons.close, size: 20)),
            ]),
            Flexible(child: Padding(padding: const EdgeInsets.only(right: 12), child: words)),
            const SizedBox(height: 12),
            Padding(padding: const EdgeInsets.only(right: 12), child: FilledButton.icon(onPressed: _share,
                icon: const Icon(Icons.share, size: 20), label: Text(tr('Partager sur WhatsApp')))),
          ]),
        )),
      ))),
    )));
  }
}

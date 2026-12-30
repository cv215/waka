import 'dart:async';

import 'package:flutter/material.dart';
import '../../../core/app_variant.dart';
import '../../../core/platform/device_lock.dart';
import '../../../core/presentation/dialog_notice.dart';
import '../../../core/presentation/waka_theme.dart';

import '../../../core/presentation/waka_page.dart';
import '../../home/presentation/new_version_bar.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/payment_models.dart';
import '../../identity/data/voyage_arrival_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/presentation/sign_in_methods_page.dart';
import '../../rides/presentation/arrival_question.dart';
import 'held_money.dart';
import 'pay_dialog.dart';
import '../../../core/presentation/language_choice.dart';

Map<String, String> get _kindLabels => {
  'deposit': tr('Recharge'),
  'service_payment': tr('Paiement'),
  'withdrawal': tr('Retrait'),
  'withdrawal_reversed': tr('Retrait annulé, rendu'),
  'referral_bonus': tr('Bonus de parrainage'),
  'referral_bonus_reversal': tr('Bonus de parrainage repris'),
  'other': tr('Mouvement'),
};

/// What happened and where the money is. A trip settled says « gain » in the earnings (the driver's share) and
/// « remboursement » in the credit (the client's money back): the server sends both under the same kind.
String _lineTitle(WalletLine line) => switch ((line.kind, line.pocket)) {
  ('settlement', 'earnings') => tr('Gain d’un trajet'),
  ('settlement', _) => '${tr('Remboursement')} · ${tr('crédit')}',
  // A ride refunded after the fact: the driver's share goes back, the client's money returns.
  ('other', 'earnings') when line.amountXaf < 0 => tr('Gain repris'),
  ('other', 'credit') when line.amountXaf > 0 => '${tr('Argent rendu')} · ${tr('crédit')}',
  _ => '${_kindLabels[line.kind]} · ${line.pocket == 'earnings' ? tr('gains') : tr('crédit')}',
};

/// Lines the server dates by the day only.
const _dayOnlyKinds = {'referral_bonus', 'referral_bonus_reversal'};

/// The day of [at] in Douala (UTC+1, no daylight saving), whatever the phone's own zone: the server dates a day-only line
/// at Douala midnight, which a phone set to UTC or further west would otherwise show as the day before.
String _doualaDay(DateTime at) => _day(at.toUtc().add(const Duration(hours: 1)));
String _day(DateTime at) => '${at.day} ${monthName(at.month, short: true)}${at.year == momentClock().year ? '' : ' ${at.year}'}';
/// The day and the time on this phone.
String _moment(DateTime at) => momentText(at);

/// A pocket below zero (a driver's earnings after a refund taken back from them), with the way back to zero.
String walletDebtText(WalletView wallet) => [
  if (wallet.earningsXaf < 0) tr('Tes gains sont négatifs : tes prochaines courses les remettent à zéro.'),
  if (wallet.creditXaf < 0) tr('Ton crédit est négatif : une recharge le remet à zéro.'),
].join(' ');

/// « Mon argent » (R14): the WAKA credit and the earnings, recent movements, top-up and withdrawal.
class WalletPage extends StatefulWidget {
  const WalletPage({super.key, required this.login, this.pollEvery = const Duration(seconds: 4)});
  final LoginFlow login;
  final Duration? pollEvery;
  @override
  State<WalletPage> createState() => _WalletPageState();
}

class _WalletPageState extends State<WalletPage> {
  PaymentGateway get _gateway => widget.login.gateway as PaymentGateway;
  WalletView? _wallet;
  WithdrawalView? _withdrawal;
  String? _message;
  /// The same withdrawal after a lost answer keeps its key: the money is never sent twice.
  final Map<String, String> _keys = {};
  bool _busy = false;
  /// The payment provider has not activated the withdrawals yet: « en maintenance », said before anybody tries one.
  bool _soon = false;
  /// The smallest withdrawal, set by the founder: read beside the wallet, and again when the server refuses a sum under it.
  int _minimum = withdrawMin;
  /// What a withdrawal costs, which follows the payment provider: read with [_minimum].
  WithdrawalFees _fees = withdrawalPrice;
  /// The shares of his rides that wait for the client's answer (founder, 16 December 2026): not in his earnings yet.
  List<ArrivalQuestionView> _waiting = const [];
  /// His rides paid by their clients and under way (founder, 29 December 2026: the driver sees the same money as the client).
  List<CityRideView> _riding = const [];
  List<({String title, String detail, int xaf})> get _shares => waitingShares(_riding, _waiting, _voyages?.totalXaf ?? 0);
  /// While some money waits, the page follows it by itself: it leaves this space as soon as the arrival is confirmed.
  Timer? _follow;
  static const _followEvery = Duration(seconds: 15);
  /// What he paid as a client and nobody has received yet: shown apart, never in his credit. Null: not read.
  HeldMoneyView? _held = noHeldMoney;
  /// The last withdrawal was refused for want of a withdrawal number: the way to add it is shown.
  bool _needsNumber = false;
  /// [_message] says that something was refused: in the error colour, never mistaken for a detail.
  bool _refused = false;

  @override
  void initState() {
    super.initState();
    _run(_load, reads: true);
    _follow = Timer.periodic(_followEvery, (_) {
      final held = _held;
      if (!mounted || _busy || _wallet == null || held != null && held.totalXaf <= 0 && _shares.isEmpty) return;
      if (ModalRoute.of(context)?.isCurrent ?? true) unawaited(_load(quiet: true).catchError((Object _) {}));
    });
  }

  @override
  void dispose() {
    _follow?.cancel();
    super.dispose();
  }

  (LoginSession, String) _context() {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.invalid);
    return (session, client);
  }

  /// [reads]: nothing is sent, so a lost answer never speaks of a payment nor asks for one again.
  Future<void> _run(Future<void> Function() action, {bool reads = false}) async {
    if (_busy || !mounted) return;
    setState(() { _busy = true; _message = null; _needsNumber = false; _refused = false; });
    try {
      await action();
    } on PhotoProblem catch (problem) {
      if (mounted) {
        setState(() {
          final w = _withdrawal, unread = reads && problem.failure != PhotoFailure.denied;
          final still = unread && w?.state == 'pending';
          _message = [
            if (still) _withdrawalText(w!),
            unread ? tr('Ton compte n’a pas pu être lu : vérifie ta connexion, puis touche la flèche en haut à droite.') : paymentMessage(problem.failure, problem.retryAfter),
          ].join(' ');
          _refused = !still;
          _needsNumber = problem.failure == PhotoFailure.phoneNotAccount;
        });
      }
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Without an answer (or with a server that does not say it yet), the page keeps what it knew.
  Future<void> _readTerms() async {
    Future<void> read<T>(Future<T> Function(LoginSession, String) ask, void Function(T) keep) async {
      try {
        final (session, client) = _context();
        final value = await ask(session, client);
        if (mounted) setState(() => keep(value));
      } on PhotoProblem catch (_) {}
    }
    await Future.wait([
      read(_gateway.withdrawalMinimum, (xaf) => _minimum = xaf),
      read(_gateway.withdrawalFees, (fees) => _fees = fees),
    ]);
  }

  /// The last reading asked for: an older one that arrives late never puts an old balance back.
  int _reading = 0;

  /// [quiet]: the page reads again by itself. An answer lost then changes nothing on the screen.
  Future<void> _load({bool quiet = false}) async {
    final (session, client) = _context();
    final mine = ++_reading;
    unawaited(_readTerms());
    // Beside the wallet, which never waits for it: without this answer, the page keeps what it knew.
    unawaited(_gateway.withdrawalsSoon(session, client).then((soon) {
      if (mounted) setState(() => _soon = soon);
    }, onError: (Object _) {}));
    unawaited(readArrivals(widget.login).then((found) {
      if (mounted && found != null) setState(() => _waiting = [for (final a in found) if (a.viewerRole == 'driver' && a.driverXaf > 0) a]);
    }));
    if (appVariant.drives && widget.login.gateway is DriverRideGateway) {
      unawaited((widget.login.gateway as DriverRideGateway).driverRides(session, client).then((found) {
        if (mounted) setState(() => _riding = found);
      }, onError: (Object _) {}));
    }
    // The driver's share of the voyages under way (22 December 2026), beside the wallet too.
    if (widget.login.gateway case final VoyageArrivalGateway voyages) {
      unawaited(voyages.voyageMoney(session, client).then((money) {
        if (mounted) setState(() => _voyages = money);
      }, onError: (Object _) {}));
    }
    await readWithHeldMoney(widget.login, () => _gateway.wallet(session, client), shown: _held == null || _held!.totalXaf > 0, show: (wallet, held) {
      if (mounted && mine == _reading && !(quiet && (held == null || _busy))) setState(() { _wallet = wallet; _held = held; });
    });
  }

  /// After the answer about a withdrawal: a wallet that cannot be read again never hides it, nor asks for the withdrawal a
  /// second time (« la même demande sera renvoyée »), which would be another one.
  Future<void> _reload() async {
    try {
      await _load();
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.denied) rethrow;
      final message = _message;
      if (message != null) _message = '$message ${tr('Le solde affiché n’est pas encore à jour : touche la flèche en haut à droite.')}';
    }
  }

  Future<void> _answer(String rideId) async {
    await askArrival(context, widget.login, rideId: rideId, touched: true);
    await _run(_load, reads: true);
  }

  Future<void> _topup() async {
    final amount = await showDialog<int>(context: context, builder: (_) => const _AmountDialog());
    if (amount == null || !mounted) return;
    await showDialog<PaymentView>(context: context, barrierDismissible: false, builder: (_) => PayDialog(
        login: widget.login, purpose: 'topup', amountXaf: amount, title: tr('Recharger mon crédit'), pollEvery: widget.pollEvery));
    await _run(_load, reads: true);
  }

  VoyageMoney? _voyages;
  _WithdrawRequest? _refusedWithdrawal;

  Future<void> _withdraw() async {
    final wallet = _wallet;
    if (wallet == null) return;
    // Said at once, before anything is written; a try stays possible, since the first one that leaves ends the notice.
    if (_soon && !await _inMaintenance(canTry: true)) return;
    if (!mounted) return;
    final request = await showDialog<_WithdrawRequest>(context: context,
        builder: (_) => _WithdrawDialog(wallet: wallet, minimum: _minimum, fees: _fees, before: _refusedWithdrawal));
    if (request == null) return;
    // Kept until it leaves: after a refusal, nothing has to be written again.
    _refusedWithdrawal = request;
    // Founder, 25 December 2026 (« Retraits et ouverture »): the face, the fingerprint or the phone's code, each time money
    // leaves. A phone without any of them, or the website, keeps the withdrawal as it was.
    final owner = await deviceLock.confirm(tr('Retirer {total} F', {'total': request.total}), tr('Confirme que c’est toi.'));
    if (!mounted) return;
    if (owner == DeviceLockAnswer.refused) {
      setState(() { _message = tr('Retrait non confirmé. Rien n’est parti : ton argent est toujours là.'); _refused = true; });
      return;
    }
    var soon = false, answered = false;
    await _run(() async {
      final (session, client) = _context();
      final signature = '${request.pocket}:${request.total}:${request.method}:${request.phone}';
      try {
        final withdrawal = await _gateway.withdraw(session, client, _keys.putIfAbsent(signature, randomLoginId), request.pocket,
            request.total, request.method, request.phone, feeXaf: request.fee);
        _told(withdrawal);
        answered = true;
      } on PhotoProblem catch (problem) {
        // The minimum or the fees moved since the page was read: the window opens again with today's.
        if (problem.failure == PhotoFailure.withdrawalTooSmall || problem.failure == PhotoFailure.withdrawalFeeChanged) await _readTerms();
        if (problem.failure != PhotoFailure.withdrawalsSoon) rethrow;
        soon = true;
      }
      // Answered: the next withdrawal of the same sum is another one.
      _keys.remove(signature);
      if (answered) _refusedWithdrawal = null;
      if (soon && mounted) setState(() => _soon = true);
      await _reload();
    });
    if (soon) { await _inMaintenance(); return; }
    if (answered) await _notSent();
  }

  /// Founder, 17 December 2026 (« dire que c'est en maintenance pour le moment »): not a failure, nothing left the pocket and
  /// nothing is asked of the person. True when the person tries all the same.
  Future<bool> _inMaintenance({bool canTry = false}) async {
    if (!mounted) return false;
    return await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      icon: const Icon(Icons.build_outlined),
      title: Text(tr('Retraits en maintenance')),
      content: SingleChildScrollView(child: Text(tr(
          'Les retraits sont en maintenance pour le moment. Rien n’a été retiré. Ton argent est toujours sur ton compte Ouimoon.\n\nRéessaie plus tard.'))),
      actions: [
        if (canTry) TextButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr('Essayer quand même'))),
        FilledButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr('J’ai compris'))),
      ],
    )) ?? false;
  }

  Future<void> _checkWithdrawal() async {
    await _run(() async {
      final (session, client) = _context();
      _told(await _gateway.withdrawal(session, client, _withdrawal!.withdrawalId));
      await _reload();
    }, reads: true);
    await _notSent();
  }

  void _told(WithdrawalView withdrawal) {
    _withdrawal = withdrawal;
    _message = _withdrawalText(withdrawal);
    _refused = withdrawal.state == 'failed';
  }

  /// Founder, 15 December 2026 (« ca n'est pas passé »): a withdrawal that did not leave says so in a window to close,
  /// never in a line of the page only: the money is back, why it may be, and what to do.
  Future<void> _notSent() async {
    final w = _withdrawal;
    if (!mounted || w == null || w.state != 'failed') return;
    await showDialog<void>(context: context, builder: (context) => AlertDialog(
      icon: Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error),
      title: Text(tr('Retrait non envoyé')),
      content: SingleChildScrollView(child: Text(tr(
          'Le service de paiement n’a pas envoyé l’argent. Tes {total} F sont revenus dans Ouimoon, frais compris : tu n’as rien perdu.\n\nNotre équipe est prévenue. Vérifie que ton numéro est bien un compte {operator}, puis réessaie plus tard.',
          {'total': w.amountXaf + w.feeXaf, 'operator': operatorLabels[w.method]!}))),
      actions: [FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('J’ai compris')))],
    ));
  }

  String _withdrawalText(WithdrawalView w) => switch (w.state) {
    'pending' => tr('Retrait de {total} F en cours : tu reçois {amountXaf} F ({feeXaf} F de frais). Il arrive en général en quelques minutes.',
        {'total': w.amountXaf + w.feeXaf, 'amountXaf': w.amountXaf, 'feeXaf': w.feeXaf}),
    'succeeded' => tr('Retrait envoyé : {amountXaf} F sur ton numéro.', {'amountXaf': w.amountXaf}),
    _ => tr('Le retrait a échoué : {v1} F ont été rendus, frais compris.', {'v1': w.amountXaf + w.feeXaf}),
  };

  /// On the narrowest phones a word is made a little smaller, never cut in two.
  static const narrow = EdgeInsets.symmetric(horizontal: 12, vertical: 16);
  static Widget _oneLine(String text) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1, softWrap: false));

  @override
  Widget build(BuildContext context) {
    final wallet = _wallet;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget pocket(String label, int amount, String detail) => Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onPrimary.withValues(alpha: 0.75))),
      Text(francs(amount), style: theme.textTheme.headlineSmall?.copyWith(color: scheme.onPrimary, fontWeight: FontWeight.w700)),
      Text(detail, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onPrimary.withValues(alpha: 0.75))),
    ]));
    return WakaPage(
        busy: _busy,
      title: tr('Mon argent'),
      actions: [IconButton(tooltip: tr('Actualiser'), onPressed: _busy ? null : () => _run(_load, reads: true), icon: const Icon(Icons.refresh))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const NewVersionBar(padding: EdgeInsets.only(bottom: 12)),
        if (wallet == null && _message == null) const WakaLoading(),
        if (wallet != null) ...[
          // Step 6 of the redesign: one block with both pockets, two buttons, then the latest movements.
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              pocket(tr('Crédit Ouimoon'), wallet.creditXaf, tr('Pour payer tes courses. Frais au retrait.')),
              const SizedBox(width: 12),
              pocket(tr('Mes gains'), wallet.earningsXaf, tr('Conduite et parrainage. Frais au retrait.')),
            ]),
          ),
          if (_held case final held? when held.totalXaf > 0)
            Padding(padding: const EdgeInsets.only(top: 12), child: HeldMoneyCard(held: held, onAnswer: _answer)),
          if (_held == null)
            Padding(padding: const EdgeInsets.only(top: 12), child: Text(tr('Argent en sécurité : le montant n’a pas pu être lu. Touche la flèche en haut à droite.'))),
          if (_shares case final shares when shares.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 12), child: PendingSharesCard(shares: shares)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: FilledButton.icon(style: FilledButton.styleFrom(padding: narrow), onPressed: _busy ? null : _topup, icon: const Icon(Icons.add), label: _oneLine(tr('Recharger')))),
            const SizedBox(width: 10),
            Expanded(child: OutlinedButton.icon(style: OutlinedButton.styleFrom(padding: narrow),
                onPressed: _busy || (wallet.creditXaf <= 0 && wallet.earningsXaf <= 0) ? null : _withdraw,
                icon: const Icon(Icons.call_made), label: _oneLine(tr('Retirer')))),
          ]),
          if (_soon)
            Padding(padding: const EdgeInsets.only(top: 12), child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.build_outlined, size: 22, color: scheme.onSurface),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('Retraits en maintenance'), style: theme.textTheme.titleSmall?.copyWith(color: scheme.onSurface, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(tr('Les retraits sont en maintenance pour le moment. Ton argent reste sur ton compte Ouimoon, et tu peux toujours payer tes courses avec.'),
                      style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurface)),
                ])),
              ]),
            )),
          if (wallet.creditXaf < 0 || wallet.earningsXaf < 0)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(walletDebtText(wallet))),
          if (wallet.creditXaf <= 0 && wallet.earningsXaf <= 0 && !(wallet.creditXaf < 0 || wallet.earningsXaf < 0))
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr('Rien à retirer pour l’instant : ton crédit et tes gains sont à 0 F.'),
                style: theme.textTheme.bodySmall)),
          if (_withdrawal?.state == 'pending')
            TextButton(onPressed: _busy ? null : _checkWithdrawal, child: Text(tr('Vérifier le retrait'))),
        ],
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(_message!,
                style: _refused ? TextStyle(color: scheme.error, fontWeight: FontWeight.w600) : null))),
        if (_needsNumber && widget.login.gateway is GoogleSignInGateway && widget.login.gateway is PayoutNumberGateway)
          Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton(
            onPressed: _busy ? null : () => Navigator.of(context).push<void>(MaterialPageRoute<void>(
                builder: (_) => SignInMethodsPage(login: widget.login, payoutFirst: true))),
            child: Text(tr('Ajouter mon numéro de retrait')),
          )),
        if (wallet != null) ...[
          const SizedBox(height: 20),
          Text(tr('Récent'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          if (wallet.lines.isEmpty) Padding(padding: EdgeInsets.only(top: 8), child: Text(tr('Aucun mouvement pour l’instant.'))),
          for (final line in wallet.lines)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(_lineTitle(line)),
              // Bonus lines carry the day only (midnight in Douala): no « 00:00 » shown.
              subtitle: Text(_dayOnlyKinds.contains(line.kind) ? _doualaDay(line.at) : _moment(line.at)),
              trailing: Text('${line.amountXaf > 0 ? '+' : ''}${francs(line.amountXaf)}', style: theme.textTheme.titleSmall?.copyWith(
                  color: line.amountXaf > 0 ? successColor(scheme) : scheme.onSurface)),
            ),
        ],
      ]),
    );
  }
}

class _AmountDialog extends StatefulWidget {
  const _AmountDialog();
  @override
  State<_AmountDialog> createState() => _AmountDialogState();
}

class _AmountDialogState extends State<_AmountDialog> {
  final _amount = TextEditingController();
  String? _error;
  @override
  void dispose() { _amount.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Recharger mon crédit')),
    content: TextField(controller: _amount, keyboardType: TextInputType.number, decoration: InputDecoration(
        labelText: tr('Montant en F ({topupMin} à {topupMax})', {'topupMin': topupMin, 'topupMax': topupMax}), errorText: _error)),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Annuler'))),
      FilledButton(onPressed: () {
        final value = int.tryParse(_amount.text.trim());
        if (value == null || value < topupMin || value > topupMax) {
          setState(() => _error = tr('Entre {topupMin} et {topupMax} F.', {'topupMin': topupMin, 'topupMax': topupMax}));
        } else {
          Navigator.of(context).pop(value);
        }
      }, child: Text(tr('Continuer'))),
    ],
  );
}

/// « 3,7 » for 37 thousandths; « 7 » when nothing follows.
String feeRate(int perMille) => decimalText(perMille / 10, perMille % 10 == 0 ? 0 : 1);

class _WithdrawRequest {
  const _WithdrawRequest(this.pocket, this.total, this.fee, this.method, this.phone);
  final String pocket, method, phone;
  /// What leaves the pocket, and the fee inside it as it was shown.
  final int total, fee;
}

class _WithdrawDialog extends StatefulWidget {
  const _WithdrawDialog({required this.wallet, required this.minimum, required this.fees, this.before});
  final WalletView wallet;
  final int minimum;
  final WithdrawalFees fees;
  /// What was written before a refusal.
  final _WithdrawRequest? before;
  @override
  State<_WithdrawDialog> createState() => _WithdrawDialogState();
}

class _WithdrawDialogState extends State<_WithdrawDialog> {
  late final _amount = TextEditingController(text: widget.before?.total.toString()),
      _phone = TextEditingController(text: widget.before?.phone);
  late String _pocket = widget.before?.pocket ?? (widget.wallet.earningsXaf > 0 ? 'earnings' : 'credit');
  late String _method = widget.before?.method ?? 'cm.mtn';
  String? _error;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    // Once something is corrected, the reason no longer holds.
    _amount.addListener(() => setState(() => _error = null));
    _phone.addListener(() => setState(() => _error = null));
  }
  @override
  void dispose() { _amount.dispose(); _phone.dispose(); super.dispose(); }

  int get _minimum => widget.minimum;
  int _received(int total) => withdrawalReceived(_pocket, _method, total, widget.fees);
  int get _available => _pocket == 'earnings' ? widget.wallet.earningsXaf : widget.wallet.creditXaf;

  /// The fixed part weighs less on a larger amount: shown with the real fees of the chosen pocket and network.
  String _biggerIsCheaper() {
    String share(int fee, int amount) {
      return '${feeRate((fee * 1000 / amount).round())} %';
    }
    final big = _minimum < 10000 ? 10000 : 50000;
    final small = _minimum - _received(_minimum), large = big - _received(big);
    return tr('Plus tu retires d’un coup, moins tu paies en proportion : {withdrawMin} F coûtent {small} F de frais ({v1}), {big} F coûtent {large} F ({v2}). Un seul gros retrait coûte moins cher que plusieurs petits.', {'withdrawMin': _minimum, 'small': small, 'v1': share(small, _minimum), 'big': big, 'large': large, 'v2': share(large, big)});
  }

  /// The fee of the chosen pocket; the network is named when the two do not cost the same.
  String _feeRule() {
    final networks = widget.fees[_pocket]!, fee = networks[_method]!, same = networks['cm.mtn'] == networks['cm.orange'];
    final values = {'rate': feeRate(fee.perMille), 'fixed': fee.fixed, 'operator': operatorLabels[_method]};
    return _pocket == 'earnings'
        ? same ? tr('Frais des gains, sur la somme reçue : {rate} % + {fixed} F, par MTN comme par Orange.', values)
            : tr('Frais des gains, sur la somme reçue : {rate} % + {fixed} F par {operator}.', values)
        : same ? tr('Le crédit sert à payer tes courses sans aucun frais. Le retirer coûte, sur la somme reçue : {rate} % + {fixed} F, par MTN comme par Orange.', values)
            : tr('Le crédit sert à payer tes courses sans aucun frais. Le retirer coûte, sur la somme reçue : {rate} % + {fixed} F par {operator}.', values);
  }

  /// Why this sum cannot leave the pocket, with what to write instead; null when it can.
  String? _wrongSum(int? total) {
    if (_available < _minimum) {
      return tr('Un retrait commence à {withdrawMin} F et cette poche contient {available} F.', {'withdrawMin': _minimum, 'available': _available});
    }
    if (total == null) return tr('Écris la somme à retirer, entre {withdrawMin} et {withdrawMax} F.', {'withdrawMin': _minimum, 'withdrawMax': withdrawMax});
    if (total < _minimum) return tr('Le minimum est de {withdrawMin} F : écris une somme plus grande.', {'withdrawMin': _minimum});
    if (total > withdrawMax) return tr('Le maximum est de {withdrawMax} F par retrait.', {'withdrawMax': withdrawMax});
    if (total > _available) return tr('Cette poche contient {available} F : écris une somme plus petite.', {'available': _available});
    return null;
  }

  void _submit(int? total) {
    // Without the keyboard, the whole window and the reason are in view.
    FocusManager.instance.primaryFocus?.unfocus();
    final phone = cameroonPhone(_phone.text);
    final wrong = _wrongSum(total) ?? (phone == null ? tr('Numéro attendu : 9 chiffres commençant par 6.') : null);
    if (wrong != null) {
      setState(() { _error = wrong; _asked++; });
    } else {
      Navigator.of(context).pop(_WithdrawRequest(_pocket, total!, total - _received(total), _method, phone!));
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = int.tryParse(_amount.text.trim());
    final received = total == null || _wrongSum(total) != null ? null : _received(total);
    return AlertDialog(
      title: Text(tr('Retirer vers mon numéro')),
      content: DialogBody(notice: _error, asked: _asked, children: [
        RadioGroup<String>(groupValue: _pocket, onChanged: (v) => setState(() { _pocket = v!; _error = null; }), child: Column(children: [
          RadioListTile<String>(value: 'earnings', title: Text(tr('Mes gains ({earningsXaf} F)', {'earningsXaf': widget.wallet.earningsXaf}))),
          RadioListTile<String>(value: 'credit', title: Text(tr('Mon crédit ({creditXaf} F)', {'creditXaf': widget.wallet.creditXaf}))),
        ])),
        TextField(controller: _amount, keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: tr('Somme à retirer'), helperMaxLines: 2, // Under the field: as a label, the maximum was cut on a phone.
                helperText: tr('De {withdrawMin} à {withdrawMax} F, frais compris.', {'withdrawMin': _minimum, 'withdrawMax': withdrawMax}))),
        if (total != null && received != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(
              tr('Tu reçois {received} F · frais compris : {fee} F', {'received': received, 'fee': total - received}),
              style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
        Padding(padding: const EdgeInsets.only(top: 4), child: Text(_feeRule())),
        Padding(padding: const EdgeInsets.only(top: 4), child: Text(_biggerIsCheaper())),
        const SizedBox(height: 8),
        RadioGroup<String>(groupValue: _method, onChanged: (v) => setState(() => _method = v!), child: Column(children: [
          for (final entry in operatorLabels.entries) RadioListTile<String>(value: entry.key, title: Text(entry.value)),
        ])),
        TextField(controller: _phone, keyboardType: TextInputType.phone, maxLength: 16, decoration: InputDecoration(
            labelText: tr('Mon numéro de retrait'), helperMaxLines: 2, helperText: tr('Celui enregistré dans Compte > Moyens de connexion.'))),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Annuler'))),
        FilledButton(onPressed: () => _submit(total), child: Text(tr('Retirer'))),
      ],
    );
  }
}

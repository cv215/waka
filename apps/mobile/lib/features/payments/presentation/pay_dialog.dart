import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/presentation/dialog_notice.dart';
import '../../../core/presentation/waka_page.dart';

import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/payment_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/outcome_line.dart';
import 'held_money.dart';

const operatorLabels = {'cm.mtn': 'MTN Mobile Money', 'cm.orange': 'Orange Money'};

/// [retryAfter]: how long the server asks to wait when too many Mobile Money requests were sent.
String paymentMessage(PhotoFailure failure, [Duration? retryAfter]) => switch (failure) {
  PhotoFailure.denied => tr('La session est refusée. Reconnecte-toi.'),
  PhotoFailure.notPayable => tr('Il n’y a plus rien à payer ici : le délai est passé ou c’est déjà payé.'),
  PhotoFailure.insufficientCredit => tr('Le solde de cette poche ne suffit pas.'),
  PhotoFailure.creditLimit => tr('Ton crédit Ouimoon ne peut pas dépasser 300 000 F, recharges en attente comprises.'),
  PhotoFailure.servicePaused => tr('C’est en pause pour le moment. Ton argent reste sur ton compte : réessaie plus tard.'),
  PhotoFailure.notOnSale => tr('Aucun abonnement n’est demandé pour le moment : il n’y a rien à payer.'),
  PhotoFailure.tooManyAttempts => tooManyRequestsText(retryAfter, tr('Trop de demandes. Réessaie plus tard.')),
  PhotoFailure.withdrawalsPaused =>
    tr('Les retraits sont suspendus le temps d’une vérification. Ton argent reste sur ton compte : réessaie plus tard.'),
  PhotoFailure.withdrawalsSoon => tr('Les retraits sont en maintenance pour le moment. Ton argent reste sur ton compte.'),
  PhotoFailure.withdrawalTooSmall => tr('Cette somme est sous le minimum de retrait. Rien n’est parti : ton argent est toujours là.'),
  PhotoFailure.withdrawalFeeChanged =>
    tr('Les frais de retrait viennent de changer. Rien n’est parti : touche « Retirer » pour voir la nouvelle somme.'),
  PhotoFailure.phoneNotAccount =>
    tr('Un retrait part seulement vers ton numéro de retrait. Ajoute-le ou vérifie-le dans Compte > Moyens de connexion : un code est envoyé à ton adresse e-mail.'),
  PhotoFailure.driverNotAllowed => tr('Seul un chauffeur particulier approuvé peut prendre une période d’abonnement.'),
  PhotoFailure.invalid => tr('Vérifie le montant et le numéro (9 chiffres commençant par 6).'),
  PhotoFailure.unavailable => tr('Le paiement est momentanément indisponible. Réessaie plus tard.'),
  PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie : la même demande sera renvoyée, sans double paiement.'),
  _ => tr('La réponse n’a pas pu être vérifiée. Réessaie.'),
};

/// A Cameroon mobile number as the server expects it, or null.
String? cameroonPhone(String input) {
  final digits = input.replaceAll(RegExp(r'[\s.-]'), '').replaceFirst(RegExp(r'^(\+237|00237)'), '');
  return RegExp(r'^6[0-9]{8}$').hasMatch(digits) ? '+237$digits' : null;
}

/// Simulation of 5 December 2026: one key per service (a ride, a seat, a subscription period) as long as its payment
/// may still go through, so closing the window and opening it again finds the same payment instead of a second
/// debit. Only a refused payment frees the service for a new key. The server also keeps one payment at a time.
final _serviceKeys = <String, String>{};

/// Asks how to pay {@code amountXaf}, pays, and follows the payment until the provider answers. Returns the
/// last known payment, or null if nothing was sent. The amount shown is the server's; the phone never sets it
/// except for a top-up.
class PayDialog extends StatefulWidget {
  const PayDialog({super.key, required this.login, required this.purpose, required this.amountXaf, this.targetId,
      this.title, this.until, this.pollEvery = const Duration(seconds: 4), this.openPage, this.browser = kIsWeb});
  final LoginFlow login;
  final String purpose;
  final String? targetId;
  final int amountXaf;
  final String? title;
  /// After that the seat is lost: said here too, this window hides the page's own countdown.
  final DateTime? until;
  /// Null in tests: the payer then checks by hand.
  final Duration? pollEvery;
  /// Opens the provider's payment page; the phone's browser by default.
  final Future<bool> Function(Uri page)? openPage;
  /// A browser may block the page without saying so: the way to open it is then always written.
  final bool browser;
  @override
  State<PayDialog> createState() => _PayDialogState();
}

class _PayDialogState extends State<PayDialog> {
  PaymentGateway get _gateway => widget.login.gateway as PaymentGateway;
  final _phone = TextEditingController();
  /// One key per attempt: a retry after a lost answer finds the same payment; a new attempt after a refusal gets a new key.
  /// For a service, the key outlives the window (see [_serviceKeys]).
  late String _key = _service == null ? randomLoginId() : _serviceKeys.putIfAbsent(_service!, randomLoginId);
  /// The server sent back a payment of this service that was already on its way.
  bool _existing = false;
  /// Audit of 21 December 2026 (F2, K73): the payment still waiting that the payer gave up with « Payer autrement ».
  String? _givenUp;
  /// « Payer autrement » shows after 30 seconds of waiting, time for the operator's request to reach the phone; at once
  /// for a payment found already waiting.
  bool _canGiveUp = false;
  Timer? _giveUpLater;
  String _method = 'cm.mtn';
  WalletView? _wallet;
  PaymentView? _payment;
  String? _message;
  int _asked = 0;
  bool _busy = false;
  Timer? _poll;
  int _polls = 0;
  /// The provider's page is opened once by itself; after that, by the button.
  String? _openedFor;
  /// It did not open: said as long as the payment waits, through the automatic checks.
  bool _pageShut = false;

  bool get _topup => widget.purpose == 'topup';
  String? get _service => _topup || widget.targetId == null ? null : '${widget.purpose}:${widget.targetId}';

  void _newKey() {
    _key = randomLoginId();
    final service = _service;
    if (service != null) _serviceKeys[service] = _key;
  }

  @override
  void initState() {
    super.initState();
    _readPockets();
  }

  /// Read again each time the choice comes back: money that arrived while a payment was waiting can be chosen.
  void _readPockets() {
    if (_topup) return;
    _run(() async {
      final (session, client) = _context();
      final wallet = await _gateway.wallet(session, client);
      if (mounted) setState(() => _wallet = wallet);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _giveUpLater?.cancel();
    _phone.dispose();
    super.dispose();
  }

  (LoginSession, String) _context() {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.invalid);
    return (session, client);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await action();
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() { _message = widget.purpose == 'return' && problem.failure == PhotoFailure.notPayable
          ? tr('Rien n’a été payé : le délai est passé, ou ton chauffeur rapporte déjà un autre objet. Réessaie dans un moment.')
          : paymentMessage(problem.failure, problem.retryAfter); _asked++; });
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pay() => _run(() async {
    String? phone;
    if (operatorLabels.containsKey(_method)) {
      // Without the keyboard, the whole window and what it says are in view.
      FocusManager.instance.primaryFocus?.unfocus();
      phone = cameroonPhone(_phone.text);
      if (phone == null) throw const PhotoProblem(PhotoFailure.invalid);
    }
    final (session, client) = _context();
    final payment = await _gateway.pay(session, client, _key, widget.purpose, widget.targetId, _method, phone,
        _topup ? widget.amountXaf : null, replaces: _givenUp);
    _existing = payment.replay && !_topup;
    _show(payment);
  });

  /// Nothing comes on the phone (a wrong digit, a slow network): the choice comes back, with a new key, and the next
  /// request names this payment (K73). Confirmed later after all, its money goes to the credit.
  void _payAnotherWay(PaymentView waiting) {
    _poll?.cancel();
    _giveUpLater?.cancel();
    _giveUpLater = null;
    setState(() {
      _canGiveUp = false;
      _givenUp = waiting.paymentId;
      _payment = null;
      _polls = 0;
      _newKey();
      _existing = false;
      _openedFor = null;
      _pageShut = false;
    });
    _readPockets();
  }

  /// [auto]: asked by the timer, not by the payer's touch.
  Future<void> _check({bool auto = false}) => _run(() async {
    _poll?.cancel();
    try {
      if (widget.login.session == null) throw const PhotoProblem(PhotoFailure.denied);
      final (session, client) = _context();
      _show(await _gateway.payment(session, client, _payment!.paymentId));
    } on PhotoProblem catch (problem) {
      // 15 December 2026: one lost answer (weak network, busy server) ended the automatic checks of someone who had just
      // paid, with an error. The payment goes on: the next check asks again, and only the last one says so.
      if (problem.failure == PhotoFailure.denied) rethrow;
      // Nothing was typed here: never « Vérifie le montant et le numéro » about a payment already asked.
      if (!_checkLater() || !auto) throw problem.failure == PhotoFailure.invalid ? const PhotoProblem(PhotoFailure.unavailable) : problem;
    }
  });

  /// About two minutes of automatic checks; after that the payer checks by hand. False when none is left.
  bool _checkLater() {
    _poll?.cancel();
    final every = widget.pollEvery;
    if (!mounted || every == null || _polls >= 30) return false;
    _poll = Timer(every, () { _polls++; _check(auto: true); });
    return true;
  }

  void _show(PaymentView payment) {
    // Refused: nothing was taken, the next window (or « Réessayer ») starts a new payment.
    final service = _service;
    if (payment.state == 'failed' && service != null && _serviceKeys[service] == _key) _serviceKeys.remove(service);
    if (!mounted) return;
    setState(() {
      _payment = payment;
      if (payment.pending && _existing) _canGiveUp = true;
    });
    if (payment.pending && !_topup && !_canGiveUp && _giveUpLater == null) {
      _giveUpLater = Timer(const Duration(seconds: 30), () { if (mounted) setState(() => _canGiveUp = true); });
    }
    final page = payment.checkoutUrl;
    if (payment.pending && page != null && _openedFor != payment.paymentId) {
      _openedFor = payment.paymentId;
      _openPage(page);
    }
    _poll?.cancel();
    if (payment.pending) _checkLater();
  }

  Future<void> _openPage(Uri page) async {
    var opened = false;
    try {
      opened = await (widget.openPage ?? ((Uri l) => launchUrl(l, mode: LaunchMode.externalApplication)))(page);
    } catch (_) {
      opened = false;
    }
    if (mounted) setState(() => _pageShut = !opened);
  }

  String _status(PaymentView p) => switch (p.state) {
    'pending' when p.checkoutUrl != null => tr('Termine le paiement de {chargedXaf} F sur la page de paiement, avec ton code secret Mobile Money. Ouimoon vérifie automatiquement…', {'chargedXaf': p.chargedXaf}),
    'pending' => tr('Confirme le paiement de {chargedXaf} F sur ton téléphone avec ton code secret Mobile Money. Ouimoon vérifie automatiquement…', {'chargedXaf': p.chargedXaf}),
    'succeeded' when p.applied || _topup => _topup ? tr('Recharge reçue : {chargedXaf} F ajoutés à ton crédit Ouimoon.', {'chargedXaf': p.chargedXaf}) : tr('Paiement confirmé.'),
    'succeeded' when _givenUp != null => tr('Ce paiement n’a pas servi : le service était déjà payé, ou le délai était passé. Son argent est dans ton crédit Ouimoon.'),
    'succeeded' when widget.purpose == 'return' => tr('Ce paiement n’a pas servi : le prix du retour n’était plus valable, ou ton chauffeur n’était plus libre. L’argent est dans ton crédit Ouimoon.'),
    'succeeded' => tr('Paiement reçu après le délai : la réservation n’a pas pu être gardée. L’argent est dans ton crédit Ouimoon.'),
    'failed' => tr('Paiement refusé ou annulé. Aucun argent n’a été pris.'),
    _ => tr('Paiement en vérification par Ouimoon : le montant reçu ne correspond pas. L’assistance te recontactera.'),
  };

  @override
  Widget build(BuildContext context) {
    final payment = _payment, wallet = _wallet;
    // A pocket that cannot pay the whole amount is said so, and never chosen for nothing.
    Widget choice(String value, String label, {int? holds}) => RadioListTile<String>(value: value, title: Text(label), contentPadding: EdgeInsets.zero,
        enabled: holds == null || holds >= widget.amountXaf, visualDensity: const VisualDensity(vertical: -2),
        subtitle: holds == null || holds >= widget.amountXaf ? null : Text(tr('Pas assez pour ce paiement')));
    return AlertDialog(
      title: Text(payment?.state == 'succeeded' && (payment!.applied || _topup)
          ? _topup ? tr('Recharge faite') : tr('C’est payé') : widget.title ?? tr('Payer')),
      content: DialogBody(notice: _message, asked: _asked, children: [
        Wrap(spacing: 14, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(tr('Montant : {amountXaf} F', {'amountXaf': widget.amountXaf}), style: Theme.of(context).textTheme.titleMedium),
          if (widget.until != null && (payment == null || payment.pending))
            PayDeadline(until: widget.until!, style: Theme.of(context).textTheme.bodyMedium),
        ]),
        if (_topup) Text(tr('Aucun frais à la recharge.')),
        const SizedBox(height: 8),
        if (payment == null) ...[
          RadioGroup<String>(
            groupValue: _method,
            onChanged: (value) => setState(() => _method = value!),
            child: Column(children: [
              for (final entry in operatorLabels.entries)
                choice(entry.key, entry.value),
              // Right under the operators: seen without scrolling on a small phone.
              if (operatorLabels.containsKey(_method))
                Padding(padding: const EdgeInsets.only(top: 4), child: TextField(controller: _phone, keyboardType: TextInputType.phone,
                    maxLength: 16, decoration: InputDecoration(labelText: tr('Numéro qui paie'), hintText: '6XX XX XX XX', counterText: ''))),
              if (!_topup) ...[
                choice('credit', wallet == null ? tr('Mon crédit Ouimoon')
                    : tr('Mon crédit Ouimoon ({creditXaf} F)', {'creditXaf': wallet.creditXaf}), holds: wallet?.creditXaf),
                choice('earnings', wallet == null ? tr('Mes gains')
                    : tr('Mes gains ({earningsXaf} F)', {'earningsXaf': wallet.earningsXaf}), holds: wallet?.earningsXaf),
              ],
            ]),
          ),
        ],
        if (payment != null && _existing && payment.pending && payment.paymentId == _givenUp)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(tr('Mobile Money a déjà été sollicité autant que possible pour ce paiement : personne d’autre ne recevra de demande pour l’instant. Attends la réponse, ou paie avec ton crédit Ouimoon.')))
        else if (payment != null && _existing && payment.pending)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(tr('Un paiement était déjà en cours pour ce service ({operator}) : c’est lui qui continue, rien de plus ne sera pris.',
              {'operator': operatorLabels[payment.method] ?? 'Mobile Money'}))),
        if (payment != null) Semantics(liveRegion: true, child: OutcomeLine(_status(payment), switch (payment.state) {
          'pending' => Outcome.waiting,
          'succeeded' when payment.applied || _topup => Outcome.good,
          'succeeded' => Outcome.told,
          'failed' => Outcome.bad,
          _ => Outcome.waiting,
        })),
        if (payment?.state == 'succeeded' && payment!.applied && const {'ride', 'voyage', 'return'}.contains(widget.purpose))
          Padding(padding: const EdgeInsets.only(top: 12), child: MoneySafeNote(xaf: widget.amountXaf, purpose: widget.purpose)),
        if (payment != null && payment.pending) Padding(padding: const EdgeInsets.only(top: 8),
            child: Text(tr('Fermer cette fenêtre n’annule pas le paiement.'), style: Theme.of(context).textTheme.bodySmall)),
        if (payment != null && payment.pending && !_topup && _canGiveUp) ...[
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr('Rien ne vient ? Tu peux payer autrement. Si les deux paiements sont confirmés, un seul paie : l’argent de l’autre ira dans ton crédit Ouimoon.'),
              style: Theme.of(context).textTheme.bodySmall)),
          Align(alignment: AlignmentDirectional.centerStart, child: TextButton(
              onPressed: _busy ? null : () => _payAnotherWay(payment), child: Text(tr('Payer autrement')))),
        ],
        BusyNotice(busy: _busy),
        if (_message == null && _pageShut && _payment?.pending == true && _payment!.checkoutUrl != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr('La page de paiement ne s’est pas ouverte. Touche « Ouvrir la page de paiement ».')))
        else if (widget.browser && _message == null && payment != null && payment.pending && payment.checkoutUrl != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr('Tu ne vois pas la page de paiement ? Le navigateur l’a peut-être bloquée : touche « Ouvrir la page de paiement ».'))),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(payment), child: Text(payment == null ? tr('Annuler') : tr('Fermer'))),
        if (payment == null) FilledButton(onPressed: _busy ? null : _pay, child: Text(tr('Payer {amountXaf} F', {'amountXaf': widget.amountXaf}))),
        if (payment != null && payment.pending && payment.checkoutUrl != null)
          FilledButton(onPressed: () => _openPage(payment.checkoutUrl!), child: Text(tr('Ouvrir la page de paiement'))),
        // Ouimoon already checks by itself: never the first thing to do.
        if (payment != null && payment.pending) OutlinedButton(onPressed: _busy ? null : _check, child: Text(tr('Vérifier'))),
        // Refused or cancelled on the phone (wrong number, not enough money): nothing was taken, try again here.
        if (payment != null && payment.state == 'failed')
          FilledButton(onPressed: _busy ? null : () => setState(() { _payment = null; _polls = 0; _newKey(); _existing = false; _openedFor = null; }),
              child: Text(tr('Réessayer'))),
      ],
    );
  }
}

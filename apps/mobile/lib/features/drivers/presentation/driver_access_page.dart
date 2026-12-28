import 'package:flutter/material.dart';
import '../../../core/presentation/waka_theme.dart';

import '../../../core/presentation/waka_page.dart';
import '../../home/application/app_controls.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/driver_access_models.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/payment_models.dart';
import '../../payments/presentation/pay_dialog.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../../core/presentation/language_choice.dart';
import 'authorization_withdrawn.dart';
import 'driver_application_page.dart' show tellApplicationFailure;
import 'driver_pieces_page.dart';
import 'subscription_words.dart';

Map<String, String> get _reasonTexts => {
  'NO_APPLICATION': tr('Aucun dossier chauffeur pour ce compte.'),
  'NOT_APPROVED': tr('Ton dossier n’est pas encore approuvé.'),
  'DOCUMENT_EXPIRED': tr('Une pièce essentielle a expiré : renouvelle-la pour recevoir de nouvelles réservations.'),
  'DOCUMENT_NOT_VALID': tr('Une pièce essentielle n’est plus valable : remplace-la.'),
  'REQUIREMENTS_NOT_QUALIFIED': tr('Une exigence de ton dossier est en cours de confirmation par Ouimoon.'),
  'SUBSCRIPTION_REQUIRED': subscriptionRequiredText,
  'AUTHORIZATION_WITHDRAWN': tr('Ton autorisation de conduire avec Ouimoon a été retirée.'),
};

/// « Mon accès chauffeur » : what the server allows now, and why. Nothing is decided on the phone.
class DriverAccessPage extends StatefulWidget {
  const DriverAccessPage({super.key, required this.login, this.pollEvery = const Duration(seconds: 4)});
  final LoginFlow login;
  final Duration? pollEvery;
  @override
  State<DriverAccessPage> createState() => _DriverAccessPageState();
}

class _DriverAccessPageState extends State<DriverAccessPage> {
  DriverAccessView? _view;
  PhotoFailure? _failure;
  String? _message;
  bool _busy = false;
  /// One purchase key until the server answers: a lost answer never creates a second period.
  String? _purchaseKey;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (_busy || !widget.login.confirmedNow || session == null || client == null) return;
    setState(() { _busy = true; _failure = null; });
    try {
      final view = await (widget.login.gateway as DriverAccessGateway).driverAccess(session, client);
      if (mounted) setState(() => _view = view);
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _failure = problem.failure);
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// K32: a private driver whose trial has started buys 30 days at the price asked for now, then pays it (R14).
  Future<void> _subscribe() async {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (_busy || !widget.login.confirmedNow || session == null || client == null) return;
    SubscriptionPeriodView? period;
    setState(() { _busy = true; _message = null; });
    try {
      period = await (widget.login.gateway as PaymentGateway).buySubscription(session, client, _purchaseKey ??= randomLoginId());
      _purchaseKey = null;
    } on PhotoProblem catch (problem) {
      // Switched off, or a new price, since this screen was opened: the words of the screen follow.
      if (problem.failure == PhotoFailure.notOnSale) await appControls.refresh(force: true);
      if (mounted) setState(() => _message = paymentMessage(problem.failure, problem.retryAfter));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (period == null || !mounted) return;
    final payment = await showDialog<PaymentView>(context: context, barrierDismissible: false, builder: (_) => PayDialog(
        login: widget.login, purpose: 'subscription', targetId: period!.periodId, amountXaf: period.priceXaf,
        title: tr('Abonnement 30 jours'), pollEvery: widget.pollEvery));
    if (payment != null && payment.state == 'succeeded' && payment.applied && mounted) {
      setState(() => _message = tr('Abonnement payé : 30 jours, qui commencent après ton essai ou ta période en cours.'));
    }
    await _load();
  }

  /// A new file of the type the driver had; the file page opens on his candidacy once it is created.
  Future<void> _newFile() async {
    final category = _view?.withdrawal?.category;
    if (category == null || _busy) return;
    await widget.login.startApplication(category);
    if (!mounted) return;
    if (widget.login.applicationFailure != null) return tellApplicationFailure(context, widget.login);
    if (widget.login.application != null) Navigator.of(context).pop();
  }

  Future<void> _openPieces() async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
        builder: (_) => DriverPiecesPage(login: widget.login, applicationId: _view!.applicationId!)));
    if (mounted) await _load();
  }

  /// The sign-in was not confirmed yet (a cut in the network at the opening): nothing can be read before it is.
  Future<void> _confirm() async {
    setState(() => _busy = true);
    await widget.login.checkAccount();
    if (!mounted) return;
    setState(() => _busy = false);
    await _load();
  }

  (String, String) _summary(DriverAccessView view) => switch (view.access) {
    'active' => (tr('Accès actif'), switch (view.basis) {
      'trial' => trialText,
      'paid_period' => tr('Ton abonnement est en cours.'),
      _ => tr('En taxi, aucun abonnement n’est demandé.'),
    }),
    'subscription_required' => (tr('Abonnement nécessaire'), tr('Les voyages entre villes restent possibles sans abonnement.')),
    'provisional' => (tr('Accès provisoire'),
        '${tr('Tu peux recevoir ta première réservation.')} $beforeFirstRideText'),
    'new_reservations_blocked' => (tr('Nouvelles réservations bloquées'),
        tr('Les courses déjà acceptées restent suivies par l’assistance Ouimoon.')),
    _ => (tr('Pas encore d’accès chauffeur'), tr('L’accès s’ouvre après l’approbation de ton dossier.')),
  };

  /// Open, waiting or closed: seen before the words are read.
  static IconData _sign(String access) => switch (access) {
    'active' => Icons.check_circle,
    'provisional' => Icons.hourglass_top_rounded,
    'subscription_required' || 'new_reservations_blocked' => Icons.block,
    _ => Icons.lock_outline,
  };

  Widget _step(String label, {required bool done, bool now = false}) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: Icon(done ? Icons.check_circle : now ? Icons.timelapse : Icons.radio_button_unchecked,
          color: done || now ? scheme.primary : scheme.outline),
      title: Text(label),
      subtitle: now ? Text(tr('En cours')) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final theme = Theme.of(context), scheme = theme.colorScheme;
    // The founder may switch the subscription on or change its price while this screen is open.
    return ListenableBuilder(listenable: appControls, builder: (context, _) => WakaPage(
        busy: _busy,
      title: tr('Mon accès chauffeur'),
      actions: [IconButton(tooltip: tr('Actualiser'), onPressed: _busy ? null : widget.login.confirmedNow ? _load : _confirm, icon: const Icon(Icons.refresh))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (view == null && _failure == null)
          if (_busy) const WakaLoading() else ...[
            Text(tr('Ta connexion n’a pas pu être confirmée. Vérifie ton réseau, puis réessaie.')),
            const SizedBox(height: 12),
            FilledButton(onPressed: _confirm, child: Text(tr('Réessayer'))),
          ],
        if (_failure != null)
          Text(switch (_failure) {
            PhotoFailure.denied => tr('La session est refusée. Reconnecte-toi.'),
            PhotoFailure.unavailable => tr('Ce service est momentanément indisponible. Réessaie plus tard.'),
            PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Actualise.'),
            _ => tr('La réponse n’a pas pu être vérifiée. Actualise.'),
          }),
        if (view != null && view.withdrawal != null) ...[
          // Founder, 13 December 2026: the withdrawal told in words, instead of « no file ».
          AuthorizationWithdrawn(view.withdrawal!, onNewFile: view.reasons.contains('AUTHORIZATION_WITHDRAWN') &&
              widget.login.canStartApplication ? _newFile : null),
          if (view.reasons.contains('NOT_APPROVED'))
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(_reasonTexts['NOT_APPROVED']!)),
        ] else if (view != null) ...[
          // Step 7 of the redesign: the state in one block, then where a private driver stands.
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('État'), style: theme.textTheme.bodySmall?.copyWith(color: scheme.onPrimary.withValues(alpha: 0.75))),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.only(top: 3), child: Icon(_sign(view.access), color: scheme.onPrimary, size: 26)),
                const SizedBox(width: 10),
                Expanded(child: Semantics(header: true, child: Text(_summary(view).$1,
                    style: theme.textTheme.headlineSmall?.copyWith(color: scheme.onPrimary, fontWeight: FontWeight.w700)))),
              ]),
              const SizedBox(height: 6),
              Text(_summary(view).$2, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onPrimary.withValues(alpha: 0.85))),
            ]),
          ),
          if (view.category == 'private' && view.access != 'none' && !view.reasons.contains('NOT_APPROVED')) ...[
            const SizedBox(height: 16),
            Text(tr('Étapes'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            _step(tr('Dossier approuvé'), done: true),
            _step(tr('Première course payée et terminée'), done: view.trial == 'running' || view.trial == 'ended'),
            // Switched off, there is no trial to finish and nothing to buy.
            if (subscriptionAsked) ...[
              _step(tr('Essai gratuit'), done: view.trial == 'ended', now: view.trial == 'running'),
              _step(subscriptionLabel, done: view.basis == 'paid_period'),
            ],
          ],
          for (final reason in view.reasons)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(_reasonTexts[reason] ?? reason)),
          if (view.documentsToRenew.isNotEmpty) ...[
            Padding(padding: const EdgeInsets.only(top: 8),
                child: Text(tr('À renouveler dans « Mes pièces » : {length} pièce(s).', {'length': view.documentsToRenew.length}))),
            // Founder, 16 December 2026: the new piece is sent from here and examined; new rides come back once accepted.
            if (widget.login.gateway is DriverPiecesGateway && view.applicationId != null)
              Padding(padding: const EdgeInsets.only(top: 12), child: FilledButton(onPressed: _busy ? null : _openPieces,
                  child: Text(tr('Ouvrir mes pièces')))),
          ],
          if (view.category == 'private' && view.trial != null && view.trial != 'not_started' && subscriptionOnSale(DateTime.now()) &&
              widget.login.gateway is PaymentGateway)
            Padding(padding: const EdgeInsets.only(top: 16), child: FilledButton(onPressed: _busy ? null : _subscribe,
                child: Text(buySubscriptionLabel))),
        ],
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(_message!))),
      ]),
    ));
  }
}

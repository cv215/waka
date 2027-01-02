import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/preference_store.dart';
import '../../../core/presentation/waka_page.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/commercial_models.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/referral_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/presentation/account_fields.dart';
import '../../identity/presentation/invitation_code.dart';
import 'referral_advantage.dart';

/// Kept with the account it belongs to: the next person on this phone is asked too.
const _settledKey = 'ouimoon.sponsorSettled';
/// An answer the server has not heard yet: told again at the next ride.
const _unsaidKey = 'ouimoon.sponsorUnsaid';

/// Why a sponsor's code was not kept, in plain words.
String sponsorError(PhotoFailure failure) => switch (failure) {
  PhotoFailure.selfReferral => tr('C’est ton propre code : tu ne peux pas être ton propre parrain.'),
  PhotoFailure.referrerAlreadySet => tr('Un parrain ou un prospecteur est déjà enregistré pour ton compte. Pour une erreur, contacte l’assistance Ouimoon.'),
  PhotoFailure.mutualReferral => tr('Cette personne est déjà ton filleul : vous ne pouvez pas vous parrainer l’un l’autre.'),
  PhotoFailure.referralWindowClosed => tr('Le parrain ne peut plus être ajouté : il se choisit avant ta première course ou ton premier voyage.'),
  _ => commercialCodeError(failure),
};

/// Whether a sponsor's code can still be given; null when the server does not say (an older one, no network).
Future<SponsorInvitation?> sponsorInvitation(LoginFlow login) async {
  final gateway = login.gateway;
  if (gateway is! SponsorInvitationGateway) return null;
  try {
    final (session, client) = openSession(login);
    return await (gateway as SponsorInvitationGateway).sponsorInvitation(session, client);
  } on PhotoProblem {
    return null;
  }
}

/// « Je n’ai pas de code », or « Plus tard » at the first ride: not asked again, on this phone at once and everywhere once
/// the server knows.
Future<void> sponsorAnswered(LoginFlow login, String answer) async {
  final gateway = login.gateway;
  await _settle(login);
  if (gateway is! SponsorInvitationGateway) return;
  try {
    final (session, client) = openSession(login);
    await (gateway as SponsorInvitationGateway).answerSponsorInvitation(session, client, answer);
    await _keepOnPhone(_unsaidKey, '');
  } on PhotoProblem {
    // This phone remembers it, and tells the server again at the next ride: another phone must not ask once more.
    await _keepOnPhone(_unsaidKey, '${login.session?.accountId}:$answer');
  }
}

Future<void> _tellAgain(LoginFlow login) async {
  final unsaid = await _keptOnPhone(_unsaidKey), account = login.session?.accountId;
  if (unsaid == null || account == null || !unsaid.startsWith('$account:')) return;
  await sponsorAnswered(login, unsaid.substring(account.length + 1));
}

Future<void> _settle(LoginFlow login) async {
  final account = login.session?.accountId;
  if (account == null) return;
  await _keepOnPhone(_settledKey, account);
}

// A phone whose storage does not answer, or fails, never holds a ride back: the server is asked instead.
Future<void> _keepOnPhone(String key, String value) =>
    writePreference(key, value).timeout(const Duration(seconds: 2)).catchError((Object _) {});
Future<String?> _keptOnPhone(String key) =>
    readPreference(key).timeout(const Duration(seconds: 2)).then<String?>((kept) => kept, onError: (Object _) => null);

Future<bool> _settled(LoginFlow login) async {
  final kept = await _keptOnPhone(_settledKey);
  return kept != null && kept == login.session?.accountId;
}

/// Whether the opening question goes on to the sponsor's code: never after an answer, a code already kept or a ride
/// already paid. Without an answer from the server, it does.
Future<bool> sponsorCodeAtOpening(LoginFlow login) async {
  if (await _settled(login)) return false;
  final view = await sponsorInvitation(login).timeout(const Duration(seconds: 3), onTimeout: () => null);
  return view?.ask ?? true;
}

enum _Answer { kept, later, none }

/// Founder, 30 December 2026: « la question est reposée au moment de prendre sa première course ». Just before the first
/// ride is ordered, and only to somebody who gave no code and did not say « Je n’ai pas de code ». False when the person
/// went back: nothing is ordered. Without an answer from the server, the ride goes on. [next] says what the buttons do
/// once the question is answered; [trip]: a trip between two towns rather than a ride in town.
Future<bool> sponsorCodeFirst(BuildContext context, LoginFlow login, {required String next, bool trip = false}) async {
  if (login.gateway is! SponsorInvitationGateway) return true;
  if (await _settled(login)) {
    unawaited(_tellAgain(login));
    return true;
  }
  // Both leave together: a ride never waits twice.
  final (view, advantage) = await (sponsorInvitation(login).timeout(const Duration(seconds: 3), onTimeout: () => null), readAdvantage(login)).wait;
  if (view == null || !context.mounted) return true;
  if (!view.ask) {
    unawaited(_settle(login));
    return true;
  }
  // A prospector's QR put off with « Plus tard »: his code is in the box, and the window does not speak of a sponsor.
  final scanned = await scannedCode().catchError((Object _) => null) != null;
  if (!context.mounted) return true;
  final answer = await showModalBottomSheet<_Answer>(context: context, showDragHandle: true, isScrollControlled: true, useSafeArea: true,
      builder: (_) => _FirstRideSheet(login: login, next: next, trip: trip, scanned: scanned, advantage: advantage));
  switch (answer) {
    case null:
      return false;
    case _Answer.kept:
      await _settle(login);
    case _Answer.later:
      unawaited(sponsorAnswered(login, 'LATER'));
    case _Answer.none:
      forgetSponsorCode();
      unawaited(sponsorAnswered(login, 'NONE'));
  }
  return true;
}

/// The code is kept; what it brings is said again while the offer runs, with its limit, and stays long enough to be read.
void sponsorKept(BuildContext context, [ReferralAdvantage? advantage]) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
    duration: Duration(seconds: advantage == null ? 4 : 8),
    content: Text([tr('Parrain enregistré.'), if (advantage != null) ...[tr('Tu paies {advantage}.', {'advantage': advantageForMe(advantage)}), advantageUntil(advantage)]].join(' '))));

/// A prospector's code was given in the place of a sponsor's.
void prospectorKept(BuildContext context, String name) =>
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('Inscrit avec {name}', {'name': name}))));

/// What the code already in the box is, when it comes from a prospector's QR.
const _scannedNote = 'Le code de ton prospecteur Ouimoon est déjà dans la case. Il ne change rien à tes prix, et avec lui tu n’as pas de parrain.';

class _FirstRideSheet extends StatefulWidget {
  const _FirstRideSheet({required this.login, required this.next, required this.trip, required this.scanned, required this.advantage});
  final LoginFlow login;
  final String next;
  final bool trip, scanned;
  final ReferralAdvantage? advantage;
  @override
  State<_FirstRideSheet> createState() => _FirstRideSheetState();
}

class _FirstRideSheetState extends State<_FirstRideSheet> {
  bool _busy = false;

  /// Only while this window is the one on top: pulled down at the very moment of the answer, it is already leaving, and a
  /// second « pop » would take away the page behind it.
  void _close(_Answer answer) {
    if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.pop(context, answer);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(canPop: !_busy, child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(24, 0, 24, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text(widget.scanned ? tr('On t’a donné un code ?') : tr('Tu as un code de parrainage ?'), style: theme.textTheme.titleLarge)),
        const SizedBox(height: 8),
        Text('${widget.trip ? tr('Tu as une minute ? C’est le moment : dès que ton premier voyage est payé, le code ne peut plus être ajouté.')
            : tr('Tu as une minute ? C’est le moment : dès que ta première course est payée, le code ne peut plus être ajouté.')} ${widget.next}'),
        if (widget.scanned) ...[const SizedBox(height: 12), Text(tr(_scannedNote))]
        else if (widget.advantage case final advantage?) ...[const SizedBox(height: 12), AdvantageNote.mine(advantage)],
        const SizedBox(height: 16),
        SponsorCodeForm(login: widget.login, label: tr('Enregistrer et continuer'), advantage: widget.advantage, onBusy: (busy) => setState(() => _busy = busy),
            onKept: () => _close(_Answer.kept)),
        const SizedBox(height: 8),
        SponsorChoices(busy: _busy, laterNote: tr('Tu le mettras toi-même dans Compte.'),
            onLater: () => _close(_Answer.later), onNone: () => _close(_Answer.none)),
      ]),
    ));
  }
}

/// « Plus tard » and « Je n’ai pas de code »: one brings the code back, the other ends it. They never look alike, and each
/// says what it does.
class SponsorChoices extends StatelessWidget {
  const SponsorChoices({super.key, required this.busy, required this.laterNote, required this.onLater, required this.onNone});
  final bool busy;
  final String laterNote;
  final VoidCallback onLater, onNone;

  @override
  Widget build(BuildContext context) {
    final note = Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    Widget words(String action, String effect) => Padding(padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(action, textAlign: TextAlign.center),
          Text(effect, textAlign: TextAlign.center, style: note),
        ]));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OutlinedButton(onPressed: busy ? null : onLater, child: words(tr('Plus tard'), laterNote)),
      const SizedBox(height: 4),
      TextButton(onPressed: busy ? null : onNone, child: words(tr('Je n’ai pas de code'), tr('On ne te le demandera plus.'))),
    ]);
  }
}

/// The box and its button, the same everywhere a code is given after the sign-up: a sponsor's, or a prospector's. It tells the
/// person what was kept.
class SponsorCodeForm extends StatefulWidget {
  const SponsorCodeForm({super.key, required this.login, required this.label, required this.onKept, this.onBusy, this.advantage});
  final LoginFlow login;
  final String label;
  /// What a sponsor's code brings now; a prospector's brings nothing.
  final ReferralAdvantage? advantage;
  final VoidCallback onKept;
  /// The code is leaving for the server, or its answer is there.
  final ValueChanged<bool>? onBusy;
  @override
  State<SponsorCodeForm> createState() => _SponsorCodeFormState();
}

class _SponsorCodeFormState extends State<SponsorCodeForm> {
  final _code = TextEditingController();
  String? _error, _refused;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // The code of the prospector's QR, else of the sponsor's link that brought the person here, as at the sign-up; unless
    // something is already typed.
    _given().then((code) { if (code != null && mounted && _code.text.isEmpty) _code.text = code; });
  }

  Future<String?> _given() async => await scannedCode().catchError((Object _) => null) ?? await sponsorCodeFromLink();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _keep() async {
    if (_busy) return;
    final code = cleanCode(_code.text);
    if (!isInvitationCode(code)) {
      setState(() => _error = tr('Un code compte 6 ou 8 caractères (lettres et chiffres, sans 0, O, 1 ni I).'));
      return;
    }
    // The same unknown code again would use up one more of the day's five tries.
    if (code == _refused) {
      setState(() => _error = commercialCodeError(PhotoFailure.codeNotRecognized));
      return;
    }
    final prospector = commercialCodePattern.hasMatch(code) && widget.login.gateway is WelcomeGateway;
    FocusScope.of(context).unfocus();
    setState(() { _busy = true; _error = null; });
    widget.onBusy?.call(true);
    try {
      if (prospector) {
        final name = await keepCommercialCode(context, widget.login, code, codeSide, discount: widget.advantage != null);
        if (name == null || !mounted) return;
        prospectorKept(context, name);
      } else {
        final (session, client) = openSession(widget.login);
        await (widget.login.gateway as ReferralGateway).attachReferrer(session, client, code);
        forgetSponsorCode();
        if (!mounted) return;
        sponsorKept(context, widget.advantage);
      }
      widget.onKept();
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.codeNotRecognized) {
        _refused = code;
        unawaited(forgetUnknown(code));
      }
      if (mounted) setState(() => _error = prospector ? commercialCodeError(problem.failure, codeSide) : sponsorError(problem.failure));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        widget.onBusy?.call(false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    TextField(
      key: const Key('sponsor-code'),
      controller: _code,
      readOnly: _busy,
      maxLength: 12,
      autocorrect: false,
      textCapitalization: TextCapitalization.characters,
      onChanged: (_) { if (_error != null) setState(() => _error = null); },
      onSubmitted: (_) => _keep(),
      decoration: InputDecoration(labelText: tr('Code qu’on t’a donné'), counterText: '', helperMaxLines: 6,
          helperText: widget.advantage == null ? tr('Celui de ton parrain ou d’un prospecteur Ouimoon. Ce choix est définitif.')
              : tr('Celui de ton parrain ou d’un prospecteur Ouimoon. Seul celui d’un parrain donne la réduction. Ce choix est définitif.'),
          errorText: _error, errorMaxLines: 4),
    ),
    const SizedBox(height: 12),
    FilledButton(onPressed: _busy ? null : _keep, child: BusyLabel(widget.label, busy: _busy)),
  ]);
}

/// « Il y a un onglet dédié pour mettre le code de parrainage » (founder, 30 December 2026): in « Compte », until a code is
/// kept or the first ride is paid.
class SponsorCodePage extends StatefulWidget {
  const SponsorCodePage({super.key, required this.login});
  final LoginFlow login;
  @override
  State<SponsorCodePage> createState() => _SponsorCodePageState();
}

class _SponsorCodePageState extends State<SponsorCodePage> {
  ReferralAdvantage? _advantage;
  bool _scanned = false;

  @override
  void initState() {
    super.initState();
    readAdvantage(widget.login).then((advantage) { if (mounted && advantage != null) setState(() => _advantage = advantage); });
    scannedCode().catchError((Object _) => null).then((code) { if (mounted && code != null) setState(() => _scanned = true); });
  }

  @override
  Widget build(BuildContext context) => WakaPage(
    title: tr('Code de mon parrain'),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(_scanned ? tr(_scannedNote) : _advantage == null
          ? tr('Quelqu’un t’a fait découvrir Ouimoon ? Mets son code ici. Cette personne reçoit un bonus sur tes courses, et toi, tu ne paies rien de plus.')
          : tr('Quelqu’un t’a fait découvrir Ouimoon ? Mets son code ici. Cette personne reçoit un bonus sur tes courses, et toi, tu paies moins.')),
      const SizedBox(height: 12),
      if (!_scanned) if (_advantage case final advantage?) ...[AdvantageNote.mine(advantage), const SizedBox(height: 12)],
      Text(tr('À faire avant ta première course ou ton premier voyage : après, le code ne peut plus être ajouté.'),
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
      const SizedBox(height: 20),
      SponsorCodeForm(login: widget.login, label: tr('Enregistrer ce code'), advantage: _advantage, onKept: () {
        unawaited(_settle(widget.login));
        if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.pop(context, true);
      }),
    ]),
  );
}

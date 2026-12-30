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

/// Kept with the account it belongs to: the next person on this phone is asked too.
const _settledKey = 'ouimoon.sponsorSettled';

/// Why a sponsor's code was not kept, in plain words.
String sponsorError(PhotoFailure failure) => switch (failure) {
  PhotoFailure.selfReferral => tr('C’est ton propre code : tu ne peux pas être ton propre parrain.'),
  PhotoFailure.referrerAlreadySet => tr('Un parrain est déjà enregistré. Pour une erreur, contacte l’assistance Ouimoon.'),
  PhotoFailure.mutualReferral => tr('Cette personne est déjà ton filleul : vous ne pouvez pas vous parrainer l’un l’autre.'),
  PhotoFailure.referralWindowClosed => tr('Le parrain ne peut plus être ajouté : il se choisit avant ta première course.'),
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
  } on PhotoProblem {
    // This phone remembers it.
  }
}

Future<void> _settle(LoginFlow login) async {
  final account = login.session?.accountId;
  if (account == null) return;
  // A phone whose storage does not answer never holds a ride back.
  await writePreference(_settledKey, account).timeout(const Duration(seconds: 2)).catchError((Object _) {});
}

Future<bool> _settled(LoginFlow login) async {
  // A phone whose storage does not answer, or fails, never holds a ride back: the server is asked instead.
  final kept = await readPreference(_settledKey).timeout(const Duration(seconds: 2)).then<String?>((kept) => kept, onError: (Object _) => null);
  return kept != null && kept == login.session?.accountId;
}

enum _Answer { kept, later, none }

/// Founder, 30 December 2026: « la question est reposée au moment de prendre sa première course ». Just before the first
/// ride is ordered, and only to somebody who gave no code and did not say « Je n’ai pas de code ». False when the person
/// went back: nothing is ordered. Without an answer from the server, the ride goes on.
Future<bool> sponsorCodeFirst(BuildContext context, LoginFlow login) async {
  if (login.gateway is! SponsorInvitationGateway || await _settled(login)) return true;
  final view = await sponsorInvitation(login).timeout(const Duration(seconds: 3), onTimeout: () => null);
  if (view == null || !context.mounted) return true;
  if (!view.ask) {
    unawaited(_settle(login));
    return true;
  }
  final answer = await showModalBottomSheet<_Answer>(context: context, showDragHandle: true, isScrollControlled: true, useSafeArea: true,
      builder: (_) => _FirstRideSheet(login: login));
  switch (answer) {
    case null:
      return false;
    case _Answer.kept:
      await _settle(login);
    case _Answer.later:
      unawaited(sponsorAnswered(login, 'LATER'));
    case _Answer.none:
      unawaited(sponsorAnswered(login, 'NONE'));
  }
  return true;
}

class _FirstRideSheet extends StatelessWidget {
  const _FirstRideSheet({required this.login});
  final LoginFlow login;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(24, 0, 24, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text(tr('Tu as un code de parrainage ?'), style: theme.textTheme.titleLarge)),
        const SizedBox(height: 8),
        Text(tr('Tu as une minute ? C’est le moment : dès que ta première course est payée, le code ne peut plus être ajouté.')),
        const SizedBox(height: 16),
        SponsorCodeForm(login: login, label: tr('Enregistrer et continuer'), onKept: () => Navigator.pop(context, _Answer.kept)),
        const SizedBox(height: 8),
        TextButton(onPressed: () => Navigator.pop(context, _Answer.later), child: Text(tr('Plus tard'))),
        TextButton(onPressed: () => Navigator.pop(context, _Answer.none), child: Text(tr('Je n’ai pas de code'))),
      ]),
    );
  }
}

/// The box and its button, the same everywhere the sponsor's code is given after the sign-up.
class SponsorCodeForm extends StatefulWidget {
  const SponsorCodeForm({super.key, required this.login, required this.label, required this.onKept});
  final LoginFlow login;
  final String label;
  final VoidCallback onKept;
  @override
  State<SponsorCodeForm> createState() => _SponsorCodeFormState();
}

class _SponsorCodeFormState extends State<SponsorCodeForm> {
  final _code = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _keep() async {
    if (_busy) return;
    final code = cleanCode(_code.text);
    if (!referralCodePattern.hasMatch(code)) {
      setState(() => _error = commercialCodePattern.hasMatch(code)
          ? tr('C’est le code d’un commercial : il s’ajoute à la dernière étape du dossier chauffeur.')
          : tr('Le code compte 8 caractères (lettres et chiffres, sans 0, O, 1 ni I).'));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() { _busy = true; _error = null; });
    try {
      final (session, client) = openSession(widget.login);
      await (widget.login.gateway as ReferralGateway).attachReferrer(session, client, code);
      if (mounted) widget.onKept();
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _error = sponsorError(problem.failure));
    } finally {
      if (mounted) setState(() => _busy = false);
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
      decoration: InputDecoration(labelText: tr('Code de mon parrain'), counterText: '', helperText: tr('Ce choix est définitif.'),
          errorText: _error, errorMaxLines: 4),
    ),
    const SizedBox(height: 12),
    FilledButton(onPressed: _busy ? null : _keep, child: BusyLabel(widget.label, busy: _busy)),
  ]);
}

/// « Il y a un onglet dédié pour mettre le code de parrainage » (founder, 30 December 2026): in « Compte », until a code is
/// kept or the first ride is paid.
class SponsorCodePage extends StatelessWidget {
  const SponsorCodePage({super.key, required this.login});
  final LoginFlow login;

  @override
  Widget build(BuildContext context) => WakaPage(
    title: tr('Code de mon parrain'),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('Quelqu’un t’a fait découvrir Ouimoon ? Mets son code ici. Cette personne reçoit un bonus sur tes courses, et toi, tu ne paies rien de plus.')),
      const SizedBox(height: 12),
      Text(tr('À faire avant ta première course : après, le code ne peut plus être ajouté.'),
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
      const SizedBox(height: 20),
      SponsorCodeForm(login: login, label: tr('Enregistrer ce code'), onKept: () {
        final messenger = ScaffoldMessenger.of(context);
        unawaited(_settle(login));
        Navigator.pop(context, true);
        messenger.showSnackBar(SnackBar(content: Text(tr('Parrain enregistré.'))));
      }),
    ]),
  );
}

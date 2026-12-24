import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/app_variant.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/preference_store.dart';
import '../application/login_flow.dart';
import '../data/commercial_models.dart';
import '../data/login_client.dart';
import '../data/vehicle_photo_models.dart';
import 'account_fields.dart';
import 'invitation_code.dart';

const _waitingKey = 'ouimoon.welcomeWaits';

/// Somebody just signed in on this device: the question may wait for this account. The server knows whether it does.
Future<void> welcomeWaits(bool waits) => writePreference(_waitingKey, waits ? '1' : '');
Future<bool> doesWelcomeWait() async => await readPreference(_waitingKey) == '1';

/// Founder, 24 December 2026: « pendant la premiere ouverture après la création du compte [...] un onglet qui demande
/// comment ils ont entendu parlé de ouimoon et leur donnes un endroit ou mettre le code de son parrain ». Once, for a new
/// account, and never in the way: « Passer » always works, and without an answer from the server the app opens.
class WelcomeQuestion extends StatefulWidget {
  const WelcomeQuestion({super.key, required this.login, required this.waiting, required this.onDone});
  final LoginFlow login;
  /// Shown while the server says whether the question waits.
  final Widget waiting;
  final VoidCallback onDone;
  @override
  State<WelcomeQuestion> createState() => _WelcomeQuestionState();
}

class _WelcomeQuestionState extends State<WelcomeQuestion> {
  WelcomeGateway get _gateway => widget.login.gateway as WelcomeGateway;
  final _code = TextEditingController();
  bool _ready = false, _busy = false;
  String? _source, _error, _codeError;
  /// The code kept already, if a later step fails: never asked for twice.
  String? _kept;

  static List<(String, String)> get _sources => [
    if (appVariant == AppVariant.driver) ('COMMERCIAL', tr('Un commercial Ouimoon')),
    ('FRIEND', tr('Un proche')),
    ('DRIVER', tr('Un chauffeur Ouimoon')),
    ('FLYER', tr('Un flyer ou une affiche')),
    ('SOCIAL', tr('Les réseaux sociaux')),
    ('SEARCH', tr('Une recherche internet')),
    if (appVariant != AppVariant.driver) ('COMMERCIAL', tr('Un commercial Ouimoon')),
    ('OTHER', tr('Autre')),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final (session, client) = openSession(widget.login);
      final view = await _gateway.welcome(session, client).timeout(const Duration(seconds: 5));
      if (!mounted) return;
      if (!view.ask) return _done();
      final scanned = view.codeOpen ? await scannedCode() : null;
      if (!mounted) return;
      setState(() {
        _ready = true;
        if (scanned != null) {
          _code.text = scanned;
          _source = 'COMMERCIAL';
        }
      });
    } on Exception {
      // Asked again at the next opening.
      if (mounted) widget.onDone();
    }
  }

  void _done() {
    unawaited(welcomeWaits(false));
    widget.onDone();
  }

  void _skip() {
    try {
      final (session, client) = openSession(widget.login);
      unawaited(_gateway.answerWelcome(session, client, 'SKIPPED').then<void>((_) {}, onError: (_) {}));
    } on PhotoProblem {
      // Nothing to tell the server without a session.
    }
    _done();
  }

  Future<void> _continue() async {
    if (_busy) return;
    final code = cleanCode(_code.text);
    setState(() { _error = null; _codeError = null; });
    if (code.isNotEmpty && code != _kept && !isInvitationCode(code)) {
      setState(() => _codeError = tr('Un code compte 6 ou 8 caractères (lettres et chiffres, sans 0, O, 1 ni I).'));
      return;
    }
    final commercial = commercialCodePattern.hasMatch(code);
    final source = _source ?? (code.isEmpty ? null : commercial ? 'COMMERCIAL' : 'FRIEND');
    if (source == null) {
      setState(() => _error = tr('Choisis une réponse, ou touche « Passer ».'));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      if (code.isNotEmpty && code != _kept) {
        try {
          if (commercial) {
            if (await keepCommercialCode(context, widget.login, code) == null) return;
          } else {
            final (session, client) = openSession(widget.login);
            await (widget.login.gateway as ReferralGateway).attachReferrer(session, client, code);
          }
          _kept = code;
        } on PhotoProblem catch (problem) {
          if (mounted) setState(() => _codeError = commercial ? commercialCodeError(problem.failure) : _sponsorError(problem.failure));
          return;
        }
      }
      final (session, client) = openSession(widget.login);
      await _gateway.answerWelcome(session, client, source);
      if (mounted) _done();
    } on PhotoProblem {
      if (mounted) setState(() => _error = tr('Ta réponse n’a pas pu être envoyée. Réessaie, ou touche « Passer ».'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _sponsorError(PhotoFailure failure) => switch (failure) {
    PhotoFailure.selfReferral => tr('C’est ton propre code : tu ne peux pas être ton propre parrain.'),
    PhotoFailure.referrerAlreadySet => tr('Un parrain est déjà enregistré. Pour une erreur, contacte l’assistance Ouimoon.'),
    PhotoFailure.mutualReferral => tr('Cette personne est déjà ton filleul : vous ne pouvez pas vous parrainer l’un l’autre.'),
    PhotoFailure.referralWindowClosed => tr('Le parrain ne peut plus être ajouté : il se choisit avant ta première course.'),
    _ => commercialCodeError(failure),
  };

  @override
  Widget build(BuildContext context) {
    if (!_ready) return widget.waiting;
    final theme = Theme.of(context);
    return PopScope(canPop: false, child: Scaffold(body: SafeArea(child: LayoutBuilder(builder: (context, box) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
      child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 480, minHeight: (box.maxHeight - 56).clamp(0, double.infinity)),
        child: IntrinsicHeight(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text(tr('Comment as-tu connu Ouimoon ?'),
              style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700))),
          const SizedBox(height: 20),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (value, label) in _sources) ChoiceChip(
              key: ValueKey('source-$value'),
              label: Text(label),
              selected: _source == value,
              onSelected: _busy ? null : (on) => setState(() { _source = on ? value : null; _error = null; }),
            ),
          ]),
          const SizedBox(height: 28),
          Text(tr('On t’a donné un code ?'), style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          TextField(
            key: const Key('invitation-code'),
            controller: _code,
            readOnly: _busy,
            maxLength: 12,
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) { if (_codeError != null) setState(() => _codeError = null); },
            onSubmitted: (_) => _continue(),
            decoration: InputDecoration(labelText: tr('Code de ton parrain ou de ton commercial'), counterText: '',
                helperText: tr('Facultatif. Ce choix est définitif.'), helperMaxLines: 2, errorText: _codeError, errorMaxLines: 3),
          ),
          const Spacer(),
          const SizedBox(height: 24),
          if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Semantics(liveRegion: true,
              child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)))),
          FilledButton(onPressed: _busy ? null : _continue, child: BusyLabel(tr('Continuer'), busy: _busy)),
          const SizedBox(height: 8),
          TextButton(onPressed: _busy ? null : _skip, child: Text(tr('Passer'))),
        ])),
      )),
    )))));
  }
}

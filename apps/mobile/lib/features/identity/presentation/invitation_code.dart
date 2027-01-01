import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/platform/address_code.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/preference_store.dart';
import '../application/login_flow.dart';
import '../data/commercial_models.dart';
import '../data/login_client.dart';
import '../data/login_models.dart';
import '../data/referral_models.dart';
import '../data/vehicle_photo_models.dart';
import '../data/examiner_client.dart' show refusedSession;

const _codeKey = 'ouimoon.commercialCode', _sponsorKey = 'ouimoon.sponsorCode';

/// The commercial's QR code, or the link a sponsor shares, opens the website with a code: kept on this device until it is
/// used, so that signing up and coming back later never lose it. Each in its own place: one never erases the other.
Future<void> keepCodeFromAddress() async {
  final code = takeCodeFromAddress();
  if (code != null) await writePreference(referralCodePattern.hasMatch(code) ? _sponsorKey : _codeKey, code);
}

Future<String?> scannedCode() async {
  // A phone whose storage does not answer never holds a screen back.
  final code = await readPreference(_codeKey).timeout(const Duration(seconds: 2), onTimeout: () => null);
  return code != null && commercialCodePattern.hasMatch(code) ? code : null;
}

/// The code of the sponsor whose link opened the website: typed in the box for the person, who still says yes.
Future<String?> sponsorCodeFromLink() async {
  final code = await readPreference(_sponsorKey).timeout(const Duration(seconds: 2), onTimeout: () => null)
      .then<String?>((kept) => kept, onError: (Object _) => null);
  return code != null && referralCodePattern.hasMatch(code) ? code : null;
}

/// Kept for good, or refused by the person: never proposed again on this device.
void forgetSponsorCode() => unawaited(writePreference(_sponsorKey, '').catchError((Object _) {}));

/// Nobody waits for it: a phone whose storage does not answer must still sign out, and still show what was sent.
void forgetScannedCode() => unawaited(writePreference(_codeKey, '').catchError((Object _) {}));

/// What was typed, without the spaces and dashes people add.
String cleanCode(String typed) => typed.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();

String _cityName(String city) => switch (city) { 'YAOUNDE' => 'Yaoundé', 'DOUALA' => 'Douala', _ => '' };

/// Why a commercial's code was not kept, in plain words.
String commercialCodeError(PhotoFailure failure) => switch (failure) {
  PhotoFailure.codeNotRecognized => tr('Ce code n’est pas reconnu. Vérifie-le auprès de la personne qui te l’a donné.'),
  PhotoFailure.referrerAlreadySet => tr('Un autre commercial est déjà enregistré pour ton compte. Il ne peut plus changer.'),
  PhotoFailure.referralWindowClosed => tr('Trop tard : ce code s’ajoute avant l’envoi du dossier chauffeur.'),
  PhotoFailure.tooManyAttempts => tr('Trop de codes non reconnus. Réessaie dans 24 heures.'),
  PhotoFailure.denied => refusedSession(),
  PhotoFailure.unavailable => tr('Service indisponible. Réessaie plus tard.'),
  PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie : le même code ne crée pas de doublon.'),
  _ => tr('La réponse n’a pas pu être vérifiée. Réessaie.'),
};

(LoginSession, String) openSession(LoginFlow login) {
  final session = login.session, client = login.clientInstance;
  if (!login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.denied);
  return (session, client);
}

/// Shows whose code it is, then keeps it once the person said yes: nobody can correct it afterwards (founder, 24 December
/// 2026). Null when the person said no. Throws [PhotoProblem].
Future<String?> keepCommercialCode(BuildContext context, LoginFlow login, String code) async {
  final gateway = login.gateway as WelcomeGateway;
  final (session, client) = openSession(login);
  final who = await gateway.lookCommercial(session, client, code);
  if (!context.mounted) return null;
  final city = _cityName(who.city);
  final yes = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
    title: Text(tr('C’est bien ton commercial ?')),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(city.isEmpty ? who.name : '${who.name} · $city', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      Text(tr('Une fois enregistré, il ne peut plus être changé.')),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Non, corriger'))),
      FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Oui, enregistrer'))),
    ],
  ));
  if (yes != true) return null;
  final name = await gateway.attachCommercial(session, client, code);
  forgetScannedCode();
  return name;
}

/// « Code de ton commercial », at the last step of the driver's file: the last moment to give it. Nothing is shown when no
/// code can be given any more. When the server cannot say, the box is there all the same and the server decides.
class CommercialCodeCard extends StatefulWidget {
  const CommercialCodeCard({super.key, required this.login});
  final LoginFlow login;
  @override
  State<CommercialCodeCard> createState() => CommercialCodeCardState();
}

class CommercialCodeCardState extends State<CommercialCodeCard> {
  final _code = TextEditingController();
  WelcomeView? _view;
  String? _name, _error, _refused;
  bool _busy = false;
  late final Future<void> _loaded;

  @override
  void initState() {
    super.initState();
    _loaded = _load();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    var view = const WelcomeView(ask: false, codeOpen: true);
    try {
      final (session, client) = openSession(widget.login);
      view = await (widget.login.gateway as WelcomeGateway).welcome(session, client);
    } on PhotoProblem {
      // Not known: a code already scanned must not be lost for that, so the box shows and the server decides.
    }
    final scanned = view.codeOpen ? await scannedCode() : null;
    if (!mounted) return;
    setState(() {
      _view = view;
      _name = view.commercial;
      if (scanned != null && _code.text.isEmpty) _code.text = scanned;
    });
  }

  /// A code typed and not yet kept is kept before the file leaves; false: it was refused, and the file waits. A slow answer
  /// is waited for: after the sending, the scanned code could never be given again.
  Future<bool> keepTyped() async {
    await _loaded;
    if (!mounted) return false;
    if (_view?.codeOpen != true || _name != null || _code.text.trim().isEmpty) return true;
    if (_busy) return false;
    final code = cleanCode(_code.text);
    if (!commercialCodePattern.hasMatch(code)) {
      setState(() => _error = tr('Le code d’un commercial compte 6 caractères (lettres et chiffres). Efface-le si tu n’en as pas.'));
      return false;
    }
    // The same refused code again would use up one more of the day's five tries.
    if (code == _refused) {
      setState(() => _error = _hint(PhotoFailure.codeNotRecognized));
      return false;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final name = await keepCommercialCode(context, widget.login, code);
      if (mounted && name != null) setState(() => _name = name);
      return name != null;
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.codeNotRecognized) _refused = code;
      if (mounted) setState(() => _error = _hint(problem.failure));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The way out goes with the refusal: a code is never required.
  String _hint(PhotoFailure failure) => switch (failure) {
    PhotoFailure.codeNotRecognized || PhotoFailure.referralWindowClosed || PhotoFailure.referrerAlreadySet || PhotoFailure.tooManyAttempts =>
        '${commercialCodeError(failure)} ${tr('Pour envoyer sans code, vide la case.')}',
    _ => commercialCodeError(failure),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_name != null) {
      return Padding(padding: const EdgeInsets.only(top: 20), child: Row(children: [
        Icon(Icons.how_to_reg_outlined, color: theme.colorScheme.primary),
        const SizedBox(width: 12),
        Expanded(child: Semantics(liveRegion: true, child: Text(tr('Inscrit avec {name}', {'name': _name!}), style: theme.textTheme.bodyLarge))),
      ]));
    }
    if (_view?.codeOpen != true) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.only(top: 24), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('Un commercial Ouimoon t’a aidé ?'), style: theme.textTheme.titleMedium),
      const SizedBox(height: 8),
      TextField(
        key: const Key('commercial-code'),
        controller: _code,
        readOnly: _busy,
        maxLength: 12,
        autocorrect: false,
        textCapitalization: TextCapitalization.characters,
        onChanged: (_) { if (_error != null) setState(() => _error = null); },
        decoration: InputDecoration(labelText: tr('Code de ton commercial'), counterText: '', errorText: _error, errorMaxLines: 5,
            helperText: tr('Facultatif. Il ne pourra plus être ajouté après l’envoi.'), helperMaxLines: 2),
      ),
      const SizedBox(height: 8),
      OutlinedButton(onPressed: _busy ? null : () { if (_code.text.trim().isNotEmpty) keepTyped(); }, child: Text(tr('Enregistrer ce code'))),
    ]));
  }
}

/// Any code typed at the welcome question: a sponsor's (eight characters) or a commercial's (six).
bool isInvitationCode(String code) => commercialCodePattern.hasMatch(code) || referralCodePattern.hasMatch(code);

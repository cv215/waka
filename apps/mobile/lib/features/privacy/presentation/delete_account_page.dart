import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/presentation/waka_page.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/account_deletion_models.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../../core/presentation/language_choice.dart';

String _day(DateTime at) {
  final l = at.toLocal();
  return '${l.day} ${monthName(l.month)} ${l.year}';
}

/// « 1 900 F ».
String _francs(int amount) {
  final digits = amount.toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write('\u202f');
    out.write(digits[i]);
  }
  return '$out F';
}

/// What to finish first, in the person's words.
String blockerText(String blocker, AccountDeletionCheck? check) => switch (blocker) {
  'STAFF' => tr('Tu fais partie de l’équipe Ouimoon. Demande au fondateur de retirer tes accès à l’administration, puis reviens ici.'),
  'RIDE_IN_PROGRESS' => tr('Une course est en cours ou en recherche. Termine-la ou annule-la d’abord.'),
  'VOYAGE_AHEAD' => tr('Tu as un voyage à venir, réservé ou publié, ou une place payée pas encore réglée. Annule-le, ou attends qu’il soit passé et réglé.'),
  'PAYMENT_IN_PROGRESS' => tr('Un paiement ou un retrait est en cours. Attends qu’il soit terminé (quelques minutes), puis reviens ici.'),
  // A client's credit or a driver's earnings below zero: each way back to zero is named, so the words fit both.
  'DEBT_TO_SETTLE' => tr('Ton solde Ouimoon est négatif : il doit d’abord revenir à zéro. Une recharge remet ton crédit à zéro ; si tu es chauffeur, tes prochaines courses remboursent tes gains. Le détail est dans « Mon argent ».'),
  // A driver only: a client who deletes during a dispute simply gives it up.
  'PAYMENT_DISPUTE_OPEN' => tr('Un client conteste le paiement d’un de tes trajets : attends la décision du service client, puis reviens ici.'),
  'MONEY_TO_WITHDRAW' => tr('Il te reste {v1} sur ton compte. Retire-les d’abord depuis ton portefeuille ({v2} minimum, plus les frais), puis reviens ici.', {'v1': _francs(check?.leftXaf ?? 0), 'v2': _francs(check?.withdrawFirstXaf ?? 2000)}),
  'NO_EMAIL' => tr('Ton compte n’a pas d’adresse e-mail pour recevoir le code de confirmation. Demande la fermeture à l’équipe Ouimoon ci-dessous.'),
  'RENOUNCE_REQUIRED' => tr('Ton solde a changé. Vérifie le nouveau montant, coche la case si tu y renonces, puis confirme de nouveau.'),
  // A blocker a newer server added: the page keeps working and says it in general words.
  _ => tr('Une opération en cours sur ton compte empêche encore sa suppression. Réessaie plus tard ou écris au service client.'),
};

/// « Supprimer mon compte » (simulation of 5 December 2026, blocker B2; Google Play asks for it in the app). The account
/// is closed at once and erased after the delay; signing in again before cancels it. A code sent to the account's
/// address confirms it, so a phone left open is not enough to delete someone's account.
class DeleteAccountPage extends StatefulWidget {
  const DeleteAccountPage({super.key, required this.login});
  final LoginFlow login;
  @override
  State<DeleteAccountPage> createState() => _DeleteAccountPageState();
}

class _DeleteAccountPageState extends State<DeleteAccountPage> {
  late final AccountDeletionGateway _gateway = widget.login.gateway as AccountDeletionGateway;
  final _code = TextEditingController();
  AccountDeletionCheck? _check;
  String? _codeId, _blocker, _error;
  bool _busy = false, _renounce = false, _uncertain = false, _teamAsked = false, _gone = false;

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

  (LoginSession, String)? get _context {
    final session = widget.login.session, client = widget.login.clientInstance;
    return session == null || client == null ? null : (session, client);
  }

  Future<void> _step(Future<void> Function((LoginSession, String) context) action) async {
    final context = _context;
    if (_busy || _gone) return;
    if (context == null) {
      setState(() => _error = tr('La session est refusée. Reconnecte-toi.'));
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      await action(context);
    } on PhotoProblem catch (problem) {
      await _failed(problem, context);
    } on FormatException {
      _error = tr('La réponse n’a pas pu être vérifiée. Réessaie.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() => _step((c) async {
    final check = await _gateway.deletionCheck(c.$1, c.$2);
    _check = check;
    _blocker = check.blocker;
  });

  Future<void> _sendCode() => _step((c) async {
    _codeId = await _gateway.requestDeletionCode(c.$1, c.$2);
    _code.clear();
  });

  Future<void> _confirm() => _step((c) async {
    final codeId = _codeId;
    if (codeId == null || !isEmailCode(_code.text)) {
      _error = tr('Saisis les 6 chiffres reçus par e-mail.');
      return;
    }
    // The exact amount shown and accepted: the server refuses if the balance changed in between.
    final check = _check;
    final renounceXaf = check != null && check.renounceNeeded && _renounce ? check.leftXaf : 0;
    final due = await _gateway.confirmDeletion(c.$1, c.$2, codeId, _code.text, renounceXaf);
    await _closed(tr('Ton compte est fermé. Il sera supprimé pour de bon le {v1}. Tu changes d’avis ? Reconnecte-toi avant cette date : la suppression est annulée.', {'v1': _day(due)}));
  });

  Future<void> _askTeam() => _step((c) async {
    final Object privacy = widget.login.gateway; // a PrivacyGateway is not a LoginGateway: test it as an Object
    if (privacy is! PrivacyGateway) throw const PhotoProblem(PhotoFailure.unavailable);
    await privacy.requestPrivacy(c.$1, c.$2, randomLoginId(), 'deletion', null);
    _teamAsked = true;
  });

  Future<void> _failed(PhotoProblem problem, (LoginSession, String) context) async {
    final code = problem.code;
    if (problem.failure == PhotoFailure.denied && _uncertain) {
      // The answer of the confirmation was lost and the session now fails: the account was closed.
      await _closed(tr('Ton compte est fermé : la session ne fonctionne plus. Pour annuler la suppression, reconnecte-toi dans les 30 jours.'));
      return;
    }
    // A blocker of a newer server comes as a refusal (409) with a name of the same shape: it is one too.
    if (code != null &&
        (accountDeletionBlockers.contains(code) || (problem.failure == PhotoFailure.notEditable && isDeletionBlocker(code)))) {
      _blocker = code;
      if (code == 'NO_EMAIL') return;
      if (code == 'RENOUNCE_REQUIRED') {
        // The balance changed since it was shown: the new amount is shown, unticked; the code stays valid.
        _renounce = false;
        try { _check = await _gateway.deletionCheck(context.$1, context.$2); _blocker = _check!.blocker ?? code; } on Exception { /* keeps the code */ }
        if (_blocker != code) _codeId = null;
        return;
      }
      _codeId = null;
      try { _check = await _gateway.deletionCheck(context.$1, context.$2); _blocker = _check!.blocker; } on Exception { /* keeps the code */ }
      return;
    }
    if (problem.failure == PhotoFailure.uncertain && _codeId != null) _uncertain = true;
    _error = switch (problem.failure) {
      PhotoFailure.wrongCode => tr('Code incorrect ou expiré. Vérifie l’e-mail, ou demande un nouveau code.'),
      PhotoFailure.tooManyAttempts => tooManyRequestsText(problem.retryAfter, tr('Trop d’essais. Réessaie dans 15 minutes.')),
      PhotoFailure.denied => tr('La session est refusée. Reconnecte-toi.'),
      PhotoFailure.unavailable => tr('L’envoi des e-mails ou le service est momentanément indisponible. Réessaie plus tard.'),
      PhotoFailure.uncertain => _codeId == null
          ? tr('La réponse n’est pas arrivée. Réessaie.')
          : tr('La réponse n’est pas arrivée. Réessaie avec le même code : si ton compte est déjà fermé, tu seras simplement déconnecté.'),
      _ => tr('Cette action n’est pas possible maintenant. Réessaie.'),
    };
  }

  Future<void> _closed(String message) async {
    _gone = true;
    await widget.login.accountClosed(message);
    if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final check = _check;
    final days = check?.delayDays ?? 30;
    final blocked = _blocker != null && _blocker != 'RENOUNCE_REQUIRED';
    final needsRenounce = check?.renounceNeeded ?? false;
    final destructive = FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError);
    return WakaPage(
      busy: _busy,
      title: tr('Supprimer mon compte'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('Ce qui se passe'), style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(tr('Ton compte est fermé tout de suite : tu es déconnecté sur tous tes téléphones et tu ne reçois plus rien. Il est supprimé pour de bon dans {days} jours. Tu changes d’avis ? Reconnecte-toi avant : la suppression est annulée.', {'days': days})),
        const SizedBox(height: 12),
        Text(tr('Ce qui est gardé'), style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(tr('Sans ton nom ni ton adresse e-mail : les paiements et les écritures comptables, tes courses et tes voyages (dates, lieux de départ et d’arrivée) et les messages de tes signalements. Si tu es chauffeur, ton dossier chauffeur (pièces et photos) reste dans un espace privé et n’est plus utilisé.')),
        const SizedBox(height: 20),
        if (check == null && _busy) const WakaLoading(),
        if (check == null && !_busy && _error != null)
          OutlinedButton(onPressed: _load, child: Text(tr('Réessayer'))),
        if (blocked) ...[
          Semantics(liveRegion: true, child: Text(blockerText(_blocker!, check), style: theme.textTheme.bodyLarge)),
          if (_blocker == 'NO_EMAIL') ...[
            const SizedBox(height: 12),
            if (_teamAsked)
              Text(tr('Demande envoyée à l’équipe Ouimoon. Ton compte sera fermé dès qu’elle l’aura traitée.'))
            else
              OutlinedButton(onPressed: _busy ? null : _askTeam, child: Text(tr('Demander la fermeture à l’équipe'))),
          ] else ...[
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _busy ? null : _load, child: Text(tr('Vérifier de nouveau'))),
          ],
        ],
        if (check != null && !blocked) ...[
          if (needsRenounce) ...[
            Text(tr('Il te reste {left} ({detail}). C’est trop peu pour un retrait ({minimum} minimum, plus les frais) : pour supprimer ton compte, tu dois y renoncer.', {
              'left': _francs(check.leftXaf),
              'detail': [
                if (check.creditXaf > 0) tr('crédit {v1}', {'v1': _francs(check.creditXaf)}),
                if (check.earningsXaf > 0) tr('gains {v1}', {'v1': _francs(check.earningsXaf)}),
              ].join(', '),
              'minimum': _francs(check.withdrawFirstXaf),
            })),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _renounce,
              onChanged: _busy ? null : (value) => setState(() { _renounce = value ?? false; if (_blocker == 'RENOUNCE_REQUIRED') _blocker = null; }),
              title: Text(tr('Je renonce à ces {v1}', {'v1': _francs(check.leftXaf)})),
            ),
            if (_blocker == 'RENOUNCE_REQUIRED') Text(blockerText('RENOUNCE_REQUIRED', check), style: TextStyle(color: scheme.error)),
            const SizedBox(height: 8),
          ],
          if (_codeId == null)
            FilledButton(
              onPressed: _busy || (needsRenounce && !_renounce) ? null : _sendCode,
              child: Text(tr('Recevoir le code par e-mail')),
            )
          else ...[
            Text(tr('Un code à 6 chiffres vient d’être envoyé à l’adresse e-mail de ton compte. Il est valable 15 minutes.')),
            const SizedBox(height: 8),
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              decoration: InputDecoration(labelText: tr('Code reçu par e-mail')),
              onSubmitted: (_) => _confirm(),
            ),
            const SizedBox(height: 12),
            FilledButton(
              style: destructive,
              onPressed: _busy || (needsRenounce && !_renounce) ? null : _confirm,
              child: Text(tr('Supprimer mon compte')),
            ),
            TextButton(onPressed: _busy ? null : _sendCode, child: Text(tr('Renvoyer un code'))),
            const SizedBox(height: 12),
            Text(tr('Tu ne reçois pas le code ?'), style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            if (_teamAsked)
              Text(tr('Demande envoyée à l’équipe Ouimoon. Elle te répond à l’adresse de ton compte, puis ferme le compte.'))
            else
              OutlinedButton(onPressed: _busy ? null : _askTeam, child: Text(tr('Demander la fermeture à l’équipe'))),
          ],
        ],
        if (_error != null) Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: scheme.error))),
        ),
      ]),
    );
  }
}

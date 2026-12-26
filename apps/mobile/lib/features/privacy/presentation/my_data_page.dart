import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/presentation/waka_page.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/privacy_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../application/my_data_flow.dart';
import 'delete_account_page.dart';
import '../../../core/presentation/language_choice.dart';
import '../../identity/data/examiner_client.dart' show refusedSession;

Map<String, String> get _typeLabels => {
  'driver_application': tr('Candidature chauffeur'),
  'privacy_request': tr('Demande sur mes données'),
  'quote': tr('Prix demandé'),
};
Map<String, String> get _stateLabels => {
  'draft': tr('brouillon'),
  'submitted': tr('envoyée à l’examen'),
  'correction_requested': tr('correction demandée'),
  'refused': tr('refusée'),
  'approved': tr('approuvée'),
  'received': tr('reçue'),
  'valid': tr('encore valable'),
  'expired': tr('plus valable'),
  // Founder, 22 December 2026: these three were shown as the server writes them, in English.
  'closed': tr('traitée'),
  'replaced': tr('remplacée par une plus récente'),
  'withdrawn': tr('autorisation retirée'),
};

/// « 1 nov. à 08:00 ».
String _when(DateTime at) {
  final l = at.toLocal();
  return tr('{day} {month} à {time}', {'day': l.day, 'month': monthName(l.month, short: true),
      'time': '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}'});
}

/// « Mes données » : ask for one's data, delete one's account (5 December 2026, blocker B2), and see one's own activity.
class MyDataPage extends StatefulWidget {
  const MyDataPage({super.key, required this.login});
  final LoginFlow login;
  @override
  State<MyDataPage> createState() => _MyDataPageState();
}

class _MyDataPageState extends State<MyDataPage> {
  late final MyDataFlow _flow = MyDataFlow(widget.login, widget.login.gateway as PrivacyGateway);
  final _details = TextEditingController();

  @override
  void initState() {
    super.initState();
    _flow.refresh();
  }

  @override
  void dispose() {
    _flow.dispose();
    _details.dispose();
    super.dispose();
  }

  Future<void> _ask(String kind) async {
    await _flow.request(kind, _details.text);
    if (mounted && _flow.failure == null) _details.clear();
  }

  String? get _error => switch (_flow.failure) {
    null => null,
    PhotoFailure.denied => refusedSession(),
    PhotoFailure.keyReused => tr('Cette demande ne correspond plus au serveur. Recommence.'),
    PhotoFailure.unavailable => tr('Ce service est momentanément indisponible. Réessaie plus tard.'),
    PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie : la même demande sera renvoyée, sans doublon.'),
    PhotoFailure.invalidResponse => tr('La réponse n’a pas pu être vérifiée. Vérifie le texte saisi puis réessaie.'),
    _ => tr('Cette action n’est pas possible maintenant.'),
  };

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _flow,
    builder: (context, _) {
      final last = _flow.lastRequest;
      final items = _flow.items;
      return WakaPage(
        busy: _flow.busy,
        title: tr('Mes données'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('Tu peux demander une copie de tes données : Ouimoon te répondra après examen. Tu peux aussi supprimer ton compte.')),
          const SizedBox(height: 12),
          TextField(
            controller: _details,
            maxLength: 500,
            maxLines: 3,
            decoration: InputDecoration(labelText: tr('Précision (facultatif)')),
          ),
          const SizedBox(height: 8),
          FilledButton.tonal(onPressed: _flow.busy ? null : () => _ask('access'), child: Text(tr('Demander mes données'))),
          const SizedBox(height: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: _flow.busy || widget.login.gateway is! AccountDeletionGateway ? null : () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => DeleteAccountPage(login: widget.login))),
            child: Text(tr('Supprimer mon compte')),
          ),
          if (_flow.pendingKind != null && _flow.failure == PhotoFailure.uncertain)
            TextButton(onPressed: _flow.busy ? null : _flow.retry, child: Text(tr('Réessayer l’envoi'))),
          if (last != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(liveRegion: true, child: Text(last.created
                  ? (last.kind == 'access' ? tr('Demande d’accès reçue. Rien n’a encore été supprimé.')
                      : tr('Demande de suppression reçue. Rien n’a encore été supprimé.'))
                  : (last.kind == 'access' ? tr('Une demande d’accès est déjà en cours : elle est conservée.')
                      : tr('Une demande de suppression est déjà en cours : elle est conservée.')))),
            ),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!)),
          const Divider(height: 32),
          Row(children: [
            Expanded(child: Text(tr('Tes demandes'), style: Theme.of(context).textTheme.titleLarge)),
            IconButton(tooltip: tr('Actualiser'), onPressed: _flow.busy ? null : _flow.refresh, icon: const Icon(Icons.refresh)),
          ]),
          // Only these three: the rides, the payments and the rest come with « Demander mes données ».
          Text(tr('Ton dossier chauffeur, tes demandes sur tes données et les prix demandés pour une course. Tes courses sont dans « Activité ».'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          if (items == null) _flow.busy ? const WakaLoading() : Text(tr('Tes demandes n’ont pas pu être lues : touche l’icône Actualiser pour réessayer.')),
          if (items != null && items.isEmpty) Text(tr('Aucune demande pour l’instant.')),
          for (final item in items ?? const <ActivityItem>[])
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_typeLabels[item.objectType] ?? item.objectType),
              // A state this version does not know is left out, never shown as the server writes it.
              subtitle: Text([?_stateLabels[item.state], _when(item.at)].join(' · ')),
            ),
          if (_flow.hasMore)
            TextButton(onPressed: _flow.busy ? null : _flow.more, child: Text(tr('Voir plus'))),
          // Asked by the WAKA team to give someone a function in the administration (never a secret).
          if (widget.login.session != null) ...[
            const Divider(height: 32),
            Text(tr('Identifiant de ton compte'), style: Theme.of(context).textTheme.titleMedium),
            Row(children: [
              Expanded(child: SelectableText(widget.login.session!.accountId)),
              IconButton(
                tooltip: tr('Copier l’identifiant'),
                icon: const Icon(Icons.copy),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: widget.login.session!.accountId));
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('Identifiant copié.'))));
                },
              ),
            ]),
          ],
        ]),
      );
    },
  );
}

import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'models.dart';
import 'statistics_reset.dart' show doualaMoment;

String _people(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ' ');

/// Founder, 18 December 2026 (« tu arrives à reconnaître les téléphones sur lesquels chacun ouvre l'app ? », then « Oui,
/// le type seulement » and « Totaux + recherche »): the people of the 30 days by kind of device, for everyone who reads
/// the statistics; and, for the super administrator only, the kinds of one account found by its address.
class DeviceKindsSection extends StatefulWidget {
  const DeviceKindsSection({super.key, required this.session});
  final AgentSession session;
  @override
  State<DeviceKindsSection> createState() => DeviceKindsSectionState();
}

class DeviceKindsSectionState extends State<DeviceKindsSection> {
  DeviceTotals? _view;
  String? _message;
  bool _loading = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (_loading) return;
    setState(() { _loading = true; _message = null; });
    try {
      final view = await s.api.deviceTotals(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() => _view = view);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) {
        setState(() => _message = problem is ApiProblem && problem.code == 'RATE_LIMITED'
            ? 'Une lecture toutes les 5 secondes au plus. Réessaie dans un instant.' : messageFor(problem));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final view = _view;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text('Appareils utilisés', style: text.titleLarge)),
      const SizedBox(height: 6),
      Text('30 derniers jours · Lectures journalisées. Aucun modèle, numéro ou emplacement conservé.', style: text.bodySmall),
      const SizedBox(height: 8),
      if (_message != null) ...[
        Semantics(liveRegion: true, child: Text(_message!)),
        const SizedBox(height: 8),
        AdminActions(children: [
          OutlinedButton.icon(onPressed: _loading ? null : load, icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
        ]),
      ]
      else if (view == null) const LinearProgressIndicator(minHeight: 2)
      else _Kinds(view: view),
      const AdminHelp(title: 'Comment sont comptés les appareils ?', child: Text(
          'Chaque personne compte pour chaque type d’appareil utilisé pour ouvrir Ouimoon, une seule fois dans le total.')),
      if (s.canManageGrants) ...[const SizedBox(height: 12), DeviceSearchCard(session: s)],
    ]);
  }
}

class _Kinds extends StatelessWidget {
  const _Kinds({required this.view});
  final DeviceTotals view;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final most = view.kinds.fold(0, (n, k) => k.people > n ? k.people : n);
    Widget row(String label, int people, {bool total = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Text(label, style: total ? text.titleSmall : text.bodyMedium)),
          const SizedBox(width: 12),
          Text(_people(people), style: (total ? text.titleSmall : text.bodyMedium)
              ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
        if (!total) ...[
          const SizedBox(height: 4),
          // The bar repeats the number: never the only way to read it.
          ExcludeSemantics(child: ClipRRect(borderRadius: BorderRadius.circular(2), child: LinearProgressIndicator(
            value: most == 0 ? 0 : people / most, minHeight: 4, color: AdminColors.ink,
            backgroundColor: AdminColors.ink.withValues(alpha: 0.08)))),
        ],
      ]),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final k in view.kinds) row(k.label, k.people),
      const Divider(height: 20),
      row('Personnes en tout', view.people, total: true),
      const SizedBox(height: 4),
      Text('${doualaMoment(view.generatedAt)} (Douala) · Suivi depuis le 18 décembre 2026.',
          style: text.bodySmall?.copyWith(color: AdminColors.mute)),
    ]);
  }
}

/// HABILITATIONS only (the server checks it again): one account's kinds of device, found by its e-mail address.
class DeviceSearchCard extends StatefulWidget {
  const DeviceSearchCard({super.key, required this.session});
  final AgentSession session;
  @override
  State<DeviceSearchCard> createState() => _DeviceSearchCardState();
}

class _DeviceSearchCardState extends State<DeviceSearchCard> {
  final _email = TextEditingController();
  DeviceSearch? _result;
  String? _message;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; _result = null; });
    try {
      final result = await s.api.searchDevices(s.client!, s.clientRef, s.admin!, _email.text);
      if (mounted) setState(() => _result = result);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) {
        setState(() => _message = switch (problem) {
          ApiProblem(status: 400) => 'Écris une adresse e-mail complète, par exemple paul.etoa@gmail.com.',
          ApiProblem(code: 'RATE_LIMITED') => '30 recherches par heure au plus. Réessaie plus tard.',
          _ => messageFor(problem),
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final result = _result;
    return DecoratedBox(
      decoration: BoxDecoration(border: Border.all(color: AdminColors.ink.withValues(alpha: 0.14)), borderRadius: BorderRadius.circular(12)),
      child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text('Retrouver les appareils d’un compte', style: text.titleMedium)),
        const SizedBox(height: 4),
        Text('Super administrateur · 30 recherches par heure. Recherches journalisées sans l’adresse.', style: text.bodySmall),
        const SizedBox(height: 12),
        TextField(
            key: const Key('device-search-email'),
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            enableSuggestions: false,
            maxLength: 254,
            decoration: const InputDecoration(labelText: 'Adresse e-mail du compte', counterText: ''),
            onSubmitted: (_) => _search(),
        ),
        const SizedBox(height: 8),
        AdminActions(children: [
          FilledButton.icon(key: const Key('device-search'), onPressed: _busy ? null : _search,
              icon: const Icon(Icons.search), label: Text(_busy ? 'Recherche…' : 'Chercher')),
        ]),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(_message!))),
        if (result != null) Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true, child: !result.found
            ? const Text('Aucun compte ouvert avec cette adresse.')
            : result.devices.isEmpty
                ? const Text('Ce compte n’a enregistré aucun appareil depuis la mise à jour du 18 décembre 2026.')
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (final d in result.devices) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text.rich(TextSpan(children: [
                      TextSpan(text: d.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                      TextSpan(text: ' : dernière ouverture le ${doualaMoment(d.lastOpenedAt)}, heure de Douala.'),
                    ]))),
                  ]))),
      ])),
    );
  }
}

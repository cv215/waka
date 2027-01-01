import 'package:flutter/material.dart';

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'assistance_pages.dart' show reasonDecoration;
import 'email_budget_page.dart' show doualaMoment;
import 'finance_page.dart' show francs;
import 'incident_context_page.dart';
import 'models.dart';

/// K116: the one word the client chose; it is all the driver reads too.
const lostObjectLabels = {'phone': 'Téléphone', 'bag': 'Sac', 'wallet': 'Portefeuille', 'keys': 'Clés', 'papers': 'Papiers', 'clothes': 'Vêtement',
  'other': 'Autre objet'};

/// Where a return stands, in the words of the person who follows it.
const returnStateLabels = {
  'asked': 'Le chauffeur n’a pas répondu', 'found': 'Objet retrouvé, le client choisit le lieu', 'not_found': 'Le chauffeur ne l’a pas trouvé',
  'priced': 'Prix donné, pas encore payé', 'paid': 'Payé, le chauffeur va partir', 'on_way': 'Le chauffeur est en route', 'arrived': 'Le chauffeur est sur place',
  'disputed': 'À décider', 'delivered': 'Terminé, chauffeur payé', 'refunded': 'Terminé, client remboursé', 'cancelled': 'Arrêté avant le paiement',
};
const _disputes = {
  'client_absent': 'Le chauffeur dit que le client n’est pas venu.', 'driver_problem': 'Le chauffeur signale un problème.',
  'client_problem': 'Le client signale un problème.', 'code_locked': 'Dix codes faux : le code ne termine plus ce retour.',
  'danger': 'Un danger a été signalé pendant ce retour.',
};
const _ends = {'code': 'Le client a donné son code.', 'client': 'Le client y a renoncé.', 'driver': 'Le chauffeur a renoncé avant de partir.',
  'assistance': 'Réglé par l’assistance.', 'time': 'Trente jours sans paiement.', 'danger': 'Arrêté : un danger a été signalé entre les deux.',
  'account_closed': 'L’un des deux comptes est fermé.'};
const _answeredBy = {'driver': 'du chauffeur', 'assistance': 'de l’assistance'};

/// The paid return of something forgotten, as ASSISTANCE follows it: never where anybody is, the code, or who the two are.
class AdminReturn {
  const AdminReturn({required this.returnId, required this.incidentId, required this.reservationKind, required this.reservationId, required this.state,
      required this.dangerReported, required this.waits, required this.decidable, required this.askedAt, required this.changedAt, this.object,
      this.answeredAt, this.answeredBy, this.distanceMetres, this.minutes, this.priceXaf, this.driverXaf, this.commissionXaf, this.priceExpiresAt,
      this.paidAt, this.leftAt, this.arrivedAt, this.endedAt, this.arrivedMetres, this.placesUsedUp = false, this.codeFailures = 0, this.disputeReason, this.endReason});
  final String returnId, incidentId, reservationKind, reservationId, state;
  final String? object, answeredBy, disputeReason, endReason;
  final bool dangerReported, waits, decidable, placesUsedUp;
  final DateTime askedAt, changedAt;
  final DateTime? answeredAt, priceExpiresAt, paidAt, leftAt, arrivedAt, endedAt;
  final int? distanceMetres, minutes, priceXaf, driverXaf, commissionXaf, arrivedMetres;
  final int codeFailures;

  bool get over => const {'delivered', 'refunded', 'cancelled'}.contains(state);
  /// The driver's answer may still be given, or corrected, in his place.
  bool get answerable => const {'asked', 'found', 'not_found', 'priced'}.contains(state);

  factory AdminReturn.parse(Object? value) {
    const needed = {'returnId', 'incidentId', 'reservationKind', 'reservationId', 'state', 'dangerReported', 'waitsForAssistance', 'decidable', 'askedAt',
      'changedAt', 'codeFailures', 'placesUsedUp'};
    const maybe = {'object', 'answeredAt', 'answeredBy', 'distanceMetres', 'minutes', 'priceXaf', 'driverXaf', 'commissionXaf', 'priceExpiresAt', 'paidAt',
      'leftAt', 'arrivedAt', 'arrivedMetres', 'disputeReason', 'endReason', 'endedAt'};
    final m = exact(value, {...needed, if (value is Map) for (final key in maybe) if (value.containsKey(key)) key});
    String one(String key, Iterable<String> of) => of.contains(m[key]) ? m[key] as String : throw const ResponseShapeError();
    String? perhaps(String key, Iterable<String> of) => m.containsKey(key) ? one(key, of) : null;
    bool flag(String key) => m[key] is bool ? m[key] as bool : throw const ResponseShapeError();
    DateTime? at(String key) => m.containsKey(key) ? instant(m[key]) : null;
    int? whole(String key) => !m.containsKey(key) ? null : m[key] is int && (m[key] as int) >= 0 ? m[key] as int : throw const ResponseShapeError();
    final price = whole('priceXaf'), driver = whole('driverXaf'), commission = whole('commissionXaf'), decidable = flag('decidable');
    // The three amounts together, and adding up: what the agent reads before moving the money.
    if ((price == null) != (driver == null) || (price == null) != (commission == null) || price != null && price != driver! + commission! ||
        decidable && (price == null || !m.containsKey('paidAt'))) {
      throw const ResponseShapeError();
    }
    return AdminReturn(returnId: uuid(m['returnId']), incidentId: uuid(m['incidentId']), reservationKind: one('reservationKind', reservationKindLabels.keys),
        reservationId: uuid(m['reservationId']), state: one('state', returnStateLabels.keys), object: perhaps('object', lostObjectLabels.keys),
        dangerReported: flag('dangerReported'), waits: flag('waitsForAssistance'), decidable: decidable, askedAt: instant(m['askedAt']),
        changedAt: instant(m['changedAt']), answeredAt: at('answeredAt'), answeredBy: perhaps('answeredBy', _answeredBy.keys),
        distanceMetres: whole('distanceMetres'), minutes: whole('minutes'), priceXaf: price, driverXaf: driver, commissionXaf: commission,
        priceExpiresAt: at('priceExpiresAt'), paidAt: at('paidAt'), leftAt: at('leftAt'), arrivedAt: at('arrivedAt'), endedAt: at('endedAt'),
        arrivedMetres: whole('arrivedMetres'), placesUsedUp: flag('placesUsedUp'), codeFailures: whole('codeFailures')!, disputeReason: perhaps('disputeReason', _disputes.keys), endReason: perhaps('endReason', _ends.keys));
  }

  static List<AdminReturn> parseList(Object? value) {
    if (value is! List || value.length > 300) throw const ResponseShapeError();
    return List.unmodifiable(value.map(AdminReturn.parse));
  }

  /// « Sac · Course en ville »; « Objet » when the client did not say which.
  String get title => '${lostObjectLabels[object] ?? 'Objet'} · ${reservationKindLabels[reservationKind]}';
}

/// « Objets à rapporter », in Assistance: what waits for a call, an answer given in the driver's place, and the money of a return
/// that went wrong. [returns] is read by the page with its reports; [reload] reads it again after each gesture.
class LostItemReturnsSection extends StatefulWidget {
  const LostItemReturnsSection({super.key, required this.session, required this.returns, required this.reload});
  final AgentSession session;
  final List<AdminReturn> returns;
  final Future<void> Function() reload;
  @override
  State<LostItemReturnsSection> createState() => _LostItemReturnsSectionState();
}

class _LostItemReturnsSectionState extends State<LostItemReturnsSection> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  String? _message;
  bool _busy = false, _overShown = false;
  AgentSession get s => widget.session;

  Future<void> _run(Future<String> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    String said;
    try {
      said = await action();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      said = returnMessageFor(problem);
    }
    // Whatever the answer, the list says where each return stands now.
    try { await widget.reload(); } on Object { /* the answer above is the message to read */ }
    if (mounted) setState(() { _busy = false; _message = said; });
  }

  Future<void> _answer(AdminReturn r) async {
    final given = await showDialog<(bool, double?, double?, String)>(context: context, builder: (_) => const _AnswerDialog());
    if (given == null || !mounted) return;
    final (found, latitude, longitude, reason) = given;
    await _run(() async {
      await s.api.answerReturn(s.client!, s.clientRef, s.admin!, r.returnId, found: found, latitude: latitude, longitude: longitude, reasonCode: reason);
      return found ? r.placesUsedUp ? 'C’est fait : le client peut choisir 3 autres lieux.' : 'Réponse enregistrée : le client peut choisir le lieu et voir le prix.' : 'Réponse enregistrée : le client sait que l’objet n’est pas dans la voiture.';
    });
  }

  Future<void> _decide(AdminReturn r, {required bool toDriver}) async {
    final reason = await showDialog<String>(context: context, builder: (_) => _MoneyDialog(r: r, toDriver: toDriver));
    if (reason == null || !mounted) return;
    await _run(() async {
      await s.api.decideReturn(s.client!, s.clientRef, s.admin!, r.returnId, toDriver: toDriver, reasonCode: reason);
      return toDriver ? 'Décision enregistrée : ${francs(r.driverXaf!)} pour le chauffeur.' : 'Décision enregistrée : ${francs(r.priceXaf!)} rendus au client.';
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final open = [for (final r in widget.returns) if (!r.over) r], over = [for (final r in widget.returns) if (r.over) r];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AdminHeading('Objets à rapporter', count: '${open.length}'),
      const SizedBox(height: 8),
      const AdminHelp(title: 'Comment se passe un retour ?', child: Text(
          'Le client signale l’objet, et le chauffeur répond dans l’application. S’il l’a, le client choisit le lieu et paie son trajet : l’argent est gardé '
          'par Ouimoon jusqu’à la remise.\n\nAppelle le chauffeur quand il ne répond pas depuis 15 minutes. Décide de l’argent seulement si le retour se passe mal, '
          'ou si l’objet n’est pas remis 2 heures après le paiement, le temps de la route en plus.')),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true, child: Text(_message!))),
      const SizedBox(height: 12),
      if (open.isEmpty) const Text('Aucun objet à rapporter.'),
      for (final r in open) _card(r),
      if (over.isNotEmpty) Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: () => setState(() => _overShown = !_overShown),
          icon: Icon(_overShown ? Icons.expand_less : Icons.expand_more),
          label: Text(over.length == 1 ? '1 retour terminé cette semaine' : '${over.length} retours terminés cette semaine'))),
      if (_overShown) for (final r in over) _card(r),
    ]);
  }

  Widget _card(AdminReturn r) {
    final theme = Theme.of(context), small = theme.textTheme.bodySmall;
    String at(DateTime moment) => doualaMoment(moment);
    return Padding(key: ValueKey('retour-${r.returnId}'), padding: const EdgeInsets.only(bottom: 12), child: AdminPanel(children: [
      if (r.waits) AdminNotice(r.decidable ? 'L’argent attend ta décision.' : 'Le chauffeur n’a pas répondu : appelle-le.', urgent: true),
      if (r.dangerReported) const AdminNotice('Un danger a été signalé entre ces deux personnes. Ne fais pas se rencontrer les deux, et ne dis à aucune ce que l’autre a '
          'signalé.', urgent: true),
      Semantics(header: true, child: Text(r.title, style: theme.textTheme.titleSmall)),
      Text(returnStateLabels[r.state]!, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
      if (r.placesUsedUp) const AdminNotice('Le client n’a plus de lieu ou de prix possible. S’il te demande un autre lieu, touche « Répondre pour le chauffeur », puis « Il a l’objet » : '
          'il en a 3 de plus.'),
      if (_disputes[r.disputeReason] case final why? when r.state == 'disputed') Text(why),
      // What helps before the money moves: « Je suis arrivé » can be touched from anywhere.
      if (r.arrivedAt != null && !r.over) Text(r.arrivedMetres == null ? 'Quand il a dit «\u00a0Je suis arrivé\u00a0», sa position n’était pas connue.'
          : 'Quand il a dit «\u00a0Je suis arrivé\u00a0», son téléphone était à ${farFrom(r.arrivedMetres!)} du lieu choisi.',
          style: r.arrivedMetres == null || r.arrivedMetres! > 500 ? theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700) : null),
      if (_ends[r.endReason] case final end?) Text(end),
      if (r.priceXaf != null) Text('Prix : ${francs(r.priceXaf!)} · chauffeur ${francs(r.driverXaf!)} · Ouimoon ${francs(r.commissionXaf!)}'),
      if (r.distanceMetres != null) Text('Trajet : ${(r.distanceMetres! / 1000).toStringAsFixed(1).replaceAll('.', ',')} km'
          '${r.minutes == null ? '' : ', environ ${r.minutes} min'}', style: small),
      Text([
        'Demandé le ${at(r.askedAt)}',
        if (r.answeredAt != null) 'réponse ${_answeredBy[r.answeredBy] ?? 'reçue'} le ${at(r.answeredAt!)}',
        if (r.paidAt != null) 'payé le ${at(r.paidAt!)}',
        if (r.leftAt != null) 'parti le ${at(r.leftAt!)}',
        if (r.arrivedAt != null) 'arrivé le ${at(r.arrivedAt!)}',
        if (r.endedAt != null) 'terminé le ${at(r.endedAt!)}',
      ].join(' · '), style: small),
      if (r.codeFailures > 0) Text(r.codeFailures == 1 ? '1 code faux' : '${r.codeFailures} codes faux', style: small),
      const Divider(height: 1),
      AdminActions(minWidth: 180, children: [
        OutlinedButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => IncidentContextPage(session: s, incidentId: r.incidentId))), icon: const Icon(Icons.call_outlined), label: const Text('Joindre les deux')),
        if (r.answerable) OutlinedButton.icon(onPressed: _busy ? null : () => _answer(r), icon: const Icon(Icons.record_voice_over_outlined),
            label: const Text('Répondre pour le chauffeur')),
        if (r.decidable) ...[
          OutlinedButton.icon(onPressed: _busy ? null : () => _decide(r, toDriver: false), icon: const Icon(Icons.undo_rounded),
              label: const Text('Rembourser le client')),
          OutlinedButton.icon(onPressed: _busy ? null : () => _decide(r, toDriver: true), icon: const Icon(Icons.payments_outlined),
              label: const Text('Payer le chauffeur')),
        ],
      ]),
    ]));
  }
}

/// « 40 m », « 3,2 km ».
String farFrom(int metres) => metres < 1000 ? '$metres\u00a0m' : '${(metres / 1000).toStringAsFixed(1).replaceAll('.', ',')}\u00a0km';

/// A refusal of the server about a return, in words that say what to do.
String returnMessageFor(Object problem) => switch (problem is ApiProblem ? problem.code : null) {
  'RETURN_CHANGED' => 'Ce retour vient de changer : rien n’est enregistré. La liste est relue, regarde où il en est.',
  'POSITION_NEEDED' => 'Ouimoon ne connaît pas la position du chauffeur : demande-lui d’ouvrir l’application, ou écris les coordonnées de l’endroit où il est.',
  'DANGER_REPORTED' => 'Un danger a été signalé entre les deux : ces deux personnes ne doivent pas se rencontrer. Organise la remise autrement.',
  'TRIP_NOT_OVER' => 'Ce trajet n’est pas terminé, ou le passager n’est pas monté : aucun retour ne peut être demandé.',
  'DRIVER_UNAVAILABLE' => 'Le compte du chauffeur est fermé ou suspendu : il ne peut pas rapporter l’objet.',
  'ACCOUNT_NOT_ACTIVE' => 'Le compte du client n’est pas actif : rien ne peut lui être rendu, aucun argent n’a bougé.',
  'RESOURCE_NOT_FOUND' => 'Retour introuvable, ou il concerne ton propre trajet : un collègue doit s’en occuper.',
  _ => messageFor(problem),
};

/// What the driver said on the phone.
class _AnswerDialog extends StatefulWidget {
  const _AnswerDialog();
  @override
  State<_AnswerDialog> createState() => _AnswerDialogState();
}

class _AnswerDialogState extends State<_AnswerDialog> {
  bool? _found;
  final _place = TextEditingController(), _reason = TextEditingController(text: 'CHAUFFEUR_APPELE');

  @override
  void dispose() {
    _place.dispose();
    _reason.dispose();
    super.dispose();
  }

  /// « 3.8667, 11.5167 », as a map gives it; null when it is not two coordinates.
  (double, double)? get _typed {
    final m = RegExp(r'^\s*(-?\d{1,2}(?:\.\d{1,8})?)\s*[,; ]\s*(-?\d{1,3}(?:\.\d{1,8})?)\s*$').firstMatch(_place.text);
    final latitude = double.tryParse(m?.group(1) ?? ''), longitude = double.tryParse(m?.group(2) ?? '');
    return latitude == null || longitude == null || latitude.abs() > 90 || longitude.abs() > 180 ? null : (latitude, longitude);
  }

  @override
  Widget build(BuildContext context) {
    final written = _place.text.trim().isNotEmpty, place = _typed, placed = _found == true && written;
    final ready = _found != null && reasonPattern.hasMatch(_reason.text.trim()) && (!placed || place != null);
    return AlertDialog(
      title: const Text('Que dit le chauffeur ?'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        RadioGroup<bool>(groupValue: _found, onChanged: (v) => setState(() => _found = v), child: const Column(children: [
          RadioListTile<bool>(value: true, contentPadding: EdgeInsets.zero, title: Text('Il a l’objet')),
          RadioListTile<bool>(value: false, contentPadding: EdgeInsets.zero, title: Text('Il ne l’a pas trouvé')),
        ])),
        if (_found == true) ...[
          const SizedBox(height: 8),
          TextField(controller: _place, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: 'Où il est (facultatif)', hintText: '3.8667, 11.5167',
              helperText: 'Seulement si Ouimoon ne connaît pas sa position : les coordonnées copiées sur une carte.', helperMaxLines: 3,
              errorText: written && place == null ? 'Deux nombres séparés par une virgule, par exemple 3.8667, 11.5167' : null, errorMaxLines: 2)),
        ],
        const SizedBox(height: 12),
        TextField(controller: _reason, onChanged: (_) => setState(() {}), decoration: reasonDecoration('Motif (code)', _reason.text, 'CHAUFFEUR_APPELE')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(onPressed: ready ? () => Navigator.pop(context, (_found!, placed ? place!.$1 : null, placed ? place!.$2 : null, _reason.text.trim())) : null,
            child: const Text('Enregistrer')),
      ],
    );
  }
}

/// Before the money moves: who receives what, that it is final, and why.
class _MoneyDialog extends StatefulWidget {
  const _MoneyDialog({required this.r, required this.toDriver});
  final AdminReturn r;
  final bool toDriver;
  @override
  State<_MoneyDialog> createState() => _MoneyDialogState();
}

class _MoneyDialogState extends State<_MoneyDialog> {
  late final _example = widget.toDriver ? 'RETOUR_FAIT' : 'RETOUR_NON_FAIT';
  late final _reason = TextEditingController(text: _example);

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.r;
    return AlertDialog(
      title: Text(widget.toDriver ? 'Payer le chauffeur ?' : 'Rembourser le client ?'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.toDriver ? 'Le chauffeur reçoit ${francs(r.driverXaf!)} et Ouimoon ${francs(r.commissionXaf!)}. Le client ne récupère rien.'
            : 'Le client retrouve ${francs(r.priceXaf!)}, la totalité, dans son crédit Ouimoon. Le chauffeur ne reçoit rien.'),
        const SizedBox(height: 8),
        const Text('L’argent bouge tout de suite, une seule fois. Les deux personnes sont prévenues, et la décision est inscrite au journal.'),
        const SizedBox(height: 12),
        TextField(controller: _reason, onChanged: (_) => setState(() {}), decoration: reasonDecoration('Motif (code)', _reason.text, _example)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(onPressed: reasonPattern.hasMatch(_reason.text.trim()) ? () => Navigator.pop(context, _reason.text.trim()) : null,
            child: Text(widget.toDriver ? 'Payer le chauffeur' : 'Rembourser')),
      ],
    );
  }
}

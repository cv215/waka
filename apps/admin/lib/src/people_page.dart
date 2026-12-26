import 'package:flutter/material.dart';

import 'account_id.dart';
import 'account_sheet.dart';
import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'email_budget_page.dart' show retryIn;
import 'finance_page.dart' show francs;
import 'models.dart';
import 'pages.dart' show ReviewPage;
import 'people.dart';
import 'statistics_page.dart' show dayLabel, grouped;
import 'tasks.dart' show LoadingRows, UrgencyPill, Urgency;

DateTime _douala(DateTime value) => value.toUtc().add(const Duration(hours: 1));

/// « 18 décembre 2026 »: a day of Douala (UTC+1 all year), whatever the browser's own zone.
String peopleDay(DateTime value) {
  final d = _douala(value);
  return '${dayLabel(d)} ${d.year}';
}

/// « 21 décembre 2026 à 08:05 », Douala's time.
String peopleMoment(DateTime value) {
  final d = _douala(value);
  return '${peopleDay(value)} à ${_two(d.hour)}:${_two(d.minute)}';
}

String _two(int value) => '$value'.padLeft(2, '0');

/// « 18/12/2026 », for a line of the list that must hold on a small phone.
String _shortDay(DateTime value) {
  final d = _douala(value);
  return '${_two(d.day)}/${_two(d.month)}/${d.year}';
}

const _tooShort = 'Écris une adresse e-mail entière, un identifiant de 36 caractères, ou au moins 2 lettres du nom.';

/// A refusal in this page's words; [sheet]: of one person, otherwise of the list or of a search.
String peopleMessage(Object problem, {bool sheet = false}) {
  if (problem is ApiProblem) {
    if (problem.uncertain) return 'Pas de réponse fiable du serveur. Vérifie ta connexion, puis réessaie.';
    final text = switch (problem.code) {
      'RATE_LIMITED' => sheet
          ? 'Limite atteinte : 60 fiches différentes sur 24 heures. Celles que tu as déjà ouvertes restent lisibles. '
              '${retryIn(problem.retryAfter)}'
          : 'Limite atteinte : 120 lectures de la liste ou recherches sur 24 heures. ${retryIn(problem.retryAfter)}',
      'ACTION_NOT_ALLOWED' => 'Seuls le super administrateur et l’assistance peuvent voir les personnes.',
      'RESOURCE_NOT_FOUND' when sheet => 'Aucun compte ouvert à ton niveau avec cet identifiant : il a pu être fermé entre-temps.',
      _ => problem.status == 400 && !sheet ? _tooShort : null,
    };
    if (text != null) return text;
  }
  return messageFor(problem);
}

/// Founder, 21 December 2026 (« il nous faut garder les infos des utilisateurs dans l'admin et meme de ceux des
/// chauffeurs »): the people, newest first, a search, and the whole sheet of one of them: a new page on a phone, beside the
/// list on a wide screen. For the super administrator and the assistance; the server decides what each may read, counts it
/// and writes it to the journal. Nothing here is exported nor kept.
class PeoplePage extends StatefulWidget {
  const PeoplePage({super.key, required this.session});
  final AgentSession session;
  @override
  State<PeoplePage> createState() => _PeoplePageState();
}

class _PeoplePageState extends State<PeoplePage> {
  final _field = TextEditingController();
  List<PersonLine>? _people;
  PeopleTotals? _totals;
  PeoplePageData? _last;
  String _filter = 'all';
  String? _search, _message, _moreMessage, _fieldMessage, _selected;
  bool _loading = false, _more = false;
  int _generation = 0;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  /// The first page of what is asked now; only the last thing asked is shown, whatever order the answers come back in.
  Future<void> _load() async {
    final generation = ++_generation;
    setState(() { _loading = true; _more = false; _message = null; _moreMessage = null; _people = null; _last = null; });
    try {
      final page = await s.api.people(s.client!, s.clientRef, s.admin!, filter: _filter, search: _search);
      if (!mounted || generation != _generation) return;
      setState(() { _last = page; _people = page.people; _totals = page.totals ?? _totals; });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted && generation == _generation) setState(() => _message = peopleMessage(problem));
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _next() async {
    final cursor = _last?.next;
    if (cursor == null || _more || _loading) return;
    final generation = _generation;
    setState(() { _more = true; _moreMessage = null; });
    try {
      final page = await s.api.people(s.client!, s.clientRef, s.admin!, filter: _filter, search: _search, cursor: cursor);
      if (!mounted || generation != _generation) return;
      final shown = {for (final p in _people!) p.accountId};
      setState(() { _last = page; _people = [..._people!, ...page.people.where((p) => !shown.contains(p.accountId))]; });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted && generation == _generation) setState(() => _moreMessage = peopleMessage(problem));
    } finally {
      if (mounted && generation == _generation) setState(() => _more = false);
    }
  }

  void _find() {
    final text = _field.text.trim();
    if (text.isEmpty) return _search == null ? null : _clear();
    // Said at once rather than sent: a refused search would teach nothing more.
    if (text.runes.length < 2) {
      setState(() => _fieldMessage = _tooShort);
      return;
    }
    setState(() { _fieldMessage = null; _search = text; _selected = null; });
    _load();
  }

  void _clear() {
    _field.clear();
    final searched = _search != null;
    setState(() { _fieldMessage = null; _search = null; _selected = null; });
    if (searched) _load();
  }

  void _pick(String filter) {
    if (filter == _filter) return;
    setState(() { _filter = filter; _selected = null; });
    _load();
  }

  static bool _wide(BuildContext context) => MediaQuery.sizeOf(context).width >= 1180;

  void _open(PersonLine person) {
    if (_wide(context)) {
      setState(() => _selected = person.accountId);
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('Fiche')),
        body: SafeArea(top: false, child: PersonSheetView(session: s, accountId: person.accountId, onChanged: _changed)))));
  }

  /// A suspension decided or lifted from the sheet shows in the list at once.
  void _changed(AccountSheet account) {
    final people = _people;
    if (!mounted || people == null) return;
    setState(() => _people = [for (final p in people)
      p.accountId == account.accountId ? p.withState(suspended: account.suspended) : p]);
  }

  @override
  Widget build(BuildContext context) {
    if (!_wide(context)) {
      return Align(alignment: Alignment.topCenter,
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 880), child: _listView(context)));
    }
    final selected = _selected;
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(width: 400, child: _listView(context)),
      const VerticalDivider(width: 1),
      Expanded(child: selected == null ? const _NobodyChosen() : Align(alignment: Alignment.topCenter, child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: PersonSheetView(key: ValueKey(selected), session: s, accountId: selected, onChanged: _changed)))),
    ]);
  }

  Widget _listView(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600, wide = _wide(context);
    final side = narrow ? 16.0 : 24.0;
    final people = _people ?? const <PersonLine>[];
    return RefreshIndicator(onRefresh: _load, color: AdminColors.ink, child: ListView.builder(
      primary: false,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 32),
      itemCount: people.length + 2,
      itemBuilder: (context, i) => i == 0 ? _head(context)
          : i == people.length + 1 ? _foot(context)
          : _PersonRow(key: ValueKey('person-${people[i - 1].accountId}'), person: people[i - 1], first: i == 1,
              selected: wide && _selected == people[i - 1].accountId, onTap: () => _open(people[i - 1])),
    ));
  }

  Widget _head(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final totals = _totals, remaining = _last?.remaining;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Semantics(header: true, child: Text('Personnes', style: text.headlineSmall))),
        IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      const SizedBox(height: 2),
      Text('Les plus récents en premier. Chaque lecture est inscrite au journal.', style: text.bodyMedium?.copyWith(color: AdminColors.mute)),
      if (totals != null) ...[
        const SizedBox(height: 14),
        _Figures([
          (grouped(totals.accounts), 'Comptes ouverts'),
          (grouped(totals.clients), 'Clients'),
          (grouped(totals.drivers), 'Chauffeurs validés'),
          (grouped(totals.suspended), 'Suspendus'),
        ], tiles: true),
      ],
      const SizedBox(height: 16),
      TextField(
        key: const Key('people-search'),
        controller: _field,
        autocorrect: false,
        enableSuggestions: false,
        maxLength: 254,
        textInputAction: TextInputAction.search,
        onChanged: (_) => setState(() => _fieldMessage = null),
        onSubmitted: (_) => _find(),
        decoration: InputDecoration(
          labelText: 'Nom, e-mail ou identifiant',
          helperText: 'L’e-mail en entier, ou une partie du nom.',
          helperMaxLines: 2, errorText: _fieldMessage, errorMaxLines: 4, counterText: '',
          suffixIcon: _field.text.isEmpty && _search == null ? null
              : IconButton(tooltip: 'Effacer la recherche', onPressed: _clear, icon: const Icon(Icons.close)),
        ),
      ),
      const SizedBox(height: 8),
      Align(alignment: Alignment.centerLeft, child: FilledButton(onPressed: _field.text.trim().isEmpty ? null : _find,
          child: const Text('Chercher'))),
      const SizedBox(height: 14),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final MapEntry(key: code, value: label) in peopleFilters.entries)
          ChoiceChip(label: Text(label), selected: _filter == code, onSelected: (_) => _pick(code), showCheckmark: false),
      ]),
      if (remaining != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(
          'Encore $remaining ${remaining > 1 ? 'lectures ou recherches' : 'lecture ou recherche'} sur 24 heures.', style: text.bodySmall)),
      const SizedBox(height: 8),
      if (_loading) const LoadingRows(count: 5),
      if (_message != null) _Refused(message: _message!, onRetry: _loading ? null : _load),
    ]);
  }

  Widget _foot(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final people = _people, last = _last;
    if (people == null || last == null) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (people.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: Semantics(liveRegion: true, child: Text(
          _search == null ? 'Personne dans cette liste pour l’instant.' : 'Personne ne correspond à cette recherche.',
          style: text.titleSmall))),
      if (last.capReached) Padding(padding: const EdgeInsets.only(top: 12), child: Text(
          'La recherche s’arrête aux ${grouped(last.namesRead)} comptes les plus récents. Pour un compte plus ancien, écris son '
          'adresse e-mail entière ou son identifiant.', style: text.bodySmall)),
      if (_moreMessage != null) _Refused(message: _moreMessage!, onRetry: _more ? null : _next)
      else if (last.next != null) Padding(padding: const EdgeInsets.only(top: 14), child: OutlinedButton(
          onPressed: _more ? null : _next, child: Text(_more ? 'Lecture…' : 'Afficher la suite'))),
    ]);
  }
}

class _NobodyChosen extends StatelessWidget {
  const _NobodyChosen();
  @override
  Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(32), child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.person_search_outlined, size: 36, color: AdminColors.mute),
        const SizedBox(height: 12),
        Text('Choisis une personne pour voir sa fiche ici.', style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
        const SizedBox(height: 4),
        Text('La liste reste visible à gauche.', style: Theme.of(context).textTheme.bodySmall),
      ])));
}

/// A refusal where it happened, with the button that tries again. It comes on the screen by itself: on a small phone, or
/// with the keyboard up, it would be said under the edge.
class _Refused extends StatefulWidget {
  const _Refused({required this.message, required this.onRetry});
  final String message;
  final VoidCallback? onRetry;
  @override
  State<_Refused> createState() => _RefusedState();
}

class _RefusedState extends State<_Refused> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Scrollable.ensureVisible(context, duration: const Duration(milliseconds: 200),
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(liveRegion: true, child: Text(widget.message, style: TextStyle(color: AdminColors.red))),
        const SizedBox(height: 10),
        OutlinedButton(onPressed: widget.onRetry, child: const Text('Réessayer')),
      ]));
}

/// Numbers side by side, as many per line as the width allows, each with its words under it. [tiles]: each in its own
/// tile, at the top of the list; inside a card they align with what surrounds them.
class _Figures extends StatelessWidget {
  const _Figures(this.figures, {this.tiles = false});
  final List<(String, String)> figures;
  final bool tiles;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return LayoutBuilder(builder: (context, box) {
      const gap = 8.0;
      final columns = (box.maxWidth / 120).floor().clamp(1, figures.length == 4 && box.maxWidth < 640 ? 2 : 4);
      final width = (box.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(spacing: gap, runSpacing: gap, children: [
        for (final (value, label) in figures) SizedBox(width: width, child: MergeSemantics(child: Container(
          padding: tiles ? const EdgeInsets.all(10) : const EdgeInsets.symmetric(vertical: 6),
          decoration: tiles ? BoxDecoration(color: AdminColors.wash, borderRadius: AdminRadii.tile) : null,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(value, style: text.titleMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
            const SizedBox(height: 2),
            Text(label, style: text.bodySmall),
          ]),
        ))),
      ]);
    });
  }
}

IconData _kindIcon(String kind) => switch (kind) {
  'taxi' => Icons.local_taxi_outlined,
  'private' => Icons.directions_car_outlined,
  'application' => Icons.assignment_ind_outlined,
  _ => Icons.person_outline,
};

class _PersonRow extends StatelessWidget {
  const _PersonRow({super.key, required this.person, required this.first, required this.selected, required this.onTap});
  final PersonLine person;
  final bool first, selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final opened = person.lastOpenedAt;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!first) const Divider(indent: 62),
      Material(
        color: selected ? AdminColors.wash : Colors.transparent,
        borderRadius: AdminRadii.tile,
        child: InkWell(onTap: onTap, borderRadius: AdminRadii.tile, child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: 40, height: 40, alignment: Alignment.center,
                decoration: BoxDecoration(color: AdminColors.chip, borderRadius: AdminRadii.tile),
                child: Icon(_kindIcon(person.kind), size: 22, color: AdminColors.ink)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(person.name ?? 'Nom non renseigné', maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: person.name == null ? text.titleSmall?.copyWith(color: AdminColors.mute) : text.titleSmall),
              if (person.email != null) Padding(padding: const EdgeInsets.only(top: 2),
                  child: Text(person.email!, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.bodySmall?.copyWith(color: AdminColors.ink))),
              const SizedBox(height: 2),
              Text(peopleKinds[person.kind]!, style: text.bodySmall),
              Text('Inscription : ${_shortDay(person.registeredAt)}', style: text.bodySmall),
              Text(opened == null ? 'Dernière ouverture inconnue' : 'App ouverte : ${_shortDay(opened)} à ${_two(_douala(opened).hour)}:${_two(_douala(opened).minute)}', style: text.bodySmall),
              if (person.suspended || person.team) Padding(padding: const EdgeInsets.only(top: 6), child: Wrap(spacing: 6, runSpacing: 6,
                  children: [
                    if (person.suspended) const UrgencyPill('Suspendu', Urgency.urgent),
                    if (person.team) const UrgencyPill('Équipe', Urgency.normal),
                  ])),
            ])),
            Padding(padding: const EdgeInsets.only(left: 4, top: 8), child: Icon(Icons.chevron_right_rounded, color: AdminColors.mute)),
          ]),
        )),
      ),
    ]);
  }
}

/// The whole sheet of one person. Read-only, except the suspension, which is the block of « Assistance » itself.
class PersonSheetView extends StatefulWidget {
  const PersonSheetView({super.key, required this.session, required this.accountId, this.onChanged});
  final AgentSession session;
  final String accountId;
  final ValueChanged<AccountSheet>? onChanged;
  @override
  State<PersonSheetView> createState() => _PersonSheetViewState();
}

class _PersonSheetViewState extends State<PersonSheetView> {
  PersonSheet? _sheet;
  String? _message;
  bool _loading = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() { _loading = true; _message = null; });
    try {
      final sheet = await s.api.person(s.client!, s.clientRef, s.admin!, widget.accountId);
      if (mounted) setState(() => _sheet = sheet);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = peopleMessage(problem, sheet: true));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final side = narrow ? 16.0 : 24.0;
    final sheet = _sheet;
    return SingleChildScrollView(primary: false, padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 32), child: sheet == null
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_loading) const LoadingRows(count: 5),
            if (_message != null) _Refused(message: _message!, onRetry: _loading ? null : _load),
          ])
        : _body(context, sheet));
  }

  Widget _body(BuildContext context, PersonSheet sheet) {
    final text = Theme.of(context).textTheme;
    final driver = sheet.driver, client = sheet.client, opened = sheet.lastOpenedAt, remaining = sheet.remaining;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text(sheet.name ?? 'Nom non renseigné', style: text.headlineSmall)),
      const SizedBox(height: 2),
      Text(peopleKinds[sheet.kind]!, style: text.bodyMedium?.copyWith(color: AdminColors.mute)),
      const SizedBox(height: 14),
      _Block('Identité', [
        _Fact('Prénom ou surnom vu par les chauffeurs', sheet.shownToDrivers ?? 'Aucun'),
        _Fact('E-mail', sheet.email ?? 'Aucun', selectable: sheet.email != null),
        if (sheet.email != null) _Fact('Adresse confirmée', sheet.emailVerified ? 'Oui' : 'Pas encore'),
        _Fact('Connexion', sheet.signIn.map((way) => signInWays[way]).join(', ')),
        _Fact('Inscription', peopleDay(sheet.registeredAt)),
        _Fact('Dernière ouverture', opened == null ? 'Aucune connue' : peopleMoment(opened)),
        _Fact('Appareils', sheet.devices.isEmpty ? 'Aucun noté'
            : sheet.devices.map((d) => '${d.label} : ${peopleMoment(d.lastOpenedAt)}').join('\n')),
        _Fact('Numéro de retrait', !sheet.numberRegistered ? 'Aucun numéro vérifié'
            : sheet.numberEnd == null ? 'Vérifié (chiffres non lisibles : aucun retrait ni dépôt avec ce numéro)'
            : 'Vérifié, se termine par ${sheet.numberEnd}'),
        _Fact('Signalements faits', '${sheet.reported}'),
        _Fact('Signalements contre cette personne', '${sheet.against}'),
        const SizedBox(height: 8),
        AccountIdLine(sheet.accountId),
      ]),
      AccountSheetCard(session: s, known: sheet.account, onChanged: widget.onChanged),
      if (driver != null) _Block('Chauffeur', [
        _Fact('Catégorie', driver.taxi ? 'Taxi' : 'Voiture personnelle'),
        _Fact('Dossier', '${driverFileStates[driver.fileState]}'
            '${driver.submittedAt == null ? '' : ', envoyé le ${peopleDay(driver.submittedAt!)}'}'),
        ..._vehicle(driver.vehicle),
        if (driver.taxi) const _Fact('Abonnement', 'Aucun : un taxi n’en paie pas')
        else if (!driver.subscriptionOn) ...[
          const _Fact('Abonnement', 'Éteint : il conduit sans payer'),
          if (driver.paidDaysLeft > 0) _Fact('Jours déjà payés', '${driver.paidDaysLeft}, gardés'),
        ] else ...[
          _Fact('Essai gratuit', _trial(driver)),
          _Fact('Abonnement payé', driver.paidUntil == null ? 'Aucun abonnement payé' : 'Jusqu’au ${peopleDay(driver.paidUntil!)}'),
        ],
        const SizedBox(height: 10),
        _Figures([
          (grouped(driver.ridesDriven), 'Courses conduites'),
          (grouped(driver.voyagesDriven), 'Voyages conduits'),
          (francs(driver.earningsXaf), 'Solde des gains'),
          (francs(driver.earnedXaf), 'Gagné en tout'),
          (francs(driver.withdrawnXaf), 'Retiré, frais compris'),
        ]),
        // A file never sent is read by the super administrator alone: say it instead of opening a refusal.
        if (driver.applicationId != null && driver.fileState == 'draft' && !s.canManageGrants)
          const Padding(padding: EdgeInsets.only(top: 14),
              child: Text('Dossier pas encore envoyé : seul le super administrateur peut l’ouvrir.'))
        else if (driver.applicationId != null) Padding(padding: const EdgeInsets.only(top: 14), child: Align(alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => ReviewPage(session: s, applicationId: driver.applicationId!))),
              child: const Text('Ouvrir son dossier de chauffeur'),
            ))),
      ]),
      _Block('Client', [
        _Figures([
          (grouped(client.ridesFinished), 'Courses terminées'),
          (grouped(client.ridesCancelled), 'Courses annulées'),
          (grouped(client.voyageSeats), 'Places de voyage'),
          (francs(client.spentXaf), 'Dépensé'),
          (francs(client.heldXaf), 'Argent gardé'),
          (francs(client.creditXaf), 'Crédit'),
          if (driver == null && client.earningsXaf != 0) (francs(client.earningsXaf), 'Gains de parrainage'),
        ]),
        const SizedBox(height: 10),
        AdminHelp(title: 'Que couvrent ces montants ?', child: Text(
            'Le montant dépensé exclut les remboursements et l’argent encore gardé. Ce dernier a été payé par le client '
            'et attend d’être versé au chauffeur ou rendu au client.', style: text.bodySmall)),
      ]),
      _Block('Dernières courses et derniers voyages', [
        if (sheet.latest.isEmpty) Text('Aucune course ni aucun voyage.', style: text.bodyMedium),
        for (final (i, trip) in sheet.latest.indexed) ...[
          if (i > 0) const Divider(height: 20),
          _TripLine(trip),
        ],
      ]),
      const SizedBox(height: 8),
      Text('Heures de Douala. Cette lecture est inscrite au journal.${remaining == null ? ''
          : ' Tu peux encore ouvrir ${remaining > 1 ? '$remaining autres fiches' : remaining == 1 ? '1 autre fiche' : 'les fiches déjà ouvertes, aucune autre,'} '
              'sur 24 heures.'}', style: text.bodySmall),
    ]);
  }

  static List<Widget> _vehicle(PersonVehicle? car) {
    if (car == null) return const [_Fact('Véhicule', 'Pas encore déclaré')];
    final name = [car.brand, car.model].whereType<String>().join(' ');
    final color = car.color;
    final details = [if (name.isNotEmpty) name, if (car.year != null) '${car.year}',
      if (color != null) color[0].toLowerCase() + color.substring(1)];
    return [
      _Fact('Véhicule', details.isEmpty ? 'Incomplet' : details.join(', ')),
      _Fact('Plaque', car.registration ?? 'Non renseignée'),
      _Fact('Places pour les passagers', car.seats == null ? 'Non renseignées' : '${car.seats}'),
    ];
  }

  static String _trial(PersonAsDriver driver) {
    final end = driver.trialEndsAt;
    if (end == null) return 'Pas encore commencé';
    return end.isAfter(DateTime.now()) ? 'Jusqu’au ${peopleDay(end)}' : 'Terminé le ${peopleDay(end)}';
  }
}

class _Block extends StatelessWidget {
  const _Block(this.title, this.children);
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
        const SizedBox(height: 10),
        ...children,
      ])));
}

/// A label and its value: side by side when there is room, one under the other on a phone.
class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value, {this.selectable = false});
  final String label, value;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final name = Text(label, style: text.bodySmall);
    final what = selectable ? SelectableText(value, style: text.bodyMedium, semanticsLabel: value) : Text(value, style: text.bodyMedium);
    return Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: MergeSemantics(child: LayoutBuilder(builder: (context, box) =>
        box.maxWidth < 420
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [name, const SizedBox(height: 1), what])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 170, child: Padding(padding: const EdgeInsets.only(top: 2), child: name)),
                const SizedBox(width: 12),
                Expanded(child: what),
              ]))));
  }
}

class _TripLine extends StatelessWidget {
  const _TripLine(this.trip);
  final PersonTrip trip;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final from = trip.from, to = trip.to;
    return MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${trip.voyage ? 'Voyage' : 'Course'}${trip.asDriver ? ' au volant' : ''} · ${trip.state}', style: text.titleSmall),
      if (from != null) Text(to == null ? from : '$from vers $to', style: text.bodyMedium),
      Text('${peopleMoment(trip.at)} · ${trip.seats} ${trip.seats > 1 ? 'places' : 'place'} · ${francs(trip.priceXaf)}', style: text.bodySmall),
    ]));
  }
}

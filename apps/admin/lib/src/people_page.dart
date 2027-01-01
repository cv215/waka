import 'package:flutter/material.dart';

import 'account_id.dart';
import 'account_sheet.dart';
import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'contact_number.dart' show ContactNumberCard;
import 'email_budget_page.dart' show retryIn;
import 'finance_page.dart' show francs;
import 'models.dart';
import 'pages.dart' show ReviewPage;
import 'people.dart';
import 'person_origin.dart';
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
    final selected = _selected;
    final split = _wide(context) && selected != null;
    return Stack(fit: StackFit.expand, children: [
      Align(alignment: split ? Alignment.topLeft : Alignment.topCenter,
          child: ConstrainedBox(constraints: BoxConstraints(maxWidth: split ? 400 : 960), child: _listView(context))),
      if (split) ...[
        const Positioned(top: 0, bottom: 0, left: 400, child: VerticalDivider(width: 1)),
        Positioned.fill(left: 401, child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: PersonSheetView(key: ValueKey(selected), session: s, accountId: selected, onChanged: _changed)))),
      ],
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
    final field = TextField(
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
          helperText: 'E-mail complet ou nom partiel.',
          helperMaxLines: 2, errorText: _fieldMessage, errorMaxLines: 4, counterText: '',
          suffixIcon: _field.text.isEmpty && _search == null ? null
              : IconButton(tooltip: 'Effacer la recherche', onPressed: _clear, icon: const Icon(Icons.close)),
        ),
      );
    final submit = FilledButton(onPressed: _field.text.trim().isEmpty ? null : _find,
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.search, size: 18), SizedBox(width: 8), Flexible(child: Text('Chercher')),
        ]));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AdminHeading('Personnes', trailing:
          IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh))),
      Text('Plus récents en premier · Lectures journalisées.', style: text.bodySmall),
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
      LayoutBuilder(builder: (context, box) =>
          box.maxWidth > 420 * MediaQuery.textScalerOf(context).scale(14) / 14
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: field), const SizedBox(width: 8), submit,
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                field, const SizedBox(height: 6), submit,
              ])),
      const SizedBox(height: 8),
      Wrap(spacing: 6, runSpacing: 4, children: [
        for (final MapEntry(key: code, value: label) in peopleFilters.entries)
          ChoiceChip(label: Text(label), selected: _filter == code, onSelected: (_) => _pick(code), showCheckmark: false),
      ]),
      if (remaining != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(
          'Encore $remaining ${remaining > 1 ? 'lectures ou recherches' : 'lecture ou recherche'} sur 24 heures.', style: text.bodySmall)),
      if (_wide(context) && _selected == null && !_loading && _people?.isNotEmpty == true)
        Padding(padding: const EdgeInsets.only(top: 8),
            child: Text('Choisis une personne pour voir sa fiche ici.', style: text.bodySmall)),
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
          'Limite de ${grouped(last.namesRead)} comptes les plus récents. Au-delà, saisis l’e-mail complet ou l’identifiant.',
          style: text.bodySmall)),
      if (_moreMessage != null) _Refused(message: _moreMessage!, onRetry: _more ? null : _next)
      else if (last.next != null) Padding(padding: const EdgeInsets.only(top: 14), child: AdminActions(children: [
        OutlinedButton.icon(onPressed: _more ? null : _next, icon: const Icon(Icons.expand_more),
            label: Text(_more ? 'Lecture…' : 'Afficher la suite')),
      ])),
    ]);
  }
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
        AdminActions(children: [
          OutlinedButton.icon(onPressed: widget.onRetry, icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
        ]),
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
      const gap = 10.0;
      final columns = (box.maxWidth / 118).floor().clamp(1, box.maxWidth < 610 ? 2 : 4);
      final width = (box.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(spacing: gap, runSpacing: gap, children: [
        for (final (value, label) in figures) SizedBox(width: width, child: MergeSemantics(child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: tiles ? BoxDecoration(border: Border(bottom: BorderSide(color: AdminColors.line))) : null,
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
    final details = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(person.name ?? 'Nom non renseigné', maxLines: 2, overflow: TextOverflow.ellipsis,
          style: person.name == null ? text.titleSmall?.copyWith(color: AdminColors.mute) : text.titleSmall),
      if (person.email != null)
        Text(person.email!, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.bodySmall),
    ]);
    final role = Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(peopleKinds[person.kind]!, style: text.bodySmall?.copyWith(color: AdminColors.soft)),
      if (person.suspended) const UrgencyPill('Suspendu', Urgency.urgent),
      if (person.team) const UrgencyPill('Équipe', Urgency.normal),
    ]);
    final dates = Wrap(spacing: 12, runSpacing: 2, children: [
      Text('Inscription : ${_shortDay(person.registeredAt)}', style: text.bodySmall),
      Text(opened == null ? 'Dernière ouverture inconnue' : 'App ouverte : ${_shortDay(opened)} à ${_two(_douala(opened).hour)}:${_two(_douala(opened).minute)}',
          style: text.bodySmall),
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!first) const Divider(height: 1),
      Material(color: selected ? AdminColors.chip : Colors.transparent, borderRadius: AdminRadii.control,
        child: InkWell(onTap: onTap, borderRadius: AdminRadii.control,
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
            child: Row(children: [
              Icon(_kindIcon(person.kind), size: 20, color: AdminColors.soft),
              const SizedBox(width: 10),
              Expanded(child: LayoutBuilder(builder: (context, box) =>
                  box.maxWidth >= 605 * MediaQuery.textScalerOf(context).scale(14) / 14
                    ? Row(children: [
                        Expanded(flex: 4, child: details), const SizedBox(width: 14),
                        Expanded(flex: 3, child: role), const SizedBox(width: 14),
                        Expanded(flex: 4, child: dates),
                      ])
                    : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        details, const SizedBox(height: 4), role, const SizedBox(height: 4), dates,
                      ]))),
              Icon(Icons.chevron_right_rounded, size: 20, color: AdminColors.mute),
            ]),
          ),
        ),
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
  // Retain a pending suspension decision when the two panels stack on a phone.
  final _accountBlock = GlobalKey();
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
      AdminHeading(sheet.name ?? 'Nom non renseigné', subtitle: peopleKinds[sheet.kind]!),
      const SizedBox(height: 6),
      Text('Heure de Douala · Lecture journalisée.${remaining == null ? ''
          : ' ${remaining > 1 ? '$remaining autres fiches' : remaining == 1 ? '1 autre fiche' : 'Fiches déjà ouvertes uniquement'} '
              'sur 24 heures.'}', style: text.bodySmall),
      const SizedBox(height: 12),
      AdminColumns(minWidth: 318, children: [
        _Block('Identité', [
          _Fact('E-mail', sheet.email ?? 'Aucun', selectable: sheet.email != null),
          if (sheet.email != null) _Fact('Adresse confirmée', sheet.emailVerified ? 'Oui' : 'Pas encore'),
          _Fact('Nom affiché aux chauffeurs', sheet.shownToDrivers ?? 'Aucun'),
          _Figures([('${sheet.reported}', 'Signalements faits'), ('${sheet.against}', 'Signalements contre cette personne')]),
          const SizedBox(height: 8),
          AccountIdLine(sheet.accountId),
        ]),
        AccountSheetCard(key: _accountBlock, session: s, known: sheet.account, onChanged: widget.onChanged),
      ]),
      const SizedBox(height: 12),
      // K119: whose code they came with, and the sponsor the founder may give.
      if (sheet.origin != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: PersonOriginCard(session: s, accountId: sheet.accountId,
          who: sheet.name ?? 'cette personne', origin: sheet.origin!, onGiven: (sponsor) async {
            await _load();
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$sponsor est maintenant son parrain.')));
          })),
      // Founder, 26 December 2026: call this person back, for the agents who also examine the files.
      if (s.canExamine && sheet.accountId != s.client?.accountId) Padding(padding: const EdgeInsets.only(bottom: 10), child: ContactNumberCard(
          key: ValueKey('contact-${sheet.accountId}'), session: s, accountId: sheet.accountId, fileState: driver?.fileState)),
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
              child: Text('Brouillon · seul le super administrateur peut l’ouvrir.'))
        else if (driver.applicationId != null) Padding(padding: const EdgeInsets.only(top: 14), child: AdminActions(children: [
          OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => ReviewPage(session: s, applicationId: driver.applicationId!))),
              icon: const Icon(Icons.folder_open_outlined), label: const Text('Ouvrir son dossier de chauffeur')),
        ])),
      ]),
      _Block('Client', [
        _Figures([
          (grouped(client.ridesFinished), 'Courses terminées'),
          (grouped(client.ridesCancelled), 'Courses annulées'),
          (grouped(client.voyageSeats), 'Places de voyage'),
          (francs(client.spentXaf), 'Dépensé'),
          (francs(client.heldXaf), 'Argent en sécurité'),
          (francs(client.creditXaf), 'Crédit'),
          if (driver == null && client.earningsXaf != 0) (francs(client.earningsXaf), 'Gains de parrainage'),
        ]),
        const SizedBox(height: 10),
        AdminHelp(title: 'Que couvrent ces montants ?', child: Text(
            'Le montant dépensé exclut les remboursements et l’argent encore gardé. Ce dernier a été payé par le client '
            'et attend d’être versé au chauffeur ou rendu au client.', style: text.bodySmall)),
      ]),
      _Block('Accès et appareils', [
        _Fact('Connexion', sheet.signIn.map((way) => signInWays[way]).join(', ')),
        _Fact('Inscription', peopleDay(sheet.registeredAt)),
        _Fact('Dernière ouverture', opened == null ? 'Aucune connue' : peopleMoment(opened)),
        _Fact('Appareils', sheet.devices.isEmpty ? 'Aucun noté'
            : sheet.devices.map((d) => '${d.label} : ${peopleMoment(d.lastOpenedAt)}').join('\n')),
        _Fact('Numéro de retrait', !sheet.numberRegistered ? 'Aucun numéro vérifié'
            : sheet.numberEnd == null ? 'Vérifié (chiffres non lisibles : aucun retrait ni dépôt avec ce numéro)'
            : 'Vérifié, se termine par ${sheet.numberEnd}'),
      ]),
      _Block('Dernières courses et derniers voyages', [
        if (sheet.latest.isEmpty) Text('Aucune course ni aucun voyage.', style: text.bodyMedium),
        for (final (i, trip) in sheet.latest.indexed) ...[
          if (i > 0) const Divider(height: 20),
          _TripLine(trip),
        ],
      ]),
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
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(bottom: 10), child: AdminPanel(
      gap: 2, children: [
        Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
        const Divider(height: 16),
        ...children,
      ]));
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

import 'package:flutter/material.dart';

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'email_budget_page.dart' show doualaMoment, emailUsageLine;
import 'expired_papers_page.dart' show ExpiredCarPaper;
import 'finance_page.dart' show francs;
import 'lost_item_returns.dart' show AdminReturn;

export 'finance_page.dart' show francs;
import 'models.dart';
import 'overview_models.dart' show OverviewPeriod;
import 'silent_arrivals.dart' show doualaClock;

/// Where a task is handled: one section of the administration per kind of work.
enum AdminSection { today, tasks, controls, applications, assistance, people, supportMail, finance, promotions, commercials, privacy, statistics, zones, media, team,
  emailBudget, settings, maps, notes, audit, upcoming, liveRides, messages, prospecting }

/// The section a notification names; null for one this version does not know. K119: the accesses are now on « Équipe ».
AdminSection? sectionNamed(String? name) => name == 'grants' ? AdminSection.team : AdminSection.values.asNameMap()[name];

/// A payment dispute waiting longer than this brings one line to « À traiter » (decision due at 24 hours).
const _alertAfter = Duration(hours: 12), _decisionWithin = Duration(hours: 24);

/// A payment dispute that waits: for a decision ([undecided]), or for FINANCE on the refund decided.
class _Waiting {
  const _Waiting(this.since, this.due, {required this.undecided});
  final DateTime since;
  final DateTime? due;
  final bool undecided;
  bool late(DateTime now) => due != null && !now.isBefore(due!);
}

/// The colour of a task's pill. It always comes with a word: the colour alone never carries the information.
enum Urgency { urgent, soon, normal }

/// The key of the line that opens « Pièces à examiner ».
const driverPiecesTask = 'driver-pieces';

/// The key of the line that opens « Papiers expirés ».
const expiredPapersTask = 'expired-car-papers';

/// How many wait, and whether the list goes on beyond what was read: « 3 », « 50 + ».
String _many(int n, bool more) => '$n${more ? ' +' : ''}';

/// One line of « À traiter »: something that waits for an agent, built only from what the server returned.
class AdminTask {
  const AdminTask({required this.key, required this.section, required this.icon, required this.title, required this.detail,
      required this.pill, required this.urgency, required this.at, this.applicationId, this.first = false});
  final String key;
  final AdminSection section;
  final IconData icon;
  final String title, detail, pill;
  final Urgency urgency;
  /// When the wait started: the oldest first, within the same urgency.
  final DateTime at;
  /// A candidate's application opens straight into its review.
  final String? applicationId;
  /// Safety comes before everything else, however recent.
  final bool first;
}

const _methods = {'cm.mtn': 'MTN', 'cm.orange': 'Orange', 'credit': 'crédit', 'earnings': 'gains'};
const _financeStates = {'pending': 'En attente', 'sent': 'Envoyé', 'review': 'À vérifier', 'succeeded': 'Réussi', 'failed': 'Échoué'};

/// « il y a 3 h », « il y a 2 j »: how long something has been waiting.
String waited(DateTime at, DateTime now) {
  final d = now.difference(at);
  if (d.inMinutes < 1) return 'à l’instant';
  if (d.inHours < 1) return 'il y a ${d.inMinutes} min';
  if (d.inDays < 1) return 'il y a ${d.inHours} h';
  return 'il y a ${d.inDays} j';
}

/// The waiting time in a pill: « 12 min », « 5 h », « 3 j ».
String waitedShort(DateTime at, DateTime now) {
  final d = now.difference(at);
  if (d.inHours < 1) return '${d.inMinutes < 1 ? 1 : d.inMinutes} min';
  if (d.inDays < 1) return '${d.inHours} h';
  return '${d.inDays} j';
}

/// One rule for every kind of work: red after two days of waiting, orange after one day.
Urgency byAge(DateTime at, DateTime now) {
  final d = now.difference(at);
  return d >= const Duration(days: 2) ? Urgency.urgent : d >= const Duration(days: 1) ? Urgency.soon : Urgency.normal;
}

String _two(int n) => n.toString().padLeft(2, '0');
String clock(DateTime value) { final l = value.toLocal(); return '${_two(l.hour)}:${_two(l.minute)}'; }
String dayMonth(DateTime value) { final l = value.toLocal(); return '${_two(l.day)}/${_two(l.month)}'; }

/// Everything waiting for this agent, read from the functions the session holds. Each source is read on its own: one
/// refusal or outage leaves the others visible, with a line saying what could not be read.
class TaskBoard extends ChangeNotifier {
  TaskBoard(this.session, {DateTime Function()? now}) : _now = now ?? DateTime.now;
  final AgentSession session;
  final DateTime Function() _now;

  List<AdminTask>? _tasks;
  final List<String> _problems = [];
  bool _loading = false, _disposed = false;
  FinanceOverview? _finance;
  TeamView? _team;
  StatisticsView? _week;
  ConnectionZonesView? _zones;
  int _generation = 0;
  /// The length of time chosen at the top of the home page, kept while this agent works.
  OverviewPeriod period = OverviewPeriod.week;

  List<AdminTask>? get tasks => _tasks;
  List<String> get problems => List.unmodifiable(_problems);
  bool get loading => _loading;
  FinanceOverview? get finance => _finance;
  TeamView? get team => _team;
  /// The founder's dashboard (10 December 2026): the last 7 days of activity and who is connected, counts only.
  StatisticsView? get week => _week;
  ConnectionZonesView? get zones => _zones;
  DateTime get now => _now();

  /// The functions that bring work into « À traiter ». EMAIL_BUDGET (6 December 2026) brings the budget's alert.
  bool get hasWork => session.canExamine || session.canAssist || session.canFinance || session.canHandlePrivacy ||
      session.canManageEmailBudget || session.canUseSupportMail || session.canApprovePromotions;
  /// Only the founder's « Aujourd'hui » reads the totals.
  bool get readsSummary => session.canManageGrants;

  int count(AdminSection section) => _tasks?.where((t) => t.section == section).length ?? 0;
  int get urgent => _tasks?.where((t) => t.urgency == Urgency.urgent).length ?? 0;

  Future<void> load() async {
    final client = session.client, admin = session.admin;
    if (client == null || admin == null || (!hasWork && !readsSummary)) return;
    final generation = ++_generation;
    _loading = true;
    _notify();
    final found = <AdminTask>[];
    final problems = <String>[];
    final now = _now();
    // [shown]: a figure already on the screen, read again too soon (429), stays as it is without a word (founder, 26 December
    // 2026: « il faut que ca arrete de faire ca à la moindre recharge »). Any other failure is still said.
    Future<void> read(String what, Future<void> Function() action, {Object? shown}) async {
      try {
        await action();
      } on Object catch (problem) {
        if (shown != null && problem is ApiProblem && problem.status == 429) return;
        session.handleSessionLoss(problem);
        problems.add('$what : ${messageFor(problem)}');
      }
    }

    final api = session.api, ref = session.clientRef;
    final disputes = <String, _Waiting>{};
    final videos = <IdentityVideoItem>[];
    await Future.wait([
      if (session.canExamine) read('Candidatures', () async {
        for (final item in await api.workItems(client, ref, admin)) {
          found.add(AdminTask(key: 'application:${item.applicationId}', section: AdminSection.applications,
              icon: item.category == 'taxi' ? Icons.local_taxi_outlined : Icons.directions_car_outlined,
              title: item.category == 'taxi' ? 'Candidature taxi' : 'Candidature voiture',
              detail: item.version > 1 ? 'Version ${item.version}' : '',
              pill: waitedShort(item.submittedAt, now), urgency: byAge(item.submittedAt, now), at: item.submittedAt,
              applicationId: item.applicationId));
        }
      }),
      // K58: one line for all the pieces sent after the approval, with the oldest wait.
      if (session.canExamine) read('Pièces des chauffeurs', () async {
        final (pieces, next) = await api.driverPieces(client, ref, admin);
        if (pieces.isEmpty) return;
        final oldest = pieces.first.sentAt, many = pieces.length > 1;
        found.add(AdminTask(key: driverPiecesTask, section: AdminSection.applications, icon: Icons.fact_check_outlined,
            title: many ? '${pieces.length}${next == null ? '' : ' +'} pièces à examiner' : 'Pièce à examiner',
            detail: 'Chauffeurs approuvés · ${many ? 'la plus ancienne envoyée' : 'envoyée'} ${waited(oldest, now)}',
            pill: waitedShort(oldest, now), urgency: byAge(oldest, now), at: oldest));
      }),
      // K99: nothing is blocked and the server reminds the driver, so never urgent however long it lasts.
      if (session.canExamine) read('Papiers de voiture', () async {
        final papers = await api.expiredCarPapers(client, ref, admin);
        if (papers.isEmpty) return;
        final oldest = papers.first, many = papers.length > 1;
        found.add(AdminTask(key: expiredPapersTask, section: AdminSection.applications, icon: Icons.event_busy_outlined,
            title: many ? '${_many(papers.length, papers.length == ExpiredCarPaper.listed)} papiers de voiture expirés' : 'Papier de voiture expiré',
            detail: many ? 'Les chauffeurs sont prévenus chaque semaine' : [oldest.name, if (oldest.car.isNotEmpty) oldest.car].join(' · '),
            pill: waitedShort(oldest.since, now), urgency: Urgency.normal, at: oldest.since));
      }),
      // Founder, 22 December 2026: the home said « Tout est à jour » while the bell alone knew of the five kinds of work below.
      if (session.canExamine) read('Vidéos d’identité', () async {
        videos.addAll(await api.identityVideos(client, ref, admin));
      }),
      if (session.canExamine) read('États des voitures', () async {
        final cars = await api.vehicleConditions(client, ref, admin);
        if (cars.isEmpty) return;
        final oldest = cars.map((c) => c.declaredAt).reduce((a, b) => a.isBefore(b) ? a : b), many = cars.length > 1;
        found.add(AdminTask(key: 'vehicle-conditions', section: AdminSection.applications, icon: Icons.car_repair_outlined,
            title: many ? '${_many(cars.length, cars.length == 50)} états de voiture à vérifier' : 'État d’une voiture à vérifier',
            detail: many ? 'Le plus ancien déclaré ${waited(oldest, now)}' : [if (cars.single.car.isNotEmpty) cars.single.car,
              'déclaré ${waited(oldest, now)}'].join(' · '),
            pill: waitedShort(oldest, now), urgency: byAge(oldest, now), at: oldest));
      }),
      if (session.canExamine) read('Retraits de chauffeurs', () async {
        for (final w in await api.withdrawals(client, ref, admin)) {
          if (!w.mayDecide) continue;
          found.add(AdminTask(key: 'driver-withdrawal:${w.withdrawalId}', section: AdminSection.applications,
              icon: Icons.person_off_outlined, title: 'Retrait d’un chauffeur à décider',
              detail: [if (w.upcomingPassengers > 0) '${w.upcomingPassengers} passager${w.upcomingPassengers > 1 ? 's' : ''} en attente',
                'demandé ${waited(w.requestedAt, now)}'].join(' · '),
              pill: waitedShort(w.requestedAt, now), urgency: byAge(w.requestedAt, now), at: w.requestedAt));
        }
      }),
      if (session.canUseSupportMail) read('Boîte assistance', () async {
        final inbox = await api.supportThreads(client, ref, admin);
        final waiting = [for (final t in inbox.threads) if (t.lastDirection == 'in') t];
        if (waiting.isEmpty) return;
        final oldest = waiting.map((t) => t.lastMessageAt).reduce((a, b) => a.isBefore(b) ? a : b), many = waiting.length > 1;
        found.add(AdminTask(key: 'support-mail', section: AdminSection.supportMail, icon: Icons.mark_email_unread_outlined,
            title: many ? '${_many(waiting.length, inbox.next != null)} e-mails sans réponse' : 'E-mail sans réponse',
            detail: 'Boîte assistance · ${many ? 'le plus ancien reçu' : 'reçu'} ${waited(oldest, now)}',
            pill: waitedShort(oldest, now), urgency: byAge(oldest, now), at: oldest));
      }),
      if (session.canApprovePromotions) read('Offres', () async {
        for (final p in await api.promotions(client, ref, admin)) {
          if (!p.mayDecide || !p.endsAt.isAfter(now)) continue;
          found.add(AdminTask(key: 'promotion:${p.id}', section: AdminSection.promotions, icon: Icons.local_offer_outlined,
              title: 'Offre à accorder · ${p.label}', detail: 'Budget ${francs(p.budgetXaf)} · demandée ${waited(p.createdAt, now)}',
              pill: waitedShort(p.createdAt, now), urgency: byAge(p.createdAt, now), at: p.createdAt));
        }
      }),
      if (session.canManageGrants || session.canDirect && session.canSeePromotions) read('Remise du mois', () async {
        for (final c in (await api.monthlyOffers(client, ref, admin)).months) {
          if (!c.mayDecide || !c.endsAt.isAfter(now)) continue;
          found.add(AdminTask(key: 'monthly-offer:${c.id}', section: AdminSection.promotions, icon: Icons.event_available_outlined,
              title: 'Remise du mois à accorder', detail: '${francs(c.offeredXaf)} au plus · calculée ${waited(c.computedAt, now)}',
              pill: waitedShort(c.computedAt, now), urgency: byAge(c.computedAt, now), at: c.computedAt));
        }
      }),
      if (session.canAssist) read('Incidents', () async {
        for (final i in await api.incidents(client, ref, admin)) {
          // Review 7, L3: as the server's 24-hour summary counts them, a decided dispute whose refund still waits included.
          if (i.category == 'payment' && (i.state != 'decided' || i.refundMayWait) && now.difference(i.createdAt) > _alertAfter) {
            disputes[i.incidentId] = _Waiting(i.createdAt, i.decisionDueAt, undecided: i.state != 'decided');
          }
          if (i.state == 'decided') continue;
          final safety = i.category == 'safety', contested = i.state == 'contested', late = i.overdue(now);
          final first = i.messages.first;
          final who = switch (first.$1) { 'client' => 'Client', 'driver' => 'Chauffeur', _ => 'Assistance' };
          found.add(AdminTask(key: 'incident:${i.incidentId}', section: AdminSection.assistance,
              icon: safety ? Icons.health_and_safety_outlined : Icons.support_agent_outlined,
              title: incidentTitles[i.category]!,
              detail: [reservationKindLabels[i.reservationKind]!, if (!contested && i.state != 'open') incidentStateLabels[i.state]!,
                if (safety || late || contested) waited(i.createdAt, now),
                if (first.$4 != null && first.$4!.trim().isNotEmpty) '$who : ${first.$4!.trim()}'].join(' · '),
              pill: safety ? 'Urgent' : late ? 'En retard' : contested ? 'Contesté' : waitedShort(i.createdAt, now),
              urgency: safety || late ? Urgency.urgent : contested ? Urgency.soon : byAge(i.createdAt, now), at: i.createdAt,
              first: safety));
        }
      }),
      if (session.canAssist) read('Clients sans réponse', () async {
        for (final ride in await api.silentArrivals(client, ref, admin)) {
          // Without a number nobody can be written to: nothing to do at once.
          final reached = ride.contactedAt != null, mute = ride.contact == 'none';
          found.add(AdminTask(key: 'silent:${ride.rideId}', section: AdminSection.assistance, icon: Icons.mark_chat_unread_outlined,
              title: reached ? 'Client sans réponse, déjà contacté' : mute ? 'Client sans réponse et sans numéro' : 'Client sans réponse : écris-lui',
              detail: ride.elsewhere ? 'Loin de l’arrivée · tu décides à ${doualaClock(ride.answerBefore)}'
                  : 'Chauffeur payé à ${doualaClock(ride.answerBefore)}',
              pill: waitedShort(ride.endedAt, now), urgency: reached || mute ? Urgency.normal : Urgency.urgent, at: ride.endedAt));
        }
      }),
      if (session.canAssist) read('Voyages bloqués', () async {
        for (final v in await api.lockedVoyages(client, ref, admin)) {
          final soon = v.departureAt.isBefore(now.add(const Duration(hours: 2)));
          found.add(AdminTask(key: 'voyage:${v.voyageId}', section: AdminSection.assistance, icon: Icons.lock_clock_outlined,
              title: 'Voyage bloqué', detail: '${v.failures} codes faux · départ le ${dayMonth(v.departureAt)}',
              pill: 'Départ ${clock(v.departureAt)}', urgency: soon ? Urgency.urgent : Urgency.soon, at: v.departureAt));
        }
      }),
      if (session.canAssist) read('Voyages à régler', () async {
        for (final seat in await api.unsettledSeats(client, ref, admin)) {
          found.add(AdminTask(key: 'seat:${seat.reservationId}', section: AdminSection.assistance, icon: Icons.rule_rounded,
              title: 'Voyage à régler · ${francs(seat.totalXaf)}',
              detail: '${seat.fromPlace} → ${seat.toPlace} · ${seat.reported ? 'problème signalé' : seat.absenceClaimed ? 'absence sans preuve' : 'non démarré à temps'}',
              pill: waitedShort(seat.arrivalAt, now), urgency: byAge(seat.arrivalAt, now), at: seat.arrivalAt));
        }
      }),
      if (session.canAssist) read('Objets à rapporter', () async {
        final List<AdminReturn> returns;
        try {
          returns = await api.returns(client, ref, admin);
        } on ApiProblem catch (problem) {
          // A server from before this function has none.
          if (problem.status == 404) return;
          rethrow;
        }
        for (final r in returns.where((r) => r.waits)) {
          final since = r.decidable ? r.changedAt : r.askedAt;
          found.add(AdminTask(key: 'return:${r.returnId}', section: AdminSection.assistance, icon: Icons.assignment_return_outlined,
              title: r.decidable ? 'Objet à rapporter · ${francs(r.priceXaf!)}' : 'Objet à rapporter',
              detail: '${r.title} · ${r.decidable ? 'argent à décider' : 'chauffeur à appeler'}',
              pill: waitedShort(since, now), urgency: r.decidable ? Urgency.urgent : Urgency.soon, at: since));
        }
      }),
      // K108: the provider moved its fees and nothing follows before his answer.
      if (session.canSwitch) read('Frais de paiement', () async {
        final rates = await api.providerRates(client, ref, admin), notice = rates.notice;
        if (notice == null) return;
        found.add(AdminTask(key: 'provider-rates', section: AdminSection.controls, icon: Icons.percent_rounded,
            title: notice.rates == null ? 'Frais inattendus chez ${rates.provider}' : '${rates.provider} a changé ses frais',
            detail: 'À valider · repéré ${waited(notice.foundAt, now)}',
            pill: waitedShort(notice.foundAt, now), urgency: Urgency.urgent, at: notice.foundAt));
      }),
      if (session.canFinance) read('Argent', () async {
        for (final c in await api.financeCases(client, ref, admin)) {
          final age = byAge(c.createdAt, now);
          final flagged = c.state == 'review' || c.state == 'failed';
          found.add(AdminTask(key: 'finance:${c.id}', section: AdminSection.finance,
              icon: c.kind == 'payment' ? Icons.south_west_rounded : Icons.north_east_rounded,
              title: '${c.kind == 'payment' ? 'Paiement' : 'Retrait d’argent'} · ${francs(c.amountXaf)}',
              detail: [_methods[c.method]!, if (!flagged) _financeStates[c.state]!, waited(c.createdAt, now)].join(' · '),
              pill: flagged ? _financeStates[c.state]! : waitedShort(c.createdAt, now),
              urgency: age == Urgency.urgent ? Urgency.urgent : flagged ? Urgency.soon : age, at: c.createdAt));
        }
      }),
      // Founder, 16 December 2026 (« Alerte, blocage si fraude »): never « tout est à jour » while the money waits for a look.
      if (session.canFinance) read('Contrôles de l’argent', () async {
        final c = await api.moneyControls(client, ref, admin);
        if (c.withdrawalsPaused) {
          found.add(AdminTask(key: 'withdrawals-paused', section: AdminSection.finance, icon: Icons.gpp_maybe_outlined,
              title: 'Retraits d’argent arrêtés par sécurité',
              detail: c.mayDecide ? 'Historique de l’argent modifié · à regarder vite'
                  : 'Historique de l’argent modifié · le fondateur décide',
              pill: 'Urgent', urgency: Urgency.urgent, at: c.alarms.isEmpty ? now : c.alarms.map((a) => a.raisedAt).reduce((a, b) => a.isBefore(b) ? a : b),
              first: true));
        }
        if (c.openGaps > 0) {
          final oldest = c.gaps.map((g) => g.foundAt).reduce((a, b) => a.isBefore(b) ? a : b);
          found.add(AdminTask(key: 'provider-gaps', section: AdminSection.finance, icon: Icons.compare_arrows_rounded,
              title: c.openGaps == 1 ? '1 écart entre Ouimoon et SasPay' : '${c.openGaps} écarts entre Ouimoon et SasPay',
              detail: 'Trouvé${c.openGaps == 1 ? '' : 's'} ${waited(oldest, now)} · aucun solde n’a changé',
              pill: waitedShort(oldest, now), urgency: Urgency.soon, at: oldest));
        }
        if (c.comparisonLate) {
          found.add(AdminTask(key: 'comparison-late', section: AdminSection.finance, icon: Icons.sync_problem_rounded,
              title: 'Comparaison avec SasPay en retard', detail: 'SasPay ne donne plus sa liste depuis plus de deux jours',
              pill: 'En retard', urgency: Urgency.soon, at: c.comparedAt ?? now));
        }
      }),
      // E5: a refund the service client granted waits for a finance agent.
      if (session.canFinance) read('Remboursements', () async {
        for (final r in await api.refunds(client, ref, admin, 'pending')) {
          // Review 7, L3: its dispute was reported 24 hours before its deadline; the incident list, when read, says more.
          final due = r.decisionDueAt;
          if (due != null && now.difference(due.subtract(_decisionWithin)) > _alertAfter) {
            disputes.putIfAbsent(r.incidentId, () => _Waiting(due.subtract(_decisionWithin), due, undecided: false));
          }
          found.add(AdminTask(key: 'refund:${r.refundId}', section: AdminSection.finance, icon: Icons.undo_rounded,
              title: 'Remboursement · ${francs(r.amountXaf)}',
              detail: [reservationKindLabels[r.reservationKind]!, r.fault == 'driver' ? 'chauffeur en tort' : 'personne en tort',
                'décidé ${waited(r.decidedAt, now)}'].join(' · '),
              pill: waitedShort(r.decidedAt, now), urgency: byAge(r.decidedAt, now), at: r.decidedAt));
        }
      }),
      if (session.canFinance && readsSummary) read('Totaux de l’argent', () async {
        _finance = await api.financeOverview(client, ref, admin);
      }),
      if (session.canHandlePrivacy) read('Données personnelles', () async {
        for (final p in await api.privacyRequests(client, ref, admin)) {
          if (!p.open) continue;
          found.add(AdminTask(key: 'privacy:${p.requestId}', section: AdminSection.privacy,
              icon: p.kind == 'deletion' ? Icons.person_remove_outlined : Icons.folder_shared_outlined,
              title: p.kind == 'deletion' ? 'Suppression de compte' : 'Accès à ses données',
              detail: 'Demande reçue ${waited(p.receivedAt, now)}', pill: waitedShort(p.receivedAt, now),
              urgency: byAge(p.receivedAt, now), at: p.receivedAt));
        }
      }),
      if (session.canManageTeam && readsSummary) read('Équipe', () async {
        _team = await api.team(client, ref, admin);
      }, shown: _team),
      if (session.canSeeStatistics && readsSummary) read('Activité', () async {
        _week = await api.statistics(client, ref, admin, 7);
      }, shown: _week),
      if (session.canSeeConnectionZones && readsSummary) read('Connectés', () async {
        _zones = await api.connectionZones(client, ref, admin);
      }, shown: _zones),
      // Founder, 6 December 2026: 80 % of the hour or of the day, or the limit reached, waits for whoever may raise it.
      if (session.canManageEmailBudget) read('Budget d’e-mails', () async {
        final budget = await api.emailBudget(client, ref, admin);
        if (budget.alert == null) return;
        final reached = budget.alert == 'reached';
        found.add(AdminTask(key: 'email-budget', section: AdminSection.emailBudget,
            icon: reached ? Icons.unsubscribe_outlined : Icons.mark_email_unread_outlined,
            title: reached ? 'Budget d’e-mails : limite atteinte' : 'Budget d’e-mails : 80\u202f% atteint',
            detail: emailUsageLine(budget), pill: '${budget.percent}\u202f%',
            urgency: reached ? Urgency.urgent : Urgency.soon, at: now));
      }),
    ]);
    // A video sent with a file under review is seen in that file: it is not a second task.
    final files = {for (final t in found) if (t.applicationId != null) t.applicationId};
    final alone = [for (final v in videos) if (v.applicationId == null || !files.contains(v.applicationId)) v];
    if (alone.isNotEmpty) {
      final oldest = alone.map((v) => v.sentAt).reduce((a, b) => a.isBefore(b) ? a : b), many = alone.length > 1;
      found.add(AdminTask(key: 'identity-videos', section: AdminSection.applications, icon: Icons.video_camera_front_outlined,
          title: many ? '${alone.length} vidéos d’identité à examiner' : 'Vidéo d’identité à examiner',
          detail: '${many ? 'La plus ancienne envoyée' : 'Envoyée'} ${waited(oldest, now)}',
          pill: waitedShort(oldest, now), urgency: byAge(oldest, now), at: oldest));
    }
    final waiting = disputes.values.toList();
    // Founder, 6 December 2026 (« Alertes, puis toi »): a payment dispute is decided within 24 hours; after 12 hours, one line
    // for the team, whatever the number. At 24 hours the server e-mails the founder.
    if (waiting.isNotEmpty) {
      final n = waiting.length, late = waiting.where((w) => w.late(now)).length;
      final refunds = waiting.where((w) => !w.undecided).length;
      final oldest = waiting.map((w) => w.since).reduce((a, b) => a.isBefore(b) ? a : b);
      final dues = [for (final w in waiting) if (w.due != null && !w.late(now)) w.due!]..sort();
      found.add(AdminTask(key: 'payment-disputes-12h',
          section: session.canAssist && waiting.any((w) => w.undecided) || !session.canFinance ? AdminSection.assistance
              : AdminSection.finance,
          icon: Icons.hourglass_bottom_rounded,
          title: n == 1 ? '1 contestation de paiement attend depuis plus de 12\u202fh'
              : '$n contestations de paiement attendent depuis plus de 12\u202fh',
          detail: [
            if (late == 0) dues.isEmpty ? 'À traiter dans les 24\u202fh qui suivent chaque signalement'
                : 'À traiter avant le ${doualaMoment(dues.first)}, heure de Douala'
            else late == n ? 'Délai de 24\u202fh dépassé' : '$late sur $n ${late == 1 ? 'a' : 'ont'} dépassé le délai de 24\u202fh',
            if (refunds > 0) refunds == 1 ? '1 remboursement attend la finance' : '$refunds remboursements attendent la finance',
          ].join(' · '),
          pill: late > 0 ? 'En retard' : 'Plus de 12\u202fh',
          urgency: late > 0 ? Urgency.urgent : Urgency.soon, at: oldest));
    }
    if (_disposed || generation != _generation) return;
    found.sort((a, b) {
      if (a.first != b.first) return a.first ? -1 : 1;
      final byUrgency = a.urgency.index.compareTo(b.urgency.index);
      return byUrgency != 0 ? byUrgency : a.at.compareTo(b.at);
    });
    _tasks = List.unmodifiable(found);
    _problems..clear()..addAll(problems);
    _loading = false;
    _notify();
  }

  void _notify() { if (!_disposed) notifyListeners(); }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// A word in a coloured capsule: red « urgent », orange « soon », grey otherwise.
class UrgencyPill extends StatelessWidget {
  const UrgencyPill(this.text, this.urgency, {super.key});
  final String text;
  final Urgency urgency;

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = switch (urgency) {
      Urgency.urgent => (AdminColors.red, AdminColors.redWash),
      Urgency.soon => (AdminColors.amber, AdminColors.amberWash),
      Urgency.normal => (AdminColors.mute, AdminColors.chip),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(text, maxLines: 1, style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()])),
    );
  }
}

/// Status and age stay next to the title. Details use the full line on a phone.
class TaskRow extends StatelessWidget {
  const TaskRow({super.key, required this.icon, required this.title, required this.detail, this.pill, this.urgency = Urgency.normal,
      this.onTap, this.actionLabel, this.selected = false});
  final IconData icon;
  final String title, detail;
  final String? pill;
  final String? actionLabel;
  final Urgency urgency;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final urgent = urgency == Urgency.urgent;
    return Material(
      color: selected ? AdminColors.accentWash : Colors.transparent,
      borderRadius: AdminRadii.tile,
      child: InkWell(
        onTap: onTap,
        borderRadius: AdminRadii.tile,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: LayoutBuilder(builder: (context, box) {
            final space = box.maxWidth * 14 / MediaQuery.textScalerOf(context).scale(14);
            final action = onTap == null ? null : actionLabel;
            final narrow = space < (action == null ? 335 : 435);
            final stacked = space < (action == null ? 265 : 382);
            final status = pill == null ? null : urgency == Urgency.normal
                ? Text(pill!, style: text.bodySmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]))
                : UrgencyPill(pill!, urgency);
            return Padding(
              padding: EdgeInsets.symmetric(horizontal: narrow ? 10 : 14, vertical: 10),
              child: Row(children: [
                if (!narrow) ...[
                  Icon(icon, size: 20, color: urgent ? AdminColors.red : AdminColors.mute),
                  const SizedBox(width: 12),
                ] else if (urgent) ...[
                  Container(width: 3, height: 24, decoration: BoxDecoration(color: AdminColors.red, borderRadius: AdminRadii.control)),
                  const SizedBox(width: 8),
                ],
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Row(children: [
                    Expanded(child: Text(title, style: text.titleSmall)),
                    if (status != null && !stacked) ...[const SizedBox(width: 6), status],
                  ]),
                  if (stacked && status != null) Padding(padding: const EdgeInsets.only(top: 4), child: status),
                  if (detail.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(detail, maxLines: urgent ? null : 2, overflow: urgent ? TextOverflow.visible : TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(color: urgent ? AdminColors.soft : AdminColors.mute)),
                  ],
                ])),
                if (action != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    constraints: BoxConstraints(minHeight: 40, maxWidth: box.maxWidth * 0.34),
                    decoration: BoxDecoration(color: urgent ? AdminColors.ink : AdminColors.chip,
                        borderRadius: AdminRadii.control, border: urgent ? Border.all(color: AdminColors.ink) : null),
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                    child: Text(action, textAlign: TextAlign.center, style: text.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700, color: urgent ? AdminColors.paper : AdminColors.ink)),
                  ),
                ] else if (onTap != null) Padding(padding: const EdgeInsets.only(left: 6),
                    child: Icon(Icons.chevron_right_rounded, size: 18, color: AdminColors.mute)),
              ]),
            );
          }),
        ),
      ),
    );
  }
}

/// A grey block standing for text not read yet.
class LoadingBar extends StatelessWidget {
  const LoadingBar({super.key, required this.width, this.height = 14});
  final double width, height;

  @override
  Widget build(BuildContext context) => Container(width: width, height: height,
      decoration: BoxDecoration(color: AdminColors.chip, borderRadius: BorderRadius.circular(6)));
}

/// Rows the shape of [TaskRow], shown while the list is read for the first time instead of an empty page.
class LoadingRows extends StatelessWidget {
  const LoadingRows({super.key, this.count = 3});
  final int count;

  @override
  Widget build(BuildContext context) => Semantics(label: 'Chargement', child: ExcludeSemantics(child: Column(children: [
    for (var i = 0; i < count; i++) ...[
      if (i > 0) const Divider(indent: 66),
      ConstrainedBox(constraints: const BoxConstraints(minHeight: 68), child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        child: Row(children: [
          Container(width: 40, height: 40, decoration: BoxDecoration(color: AdminColors.chip, borderRadius: AdminRadii.tile)),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FractionallySizedBox(widthFactor: i.isEven ? 0.5 : 0.38, child: const LoadingBar(width: double.infinity)),
            const SizedBox(height: 8),
            const FractionallySizedBox(widthFactor: 0.7, child: LoadingBar(width: double.infinity, height: 12)),
          ])),
        ]),
      )),
    ],
  ])));
}

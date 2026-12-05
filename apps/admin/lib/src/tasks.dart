import 'package:flutter/material.dart';

import 'admin_theme.dart';
import 'agent_session.dart';
import 'finance_page.dart' show francs;

export 'finance_page.dart' show francs;
import 'models.dart';

/// Where a task is handled: one section of the administration per kind of work.
enum AdminSection { today, tasks, applications, assistance, finance, promotions, privacy, team, grants, notes, audit, upcoming }

/// The colour of a task's pill. It always comes with a word: the colour alone never carries the information.
enum Urgency { urgent, soon, normal }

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
  int _generation = 0;

  List<AdminTask>? get tasks => _tasks;
  List<String> get problems => List.unmodifiable(_problems);
  bool get loading => _loading;
  FinanceOverview? get finance => _finance;
  TeamView? get team => _team;
  DateTime get now => _now();

  /// The functions that bring work into « À traiter ».
  bool get hasWork => session.canExamine || session.canAssist || session.canFinance || session.canHandlePrivacy;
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
    Future<void> read(String what, Future<void> Function() action) async {
      try {
        await action();
      } on Object catch (problem) {
        session.handleSessionLoss(problem);
        problems.add('$what : ${messageFor(problem)}');
      }
    }

    final api = session.api, ref = session.clientRef;
    await Future.wait([
      if (session.canExamine) read('Candidatures', () async {
        for (final item in await api.workItems(client, ref, admin)) {
          found.add(AdminTask(key: 'application:${item.applicationId}', section: AdminSection.applications,
              icon: item.category == 'taxi' ? Icons.local_taxi_outlined : Icons.directions_car_outlined,
              title: item.category == 'taxi' ? 'Candidature taxi' : 'Candidature voiture',
              detail: 'Envoyée ${waited(item.submittedAt, now)}${item.version > 1 ? ' · version ${item.version}' : ''}',
              pill: waitedShort(item.submittedAt, now), urgency: byAge(item.submittedAt, now), at: item.submittedAt,
              applicationId: item.applicationId));
        }
      }),
      if (session.canAssist) read('Incidents', () async {
        for (final i in await api.incidents(client, ref, admin)) {
          if (i.state == 'decided') continue;
          final safety = i.category == 'safety', contested = i.state == 'contested';
          final first = i.messages.first;
          final who = switch (first.$1) { 'client' => 'Client', 'driver' => 'Chauffeur', _ => 'Assistance' };
          found.add(AdminTask(key: 'incident:${i.incidentId}', section: AdminSection.assistance,
              icon: safety ? Icons.health_and_safety_outlined : Icons.support_agent_outlined,
              title: incidentTitles[i.category]!,
              detail: [if (!contested) incidentStateLabels[i.state]!, '${contested ? 'Ouvert' : 'ouvert'} ${waited(i.createdAt, now)}',
                if (first.$4 != null && first.$4!.trim().isNotEmpty) '$who : ${first.$4!.trim()}'].join(' · '),
              pill: safety ? 'Urgent' : contested ? 'Contesté' : waitedShort(i.createdAt, now),
              urgency: safety ? Urgency.urgent : contested ? Urgency.soon : byAge(i.createdAt, now), at: i.createdAt, first: safety));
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
      if (session.canFinance) read('Argent', () async {
        for (final c in await api.financeCases(client, ref, admin)) {
          final age = byAge(c.createdAt, now);
          final flagged = c.state == 'review' || c.state == 'failed';
          found.add(AdminTask(key: 'finance:${c.id}', section: AdminSection.finance,
              icon: c.kind == 'payment' ? Icons.south_west_rounded : Icons.north_east_rounded,
              title: '${c.kind == 'payment' ? 'Paiement' : 'Retrait'} · ${francs(c.amountXaf)}',
              detail: [_methods[c.method]!, if (!flagged) _financeStates[c.state]!, waited(c.createdAt, now)].join(' · '),
              pill: flagged ? _financeStates[c.state]! : waitedShort(c.createdAt, now),
              urgency: age == Urgency.urgent ? Urgency.urgent : flagged ? Urgency.soon : age, at: c.createdAt));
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
      }),
    ]);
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(text, maxLines: 1, style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()])),
    );
  }
}

/// A row of a work list: a tile with the kind of work, the title, one line of detail, the pill and a chevron.
class TaskRow extends StatelessWidget {
  const TaskRow({super.key, required this.icon, required this.title, required this.detail, this.pill, this.urgency = Urgency.normal,
      this.onTap, this.selected = false});
  final IconData icon;
  final String title, detail;
  final String? pill;
  final Urgency urgency;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: selected ? AdminColors.wash : Colors.transparent,
      borderRadius: AdminRadii.tile,
      child: InkWell(
        onTap: onTap,
        borderRadius: AdminRadii.tile,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 68),
          child: LayoutBuilder(builder: (context, box) {
            // A very narrow phone (Galaxy Fold closed, first iPhone SE): the pill goes under the text, which keeps its width.
            final compact = box.maxWidth < 340;
            return Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12, vertical: 10),
            child: Row(children: [
              Container(width: 40, height: 40, alignment: Alignment.center,
                  decoration: const BoxDecoration(color: AdminColors.chip, borderRadius: AdminRadii.tile),
                  child: Icon(icon, size: 22, color: AdminColors.ink)),
              SizedBox(width: compact ? 10 : 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                const SizedBox(height: 2),
                Text(detail, maxLines: compact ? 2 : 1, overflow: TextOverflow.ellipsis, style: text.bodySmall),
                if (compact && pill != null) Padding(padding: const EdgeInsets.only(top: 6), child: UrgencyPill(pill!, urgency)),
              ])),
              if (!compact && pill != null) ...[const SizedBox(width: 10), UrgencyPill(pill!, urgency)],
              if (onTap != null) const Padding(padding: EdgeInsets.only(left: 4),
                  child: Icon(Icons.chevron_right_rounded, color: AdminColors.mute)),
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

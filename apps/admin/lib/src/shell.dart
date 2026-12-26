import 'package:flutter/material.dart';

import 'account_id.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'assistance_pages.dart';
import 'commercials_page.dart';
import 'controls_page.dart';
import 'driver_pieces_page.dart';
import 'email_budget_page.dart';
import 'finance_page.dart' show FinancePage;
import 'founder_notes_page.dart';
import 'governance_pages.dart';
import 'media_page.dart';
import 'pages.dart';
import 'people_page.dart';
import 'promotions_page.dart';
import 'maps_page.dart';
import 'settings_page.dart';
import 'staff_notices.dart';
import 'staff_notices_page.dart';
import 'statistics_page.dart';
import 'support_mail.dart';
import 'tasks.dart';
import 'team_page.dart';
import 'zones_page.dart';

/// Direction B, « File de travail » (founder, 4 December 2026): every agent lands on the work that waits for them. The
/// founder starts on « Aujourd'hui »; an agent with several kinds of work on « À traiter »; an agent with one kind of work
/// straight on it. A computer shows a sidebar grouped by job, a phone four tabs at most.
class _Info {
  const _Info(this.label, this.short, this.icon, this.selected);
  final String label, short;
  final IconData icon, selected;
}

const _infos = {
  AdminSection.today: _Info('Aujourd’hui', 'Aujourd’hui', Icons.wb_sunny_outlined, Icons.wb_sunny),
  AdminSection.tasks: _Info('À traiter', 'À traiter', Icons.inbox_outlined, Icons.inbox),
  AdminSection.controls: _Info('Commandes', 'Commandes', Icons.power_settings_new_outlined, Icons.power_settings_new),
  AdminSection.applications: _Info('Candidatures', 'Candidatures', Icons.badge_outlined, Icons.badge),
  AdminSection.assistance: _Info('Assistance', 'Assistance', Icons.support_agent_outlined, Icons.support_agent),
  AdminSection.people: _Info('Personnes', 'Personnes', Icons.people_outline, Icons.people),
  AdminSection.supportMail: _Info('Boîte assistance', 'Boîte', Icons.mail_outline, Icons.mail),
  AdminSection.finance: _Info('Argent', 'Argent', Icons.account_balance_wallet_outlined, Icons.account_balance_wallet),
  AdminSection.promotions: _Info('Offres de lancement', 'Offres', Icons.local_offer_outlined, Icons.local_offer),
  AdminSection.commercials: _Info('Commerciaux', 'Commerciaux', Icons.handshake_outlined, Icons.handshake),
  AdminSection.privacy: _Info('Données personnelles', 'Données', Icons.shield_outlined, Icons.shield),
  AdminSection.statistics: _Info('Statistiques', 'Statistiques', Icons.insights_outlined, Icons.insights),
  AdminSection.zones: _Info('Connexions par ville', 'Villes', Icons.place_outlined, Icons.place),
  AdminSection.media: _Info('Médiathèque', 'Médiathèque', Icons.photo_library_outlined, Icons.photo_library),
  AdminSection.team: _Info('Équipe', 'Équipe', Icons.groups_outlined, Icons.groups),
  AdminSection.grants: _Info('Accès des agents', 'Accès', Icons.key_outlined, Icons.key),
  AdminSection.emailBudget: _Info('Budget d’e-mails', 'E-mails', Icons.forward_to_inbox_outlined, Icons.forward_to_inbox),
  AdminSection.settings: _Info('Réglages', 'Réglages', Icons.tune_outlined, Icons.tune),
  AdminSection.maps: _Info('Cartes', 'Cartes', Icons.map_outlined, Icons.map),
  AdminSection.notes: _Info('Carnet du fondateur', 'Carnet', Icons.menu_book_outlined, Icons.menu_book),
  AdminSection.audit: _Info('Journal', 'Journal', Icons.receipt_long_outlined, Icons.receipt_long),
  AdminSection.upcoming: _Info('Mes outils', 'Mes outils', Icons.construction_outlined, Icons.construction),
};

IconData sectionIcon(AdminSection section) => _infos[section]!.icon;

const _groups = [
  ('Pilotage', [AdminSection.today, AdminSection.tasks, AdminSection.controls]),
  ('Opérations', [AdminSection.applications, AdminSection.assistance, AdminSection.people, AdminSection.supportMail, AdminSection.finance,
    AdminSection.promotions, AdminSection.commercials, AdminSection.privacy]),
  ('Communication', [AdminSection.statistics, AdminSection.zones, AdminSection.media]),
  ('Ouimoon', [AdminSection.team, AdminSection.grants, AdminSection.emailBudget, AdminSection.settings, AdminSection.maps, AdminSection.notes,
    AdminSection.audit,
    AdminSection.upcoming]),
];

/// The sections this session may open, in the sidebar's order. The server checks every call again. E6 (founder,
/// 5 December 2026): every function opens its own section, a chief's « Équipe » comes in addition to the tools of the post,
/// and « Aucun accès pour le moment » is left only to a session holding no working function at all. Founder, 6 December
/// 2026: the e-mail budget's alert goes to « À traiter » for whoever holds EMAIL_BUDGET along with other tools, so it is
/// seen on arrival; with that page alone, the page itself shows the alert.
List<AdminSection> sectionsFor(AgentSession s) {
  final kindsOfWork = [s.canExamine, s.canAssist, s.canFinance, s.canHandlePrivacy].where((held) => held).length;
  final tools = [s.canExamine, s.canAssist, s.canFinance, s.canSeePromotions, s.canHandlePrivacy, s.canSeeStatistics,
    s.canManageMedia, s.canManageTeam, s.canReadAudit, s.canSeeConnectionZones, s.canUseSupportMail].where((held) => held).length;
  final held = {
    if (s.canManageGrants) AdminSection.today,
    if (s.canManageGrants || kindsOfWork >= 2 || (s.canManageEmailBudget && tools >= 1)) AdminSection.tasks,
    // Founder, 21 December 2026 (« une main mise total sur l'app »): his alone.
    if (s.canManageGrants) AdminSection.controls,
    if (s.canExamine) AdminSection.applications,
    if (s.canAssist) AdminSection.assistance,
    // Founder, 21 December 2026: the sheets of people, for him and the assistance only.
    if (s.canAssist || s.canManageGrants) AdminSection.people,
    if (s.canUseSupportMail) AdminSection.supportMail,
    if (s.canFinance) AdminSection.finance,
    if (s.canSeePromotions) AdminSection.promotions,
    // Founder, 24 December 2026 (« Toi, l'adjoint, les finances »): who signed up which driver.
    if (s.canSeeCommercials) AdminSection.commercials,
    if (s.canHandlePrivacy) AdminSection.privacy,
    if (s.canSeeStatistics) AdminSection.statistics,
    if (s.canSeeConnectionZones) AdminSection.zones,
    if (s.canManageMedia) AdminSection.media,
    if (s.canManageTeam) AdminSection.team,
    if (s.canManageGrants) AdminSection.grants,
    if (s.canManageEmailBudget) AdminSection.emailBudget,
    // Founder, 6 December 2026: the payment-dispute window is the super administrator's alone.
    if (s.canManageGrants) AdminSection.settings,
    // Founder, 20 December 2026 (« Bouton dans l'admin »): the map of the passengers and the drivers' one.
    if (s.canManageGrants) AdminSection.maps,
    if (s.canManageGrants) AdminSection.notes,
    if (s.canReadAudit) AdminSection.audit,
  };
  final sections = [for (final group in _groups) ...group.$2.where(held.contains)];
  return sections.isEmpty ? const [AdminSection.upcoming] : sections;
}

/// The phone's tabs: the daily work first; the founder keeps « Équipe » at hand.
List<AdminSection> phoneOrder(List<AdminSection> sections) {
  final first = [AdminSection.today, AdminSection.tasks, if (sections.contains(AdminSection.today)) AdminSection.team];
  return [...first.where(sections.contains), ...sections.where((s) => !first.contains(s))];
}

String _today(DateTime now) {
  const days = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
  const months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre',
    'décembre'];
  final d = days[now.weekday - 1];
  return '${d[0].toUpperCase()}${d.substring(1)} ${now.day} ${months[now.month - 1]}';
}

/// The administration once an administrative session is open.
class Workspace extends StatefulWidget {
  const Workspace({super.key, required this.session});
  final AgentSession session;
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final TaskBoard _board = TaskBoard(widget.session);
  /// K61 (founder, 16 December 2026): what waits in this person's work, at the top of every page.
  late final NoticeBell _bell = NoticeBell(widget.session);
  ModalRoute<String>? _notices;
  late List<AdminSection> _sections = sectionsFor(widget.session);
  late AdminSection _section = _sections.first;
  AdminTask? _selected;
  AgentSession get s => widget.session;
  /// The pages already opened stay alive, so coming back shows at once what they read; one left for more than a
  /// minute is built again, which reads the server again.
  // Reparent the existing pages when a rotation replaces the sidebar with phone tabs.
  // Text controllers, filters and requests stay with the same agent and section.
  final _workspaceKey = GlobalKey();
  final Map<AdminSection, Key> _kept = {};
  final Map<AdminSection, DateTime> _left = {};
  static const _fresh = Duration(seconds: 60);
  /// The page just opened fades in over a fifth of a second (founder, 4 December 2026: fluide, pas gênant).
  late final AnimationController _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 200), value: 1);
  late final Animation<double> _opacity = CurvedAnimation(parent: _fade, curve: Curves.easeOut);

  @override
  void initState() {
    super.initState();
    if (_sections.contains(AdminSection.today) || _sections.contains(AdminSection.tasks)) _board.load();
    WidgetsBinding.instance.addObserver(this);
    _bell.start();
    _bell.keepPhone().then((stopped) { if (stopped && mounted) _sayStopped(); });
    s.push.listen(opened: _follow, arrived: _bell.arrived);
    // Opened by touching a notification: straight to the work it speaks of.
    final asked = s.push.takeOpening();
    if (asked != null) WidgetsBinding.instance.addPostFrameCallback((_) => _follow(asked));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _bell.front(state == AppLifecycleState.resumed);

  /// Nobody finds out a week later that the dangers no longer reach their phone.
  void _sayStopped() => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: const Text('Cet appareil ne reçoit plus tes notifications.'),
    duration: const Duration(days: 1), showCloseIcon: true,
    action: SnackBarAction(label: 'Réactiver', onPressed: () { if (mounted) _openNotices(); }),
  ));

  /// A notification was touched: its page, or the list when it speaks of several.
  void _follow(String section) {
    if (!mounted) return;
    _bell.touch();
    final wanted = AdminSection.values.asNameMap()[section];
    if (wanted == null || !_sections.contains(wanted)) { _openNotices(); return; }
    _goToWork(wanted);
  }

  /// The page a notification speaks of, read again so that what it speaks of is in it. A file being examined, a window, a
  /// text: never closed without a word.
  Future<void> _goToWork(AdminSection wanted) async {
    _wanted = wanted;
    // The question already on the screen now speaks of the latest notification touched.
    if (_asking) return;
    final navigator = Navigator.of(context), list = _notices;
    // The list closes first: what counts is what is under it.
    if (list != null && list.isActive) {
      navigator.popUntil((route) => route == list);
      navigator.pop();
    }
    final what = _inProgress(wanted);
    if (what != null && !await _leaves(what)) return;
    if (!mounted) return;
    navigator.popUntil((route) => route.isFirst);
    _selected = null;
    final latest = _wanted;
    if (latest != wanted) return _goToWork(latest);
    if (_kept.containsKey(wanted)) _kept[wanted] = UniqueKey();
    _go(wanted);
  }
  late AdminSection _wanted;

  static const _here = 'Ce que tu as commencé ici et pas encore envoyé sera perdu.';

  /// What opening this page would lose, as the question says it; null when nothing is in progress.
  String? _inProgress(AdminSection wanted) {
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return _here;
    // On a wide screen, the file is examined beside the list.
    if (_section == AdminSection.tasks && (_selected?.applicationId != null
        || _selected?.key == driverPiecesTask || _selected != null && _typed(context as Element))) {
      return _here;
    }
    final key = _kept[wanted];
    if (key == null) return null;
    Element? page;
    void find(Element element) {
      if (page != null) return;
      if (element.widget.key == key) { page = element; return; }
      element.visitChildren(find);
    }
    context.visitChildElements(find);
    if (page == null || !_typed(page!)) return null;
    return wanted == _section ? _here : 'Le texte commencé dans « ${_infos[wanted]!.label} » et pas encore envoyé sera perdu.';
  }

  bool _asking = false;
  Future<bool> _leaves(String what) async {
    _asking = true;
    final leaves = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Ouvrir ce travail ?'),
      content: Text(what),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Rester ici')),
        FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Ouvrir')),
      ],
    ));
    _asking = false;
    return leaves ?? false;
  }

  /// The bell: a whole page on a phone, a panel beside the work on a computer.
  Future<void> _openNotices() async {
    if (_notices != null || _asking) return;
    final view = NoticesView(session: s, bell: _bell);
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final ModalRoute<String> list = MediaQuery.sizeOf(context).width < 700
        ? MaterialPageRoute<String>(builder: (_) => view)
        : RawDialogRoute<String>(barrierDismissible: true, barrierLabel: 'Fermer les notifications',
            barrierColor: Colors.black54, transitionDuration: Duration(milliseconds: still ? 0 : 220),
            pageBuilder: (_, _, _) => Align(alignment: Alignment.centerRight, child: SizedBox(width: 440, child: view)),
            transitionBuilder: (_, animation, _, child) => SlideTransition(
                position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(CurvedAnimation(parent: animation,
                    curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic)), child: child));
    _notices = list;
    final section = await Navigator.of(context).push(list);
    _notices = null;
    if (!mounted) return;
    final wanted = AdminSection.values.asNameMap()[section];
    if (wanted != null && _sections.contains(wanted)) await _goToWork(wanted);
  }

  /// Somebody wrote in a field there. A field the page filled by itself (a usual reason, a threshold) has no cursor yet.
  static bool _typed(Element from) {
    var found = false;
    void visit(Element element) {
      if (found) return;
      final widget = element.widget;
      if (widget is EditableText && widget.controller.selection.isValid && widget.controller.text.trim().isNotEmpty) {
        found = true;
        return;
      }
      element.visitChildren(visit);
    }
    visit(from);
    return found;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    s.push.listen();
    _bell.dispose();
    _board.dispose();
    _fade.dispose();
    super.dispose();
  }

  void _go(AdminSection section) {
    if (section != _section) {
      _left[_section] = DateTime.now();
      final left = _left[section];
      if (left != null && DateTime.now().difference(left) > _fresh) _kept[section] = UniqueKey();
      if (!(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) _fade.forward(from: 0);
    }
    setState(() { _section = section; _selected = null; });
    if (section == AdminSection.today || section == AdminSection.tasks) _board.load();
  }

  Widget _page(AdminSection section) => switch (section) {
    AdminSection.today => TodayPage(board: _board, onOpen: _open, onGo: _go),
    AdminSection.tasks => _queue(),
    AdminSection.applications => QueuePage(session: s),
    AdminSection.assistance => AssistancePage(session: s),
    AdminSection.people => PeoplePage(session: s),
    AdminSection.supportMail => SupportMailPage(session: s),
    AdminSection.finance => FinancePage(session: s),
    AdminSection.promotions => PromotionsPage(session: s),
    AdminSection.commercials => CommercialsPage(session: s),
    AdminSection.privacy => PrivacyPage(session: s),
    AdminSection.statistics => StatisticsPage(session: s),
    AdminSection.zones => ZonesPage(session: s),
    AdminSection.media => MediaPage(session: s),
    AdminSection.team => TeamPage(session: s),
    AdminSection.grants => GrantsPage(session: s),
    AdminSection.emailBudget => EmailBudgetPage(session: s),
    AdminSection.settings => SettingsPage(session: s),
    AdminSection.maps => MapsPage(session: s),
    AdminSection.controls => ControlsPage(session: s),
    AdminSection.notes => FounderNotesPage(session: s),
    AdminSection.audit => AuditPage(session: s),
    AdminSection.upcoming => ComingSoonPage(session: s),
  };

  /// Every page opened so far, the current one on top; the others wait, hidden and still.
  Widget _pages() {
    _kept.putIfAbsent(_section, UniqueKey.new);
    return FadeTransition(key: _workspaceKey, opacity: _opacity, child: Stack(fit: StackFit.expand, children: [
      for (final MapEntry(key: section, value: key) in _kept.entries)
        KeyedSubtree(key: key, child: Offstage(offstage: section != _section, child: TickerMode(enabled: section == _section,
            // Each page scrolls on its own: hidden pages must not share the screen's scroll controller.
            child: PrimaryScrollController.none(child: _framed(_page(section)))))),
    ]));
  }

  /// Reading pages keep a comfortable line length on a wide screen; « Personnes » puts the sheet beside its list.
  Widget _framed(Widget page) {
    if (page is PeoplePage) return page;
    final width = page is TodayPage ? 1240.0 : page is _QueueLayout ? double.infinity : 880.0;
    return Align(alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: width), child: page));
  }

  Widget _queue() => _QueueLayout(
    list: TasksPage(board: _board, onOpen: _open, selected: _selected?.key),
    selected: _selected != null,
    detail: _detail,
    onBack: () => setState(() => _selected = null),
  );

  /// A task opens where it is handled: beside the list on a wide screen, as its own page on a phone.
  Future<void> _open(AdminTask task) async {
    final width = MediaQuery.sizeOf(context).width;
    if (width >= 1180 && _section == AdminSection.tasks) {
      setState(() => _selected = task);
      return;
    }
    if (task.applicationId != null) {
      await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ReviewPage(session: s, applicationId: task.applicationId!)));
    } else if (task.key == driverPiecesTask) {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DriverPiecesQueuePage(session: s)));
    } else if (width >= 900 || (width >= 700 && MediaQuery.sizeOf(context).height < 500)) {
      _go(task.section);
      return;
    } else {
      final info = _infos[task.section]!;
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Scaffold(
          appBar: AppBar(title: Text(info.label)), body: _page(task.section))));
    }
    if (mounted) await _board.load();
  }

  void _devices() => showDialog<void>(context: context, builder: (_) => DevicesDialog(session: s));

  @override
  Widget build(BuildContext context) {
    _sections = sectionsFor(s);
    if (!_sections.contains(_section)) _section = _sections.first;
    // A phone held sideways is too low for two bars: it gets the sidebar, like a computer.
    final page = LayoutBuilder(builder: (context, box) =>
        box.maxWidth >= 900 || (box.maxWidth >= 700 && box.maxHeight < 500) ? _wide(box.maxWidth) : _narrow());
    // The bell asks the server only while somebody is here.
    return Listener(behavior: HitTestBehavior.translucent, onPointerDown: (_) => _bell.touch(), onPointerHover: (_) => _bell.touch(),
        onPointerSignal: (_) => _bell.touch(), child: page);
  }

  // Computer: the sidebar, then the page (and, for « À traiter » on a large screen, the task beside its list).
  Widget _wide(double width) {
    return Scaffold(body: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(width: width < 900 ? 226 : 260, child: _Sidebar(sections: _sections, current: _section, board: _board, session: s, onGo: _go,
          bell: _bell, onBell: _openNotices, onDevices: s.api.remembersDevices ? _devices : null)),
      const VerticalDivider(width: 1),
      Expanded(child: _pages()),
    ]));
  }

  Widget _detail() {
    final task = _selected;
    if (task == null) {
      return Center(child: Padding(padding: const EdgeInsets.all(32), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.touch_app_outlined, size: 36, color: AdminColors.mute),
        const SizedBox(height: 12),
        Text('Choisis une ligne pour la traiter ici.', style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
      ])));
    }
    if (task.applicationId != null) {
      return ReviewPage(key: ValueKey(task.key), session: s, applicationId: task.applicationId!,
          onDone: () { setState(() => _selected = null); _board.load(); });
    }
    if (task.key == driverPiecesTask) return DriverPiecesQueuePage(key: ValueKey(task.key), session: s);
    return KeyedSubtree(key: ValueKey('detail-${task.section}'), child: _framed(_page(task.section)));
  }

  // Phone: the name and the account at the top, the page, then four tabs at most (« Plus » holds the rest).
  Widget _narrow() {
    final ordered = phoneOrder(_sections);
    final overflow = ordered.length > 4;
    final bar = overflow ? ordered.take(3).toList() : ordered;
    final index = bar.indexOf(_section);
    return Scaffold(
      body: SafeArea(bottom: false, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _TopBar(session: s, bell: _bell, onBell: _openNotices, onDevices: s.api.remembersDevices ? _devices : null),
        Expanded(child: _pages()),
      ])),
      bottomNavigationBar: ordered.length < 2 ? null : AnimatedBuilder(animation: _board, builder: (context, _) => DecoratedBox(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: AdminColors.line))),
        child: NavigationBar(
          selectedIndex: index < 0 ? bar.length : index,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          onDestinationSelected: (i) => i < bar.length ? _go(bar[i]) : _more(ordered.skip(3).toList()),
          destinations: [
            for (final section in bar) _destination(section),
            if (overflow) const NavigationDestination(icon: Icon(Icons.more_horiz), label: 'Plus'),
          ],
        ),
      )),
    );
  }

  NavigationDestination _destination(AdminSection section) {
    final info = _infos[section]!;
    final count = section == AdminSection.tasks ? _board.tasks?.length ?? 0 : 0;
    Widget badge(IconData icon) => Badge(isLabelVisible: count > 0, backgroundColor: AdminColors.ink, textColor: AdminColors.paper,
        label: Text(count > 99 ? '99+' : '$count'), child: Icon(icon));
    return NavigationDestination(icon: badge(info.icon), selectedIcon: badge(info.selected), label: info.short);
  }

  Future<void> _more(List<AdminSection> rest) async {
    final picked = await showModalBottomSheet<AdminSection>(context: context, isScrollControlled: true,
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9), builder: (context) => SafeArea(
      child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
        for (final section in rest)
          ListTile(leading: Icon(_infos[section]!.icon), title: Text(_infos[section]!.label), selected: section == _section,
              selectedColor: AdminColors.ink, selectedTileColor: AdminColors.wash, onTap: () => Navigator.of(context).pop(section)),
        const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Divider()),
        ListTile(leading: const Icon(Icons.badge_outlined), title: const Text('Mon identifiant'),
            onTap: () { Navigator.of(context).pop(); showMyIdentity(this.context, s); }),
        if (s.api.remembersDevices)
          ListTile(leading: const Icon(Icons.devices_outlined), title: const Text('Mes appareils de confiance'),
              onTap: () { Navigator.of(context).pop(); _devices(); }),
        ListTile(leading: Icon(adminDarkMode.value ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
            title: Text(adminDarkMode.value ? 'Passer en thème clair' : 'Passer en thème sombre'),
            onTap: () { Navigator.of(context).pop(); toggleAdminTheme(); }),
        ListTile(leading: const Icon(Icons.logout), title: const Text('Se déconnecter'),
            onTap: () { Navigator.of(context).pop(); s.logout(); }),
      ]),
    ));
    if (picked != null) _go(picked);
  }
}

/// When the window shrinks with a task already open, show that same detail
/// above the list. Neither the review in progress nor the filter is recreated.
class _QueueLayout extends StatelessWidget {
  const _QueueLayout({required this.list, required this.selected, required this.detail, required this.onBack});
  final Widget list;
  final bool selected;
  final Widget Function() detail;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final split = MediaQuery.sizeOf(context).width >= 1180;
    return Stack(fit: StackFit.expand, children: [
      Offstage(offstage: !split && selected, child: Align(alignment: split ? Alignment.topLeft : Alignment.topCenter,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: split ? 440 : 880), child: list))),
      if (split || selected) Positioned.fill(left: split ? 441 : 0, child: Column(children: [
        if (!split) Align(alignment: Alignment.centerLeft, child: TextButton.icon(
            onPressed: onBack, icon: const Icon(Icons.arrow_back), label: const Text('À traiter'))),
        Expanded(key: const ValueKey('open-task'), child: detail()),
      ])),
      if (split) const Positioned(top: 0, bottom: 0, left: 440, child: VerticalDivider(width: 1)),
    ]);
  }
}

class Wordmark extends StatelessWidget {
  const Wordmark({super.key});
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
    ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.asset('web/icons/Icon-192.png',
        width: 32, height: 32, excludeFromSemantics: true)),
    const SizedBox(width: 9),
    Text.rich(TextSpan(children: [
      const TextSpan(text: 'Ouimoon', style: TextStyle(fontWeight: FontWeight.w700)),
      TextSpan(text: ' Admin', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AdminColors.mute)),
    ]), style: TextStyle(fontSize: 20, letterSpacing: -0.5, color: AdminColors.ink)),
  ]);
}

String _who(AgentSession s) => s.canManageGrants ? 'Super administrateur' : 'Agent Ouimoon';

/// The bell, with how many things were not read yet; red when one of them cannot wait. The number always comes with the
/// words a screen reader says.
class _Bell extends StatelessWidget {
  const _Bell({required this.bell, required this.onTap});
  final NoticeBell bell;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: bell, builder: (context, _) {
    final count = bell.count;
    return IconButton(
      onPressed: onTap,
      tooltip: count == 0 ? bell.news ? 'Notifications, du nouveau' : 'Notifications'
          : 'Notifications, $count non lue${count > 1 ? 's' : ''}${bell.urgent ? ', urgent' : ''}',
      icon: Badge(
        isLabelVisible: count > 0 || bell.news,
        backgroundColor: bell.urgent ? AdminColors.red : AdminColors.ink,
        textColor: AdminColors.paper,
        label: count > 0 ? Text(count > 99 ? '99+' : '$count') : null,
        child: Icon(count > 0 ? Icons.notifications : Icons.notifications_none, color: AdminColors.ink),
      ),
    );
  });
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.session, required this.bell, required this.onBell, required this.onDevices});
  final AgentSession session;
  final NoticeBell bell;
  final VoidCallback onBell;
  final VoidCallback? onDevices;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 8, 2),
    child: SizedBox(height: 48, child: Row(children: [
      const Expanded(child: Align(alignment: Alignment.centerLeft, child: FittedBox(fit: BoxFit.scaleDown, child: Wordmark()))),
      _Bell(bell: bell, onTap: onBell),
      const SizedBox(width: 4),
      PopupMenuButton<String>(
        tooltip: 'Mon compte',
        position: PopupMenuPosition.under,
        onSelected: (value) => switch (value) {
          'identity' => showMyIdentity(context, session),
          'devices' => onDevices?.call(),
          'theme' => toggleAdminTheme(),
          _ => session.logout(),
        },
        itemBuilder: (_) => [
          PopupMenuItem(enabled: false, child: Text(_who(session), style: Theme.of(context).textTheme.bodySmall)),
          const PopupMenuItem(value: 'identity', child: ListTile(contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.badge_outlined), title: Text('Mon identifiant'))),
          if (onDevices != null)
            const PopupMenuItem(value: 'devices', child: ListTile(contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.devices_outlined), title: Text('Mes appareils de confiance'))),
          PopupMenuItem(value: 'theme', child: ListTile(contentPadding: EdgeInsets.zero,
              leading: Icon(adminDarkMode.value ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
              title: Text(adminDarkMode.value ? 'Passer en thème clair' : 'Passer en thème sombre'))),
          const PopupMenuItem(value: 'logout', child: ListTile(contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.logout), title: Text('Se déconnecter'))),
        ],
        child: Padding(padding: EdgeInsets.all(4), child: CircleAvatar(radius: 18, backgroundColor: AdminColors.chip,
            child: Icon(Icons.person_outline, color: AdminColors.ink, size: 22))),
      ),
    ])),
  );
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.sections, required this.current, required this.board, required this.session,
      required this.onGo, required this.bell, required this.onBell, required this.onDevices});
  final List<AdminSection> sections;
  final AdminSection current;
  final TaskBoard board;
  final AgentSession session;
  final ValueChanged<AdminSection> onGo;
  final NoticeBell bell;
  final VoidCallback onBell;
  final VoidCallback? onDevices;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget item(IconData icon, String label, {bool selected = false, int count = 0, bool urgent = false, VoidCallback? onTap}) =>
        Semantics(selected: selected, child: Material(
          color: selected ? AdminColors.accentWash : Colors.transparent,
          borderRadius: AdminRadii.control,
          child: InkWell(onTap: onTap, borderRadius: AdminRadii.control, child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6), child: Row(children: [
              Icon(icon, size: 20, color: selected ? AdminColors.accent : AdminColors.mute),
              const SizedBox(width: 11),
              Expanded(child: Text(label, style: text.titleSmall?.copyWith(fontSize: 14,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: selected ? AdminColors.accent : AdminColors.soft))),
              if (count > 0) UrgencyPill('$count', urgent ? Urgency.urgent : Urgency.normal),
            ])),
          )),
        ));
    final account = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(),
      Padding(padding: const EdgeInsets.fromLTRB(10, 8, 10, 8), child: Column(children: [
        Row(children: [
          const SizedBox(width: 10),
          Expanded(child: Text(_who(session), style: text.labelMedium)),
          IconButton(tooltip: 'Mon identifiant', icon: const Icon(Icons.badge_outlined, size: 20),
              onPressed: () => showMyIdentity(context, session)),
          if (onDevices != null) IconButton(tooltip: 'Mes appareils de confiance',
              icon: const Icon(Icons.devices_outlined, size: 20), onPressed: onDevices),
        ]),
        item(adminDarkMode.value ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            adminDarkMode.value ? 'Passer en thème clair' : 'Passer en thème sombre', onTap: toggleAdminTheme),
        item(Icons.logout, 'Se déconnecter', onTap: session.logout),
      ])),
    ]);
    // On a short landscape phone the account scrolls with the menu, so every section is reachable.
    final short = MediaQuery.sizeOf(context).height < 520 || MediaQuery.textScalerOf(context).scale(14) > 18;
    return ColoredBox(color: AdminColors.wash, child: SafeArea(right: false, child: AnimatedBuilder(animation: board,
      builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(18, 14, 8, 10), child: Row(children: [
          const Expanded(child: Align(alignment: Alignment.centerLeft, child: FittedBox(fit: BoxFit.scaleDown, child: Wordmark()))),
          _Bell(bell: bell, onTap: onBell),
        ])),
        Expanded(child: ListView(padding: const EdgeInsets.symmetric(horizontal: 10), children: [
          for (final group in _groups)
            if (group.$2.any(sections.contains)) ...[
              Padding(padding: const EdgeInsets.fromLTRB(10, 17, 10, 6),
                  child: Text(group.$1, style: text.labelMedium?.copyWith(color: AdminColors.mute, fontSize: 12, letterSpacing: 0.4))),
              for (final section in group.$2.where(sections.contains))
                item(section == current ? _infos[section]!.selected : _infos[section]!.icon, _infos[section]!.label,
                    selected: section == current,
                    count: section == AdminSection.today ? 0
                        : section == AdminSection.tasks ? board.tasks?.length ?? 0 : board.count(section),
                    urgent: section == AdminSection.tasks ? board.urgent > 0
                        : board.tasks?.any((t) => t.section == section && t.urgency == Urgency.urgent) ?? false,
                    onTap: () => onGo(section)),
            ],
          const SizedBox(height: 8),
          if (short) account,
        ])),
        if (!short) account,
      ]),
    )));
  }
}

/// The founder's morning: what waits, the money expected at the provider, the team, and the most urgent lines.
class TodayPage extends StatelessWidget {
  const TodayPage({super.key, required this.board, required this.onOpen, required this.onGo});
  final TaskBoard board;
  final ValueChanged<AdminTask> onOpen;
  final ValueChanged<AdminSection> onGo;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: board, builder: (context, _) {
    final text = Theme.of(context).textTheme;
    final s = board.session, tasks = board.tasks, finance = board.finance, team = board.team;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final total = tasks?.length ?? 0, urgent = board.urgent;
    final summary = tasks == null ? 'Chargement des tâches…'
        // A part that could not be read is never said to be fine.
        : total == 0 ? board.problems.isEmpty ? 'Rien n’attend. Tout est à jour.' : 'Une partie n’a pas pu être lue.'
        : '$total à traiter · ${urgent == 0 ? 'Aucune urgence' : '$urgent urgence${urgent > 1 ? 's' : ''}'}';
    final tiles = <Widget>[
      if (s.canFinance)
        _StatTile(icon: Icons.account_balance_wallet_outlined, label: 'Prestataire',
            value: finance == null ? '' : francs(finance.expectedAtProviderXaf),
            foot: finance == null ? '' : finance.openCases == 0 ? 'Attendu · 0 dossier'
                : 'Attendu · ${finance.openCases} dossier${finance.openCases == 1 ? '' : 's'} ouvert${finance.openCases == 1 ? '' : 's'}',
            alert: (finance?.openCases ?? 0) > 0, onTap: () => onGo(AdminSection.finance)),
      if (s.canExamine)
        _StatTile(icon: Icons.badge_outlined, label: 'Candidatures', value: tasks == null ? '' : '${board.count(AdminSection.applications)}',
            foot: 'À examiner', onTap: () => onGo(AdminSection.applications)),
      if (s.canAssist)
        _StatTile(icon: Icons.support_agent_outlined, label: 'Assistance', value: tasks == null ? '' : '${board.count(AdminSection.assistance)}',
            foot: 'Incidents et voyages', onTap: () => onGo(AdminSection.assistance)),
      if (team != null)
        _StatTile(icon: Icons.groups_outlined, label: 'Équipe', value: '${team.members.length}',
            foot: () {
              final waiting = team.invitations.where((i) => i.state == 'pending').length;
              return waiting == 0 ? 'Membre${team.members.length == 1 ? '' : 's'}'
                  : '$waiting invitation${waiting == 1 ? '' : 's'} en attente';
            }(), onTap: () => onGo(AdminSection.team)),
    ];
    final activity = _activity(board, onGo);
    final top = (tasks ?? const <AdminTask>[]).take(narrow ? 3 : 5).toList();
    final grid = LayoutBuilder(builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final width = box.maxWidth / scale;
      final columns = (width >= 680 ? 4 : width >= 282 ? 2 : 1).clamp(1, tiles.length);
      return Column(children: [
        for (var start = 0; start < tiles.length; start += columns) ...[
          if (start > 0) const SizedBox(height: 12),
          IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = start; i < start + columns && i < tiles.length; i++) ...[
              if (i > start) const SizedBox(width: 12),
              Expanded(child: tiles[i]),
            ],
          ])),
        ],
      ]);
    });
    final priorities = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: Row(children: [
        Expanded(child: Text('Priorités', style: text.titleLarge)),
        if (total > top.length) TextButton(onPressed: () => onGo(AdminSection.tasks),
            child: Text('Tout voir ($total)', style: TextStyle(color: AdminColors.accent))),
      ])),
      const SizedBox(height: 8),
      _Panel(child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Column(children: [
        if (tasks != null && tasks.isEmpty && board.problems.isEmpty) const _AllClear(),
        if (tasks == null && board.loading) LoadingRows(count: narrow ? 3 : 4),
        for (final (i, task) in top.indexed) ...[
          if (i > 0) const Divider(indent: 64, endIndent: 16),
          TaskRow(icon: task.icon, title: task.title, detail: task.detail, pill: task.pill, urgency: task.urgency,
              onTap: () => onOpen(task)),
        ],
        for (final problem in board.problems) _Problem(problem),
      ]))),
    ]);
    final date = Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.calendar_today_outlined, size: 15, color: AdminColors.mute),
      const SizedBox(width: 8),
      Flexible(child: Text(_today(board.now), style: text.labelMedium?.copyWith(color: AdminColors.mute))),
    ]);
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 1010 && MediaQuery.textScalerOf(context).scale(14) <= 16;
      final side = narrow ? 16.0 : wide ? 36.0 : 24.0;
      return RefreshIndicator(onRefresh: board.load, color: AdminColors.ink, child: ListView(
        padding: EdgeInsets.fromLTRB(side, narrow ? 16 : 32, side, 32),
        children: [
          Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 6, spacing: 12,
              children: [Text('Bonjour', style: text.headlineMedium), date]),
          const SizedBox(height: 7),
          Text(summary, style: text.bodyMedium?.copyWith(color: AdminColors.mute)),
          const SizedBox(height: 20),
          if (narrow) priorities,
          if (tiles.isNotEmpty) ...[
            if (narrow) const SizedBox(height: 20),
            grid,
          ],
          if (wide && activity != null) ...[
            const SizedBox(height: 24),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 54, child: priorities),
              const SizedBox(width: 24),
              Expanded(flex: 46, child: activity),
            ]),
          ] else ...[
            if (!narrow) ...[const SizedBox(height: 24), priorities],
            if (activity != null) ...[const SizedBox(height: 24), activity],
          ],
        ],
      ));
    });
  });
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: AdminColors.wash,
    shape: RoundedRectangleBorder(borderRadius: AdminRadii.tile, side: BorderSide(color: AdminColors.line)),
    child: child,
  );
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.icon, required this.label, required this.value, required this.foot, required this.onTap,
      this.alert = false});
  final IconData icon;
  final String label, value, foot;
  final bool alert;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final small = MediaQuery.sizeOf(context).width < 600;
    return _Panel(child: InkWell(onTap: onTap, borderRadius: AdminRadii.tile, child: Padding(
      padding: EdgeInsets.all(small ? 13 : 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, size: 19, color: AdminColors.accent),
          const SizedBox(width: 8),
          Expanded(child: Text(label, style: text.labelMedium?.copyWith(color: AdminColors.soft))),
        ]),
        const SizedBox(height: 12),
        if (value.isEmpty) const SizedBox(height: 34, child: Align(alignment: Alignment.centerLeft, child: LoadingBar(width: 72, height: 24)))
        else FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, maxLines: 1,
            style: text.headlineMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]))),
        const SizedBox(height: 6),
        Text(foot, style: text.bodySmall?.copyWith(color: alert ? AdminColors.amber : AdminColors.mute)),
      ]),
    )));
  }
}

/// The same seven daily counts, grouped under shared period labels. Active clients
/// are not additive: there is deliberately no weekly sum on that line.
Widget? _activity(TaskBoard board, ValueChanged<AdminSection> onGo) {
  final week = board.week, zones = board.zones, s = board.session;
  final readsWeek = s.canSeeStatistics && board.readsSummary, readsZones = s.canSeeConnectionZones && board.readsSummary;
  if (!readsWeek && !readsZones) return null;
  final counts = zones?.total;
  return Builder(builder: (context) {
    final text = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: Row(children: [
        Expanded(child: Text('Activité', style: text.titleLarge)),
        if (readsWeek) Flexible(child: Align(alignment: Alignment.centerRight, child: Text('Heure de Douala', textAlign: TextAlign.end, style: text.bodySmall))),
      ])),
      const SizedBox(height: 8),
      if (readsWeek) _Panel(child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Column(children: [
        const _ActivityRow(),
        for (final (key, label) in const [
          ('ridesFinished', 'Courses terminées'), ('voyageSeatsBoarded', 'Places de voyage'),
          ('newAccounts', 'Nouveaux comptes'), ('activeClients', 'Clients actifs'),
        ]) ...[
          Divider(indent: 16, endIndent: 16, color: AdminColors.line),
          _ActivityRow(label: label, sum: key != 'activeClients', onTap: () => onGo(AdminSection.statistics),
              values: week == null ? null : [for (final day in week.series) day.counts[key]!]),
        ],
      ]))),
      if (readsZones) ...[
        if (readsWeek) const SizedBox(height: 14),
        _Panel(child: InkWell(onTap: () => onGo(AdminSection.zones), borderRadius: AdminRadii.tile,
          child: Padding(padding: const EdgeInsets.all(16), child: Row(children: [
            Icon(Icons.place_outlined, color: AdminColors.accent, size: 22),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Connectés (30 derniers jours)', style: text.labelMedium),
              if (counts != null) Text('${grouped(counts.drivers)} chauffeur${counts.drivers > 1 ? 's' : ''} · '
                  '${grouped(counts.passengers)} passager${counts.passengers > 1 ? 's' : ''}', style: text.bodySmall),
            ])),
            const SizedBox(width: 8),
            if (counts == null) const LoadingBar(width: 36)
            else ConstrainedBox(constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width < 600 ? 76 : 110),
                child: FittedBox(fit: BoxFit.scaleDown, child: Text(grouped(counts.people), style: text.titleLarge))),
            Icon(Icons.chevron_right_rounded, size: 20, color: AdminColors.mute),
          ])),
        )),
      ],
    ]);
  });
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({this.label, this.values, this.sum = true, this.onTap});
  final String? label;
  final List<int>? values;
  final bool sum;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final text = Theme.of(context).textTheme;
    final days = values, heading = label == null;
    final compact = box.maxWidth < 380 || MediaQuery.textScalerOf(context).scale(14) > 16;
    final today = days?.last, yesterday = days == null ? null : days.length > 1 ? days[days.length - 2] : 0;
    final total = !sum || days == null ? null : days.fold<int>(0, (a, b) => a + b);
    final trend = today == null || yesterday == null ? '' : today > yesterday ? '↑' : today < yesterday ? '↓' : '=';
    final rowLabel = today == null ? null : '$label, aujourd’hui ${grouped(today)}, hier ${grouped(yesterday!)}'
        '${total == null ? '' : ', 7 jours ${grouped(total)}'}';
    Widget cell(String title, int? number, {bool highlight = false}) {
      final value = number == null ? '–' : grouped(number);
      return Expanded(flex: highlight ? 4 : 3, child: Align(alignment: Alignment.centerRight,
        child: heading ? Text(title, style: text.bodySmall, textAlign: TextAlign.end)
            : days == null ? const LoadingBar(width: 30)
            : FittedBox(fit: BoxFit.scaleDown, child: Text(highlight ? '$trend $value' : value,
                style: (highlight ? text.titleMedium : text.titleSmall)?.copyWith(
                  color: highlight ? AdminColors.accent : AdminColors.soft, fontFeatures: const [FontFeature.tabularFigures()]))),
      ));
    }
    return Semantics(label: rowLabel, button: !heading, excludeSemantics: rowLabel != null, onTap: onTap,
      child: InkWell(onTap: onTap, borderRadius: AdminRadii.control, child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 16, vertical: heading ? 10 : 13),
        child: Row(children: [
          Expanded(flex: 7, child: heading ? const SizedBox.shrink() : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label!, style: text.labelMedium),
            if (days != null) ...[
              const SizedBox(height: 6),
              SizedBox(width: 72, child: _MiniBars(days)),
            ],
          ])),
          cell(compact ? 'Ce jour' : 'Aujourd’hui', today, highlight: true),
          cell('Hier', yesterday),
          cell('7 jours', total),
        ]),
      )),
    );
  });
}

class _AllClear extends StatelessWidget {
  const _AllClear();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Column(children: [
      Icon(Icons.check_circle_outline_rounded, size: 40, color: AdminColors.green),
      const SizedBox(height: 10),
      Text('Rien à traiter', style: Theme.of(context).textTheme.titleMedium),
    ]),
  );
}

class _Problem extends StatelessWidget {
  const _Problem(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(Icons.error_outline, size: 18, color: AdminColors.red),
      const SizedBox(width: 8),
      Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AdminColors.ink))),
    ]),
  );
}

/// « À traiter »: every line that waits, the most sensitive and the oldest first, with a filter per kind of work.
class TasksPage extends StatefulWidget {
  const TasksPage({super.key, required this.board, required this.onOpen, this.selected});
  final TaskBoard board;
  final ValueChanged<AdminTask> onOpen;
  final String? selected;
  @override
  State<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends State<TasksPage> {
  AdminSection? _filter;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: widget.board, builder: (context, _) {
    final board = widget.board, text = Theme.of(context).textTheme;
    final all = board.tasks;
    final kinds = [AdminSection.applications, AdminSection.assistance, AdminSection.finance, AdminSection.privacy,
      AdminSection.emailBudget].where((k) => switch (k) {
          AdminSection.applications => board.session.canExamine,
          AdminSection.assistance => board.session.canAssist,
          AdminSection.finance => board.session.canFinance,
          AdminSection.emailBudget => board.session.canManageEmailBudget,
          _ => board.session.canHandlePrivacy,
        }).toList();
    final shown = (all ?? const <AdminTask>[]).where((t) => _filter == null || t.section == _filter).toList();
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final side = narrow ? 16.0 : 24.0;
    Widget chip(String label, AdminSection? kind, int count) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(label: Text(count > 0 ? '$label · $count' : label), selected: _filter == kind, showCheckmark: false,
          onSelected: (_) => setState(() => _filter = kind)),
    );
    return RefreshIndicator(onRefresh: board.load, color: AdminColors.ink, child: ListView(
      padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 32),
      children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(child: Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('À traiter', style: text.headlineSmall),
            if (all != null) Text('${all.length}', style: text.headlineSmall?.copyWith(color: AdminColors.mute,
                fontFeatures: const [FontFeature.tabularFigures()])),
          ])),
          IconButton(tooltip: 'Actualiser', onPressed: board.loading ? null : board.load, icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 2),
        Text('Par urgence, puis par ancienneté', style: text.bodySmall),
        if (kinds.length > 1) ...[
          const SizedBox(height: 14),
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
            chip('Tout', null, 0),
            for (final kind in kinds) chip(_infos[kind]!.short, kind, board.count(kind)),
          ])),
        ],
        const SizedBox(height: 8),
        SizedBox(height: 2, child: board.loading ? const LinearProgressIndicator(minHeight: 2) : null),
        const SizedBox(height: 6),
        if (all != null && shown.isEmpty && board.problems.isEmpty) const _AllClear(),
        if (all == null && board.loading) const LoadingRows(count: 5),
        for (final (i, task) in shown.indexed) ...[
          if (i > 0) const Divider(indent: 66),
          TaskRow(icon: task.icon, title: task.title, detail: task.detail, pill: task.pill, urgency: task.urgency,
              selected: task.key == widget.selected, onTap: () => widget.onOpen(task)),
        ],
        for (final problem in board.problems) _Problem(problem),
        if (all != null && all.isNotEmpty) ...[
          const SizedBox(height: 20),
          for (final (label, level, explanation) in const [
            ('Urgent', Urgency.urgent, 'Sécurité, attente dès 2 jours ou départ dans moins de 2 h.'),
            ('À vérifier', Urgency.soon, 'Contrôle nécessaire ou attente dès 1 jour.'),
          ]) Padding(padding: const EdgeInsets.only(bottom: 8), child: Row(children: [
            UrgencyPill(label, level),
            const SizedBox(width: 10),
            Expanded(child: Text(explanation, style: text.bodySmall)),
          ])),
        ],
      ],
    ));
  });
}

/// Seven small columns, the last one (today) in full colour; decorative, the figures are written beside them.
class _MiniBars extends StatelessWidget {
  const _MiniBars(this.values);
  final List<int> values;

  @override
  Widget build(BuildContext context) {
    final top = values.fold<int>(0, (m, v) => v > m ? v : m);
    return ExcludeSemantics(child: SizedBox(height: 16, child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      for (final (i, v) in values.indexed) ...[
        if (i > 0) const SizedBox(width: 3),
        Expanded(child: Container(
          height: top == 0 ? 2 : 2 + 14 * v / top,
          decoration: BoxDecoration(color: i == values.length - 1 ? AdminColors.accent : AdminColors.accent.withValues(alpha: 0.35),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(2))),
        )),
      ],
    ])));
  }
}

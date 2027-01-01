import 'package:flutter/material.dart';

import 'account_id.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'assistance_pages.dart';
import 'commercials_page.dart';
import 'controls_page.dart';
import 'driver_pieces_page.dart';
import 'expired_papers_page.dart';
import 'email_budget_page.dart';
import 'finance_page.dart' show FinancePage;
import 'founder_notes_page.dart';
import 'governance_pages.dart';
import 'live_fleet_page.dart';
import 'media_page.dart';
import 'overview_section.dart';
import 'pages.dart';
import 'people_page.dart';
import 'promotions_page.dart';
import 'maps_page.dart';
import 'my_people_page.dart';
import 'settings_page.dart';
import 'staff_notices.dart';
import 'staff_notices_page.dart';
import 'statistics_page.dart';
import 'support_mail.dart';
import 'tasks.dart';
import 'team_chat.dart';
import 'team_chat_page.dart';
import 'team_page.dart';
import 'zones_page.dart';

/// Direction B, « File de travail » (founder, 4 December 2026): every agent lands on the work that waits for them. K103
/// (founder, 26 December 2026): whoever may read the platform's figures, the people's or the money's, starts on « Accueil »,
/// the figures first and the work under them; an agent with several kinds of work on « À traiter »; one with a single kind
/// straight on it. A computer has tabs and a grouped menu, a phone four tabs at most.
class _Info {
  const _Info(this.label, this.short, this.icon, this.selected);
  final String label, short;
  final IconData icon, selected;
}

const _infos = {
  AdminSection.today: _Info('Accueil', 'Accueil', Icons.home_outlined, Icons.home),
  AdminSection.tasks: _Info('À traiter', 'À traiter', Icons.inbox_outlined, Icons.inbox),
  AdminSection.messages: _Info('Messages', 'Messages', Icons.forum_outlined, Icons.forum),
  AdminSection.controls: _Info('Interrupteurs', 'Interrupteurs', Icons.power_settings_new_outlined, Icons.power_settings_new),
  AdminSection.applications: _Info('Candidatures', 'Candidatures', Icons.badge_outlined, Icons.badge),
  AdminSection.assistance: _Info('Assistance', 'Assistance', Icons.support_agent_outlined, Icons.support_agent),
  AdminSection.people: _Info('Personnes', 'Personnes', Icons.people_outline, Icons.people),
  AdminSection.supportMail: _Info('Boîte assistance', 'Boîte', Icons.mail_outline, Icons.mail),
  AdminSection.finance: _Info('Argent', 'Argent', Icons.account_balance_wallet_outlined, Icons.account_balance_wallet),
  AdminSection.promotions: _Info('Offres de lancement', 'Offres', Icons.local_offer_outlined, Icons.local_offer),
  AdminSection.commercials: _Info('Prospecteurs', 'Prospecteurs', Icons.handshake_outlined, Icons.handshake),
  AdminSection.prospecting: _Info('Mes inscrits', 'Mes inscrits', Icons.how_to_reg_outlined, Icons.how_to_reg),
  AdminSection.privacy: _Info('Données personnelles', 'Données', Icons.shield_outlined, Icons.shield),
  AdminSection.statistics: _Info('Statistiques', 'Statistiques', Icons.insights_outlined, Icons.insights),
  AdminSection.liveRides: _Info('Suivi des courses', 'Courses', Icons.directions_car_outlined, Icons.directions_car),
  AdminSection.zones: _Info('Connexions par ville', 'Villes', Icons.place_outlined, Icons.place),
  AdminSection.media: _Info('Médiathèque', 'Médiathèque', Icons.photo_library_outlined, Icons.photo_library),
  AdminSection.team: _Info('Équipe', 'Équipe', Icons.groups_outlined, Icons.groups),
  AdminSection.emailBudget: _Info('Budget d’e-mails', 'E-mails', Icons.forward_to_inbox_outlined, Icons.forward_to_inbox),
  AdminSection.settings: _Info('Réglages', 'Réglages', Icons.tune_outlined, Icons.tune),
  AdminSection.maps: _Info('Cartes', 'Cartes', Icons.map_outlined, Icons.map),
  AdminSection.notes: _Info('Carnet du fondateur', 'Carnet', Icons.menu_book_outlined, Icons.menu_book),
  AdminSection.audit: _Info('Journal', 'Journal', Icons.receipt_long_outlined, Icons.receipt_long),
  AdminSection.upcoming: _Info('Mes outils', 'Mes outils', Icons.construction_outlined, Icons.construction),
};

IconData sectionIcon(AdminSection section) => _infos[section]!.icon;

const _groups = [
  ('Opérations', [AdminSection.today, AdminSection.tasks, AdminSection.applications, AdminSection.assistance,
    AdminSection.people, AdminSection.supportMail, AdminSection.finance, AdminSection.privacy, AdminSection.messages]),
  ('Activité', [AdminSection.liveRides, AdminSection.statistics, AdminSection.zones, AdminSection.promotions,
    AdminSection.prospecting, AdminSection.commercials, AdminSection.media]),
  ('Administration', [AdminSection.team, AdminSection.controls, AdminSection.settings,
    AdminSection.maps, AdminSection.emailBudget, AdminSection.notes, AdminSection.audit, AdminSection.upcoming]),
];

/// The sections this session may open, in the menu's order. The server checks every call again. E6 (founder,
/// 5 December 2026): every function opens its own section, a chief's « Équipe » comes in addition to the tools of the post,
/// and « Aucun accès pour le moment » is left only to a session holding no working function at all. Founder, 6 December
/// 2026: the e-mail budget's alert goes to « À traiter » for whoever holds EMAIL_BUDGET along with other tools, so it is
/// seen on arrival; with that page alone, the page itself shows the alert.
List<AdminSection> sectionsFor(AgentSession s) {
  final kindsOfWork = [s.canExamine, s.canAssist, s.canFinance, s.canHandlePrivacy].where((held) => held).length;
  final tools = [s.canExamine, s.canAssist, s.canFinance, s.canSeePromotions, s.canHandlePrivacy, s.canSeeStatistics,
    s.canManageMedia, s.canManageTeam, s.canReadAudit, s.canSeeConnectionZones, s.canUseSupportMail, s.canSwitch, s.canFollowRides,
    s.canChangeSettings, s.canChangeMaps, s.canReadNotes].where((held) => held).length;
  final held = {
    if (s.canManageGrants || OverviewSection.shownTo(s)) AdminSection.today,
    if (s.canManageGrants || kindsOfWork >= 2 || (s.canManageEmailBudget && tools >= 1)) AdminSection.tasks,
    // Founder, 21 December 2026 (« une main mise total sur l'app »): his, and whoever he gave it to since K106.
    if (s.canSwitch) AdminSection.controls,
    // Founder, 1 January 2027: a prospector opens on the people who came with his code.
    if (s.canProspect) AdminSection.prospecting,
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
    if (s.canFollowRides) AdminSection.liveRides,
    if (s.canSeeConnectionZones) AdminSection.zones,
    if (s.canManageMedia) AdminSection.media,
    if (s.canManageTeam) AdminSection.team,
    if (s.canManageEmailBudget) AdminSection.emailBudget,
    if (s.canChangeSettings) AdminSection.settings,
    // Founder, 20 December 2026 (« Bouton dans l'admin »): the map of the passengers and the drivers' one.
    if (s.canChangeMaps) AdminSection.maps,
    if (s.canReadNotes) AdminSection.notes,
    if (s.canReadAudit) AdminSection.audit,
  };
  // Keep the landing page and the direct tabs independent of how the menu groups its links.
  final sections = held.toList();
  return sections.isEmpty ? const [AdminSection.upcoming] : sections;
}

/// What this session opens: its tools, and the messages of the team (K114, founder, 31 December 2026), which everybody has.
/// They come last: nobody starts there, and a post's own tools keep their places.
List<AdminSection> pagesFor(AgentSession s) => [...sectionsFor(s), if (s.admin != null) AdminSection.messages];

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
  /// K114: the messages of the team. Kept here, so that a text begun is still there on coming back to the page.
  late final TeamChat _chat = TeamChat(widget.session);
  ModalRoute<String>? _notices;
  late List<AdminSection> _sections = pagesFor(widget.session);
  // The administration opened again by itself under somebody writing a message: back to it.
  late AdminSection _section = _chat.returning ? AdminSection.messages : _sections.first;
  AdminTask? _selected;
  AgentSession get s => widget.session;
  /// The pages already opened stay alive, so coming back shows at once what they read; one left for more than a
  /// minute is built again, which reads the server again.
  // Reparent the existing pages when a rotation replaces the top navigation with phone tabs.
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
    if (_section == AdminSection.messages) _chat.visible(true);
    _chat.start();
    _bell.keepPhone().then((stopped) { if (stopped && mounted) _sayStopped(); });
    s.push.listen(opened: _follow, arrived: () { _bell.arrived(); _chat.arrived(); });
    // Opened by touching a notification: straight to the work it speaks of.
    final asked = s.push.takeOpening();
    if (asked != null) WidgetsBinding.instance.addPostFrameCallback((_) => _follow(asked));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _bell.front(state == AppLifecycleState.resumed);
    _chat.front(state == AppLifecycleState.resumed);
  }

  void _touch() { _bell.touch(); _chat.touch(); }

  /// Nobody finds out a week later that the dangers no longer reach their phone.
  void _sayStopped() => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: const Text('Cet appareil ne reçoit plus tes notifications.'),
    duration: const Duration(days: 1), showCloseIcon: true,
    action: SnackBarAction(label: 'Réactiver', onPressed: () { if (mounted) _openNotices(); }),
  ));

  /// A notification was touched: its page, or the list when it speaks of several.
  void _follow(String section) {
    if (!mounted) return;
    _touch();
    final wanted = sectionNamed(section);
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
    if (_kept.containsKey(wanted) && wanted != AdminSection.messages) _kept[wanted] = UniqueKey();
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
    // A message begun stays where it is.
    if (wanted == AdminSection.messages || !_writtenIn(wanted)) return null;
    return wanted == _section ? _here : 'Le texte commencé dans « ${_infos[wanted]!.label} » et pas encore envoyé sera perdu.';
  }

  /// Somebody began a text in this page, open or waiting under another one. [longOnly]: a reply or a reason, not a search or
  /// a filter, which must never keep old lines on the screen.
  bool _writtenIn(AdminSection section, {bool longOnly = false}) {
    final key = _kept[section];
    if (key == null) return false;
    Element? page;
    void find(Element element) {
      if (page != null) return;
      if (element.widget.key == key) { page = element; return; }
      element.visitChildren(find);
    }
    context.visitChildElements(find);
    return page != null && _typed(page!, longOnly: longOnly);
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
    final wanted = sectionNamed(section);
    if (wanted != null && _sections.contains(wanted)) await _goToWork(wanted);
  }

  /// Somebody wrote in a field there. A field the page filled by itself (a usual reason, a threshold) has no cursor yet.
  static bool _typed(Element from, {bool longOnly = false}) {
    var found = false;
    void visit(Element element) {
      if (found) return;
      final widget = element.widget;
      if (widget is EditableText && widget.controller.selection.isValid && widget.controller.text.trim().isNotEmpty && (!longOnly || widget.maxLines != 1)) {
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
    _chat.dispose();
    _board.dispose();
    _fade.dispose();
    super.dispose();
  }

  void _go(AdminSection section) {
    if (section != _section) {
      _left[_section] = DateTime.now();
      final left = _left[section];
      // An answer begun before going to read the messages of the team is still there on coming back.
      if (left != null && DateTime.now().difference(left) > _fresh && section != AdminSection.messages && !_writtenIn(section, longOnly: true)) _kept[section] = UniqueKey();
      if (!(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) _fade.forward(from: 0);
    }
    setState(() { _section = section; _selected = null; });
    _chat.visible(section == AdminSection.messages);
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
    AdminSection.prospecting => MyPeoplePage(session: s),
    AdminSection.privacy => PrivacyPage(session: s),
    AdminSection.statistics => StatisticsPage(session: s),
    AdminSection.liveRides => LiveFleetPage(session: s),
    AdminSection.zones => ZonesPage(session: s),
    AdminSection.media => MediaPage(session: s),
    AdminSection.team => TeamPage(session: s),
    AdminSection.emailBudget => EmailBudgetPage(session: s),
    AdminSection.settings => SettingsPage(session: s),
    AdminSection.maps => MapsPage(session: s),
    AdminSection.controls => ControlsPage(session: s),
    AdminSection.notes => FounderNotesPage(session: s),
    AdminSection.audit => AuditPage(session: s),
    AdminSection.messages => TeamChatPage(chat: _chat),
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
    if (page is PeoplePage || page is LiveFleetPage || page is TeamChatPage) return page;
    final width = page is TodayPage ? 1320.0 : page is QueuePage ? 1180.0
        : page is SupportMailPage ? 1240.0 : page is ZonesPage ? 1120.0
        : page is FinancePage ? 1040.0 : page is _QueueLayout ? double.infinity : 880.0;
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
    } else if (task.key == expiredPapersTask) {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ExpiredPapersPage(session: s)));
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
    _sections = pagesFor(s);
    if (!_sections.contains(_section)) _section = _sections.first;
    // On a short landscape phone use only the top navigation.
    final page = LayoutBuilder(builder: (context, box) =>
        box.maxWidth >= 900 || (box.maxWidth >= 700 && box.maxHeight < 500) ? _wide() : _narrow());
    // The bell and the messages ask the server only while somebody is here; writing counts too.
    return Listener(behavior: HitTestBehavior.translucent, onPointerDown: (_) => _touch(), onPointerHover: (_) => _touch(),
        onPointerSignal: (_) => _touch(), child: Focus(canRequestFocus: false, skipTraversal: true,
            onKeyEvent: (_, _) { _touch(); return KeyEventResult.ignored; }, child: page));
  }

  // Wide screens use the full width for the current page. Less frequent tools
  // are in the same grouped menu as on the phone.
  /// A phone lying down, its keyboard up, somebody writing a message: the bar leaves its place to the text.
  bool get _writing => _section == AdminSection.messages && MediaQuery.viewInsetsOf(context).bottom > 0 && MediaQuery.sizeOf(context).height < 500;

  Widget _wide() => Scaffold(
    body: SafeArea(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_writing) const SizedBox.shrink() else _TopBar(session: s, bell: _bell, onBell: _openNotices, chat: _chat, onChat: () => _go(AdminSection.messages), inChat: _section == AdminSection.messages,
          onDevices: s.api.remembersDevices ? _devices : null, navigation: _DesktopNav(sections: _sections, current: _section, board: _board,
              onGo: _go, openMenu: () => _more(_sections))),
      Expanded(child: _pages()),
    ])),
  );

  Widget _detail() {
    final task = _selected!;
    if (task.applicationId != null) {
      return ReviewPage(key: ValueKey(task.key), session: s, applicationId: task.applicationId!,
          onDone: () { setState(() => _selected = null); _board.load(); });
    }
    if (task.key == driverPiecesTask) return DriverPiecesQueuePage(key: ValueKey(task.key), session: s);
    if (task.key == expiredPapersTask) return ExpiredPapersPage(key: ValueKey(task.key), session: s);
    return KeyedSubtree(key: ValueKey('detail-${task.section}'), child: _framed(_page(task.section)));
  }

  // Phone: the name and the account at the top, the page, then four tabs at most (« Plus » holds the rest).
  Widget _narrow() => LayoutBuilder(builder: (context, box) => ListenableBuilder(listenable: _chat, builder: (context, _) =>
      // A conversation takes the whole screen, as in every messaging app: the texts and the keyboard need the room. Not when
      // the list is beside it: there is no way back in the page, so the menu stays.
      _phone(_section == AdminSection.messages && _chat.conversation != null && !TeamChatPage.sideBySide(box.maxWidth))));

  Widget _phone(bool alone) {
    // Four tools fill the tabs: the bubble above is enough for the messages, which push none of them into « Plus ».
    final own = phoneOrder([..._sections]..remove(AdminSection.messages));
    final ordered = own.length == 4 ? own : phoneOrder(_sections);
    final overflow = ordered.length > 4;
    final bar = overflow ? ordered.take(3).toList() : ordered;
    final index = bar.indexOf(_section);
    // The messages opened by the bubble only: no tab is lit.
    final unlit = index < 0 && !overflow, tabs = NavigationBarTheme.of(context);
    return Scaffold(
      body: SafeArea(bottom: false, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!alone) _TopBar(session: s, bell: _bell, onBell: _openNotices, chat: _chat, onChat: () => _go(AdminSection.messages), inChat: _section == AdminSection.messages,
            onDevices: s.api.remembersDevices ? _devices : null),
        Expanded(child: _pages()),
      ])),
      bottomNavigationBar: alone || ordered.length < 2 ? null : AnimatedBuilder(animation: _board, builder: (context, _) => DecoratedBox(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: AdminColors.line))),
        child: NavigationBarTheme(data: !unlit ? tabs : tabs.copyWith(indicatorColor: Colors.transparent,
            labelTextStyle: WidgetStatePropertyAll(tabs.labelTextStyle?.resolve({})), iconTheme: WidgetStatePropertyAll(tabs.iconTheme?.resolve({}))), child: NavigationBar(
          selectedIndex: unlit ? 0 : index < 0 ? bar.length : index,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          onDestinationSelected: (i) => i < bar.length ? _go(bar[i]) : _more(ordered.skip(3).toList()),
          destinations: [
            for (final section in bar) _destination(section, lit: !unlit),
            if (overflow) const NavigationDestination(icon: Icon(Icons.more_horiz), label: 'Plus'),
          ],
        )),
      )),
    );
  }

  NavigationDestination _destination(AdminSection section, {bool lit = true}) {
    final info = _infos[section]!;
    final count = section == AdminSection.tasks && _section != AdminSection.tasks
        ? _board.tasks?.length ?? 0 : 0;
    Widget badge(IconData icon) => Badge(isLabelVisible: count > 0, backgroundColor: AdminColors.ink,
        textColor: AdminColors.paper, label: Text(count > 99 ? '99+' : '$count'), child: Icon(icon));
    return NavigationDestination(icon: badge(info.icon), selectedIcon: badge(lit ? info.selected : info.icon), label: info.short);
  }

  Future<void> _more(List<AdminSection> rest) async {
    final picked = await showModalBottomSheet<AdminSection>(context: context, isScrollControlled: true,
        constraints: BoxConstraints(maxWidth: 920, maxHeight: MediaQuery.sizeOf(context).height * 0.9),
        builder: (context) => SafeArea(child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _SectionGrid(sections: rest, current: _section, board: _board),
        const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Divider()),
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
    )));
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
    final split = selected && MediaQuery.sizeOf(context).width >= 1180;
    return Stack(fit: StackFit.expand, children: [
      Offstage(offstage: !split && selected, child: Align(alignment: split ? Alignment.topLeft : Alignment.topCenter,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: split ? 440 : 960), child: list))),
      if (selected) Positioned.fill(left: split ? 441 : 0, child: Column(children: [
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

/// The messages of the team, with how many were not read: a speech bubble, never mistaken for the bell.
class _Bubble extends StatelessWidget {
  const _Bubble({required this.chat, required this.onTap, required this.here});
  final TeamChat chat;
  final VoidCallback onTap;
  /// The page is on the screen.
  final bool here;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: chat, builder: (context, _) {
    final count = chat.count;
    return IconButton(
      onPressed: onTap,
      isSelected: here,
      tooltip: count == 0 ? chat.news ? 'Messages de l’équipe, du nouveau' : 'Messages de l’équipe' : 'Messages de l’équipe, $count non lu${count > 1 ? 's' : ''}',
      icon: Badge(isLabelVisible: count > 0 || chat.news, backgroundColor: AdminColors.ink, textColor: AdminColors.paper,
          label: count > 0 ? Text(count > 99 ? '99+' : '$count') : null, child: Icon(count > 0 || here ? Icons.forum : Icons.forum_outlined, color: AdminColors.ink)),
    );
  });
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.session, required this.bell, required this.onBell, required this.chat, required this.onChat, required this.inChat, required this.onDevices, this.navigation});
  final Widget? navigation;
  final AgentSession session;
  final NoticeBell bell;
  final VoidCallback onBell;
  final TeamChat chat;
  final VoidCallback onChat;
  final bool inChat;
  final VoidCallback? onDevices;

  @override
  Widget build(BuildContext context) {
    final desktop = navigation != null;
    final short = MediaQuery.sizeOf(context).height < 500;
    return DecoratedBox(decoration: BoxDecoration(color: AdminColors.paper,
        border: Border(bottom: BorderSide(color: AdminColors.line))), child: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1480),
      child: Padding(padding: EdgeInsets.symmetric(horizontal: desktop ? 24 : 12),
        child: SizedBox(height: desktop && !short ? 66 : 54, child: Row(children: [
      if (desktop) ...[
        const SizedBox(width: 174, child: Align(alignment: Alignment.centerLeft, child: FittedBox(fit: BoxFit.scaleDown, child: Wordmark()))),
        const SizedBox(width: 20),
        Expanded(child: navigation!),
        const SizedBox(width: 8),
        SizedBox(height: 26, child: VerticalDivider(color: AdminColors.line)),
        IconButton(onPressed: toggleAdminTheme,
            tooltip: adminDarkMode.value ? 'Passer en thème clair' : 'Passer en thème sombre',
            icon: Icon(adminDarkMode.value ? Icons.light_mode_outlined : Icons.dark_mode_outlined, size: 21)),
      ] else const Expanded(child: Align(alignment: Alignment.centerLeft, child: FittedBox(fit: BoxFit.scaleDown, child: Wordmark()))),
      _Bubble(chat: chat, onTap: onChat, here: inChat),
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
    ]))),
    )));
  }
}

/// Every link comes from sectionsFor. Both navigation layouts show the same
/// waiting counts. Neutral totals must never be confused with the number of urgent items.
class _SectionCount extends StatelessWidget {
  const _SectionCount(this.section, this.board);
  final AdminSection section;
  final TaskBoard board;

  @override
  Widget build(BuildContext context) {
    final all = section == AdminSection.tasks;
    final n = all ? board.tasks?.length ?? 0 : board.count(section);
    if (n == 0) return const SizedBox.shrink();
    final urgent = all ? board.urgent : board.tasks?.where((t) => t.section == section && t.urgency == Urgency.urgent).length ?? 0;
    return Padding(padding: const EdgeInsets.only(left: 6), child: Semantics(
        label: '$n à traiter, $urgent en urgence', excludeSemantics: true,
        child: Text('$n', style: Theme.of(context).textTheme.labelMedium?.copyWith(color: AdminColors.mute))));
  }
}

class _DesktopNav extends StatelessWidget {
  const _DesktopNav({required this.sections, required this.current, required this.board, required this.onGo,
      required this.openMenu});
  final List<AdminSection> sections;
  final AdminSection current;
  final TaskBoard board;
  final ValueChanged<AdminSection> onGo;
  final VoidCallback openMenu;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: board, builder: (context, _) {
    final text = Theme.of(context).textTheme;
    return LayoutBuilder(builder: (context, box) {
      final available = box.maxWidth * 14 / MediaQuery.textScalerOf(context).scale(14);
      final capacity = available >= 850 ? 5 : available >= 680 ? 4 : available >= 535 ? 3 : available >= 340 ? 2 : 1;
      final direct = sections.take(capacity).toList();
      final more = !direct.contains(current);
      Widget tab(AdminSection section) {
        final selected = current == section;
        final info = _infos[section]!;
        return Semantics(selected: selected, button: true, child: Material(
          color: selected ? AdminColors.accentWash : Colors.transparent,
          borderRadius: AdminRadii.control,
          child: InkWell(onTap: () => onGo(section), borderRadius: AdminRadii.control,
            child: Container(padding: const EdgeInsets.symmetric(horizontal: 14), height: 46, child: Row(children: [
              Text(info.label, style: text.titleSmall?.copyWith(fontSize: 14,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: selected ? AdminColors.accent : AdminColors.soft)),
              // On the home page the work is under the figures: how much waits is said here, once.
              if (current != section && (current != AdminSection.today || section == AdminSection.tasks
                  || !sections.contains(AdminSection.tasks))) _SectionCount(section, board),
            ])),
          ),
        ));
      }
      return Row(children: [
        Expanded(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          for (final section in direct) tab(section),
        ]))),
        if (available < 370)
          IconButton(onPressed: openMenu, tooltip: 'Rubriques', icon: const Icon(Icons.grid_view_rounded))
        else TextButton.icon(onPressed: openMenu, icon: const Icon(Icons.grid_view_rounded, size: 18),
            label: Text('Rubriques', style: text.labelLarge?.copyWith(color: more ? AdminColors.accent : AdminColors.soft))),
      ]);
    });
  });
}

class _SectionGrid extends StatelessWidget {
  const _SectionGrid({required this.sections, required this.current, required this.board});
  final List<AdminSection> sections;
  final AdminSection current;
  final TaskBoard board;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final text = Theme.of(context).textTheme;
    final space = box.maxWidth * 14 / MediaQuery.textScalerOf(context).scale(14);
    final columns = space >= 764 ? 4 : space >= 560 ? 3 : space >= 318 ? 2 : 1;
    const gutter = 8.0;
    final width = (box.maxWidth - gutter * (columns - 1)) / columns;
    Widget item(AdminSection section) {
      final info = _infos[section]!;
      final selected = current == section;
      return SizedBox(width: width, child: Semantics(selected: selected, button: true, child: Material(
        color: selected ? AdminColors.chip : AdminColors.wash, borderRadius: AdminRadii.control,
        child: InkWell(onTap: () => Navigator.pop(context, section), borderRadius: AdminRadii.control,
          child: Container(
            constraints: BoxConstraints(minHeight: columns > 1 ? 62 : 50),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(border: Border.all(color: selected ? AdminColors.ink : Colors.transparent, width: 2),
                borderRadius: AdminRadii.control),
            child: Row(children: [
              Icon(selected ? info.selected : info.icon, color: selected ? AdminColors.ink : AdminColors.mute, size: 19),
              const SizedBox(width: 8),
              Expanded(child: Text(info.label, style: text.titleSmall?.copyWith(fontSize: columns > 1 ? 13 : 15))),
              _SectionCount(section, board),
              if (selected) const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.check, size: 15)),
            ]),
          ),
        ),
      )));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final group in _groups)
        if (group.$2.any(sections.contains)) ...[
          Padding(padding: const EdgeInsets.fromLTRB(2, 14, 0, 9),
              child: Semantics(header: true, child: Text(group.$1, style: text.titleMedium))),
          Wrap(spacing: gutter, runSpacing: gutter, children: [for (final section in group.$2.where(sections.contains)) item(section)]),
        ],
    ]);
  });
}

/// The home page (K103): the platform's figures first, then what waits, the direct links and the activity of the week. Each
/// agent finds here only what their own rights allow.
class TodayPage extends StatefulWidget {
  const TodayPage({super.key, required this.board, required this.onOpen, required this.onGo});
  final TaskBoard board;
  final ValueChanged<AdminTask> onOpen;
  final ValueChanged<AdminSection> onGo;
  @override
  State<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends State<TodayPage> {
  final _figures = GlobalKey<OverviewSectionState>();
  TaskBoard get board => widget.board;
  ValueChanged<AdminTask> get onOpen => widget.onOpen;
  ValueChanged<AdminSection> get onGo => widget.onGo;

  Future<void> _refresh() => Future.wait([board.load(), if (_figures.currentState != null) _figures.currentState!.load()]);

  /// Where all that waits is listed: « À traiter », or the one kind of work of this agent.
  AdminSection get _queue {
    final held = sectionsFor(board.session);
    return const [AdminSection.tasks, AdminSection.applications, AdminSection.assistance, AdminSection.finance, AdminSection.privacy,
      AdminSection.supportMail, AdminSection.promotions, AdminSection.emailBudget].firstWhere(held.contains, orElse: () => held.first);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: board, builder: (context, _) {
    final text = Theme.of(context).textTheme;
    final s = board.session, tasks = board.tasks, finance = board.finance, team = board.team;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final total = tasks?.length ?? 0, urgent = board.urgent;
    final invitations = team?.invitations.where((i) => i.state == 'pending').length ?? 0;
    final links = !board.readsSummary ? const <Widget>[] : <Widget>[
      if (s.canExamine)
        _Shortcut(label: 'Candidatures', value: tasks == null ? '' : grouped(board.count(AdminSection.applications)),
            onTap: () => onGo(AdminSection.applications)),
      if (s.canAssist)
        _Shortcut(label: 'Assistance', value: tasks == null ? '' : grouped(board.count(AdminSection.assistance)),
            onTap: () => onGo(AdminSection.assistance)),
      if (team != null)
        _Shortcut(label: 'Équipe', value: grouped(team.members.length),
            note: invitations == 0 ? null : '$invitations invitation${invitations > 1 ? 's' : ''} en attente',
            onTap: () => onGo(AdminSection.team)),
      if (s.canFinance)
        _Shortcut(label: 'Solde attendu', value: finance == null ? '' : francs(finance.expectedAtProviderXaf),
            note: finance == null || finance.openCases == 0 ? null
                : '${finance.openCases} dossier${finance.openCases > 1 ? 's ouverts' : ' ouvert'}',
            alert: (finance?.openCases ?? 0) > 0, onTap: () => onGo(AdminSection.finance)),
    ];
    final activity = _activity(board, onGo);
    final partial = board.problems.isNotEmpty;
    final showSummary = activity != null || links.isNotEmpty;
    return LayoutBuilder(builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final split = showSummary && box.maxWidth >= 940 * scale.clamp(1.0, 1.5);
      final side = narrow ? 14.0 : split ? 32.0 : 24.0;
      final limit = split ? 8 : narrow ? urgent.clamp(2, 3) : 4;
      final top = (tasks ?? const <AdminTask>[]).take(limit).toList();
      final work = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _QueueHeading(total: tasks?.length, urgent: urgent, partial: partial, onTap: () => onGo(_queue)),
        if (partial) ...[
          if (total == 0) Text('Une partie n’a pas pu être lue.', style: text.titleSmall?.copyWith(color: AdminColors.red)),
          for (final problem in board.problems) _Problem(problem),
          const SizedBox(height: 8),
        ],
        if (tasks == null && board.loading) LoadingRows(count: narrow ? 2 : 4),
        if (top.isNotEmpty) _Panel(child: Column(children: [
          for (final (i, task) in top.indexed) ...[
            if (i > 0) const Divider(indent: 14, endIndent: 14),
            _WorkItem(task: task, onTap: () => onOpen(task)),
          ],
        ])),
      ]);
      final summary = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (links.isNotEmpty) ...[
          if (!narrow) Align(alignment: Alignment.centerLeft, child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56), child: Align(alignment: Alignment.centerLeft,
                child: Text('Accès directs', style: text.titleLarge)))),
          _Shortcuts(links),
        ],
        if (activity != null) ...[
          if (links.isNotEmpty) SizedBox(height: narrow ? 8 : 18),
          activity,
        ],
      ]);
      final figures = OverviewSection.shownTo(s);
      return RefreshIndicator(onRefresh: _refresh, color: AdminColors.ink, child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(side, narrow ? 6 : 14, side, 24),
        children: [
          Row(children: [
            Expanded(child: Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Semantics(header: true, child: FittedBox(fit: BoxFit.scaleDown,
                  child: Text(figures ? 'Statistiques' : 'Accueil', style: text.titleLarge))),
              Text(_today(board.now), style: text.bodySmall?.copyWith(fontWeight: FontWeight.w500)),
            ])),
            // The work comes under the figures: an emergency is still said at once, where it cannot be missed.
            if (figures && urgent > 0) TextButton.icon(onPressed: () => onGo(_queue),
                style: TextButton.styleFrom(foregroundColor: AdminColors.red, minimumSize: const Size(44, 44)),
                icon: const Icon(Icons.error_outline_rounded, size: 18), label: Text(MediaQuery.sizeOf(context).width < 340 ? '$urgent' : '$urgent urgence${urgent == 1 ? '' : 's'}',
                    semanticsLabel: '$urgent urgence${urgent == 1 ? '' : 's'}')),
            IconButton(tooltip: 'Actualiser', onPressed: _refresh, icon: const Icon(Icons.refresh)),
          ]),
          SizedBox(height: narrow ? 10 : 12),
          if (figures) ...[
            OverviewSection(key: _figures, board: board),
            if (board.hasWork || showSummary) SizedBox(height: narrow ? 22 : 30),
          ],
          if (!board.hasWork && !showSummary) const SizedBox.shrink()
          else if (!board.hasWork) summary
          else if (split) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 55, child: work),
            const SizedBox(width: 28),
            Expanded(flex: 45, child: summary),
          ]) else ...[
            work,
            if (showSummary) ...[SizedBox(height: narrow ? 14 : 12), summary],
          ],
        ],
      ));
    });
  });
}

class _QueueHeading extends StatelessWidget {
  const _QueueHeading({required this.total, required this.urgent, required this.partial, required this.onTap});
  final int? total;
  final int urgent;
  final bool partial;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final text = Theme.of(context).textTheme;
    final small = box.maxWidth < 430;
    final clear = total == 0 && !partial;
    final title = total == null ? 'Chargement…' : clear ? 'Rien à traiter' : total == 0 ? 'À traiter' : '$total à traiter';
    return Material(color: Colors.transparent, child: InkWell(onTap: onTap, borderRadius: AdminRadii.control,
      child: ConstrainedBox(constraints: BoxConstraints(minHeight: small ? 50 : 56), child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Expanded(child: Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(title, style: small ? text.titleLarge : text.headlineSmall,
                semanticsLabel: clear ? 'Rien n’attend. Tout est à jour.' : null),
            if (urgent > 0)
              Text('$urgent urgence${urgent == 1 ? '' : 's'}', style: text.titleSmall?.copyWith(color: AdminColors.red)),
          ])),
          if (total != null && total! > 0) ...[
            const SizedBox(width: 4),
            Container(padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 13),
                decoration: BoxDecoration(color: AdminColors.ink, borderRadius: AdminRadii.control),
                child: Text('Tout voir', style: text.labelMedium?.copyWith(color: AdminColors.paper, fontWeight: FontWeight.w700))),
          ] else Icon(Icons.chevron_right_rounded, size: 20, color: AdminColors.soft),
        ]),
      )),
    ));
  });
}

class _WorkItem extends StatelessWidget {
  const _WorkItem({required this.task, required this.onTap, this.selected = false});
  final AdminTask task;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => TaskRow(icon: task.icon, title: task.title, detail: task.detail, pill: task.pill,
      actionLabel: selected ? 'En cours' : 'Traiter', urgency: task.urgency, selected: selected, onTap: onTap);
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: AdminColors.wash,
    borderRadius: AdminRadii.tile,
    child: child,
  );
}

/// One group of shortcuts. Labels, figures and any warnings share the full tap area.
class _Shortcuts extends StatelessWidget {
  const _Shortcuts(this.links);
  final List<Widget> links;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final space = box.maxWidth * 14 / MediaQuery.textScalerOf(context).scale(14);
    final cols = space >= 630 ? 4 : space >= 275 ? 2 : 1;
    return Column(children: [
      for (int i = 0; i < links.length; i += cols) ...[
        if (i > 0) const SizedBox(height: 8),
        IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (int j = i; j < i + cols && j < links.length; j++) ...[
            if (j != i) const SizedBox(width: 8),
            Expanded(child: Material(color: AdminColors.chip, borderRadius: AdminRadii.tile, child: links[j])),
          ],
        ])),
      ],
    ]);
  });
}

class _Shortcut extends StatelessWidget {
  const _Shortcut({required this.label, required this.value, required this.onTap, this.note, this.alert = false});
  final String label, value;
  final String? note;
  final bool alert;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final mobile = MediaQuery.sizeOf(context).width < 600;
    return InkWell(onTap: onTap, borderRadius: AdminRadii.control,
      child: Padding(padding: EdgeInsets.symmetric(horizontal: mobile ? 12 : 16, vertical: mobile ? 9 : 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(label, style: text.labelMedium?.copyWith(color: AdminColors.soft))),
            Icon(Icons.arrow_forward_rounded, size: 17, color: AdminColors.ink),
          ]),
          SizedBox(height: mobile ? 2 : 5),
          if (value.isEmpty) const LoadingBar(width: 48, height: 22)
          else FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
            child: Text(value, style: (mobile ? text.titleLarge : text.headlineSmall)?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()]))),
          if (note != null) Padding(padding: const EdgeInsets.only(top: 3),
            child: Text(note!, style: text.bodySmall?.copyWith(color: alert ? AdminColors.amber : AdminColors.mute))),
        ]),
      ),
    );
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
        if (readsWeek) const SizedBox(height: 10),
        _Panel(child: InkWell(onTap: () => onGo(AdminSection.zones), borderRadius: AdminRadii.tile,
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10), child: Row(children: [
            Icon(Icons.place_outlined, color: AdminColors.mute, size: 19),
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
    final space = box.maxWidth * 14 / MediaQuery.textScalerOf(context).scale(14);
    final compact = space < 430;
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
      child: InkWell(onTap: onTap, borderRadius: AdminRadii.control, child: Container(
        constraints: BoxConstraints(minHeight: heading ? 30 : 48),
        padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 16, vertical: 6),
        child: Row(children: [
          Expanded(flex: 8, child: heading ? const SizedBox.shrink() : Text(label!, style: text.labelMedium)),
          if (space >= 430)
            SizedBox(width: 56, child: days == null ? null : _MiniBars(days)),
          cell(space < 275 ? 'Jour' : compact ? 'Ce jour' : 'Aujourd’hui', today, highlight: true),
          cell('Hier', yesterday),
          cell(space < 325 ? '7 j' : '7 jours', total),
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
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 6),
    decoration: BoxDecoration(color: AdminColors.redWash, borderRadius: AdminRadii.control),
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
    final urgent = shown.where((task) => task.urgency == Urgency.urgent).toList();
    final rest = shown.where((task) => task.urgency != Urgency.urgent).toList();
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final side = narrow ? 16.0 : 24.0;
    Widget chip(String label, AdminSection? kind, int count) => ChoiceChip(
        materialTapTargetSize: MaterialTapTargetSize.padded, visualDensity: VisualDensity.standard,
        label: Text(count > 0 ? '$label · $count' : label), selected: _filter == kind, showCheckmark: false,
        onSelected: (_) => setState(() => _filter = kind));
    Widget group(List<AdminTask> tasks, {required bool priority}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (priority || urgent.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [
            if (priority) ...[
              Icon(Icons.error_outline_rounded, color: AdminColors.red, size: 18),
              const SizedBox(width: 7),
            ],
            Expanded(child: Text(priority ? 'En priorité' : 'Autres demandes',
                style: text.titleSmall?.copyWith(color: priority ? AdminColors.red : AdminColors.soft))),
            Text('${tasks.length}', style: text.labelMedium?.copyWith(color: priority ? AdminColors.red : AdminColors.mute)),
          ])),
        _Panel(child: Column(children: [
          for (final (i, task) in tasks.indexed) ...[
            if (i > 0) const Divider(indent: 14, endIndent: 14),
            _WorkItem(task: task, selected: task.key == widget.selected, onTap: () => widget.onOpen(task)),
          ],
        ])),
      ],
    );
    return RefreshIndicator(onRefresh: board.load, color: AdminColors.ink, child: ListView(
      padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 32),
      children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(child: Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('À traiter', style: text.headlineSmall),
            if (all != null) Text('${shown.length}', style: text.headlineSmall?.copyWith(color: AdminColors.mute,
                fontFeatures: const [FontFeature.tabularFigures()])),
          ])),
          IconButton(tooltip: 'Actualiser', onPressed: board.loading ? null : board.load, icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 2),
        for (final problem in board.problems) _Problem(problem),
        if (kinds.length > 1) ...[
          const SizedBox(height: 6),
          Wrap(spacing: 8, children: [
            chip('Tout', null, 0),
            for (final kind in kinds) chip(_infos[kind]!.short, kind, board.count(kind)),
          ]),
        ],
        const SizedBox(height: 4),
        SizedBox(height: 2, child: board.loading ? const LinearProgressIndicator(minHeight: 2) : null),
        const SizedBox(height: 6),
        if (all != null && shown.isEmpty && board.problems.isEmpty) const _AllClear(),
        if (all == null && board.loading) const LoadingRows(count: 5),
        if (urgent.isNotEmpty) group(urgent, priority: true),
        if (rest.isNotEmpty) ...[
          if (urgent.isNotEmpty) const SizedBox(height: 16),
          group(rest, priority: false),
        ],
        if (all != null && all.isNotEmpty) ...[
          const SizedBox(height: 12),
          const AdminHelp(title: 'Comment sont classées les demandes ?', child: Text(
            'Les plus urgentes passent en premier, puis les plus anciennes.\n\n'
            'Rouge · Priorité immédiate, par exemple un incident de sécurité.\n'
            'Orange · À surveiller, par exemple une demande en attente depuis un jour.')),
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

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/app_variant.dart';
import '../../../core/presentation/ouimoon_glass.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/language_step.dart';
import '../../../core/presentation/theme_choice.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../drivers/presentation/driver_guide_page.dart';
import '../../drivers/presentation/driver_hub_page.dart';
import '../../identity/data/driver_access_models.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/profile_models.dart';
import '../../identity/presentation/identity_video_page.dart';
import '../../identity/presentation/sign_in_methods_page.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/data/voyage_models.dart';
import '../../payments/presentation/wallet_page.dart';
import '../../privacy/presentation/my_data_page.dart';
import '../../referrals/presentation/referral_page.dart';
import '../../notifications/data/phone_notifications.dart';
import '../../notifications/presentation/notifications_page.dart';
import '../../offers/presentation/offers_page.dart';
import '../../rides/data/recent_places.dart';
import '../../rides/presentation/city_ride_page.dart';
import '../../rides/presentation/driver_ride_page.dart';
import '../../voyages/presentation/voyages_page.dart';
import '../data/connection_zone.dart';
import 'activity_detail_page.dart';
import 'location_gate.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../rides/presentation/car_pictures.dart';

/// Step 3 of the redesign: four tabs at the bottom · Course (the map), Voyages, Activité (in progress and history),
/// Compte. Each tab keeps its state while another one is shown. Step 4: an approved driver switches the Course tab
/// between Client and Chauffeur at its top.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.login, this.course, this.voyages, this.driver, this.hub,
      this.readPosition = devicePosition});
  final LoginFlow login;
  /// Where the phone is, for its zone when the app opens (tests give a fixed point).
  final ReadPosition readPosition;
  /// The ride, trip and driver screens; tests replace the maps and the polling pages.
  final Widget? course, voyages, driver, hub;
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  int _tab = 0;
  /// The tab just opened fades in over a fifth of a second (not the map: a browser cannot fade it).
  late final AnimationController _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 200), value: 1);
  late final Animation<double> _opacity = Tween(begin: 0.4, end: 1.0).animate(CurvedAnimation(parent: _fade, curve: Curves.easeOut));
  /// Bumped each time Activité is opened, so it reads the server again (what it showed stays meanwhile).
  int _activityVisit = 0;
  /// Bumped each time Compte is opened, so the driver state and the balance are read again.
  int _accountVisit = 0;
  DriverAccessView? _access;
  /// The driver state could not be read: the driver app shows the driver's file rather than waiting.
  bool _accessUnknown = false;
  bool _driving = false;
  /// The Trajet search or its pin fills the screen: no tabs and no Client / Chauffeur switch over it (Uber).
  bool _immersive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _readAccess();
    _reportZone();
    // K45: once on this phone, a few seconds after the account opens (not on top of the opening animation).
    if (const FirebasePhoneNotifications().available) {
      _notificationsOffer = Timer(const Duration(seconds: 3), () {
        if (mounted) offerPhoneNotifications(context, widget.login);
      });
    }
  }
  Timer? _notificationsOffer;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _notificationsOffer?.cancel();
    _fade.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reportZone(ask: false);
  }

  /// When the app was last asked for its zone; at most once every 10 minutes (the server keeps the same spacing).
  DateTime? _zoneAskedAt;

  /// Connections by town (founder, 7 December 2026): « GPS à l'ouverture de l'app », « juste la localisation (la
  /// ville) ». Only the town is sent, never the point. Refused or not found, the app works all the same, and the
  /// departure of the person's next ride gives the town.
  /// The system's question comes when the app opens, never when the person comes back to it.
  Future<void> _reportZone({bool ask = true}) async {
    final gateway = widget.login.gateway, session = widget.login.session, client = widget.login.clientInstance;
    if (gateway is! ConnectionZoneGateway || session == null || client == null) return;
    final now = DateTime.now();
    if (_zoneAskedAt != null && now.difference(_zoneAskedAt!) < const Duration(minutes: 10)) return;
    _zoneAskedAt = now;
    try {
      if (!ask && await locationAccess() != LocationAccess.granted) return;
      final point = await widget.readPosition();
      if (point == null) return;
      final city = connectionCity(point.latitude, point.longitude);
      if (city == null) return;
      await (gateway as ConnectionZoneGateway).reportConnectionCity(session, client, city);
    } on Exception {
      // Nothing to show: the zone is a count for the team, never a step the person must take.
    }
  }

  void _select(int i) {
    if (i != _tab) {
      HapticFeedback.selectionClick();
      if (i != 0 && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) _fade.forward(from: 0);
    }
    setState(() {
      if (i == 2 && _tab != 2) _activityVisit++;
      if (i == 3 && _tab != 3) _accountVisit++;
      _tab = i;
    });
    if (i == 0) _readAccess();
  }

  /// Read again when the Course tab is shown: an approval or a change of situation shows up without restarting.
  Future<void> _readAccess() async {
    final gateway = widget.login.gateway, session = widget.login.session, client = widget.login.clientInstance;
    if (gateway is! DriverAccessGateway || session == null || client == null) return;
    try {
      final access = await (gateway as DriverAccessGateway).driverAccess(session, client);
      if (mounted) setState(() { _access = access; _accessUnknown = false; if (!canDriveCityRides(access)) _driving = false; });
    } on PhotoProblem {
      // Unknown access: the switch stays hidden, the client side works as usual; the driver app shows the file.
      if (mounted && _access == null) setState(() => _accessUnknown = true);
    }
  }

  /// The driver app's first tab: driving once the account may take city rides, the driver's file before that.
  Widget _driverHome(LoginFlow login) {
    if (canDriveCityRides(_access) && login.gateway is DriverRideGateway) {
      return LocationGate(child: widget.driver ?? DriverRidePage(login: login, title: ''));
    }
    if (_access == null && !_accessUnknown) {
      return Center(child: Semantics(label: tr('Chargement'), child: const CircularProgressIndicator()));
    }
    return widget.hub ?? DriverHubPage(login: login);
  }

  @override
  Widget build(BuildContext context) {
    final login = widget.login;
    final variant = appVariant;
    final driverApp = variant == AppVariant.driver;
    // Client | Chauffeur at the top only where one app holds both sides (the browser); each phone app has one side.
    final switcher = variant == AppVariant.combined && canDriveCityRides(_access) && login.gateway is DriverRideGateway;
    final driving = driverApp || _driving;
    final full = _tab == 0 && !driving && _immersive;
    return Scaffold(
      // On the map the tabs float over it, in glass; the ride panel stays above them.
      // Not while driving: the navigation panel needs all its height, above a bar of its own.
      extendBody: _tab == 0 && !driving,
      body: FadeTransition(opacity: _tab == 0 ? kAlwaysCompleteAnimation : _opacity, child: IndexedStack(index: _tab, children: [
        Stack(children: [
          Positioned.fill(child: driverApp
              ? _driverHome(login)
              : _driving
              ? LocationGate(child: widget.driver ?? DriverRidePage(login: login, title: ''))
              : widget.course ?? CityRidePage(login: login,
                  onImmersive: (on) { if (mounted && on != _immersive) setState(() => _immersive = on); },
                  onOpenVoyages: login.gateway is VoyageGateway ? () => _select(1) : null,
                  onOpenOffers: login.gateway is OfferGateway ? () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(builder: (_) => OffersPage(login: login))) : null,
                  topGap: switcher ? 56 : 0)),
          if (switcher && !full)
            SafeArea(child: Align(alignment: Alignment.topCenter, child: Padding(
              padding: const EdgeInsets.only(top: 10),
              // In a browser the map would take the touches meant for the switch drawn over it: the surface keeps them,
              // without taking the keyboard focus (only the two choices do).
              child: OuimoonGlass(
                radius: OuimoonRadius.medium + 4,
                child: Material(type: MaterialType.transparency, child: Padding(padding: const EdgeInsets.all(4), child: SegmentedButton<bool>(
                  segments: [ButtonSegment(value: false, label: Text(tr('Client'))), ButtonSegment(value: true, label: Text(tr('Chauffeur')))],
                  selected: {_driving},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() => _driving = s.first),
                ))),
              ),
            ))),
        ]),
        widget.voyages ?? (login.gateway is VoyageGateway ? VoyagesPage(login: login) : const SizedBox.shrink()),
        ActivityTab(visit: _activityVisit, login: login, openRide: () => _select(0)),
        AccountTab(visit: _accountVisit, login: login),
      ])),
      bottomNavigationBar: full ? null : FloatingTabs(selected: _tab, onSelected: _select, drive: driverApp),
    );
  }
}

/// The four tabs in one floating glass bar (founder, 4 December 2026: « liquid glass », close to Uber); the open tab
/// is marked by a filled background, and each tab is a 48-pixel touch target at least.
///
/// With a keyboard (a browser on a computer): Tab goes from Course to Compte in this order, Enter or Space opens the
/// tab reached, and that tab wears a ring of the text colour. A screen reader reads each one as a button with its
/// name, and says which one is open. The surface under the tabs is never reached (simulation of 5 December 2026).
class FloatingTabs extends StatefulWidget {
  const FloatingTabs({super.key, required this.selected, required this.onSelected, this.drive = false});
  final int selected;
  final ValueChanged<int> onSelected;
  /// The driver app: its first tab is « Conduire ».
  final bool drive;

  static List<(IconData, IconData, String)> get _tabs => [
    (Icons.local_taxi_outlined, Icons.local_taxi, tr('Course')),
    (Icons.route_outlined, Icons.route, tr('Voyages')),
    (Icons.receipt_long_outlined, Icons.receipt_long, tr('Activité')),
    (Icons.person_outline, Icons.person, tr('Compte')),
  ];
  static (IconData, IconData, String) get _driveTab => (Icons.directions_car_outlined, Icons.directions_car, tr('Conduire'));

  @override
  State<FloatingTabs> createState() => _FloatingTabsState();
}

class _FloatingTabsState extends State<FloatingTabs> {
  /// The tab holding the keyboard focus, if any.
  int? _focused;
  /// The ring shows only when the keyboard moves the focus, not after a touch (as Flutter's own buttons do).
  bool _keyboard = FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_mode);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_mode);
    super.dispose();
  }

  void _mode(FocusHighlightMode mode) {
    final keyboard = mode == FocusHighlightMode.traditional;
    if (keyboard != _keyboard && mounted) setState(() => _keyboard = keyboard);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = widget.selected;
    return SafeArea(top: false, minimum: const EdgeInsets.only(bottom: 12), child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: ouimoonEdge),
      // In a browser the map would take the touches meant for the bar drawn over it: the glass keeps them, without
      // taking the keyboard focus.
      child: OuimoonGlass(
        radius: 32,
        padding: const EdgeInsets.all(6),
        // Large system text stays readable: the labels grow up to 1.4 times, the bar grows with them.
        child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.4, child: Material(type: MaterialType.transparency,
            // The four tabs in their order of reading, whatever the rest of the screen.
            child: FocusTraversalGroup(policy: WidgetOrderTraversalPolicy(),
            child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 52), child: IntrinsicHeight(child: Row(children: [
          for (final (i, (icon, on, label)) in [if (widget.drive) FloatingTabs._driveTab else FloatingTabs._tabs[0], ...FloatingTabs._tabs.skip(1)].indexed)
            Expanded(child: Semantics(
              container: true,
              selected: i == selected,
              button: true,
              label: label,
              // The InkWell gives the node its focus and its touch (for a screen reader too); the icon and the
              // word under it are not read a second time.
              child: InkWell(
                borderRadius: BorderRadius.circular(26),
                focusColor: Colors.transparent,
                onFocusChange: (focused) => setState(() => _focused = focused ? i : (_focused == i ? null : _focused)),
                onTap: () => widget.onSelected(i),
                child: ExcludeSemantics(child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  decoration: BoxDecoration(
                    color: i == selected ? scheme.onSurface.withValues(alpha: 0.08) : Colors.transparent,
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(color: _keyboard && _focused == i ? scheme.onSurface : Colors.transparent, width: 2),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
                    Icon(i == selected ? on : icon, size: 22, color: i == selected ? scheme.onSurface : scheme.onSurfaceVariant),
                    const SizedBox(height: 2),
                    Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600,
                        color: i == selected ? scheme.onSurface : scheme.onSurfaceVariant)),
                  ]),
                )),
              ),
            )),
        ])))))),
      ),
    ));
  }
}

String _day(DateTime at) {
  final local = at.toLocal();
  return '${local.day} ${monthName(local.month, short: true)}';
}

String _outcome(String state, int? refund) => switch (state) {
  'finished' || 'boarded' => tr('Terminée'),
  'cancelled_by_client' => tr('Annulée'),
  'cancelled_by_driver' => tr('Annulée par le chauffeur'),
  'client_absent' || 'no_show' => tr('Absent au départ'),
  'expired' => tr('Non payée'),
  _ => state,
} + (refund != null && refund > 0 ? tr(' · remboursé {refund} F', {'refund': refund}) : '');

/// Activité: the ride in progress at the top (a touch opens it on the map), then the past rides and trips.
class ActivityTab extends StatefulWidget {
  const ActivityTab({super.key, required this.login, required this.openRide, this.visit = 0});
  final LoginFlow login;
  final VoidCallback openRide;
  /// A new value reads the server again, keeping what is shown until the answer arrives.
  final int visit;
  @override
  State<ActivityTab> createState() => _ActivityTabState();
}

class _ActivityTabState extends State<ActivityTab> {
  CityRideView? _current;
  List<PastRideView> _rides = const [];
  List<ReservationView> _trips = const [];
  List<RecentPlace> _places = const [];
  bool _loading = true;
  String? _problem;

  @override
  void initState() {
    super.initState();
    // The names of recent places only decorate the list: never wait for them.
    loadRecentPlaces().then((places) { if (mounted) setState(() => _places = places); });
    _load();
  }

  @override
  void didUpdateWidget(ActivityTab old) {
    super.didUpdateWidget(old);
    if (old.visit != widget.visit) _load();
  }

  bool _read = false;

  Future<void> _load() async {
    final session = widget.login.session, client = widget.login.clientInstance, gateway = widget.login.gateway;
    setState(() { _loading = true; _problem = null; });
    try {
      if (session == null || client == null || !widget.login.confirmedNow) throw const PhotoProblem(PhotoFailure.invalid);
      // The three lists at once: one wait on a slow network instead of three in a row.
      final ridesGateway = gateway is RideGateway ? gateway as RideGateway : null;
      final currentRead = ridesGateway?.activeRide(session, client) ?? Future<CityRideView?>.value(),
          ridesRead = ridesGateway?.pastRides(session, client) ?? Future.value(const <PastRideView>[]),
          tripsRead = gateway is VoyageGateway ? (gateway as VoyageGateway).myVoyageReservations(session, client)
              : Future.value(const <ReservationView>[]);
      await Future.wait<Object?>([currentRead, ridesRead, tripsRead]);
      var current = await currentRead;
      if (current?.viewerRole != 'client') current = null;
      final rides = await ridesRead, trips = await tripsRead;
      if (mounted) setState(() { _current = current; _rides = rides; _trips = trips; _read = true; });
    } on PhotoProblem {
      if (mounted) setState(() => _problem = tr('L’activité n’a pas pu être lue. Tire vers le bas pour réessayer.'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _detail(ActivityItem item) =>
      Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => ActivityDetailPage(login: widget.login, item: item)));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = _current;
    // Rides and trips together, newest first; a touch opens the detail (report a problem, contest the payment).
    final past = <(DateTime, Widget)>[
      for (final r in _rides)
        (r.createdAt, () {
          final title = nameNear(_places, r.dropoff) ?? tr('Course en ville'), outcome = _outcome(r.state, r.refundXaf);
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.local_taxi_outlined),
            title: Text(title),
            subtitle: Text(tr('{v1} · {priceXaf} F · {outcome}', {'v1': _day(r.createdAt), 'priceXaf': r.priceXaf, 'outcome': outcome})),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _detail(ActivityItem.ride(r, title, outcome)),
          );
        }()),
      for (final t in _trips)
        (t.boardingAt, () {
          final outcome = switch (t.state) {
            'awaiting_payment' => tr('À payer'),
            'confirmed' => tr('Payé'),
            _ => _outcome(t.state, t.refundXaf),
          };
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.route_outlined),
            title: Text(tr('Voyage entre villes')),
            subtitle: Text(tr('{v1} · {totalXaf} F · {outcome}', {'v1': _day(t.boardingAt), 'totalXaf': t.totalXaf, 'outcome': outcome})),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _detail(ActivityItem.voyage(t, outcome)),
          );
        }()),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    return Scaffold(
      appBar: AppBar(title: Text(tr('Activité')), bottom: PreferredSize(preferredSize: const Size.fromHeight(2),
          child: _loading && _read ? const LinearProgressIndicator(minHeight: 2) : const SizedBox(height: 2))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
          if (current != null)
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OuimoonRadius.medium), side: BorderSide(color: theme.colorScheme.primary, width: 2)),
              child: ListTile(
                title: Text(tr('En cours'), style: theme.textTheme.bodySmall),
                subtitle: Text('${nameNear(_places, current.dropoff) ?? tr('Course en ville')} · ${rideStateLabel(current.state)}',
                    style: theme.textTheme.titleMedium),
                trailing: const Icon(Icons.chevron_right),
                onTap: widget.openRide,
              ),
            ),
          if (past.isNotEmpty) ...[
            Padding(padding: const EdgeInsets.only(top: 16, bottom: 4), child: Text(tr('Avant'), style: theme.textTheme.titleSmall)),
            for (final (_, tile) in past) tile,
          ],
          if (!_loading && current == null && past.isEmpty && _problem == null)
            Padding(padding: EdgeInsets.only(top: 48), child: Center(child: Text(tr('Tes courses et tes voyages apparaîtront ici.')))),
          // The first reading shows the shape of the list; a later one keeps the list and only a thin line moves.
          if (_loading && !_read) const LoadingRows(),
          if (_problem != null) Padding(padding: const EdgeInsets.only(top: 24), child: Text(_problem!)),
        ]),
      ),
    );
  }
}

/// Compte: who you are, then each part of the account in one list; signing out returns to the first screen. Step 7: a
/// driver sees his profile in service under his name and « Mon profil chauffeur »; the balance stands beside « Mon argent ».
class AccountTab extends StatefulWidget {
  const AccountTab({super.key, required this.login, this.visit = 0});
  final LoginFlow login;
  /// A new value reads the driver state and the balance again; the rows stay as they are meanwhile.
  final int visit;
  @override
  State<AccountTab> createState() => _AccountTabState();
}

class _AccountTabState extends State<AccountTab> {
  LoginFlow get login => widget.login;
  DriverAccessView? _access;
  int? _balance;
  NicknameView? _nickname;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AccountTab old) {
    super.didUpdateWidget(old);
    if (old.visit != widget.visit) _load();
  }

  /// Both only decorate the list: without them, the rows stay as they are.
  Future<void> _load() async {
    final gateway = login.gateway, session = login.session, client = login.clientInstance;
    if (session == null || client == null) return;
    Future<void> access() async {
      if (gateway is! DriverAccessGateway) return;
      try {
        final access = await (gateway as DriverAccessGateway).driverAccess(session, client);
        if (mounted) setState(() => _access = access);
      } on PhotoProblem {
        // Unknown access: « Devenir chauffeur » stays.
      }
    }
    Future<void> nickname() async {
      if (gateway is! NicknameGateway || !appVariant.rides) return;
      try {
        final nickname = await (gateway as NicknameGateway).nickname(session, client);
        if (mounted) setState(() => _nickname = nickname);
      } on PhotoProblem {
        // The row stays, without the name.
      }
    }
    Future<void> balance() async {
      if (gateway is! PaymentGateway) return;
      try {
        final wallet = await (gateway as PaymentGateway).wallet(session, client);
        if (mounted) setState(() => _balance = wallet.creditXaf + wallet.earningsXaf);
      } on PhotoProblem {
        // No balance shown.
      }
    }
    // The three at once (one wait on a slow network); each row is decorated as soon as its own answer comes.
    await Future.wait([access(), nickname(), balance()]);
  }

  /// « Chauffeur taxi · actif » for an approved driver, null otherwise.
  String? get _driverLine {
    final access = _access;
    if (access == null || access.category == null || access.access == 'none') return null;
    final state = switch (access.access) {
      'active' => tr('actif'),
      'provisional' => tr('accès provisoire'),
      'subscription_required' => tr('abonnement nécessaire'),
      _ => tr('réservations bloquées'),
    };
    return access.category == 'taxi' ? tr('Chauffeur taxi · {state}', {'state': state})
        : tr('Chauffeur particulier · {state}', {'state': state});
  }

  void _open(BuildContext context, Widget page) =>
      Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => page)).then((_) { if (mounted) _load(); });

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: login, builder: (context, _) {
    final theme = Theme.of(context);
    final name = login.profile?.displayName ?? '';
    final initials = name.split(' ').where((w) => w.isNotEmpty).take(2).map((w) => w[0].toUpperCase()).join();
    final gateway = login.gateway;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Compte'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
        Row(children: [
          CircleAvatar(radius: 28, backgroundColor: theme.colorScheme.primary, foregroundColor: theme.colorScheme.onPrimary,
              child: Text(initials, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: theme.textTheme.titleLarge),
            if (_driverLine != null)
              Text(_driverLine!, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ])),
          IconButton(tooltip: tr('Changer mon nom'), onPressed: login.busy ? null : () => _rename(context), icon: const Icon(Icons.edit_outlined)),
        ]),
        const SizedBox(height: 16),
        // Founder, 12 December 2026: the driver sees this first name or nickname, never the full name.
        if (gateway is NicknameGateway && appVariant.rides)
          _row(Icons.badge_outlined, tr('Comment le chauffeur t’appelle'), () => _editNickname(context), detail: _nickname?.shown),
        if (gateway is PaymentGateway)
          _row(Icons.account_balance_wallet_outlined, tr('Mon argent'), () => _open(context, WalletPage(login: login)),
              detail: _balance == null ? null : '$_balance F'),
        // The client app sends drivers to their own app, with the same account (Uber's « Conduire avec Uber »).
        // On ouimoon.com the client side says nothing of drivers (founder, 7 December 2026: « Plus rien côté client »).
        if (appVariant == AppVariant.client && !inviteDrivers)
          const SizedBox.shrink()
        else if (appVariant == AppVariant.client)
          _row(Icons.directions_car_outlined, tr('Conduire avec Ouimoon'), () => showDriverAppSheet(context))
        else
          _row(Icons.directions_car_outlined, _driverLine == null ? tr('Devenir chauffeur') : tr('Mon profil chauffeur'),
              () => _open(context, DriverHubPage(login: login))),
        // The driver's guide, offline, from sign-up to the first ride (founder, 7 December 2026).
        if (appVariant.drives)
          _row(Icons.menu_book_outlined, tr('Guide du chauffeur'), () => _open(context, DriverGuidePage(login: login))),
        if (gateway is IdentityVideoGateway)
          _row(Icons.verified_user_outlined, tr('Vérifier mon identité'), () => _open(context, IdentityVideoPage(login: login))),
        if (gateway is OfferGateway && appVariant.rides)
          _row(Icons.local_offer_outlined, tr('Offres et codes promo'), () => _open(context, OffersPage(login: login))),
        if (gateway is ReferralGateway)
          _row(Icons.card_giftcard_outlined, tr('Parrainage'), () => _open(context, ReferralPage(login: login))),
        if (gateway is GoogleSignInGateway)
          _row(Icons.key_outlined, tr('Moyens de connexion'), () => _open(context, SignInMethodsPage(login: login))),
        if (gateway is NotificationGateway)
          _row(Icons.notifications_none_outlined, tr('Notifications'), () => _open(context, NotificationsPage(login: login))),
        _row(Icons.palette_outlined, tr('Apparence'), () => _appearance(context)),
        _row(Icons.translate, tr('Langue'), () => _language(context), detail: appLanguage.value.label),
        if (gateway is PrivacyGateway)
          _row(Icons.privacy_tip_outlined, tr('Mes données'), () => _open(context, MyDataPage(login: login))),
        // The authors of the 3D car models (their CC BY licence asks to name them).
        if (carPicturesBase() != null)
          _row(Icons.directions_car_outlined, tr('Crédits des images'), () => launchUrl(carPicturesBase()!.resolve('/voitures-credits.html'),
              mode: LaunchMode.externalApplication)),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.logout, color: theme.colorScheme.error),
          title: Text(tr('Se déconnecter'), style: TextStyle(color: theme.colorScheme.error)),
          onTap: login.busy ? null : () async {
            await forgetThisPhone(login);
            await login.revoke();
          },
        ),
      ]),
    );
  });

  Widget _row(IconData icon, String label, VoidCallback onTap, {String? detail}) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon),
    title: Text(label),
    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
      if (detail != null) Text(detail, style: Theme.of(context).textTheme.bodyMedium),
      const Icon(Icons.chevron_right),
    ]),
    onTap: onTap,
  );

  void _appearance(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => ValueListenableBuilder<WakaThemeChoice>(
      valueListenable: wakaThemeChoice,
      builder: (context, choice, _) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final c in WakaThemeChoice.values)
          ListTile(
            leading: Icon(choice == c ? Icons.radio_button_checked : Icons.radio_button_off),
            title: Text(switch (c) {
              WakaThemeChoice.light => tr('Clair (noir et blanc)'),
              WakaThemeChoice.dark => tr('Sombre'),
              WakaThemeChoice.cameroon => tr('Cameroun (vert, rouge, jaune)'),
            }),
            onTap: () => chooseTheme(c),
          ),
        const SizedBox(height: 12),
      ])),
    ),
  );

  /// French or English, the choice of the first screen, changed here at any time.
  void _language(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    // Scrolls on a phone held sideways, where two large tiles do not fit under the handle.
    isScrollControlled: true,
    builder: (sheet) => SafeArea(child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('Langue'), style: Theme.of(sheet).textTheme.titleLarge),
        const SizedBox(height: 16),
        for (final language in AppLanguage.values) ...[
          LanguageTile(language: language, selected: language == appLanguage.value, onTap: () {
            Navigator.of(sheet).pop();
            chooseLanguage(language);
          }),
          const SizedBox(height: 12),
        ],
      ]),
    )),
  );

  Future<void> _editNickname(BuildContext context) async {
    final gateway = login.gateway, session = login.session, client = login.clientInstance;
    if (gateway is! NicknameGateway || session == null || client == null) return;
    final field = TextEditingController(text: _nickname?.shown ?? '');
    String? problem;
    final saved = await showDialog<NicknameView>(context: context, builder: (context) => StatefulBuilder(builder: (context, update) => AlertDialog(
      title: Text(tr('Comment le chauffeur t’appelle')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Ton prénom ou un surnom. Le chauffeur ne voit que ce nom, jamais ton nom complet.'),
            style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 12),
        TextField(controller: field, autofocus: true, maxLength: nicknameMaxLength, textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(hintText: tr('Prénom ou surnom'), errorText: problem)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
        FilledButton(onPressed: () async {
          final value = normalizeNickname(field.text);
          if (value == null) { update(() => problem = tr('Ce surnom n’est pas accepté : pas de gros mots, de numéro, d’e-mail ni de lien.')); return; }
          try {
            final view = await (gateway as NicknameGateway).setNickname(session, client, value);
            if (context.mounted) Navigator.pop(context, view);
          } on PhotoProblem catch (error) {
            update(() => problem = error.failure == PhotoFailure.tooManyAttempts
                ? tr('Trop de changements aujourd’hui. Réessaie demain.')
                : error.failure == PhotoFailure.invalid ? tr('Ce surnom n’est pas accepté : pas de gros mots, de numéro, d’e-mail ni de lien.')
                : tr('Pas de réponse. Réessaie.'));
          }
        }, child: Text(tr('Enregistrer'))),
      ],
    )));
    field.dispose();
    if (saved != null && mounted) setState(() => _nickname = saved);
  }

  Future<void> _rename(BuildContext context) async {
    final field = TextEditingController(text: login.profile?.displayName ?? '');
    final name = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: Text(tr('Ton nom complet')),
      content: TextField(controller: field, autofocus: true, maxLength: 80, textCapitalization: TextCapitalization.words),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
        FilledButton(onPressed: () => Navigator.pop(context, field.text.trim().replaceAll(RegExp(r'\s+'), ' ')),
            child: Text(tr('Enregistrer'))),
      ],
    ));
    field.dispose();
    if (name != null && name.split(' ').length >= 2 && name != login.profile?.displayName) await login.saveDisplayName(name);
  }
}

/// Three grey rows the size of the real ones, shown while a list is read for the first time, instead of an empty
/// screen or a spinning wheel.
class LoadingRows extends StatelessWidget {
  const LoadingRows({super.key, this.count = 3});
  final int count;

  @override
  Widget build(BuildContext context) {
    final shade = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.07);
    Widget bar(double width, double height) =>
        Container(width: width, height: height, decoration: BoxDecoration(color: shade, borderRadius: BorderRadius.circular(6)));
    return Semantics(label: tr('Chargement'), child: ExcludeSemantics(child: Column(children: [
      for (var i = 0; i < count; i++)
        Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Row(children: [
          bar(24, 24),
          const SizedBox(width: 16),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FractionallySizedBox(widthFactor: i.isEven ? 0.55 : 0.4, child: bar(double.infinity, 14)),
            const SizedBox(height: 8),
            FractionallySizedBox(widthFactor: 0.75, child: bar(double.infinity, 12)),
          ])),
        ])),
    ])));
  }
}

/// From the client app: driving happens in « Ouimoon Chauffeur », opened with this same account.
Future<void> showDriverAppSheet(BuildContext context, {Future<bool> Function(Uri link) open = openExternally}) =>
    showModalBottomSheet<void>(context: context, showDragHandle: true, isScrollControlled: true, builder: (context) {
  final theme = Theme.of(context);
  // Scrolls on a low or landscape screen, or with larger system text: nothing is ever cut.
  return SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(24, 0, 24, 20), child: Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(header: true, child: Text(tr('Conduire avec Ouimoon'), style: theme.textTheme.titleLarge)),
      const SizedBox(height: 8),
      Text(tr('Les courses et les voyages se conduisent dans l’application Ouimoon Chauffeur. Installe-la, puis connecte-toi avec ce même compte : ton dossier, tes gains et ton identité t’y attendent.'), style: theme.textTheme.bodyLarge),
      const SizedBox(height: 20),
      FilledButton.icon(
        onPressed: () async {
          Navigator.of(context).pop();
          await open(Uri.parse(driverAppStoreLink));
        },
        icon: const Icon(Icons.open_in_new),
        label: Text(tr('Installer Ouimoon Chauffeur')),
      ),
    ],
  )));
});

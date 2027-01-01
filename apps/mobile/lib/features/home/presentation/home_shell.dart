import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../calls/presentation/call_card.dart';
import '../../../core/app_variant.dart';
import '../../../core/presentation/driving_tab.dart';
import '../../../core/presentation/ouimoon_glass.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../drivers/presentation/driver_hub_page.dart';
import '../../identity/data/driver_access_models.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/presentation/contact_number_offer.dart';
import '../../identity/presentation/contact_number_page.dart' show contactNumberOpen;
import '../../notifications/data/phone_notifications.dart';
import '../../notifications/presentation/notifications_page.dart';
import '../../offers/presentation/offers_page.dart';
import '../../returns/presentation/return_bar.dart';
import '../../rides/presentation/after_ride_bar.dart';
import '../../rides/presentation/arrival_question.dart';
import '../../rides/presentation/city_ride_page.dart';
import '../../rides/presentation/driver_ride_page.dart';
import '../../rides/presentation/driving_view.dart';
import '../../voyages/data/voyage_route.dart';
import '../../voyages/presentation/voyages_page.dart';
import '../data/connection_zone.dart';
import 'location_gate.dart';

// Each tab lives in its own file; exported here so every screen and test importing the shell still sees them.
export 'account_tab.dart';
export 'activity_tab.dart';
export 'floating_tabs.dart';
import 'account_tab.dart';
import 'activity_tab.dart';
import 'floating_tabs.dart';
import 'control_bar.dart';
import 'new_version_bar.dart';
import '../../rides/application/maps_setting.dart';
import '../../referrals/presentation/your_turn_bar.dart';

/// Step 3 of the redesign: four tabs at the bottom · Course (the map), Voyages, Activité (in progress and history),
/// Compte. Each tab keeps its state while another one is shown. Step 4: an approved driver switches the Course tab
/// between Client and Chauffeur at its top.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.login, this.course, this.voyages, this.driver, this.hub,
      this.readPosition = devicePosition, this.mapBuilder = chosenRideMap, this.askNumber = true});
  final LoginFlow login;
  /// False when the number the team can call this person back on was already asked for since the app opened.
  final bool askNumber;
  /// Where the phone is, for its zone when the app opens (tests give a fixed point).
  final ReadPosition readPosition;
  /// The map of the Course tab (tests draw a plain one).
  final RideMapBuilder mapBuilder;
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
  /// The same for Voyages: its bookings are read again.
  int _voyagesVisit = 0;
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
  /// « Où vas-tu ? », nothing under way nor just ended.
  bool _atRest = false;
  /// The driver follows the road: the whole screen is his (founder, 15 December 2026: « comme sur google map »).
  bool _following = false;
  /// The driving screen is not there: his position is off, refused or still asked for.
  bool _unplaced = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (appVariant.drives) showDrivingTab = _showDriving;
    _readAccess();
    _reportZone();
    _reportDevice();
    // Founder, 13 December 2026: a phone or browser already allowed is tied to the account at once, without asking.
    // Founder, 14 December 2026 (« Dès l'ouverture »): the question a few seconds after opening, in the client app; after
    // « Plus tard », once more at the first useful action (a price, a route looked for).
    _notificationsReady();
    usefulActions.addListener(_usefulAction);
    appLanguage.addListener(_languageChanged);
    arrivalQuestionGone.addListener(_arrivalLeft);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openingQuestions());
  }

  /// The ride first, then (founder, 26 December 2026) the number of an account that gave none, once a week at most. The
  /// screen waits for neither.
  Future<void> _openingQuestions() async {
    if (mounted && appVariant.rides) await _readArrival();
    if (mounted && widget.askNumber) await offerContactNumber(context, widget.login, free: _nothingShown);
  }

  /// No question, page, search or road is on the screen.
  bool _nothingShown() => mounted && !arrivalQuestionOpen && !_immersive && !_following && (ModalRoute.of(context)?.isCurrent ?? true);

  /// « Es-tu bien arrivé ? » (founder, 16 December 2026): at the opening and at each return to the app, so that the
  /// notification leads to the question wherever the person was.
  ///
  /// Not read (no network) or left for later (another ride under way, a sheet open), it is asked again by itself, three
  /// seconds later then more and more rarely, every minute at most: there may be ten minutes only to answer.
  /// [again]: it comes back with a sound after staying unanswered. [over]: whatever sheet is open.
  Future<void> _readArrival({bool again = false, bool over = false}) async {
    _arrivalNext?.cancel();
    if (again) _arrivalsBack++;
    if (await askArrival(context, widget.login, again: again, free: over ? null : () => !_sheetOpen())) return;
    if (again && _arrivalsBack > 0) _arrivalsBack--; // not asked: it does not count
    if (mounted) _arrivalIn(Duration(seconds: min(60, 3 << min(_arrivalReads++, 5))), again: again);
  }

  /// Closed without an answer, Ouimoon still on the screen: the question comes back (founder, 1 January 2027: « une alerte
  /// insistante »), twice at most until the next return to the app. Answered, nothing is found to ask and nothing shows.
  void _arrivalLeft() {
    _arrivalNext?.cancel();
    _arrivalReads = 0;
    if (appVariant.rides && _arrivalsBack < askedAgainAtMost) _arrivalIn(askedAgainEvery, again: true);
  }

  /// The next time it is asked, one only. Behind, nothing is read: the phone's own notification rings, and the return to
  /// the app asks at once.
  Timer? _arrivalNext;
  int _arrivalReads = 0, _arrivalsBack = 0;
  void _arrivalIn(Duration wait, {required bool again}) {
    _arrivalNext?.cancel();
    _arrivalNext = Timer(wait, () {
      final life = WidgetsBinding.instance.lifecycleState;
      // At once: nobody touches the screen, so no frame would come to wait for.
      if (mounted && (life == null || life == AppLifecycleState.resumed)) _readArrival(again: again);
    });
  }

  /// A sheet, a window or the number being typed is on the screen: the question waits for its end rather than piling up.
  bool _sheetOpen() {
    Route<void>? top;
    Navigator.of(context).popUntil((route) { top = route; return true; }); // closes nothing: reads the route on top
    return top is PopupRoute || contactNumberOpen;
  }

  Timer? _notificationsOffer, _openingOffer;

  Future<void> _notificationsReady() async {
    unawaited(reportNotificationLanguage(widget.login));
    unawaited(listenNotificationOpenings((id) => reportNotificationOpened(widget.login, id)));
    await prepareWebPush(widget.login);
    const phone = DevicePhoneNotifications();
    if (!phone.available) return;
    final session = widget.login.session, client = widget.login.clientInstance, gateway = widget.login.gateway;
    if (gateway is! NotificationGateway || session == null || client == null) return;
    try {
      final token = await phone.currentToken();
      if (token != null) await (gateway as NotificationGateway).registerPushDevice(session, client, token);
    } catch (_) {}
    if (!mounted || !appVariant.rides) return;
    _openingOffer = Timer(const Duration(seconds: 4), () {
      if (mounted) offerPhoneNotifications(context, widget.login, atOpening: true);
    });
  }

  /// The first useful action of this run: the question, two seconds later (the price stays in view meanwhile).
  void _usefulAction() {
    if (_notificationsOffer != null) return;
    _notificationsOffer = Timer(const Duration(seconds: 2), () {
      if (mounted) offerPhoneNotifications(context, widget.login);
    });
  }

  void _languageChanged() => reportNotificationLanguage(widget.login);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (showDrivingTab == _showDriving) showDrivingTab = null;
    usefulActions.removeListener(_usefulAction);
    appLanguage.removeListener(_languageChanged);
    arrivalQuestionGone.removeListener(_arrivalLeft);
    _arrivalNext?.cancel();
    _notificationsOffer?.cancel();
    _openingOffer?.cancel();
    _fade.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // Back in the app: the map chosen meanwhile (once a minute at most).
    unawaited(mapsSetting.refresh());
    _reportZone(ask: false);
    _reportDevice();
    _arrivalsBack = _arrivalReads = 0;
    // At once: back from another window, no frame may come to wait for.
    if (appVariant.rides) unawaited(_readArrival(over: true));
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

  /// When the kind of device was last sent; at most once every 10 minutes (the server keeps the same spacing).
  DateTime? _deviceSentAt;

  /// Founder, 18 December 2026 (« Oui, le type seulement »): the kind of device (iPhone or Android, app or site, computer),
  /// never its model. Nothing to show: a count for the team, never a step the person must take.
  Future<void> _reportDevice() async {
    final gateway = widget.login.gateway, session = widget.login.session, client = widget.login.clientInstance;
    if (gateway is! DeviceKindGateway || session == null || client == null) return;
    final kind = openingDeviceKind();
    final now = DateTime.now();
    if (kind == null || (_deviceSentAt != null && now.difference(_deviceSentAt!) < const Duration(minutes: 10))) return;
    _deviceSentAt = now;
    try {
      await (gateway as DeviceKindGateway).reportDeviceKind(session, client, kind);
    } on Exception {
      // Refused or no network: tried again at the next opening.
    }
  }

  /// The trip of a ride that is too long, searched in Voyages; counted so that each opening searches again.
  VoyageRoute? _route;
  int _routeVisit = 0;
  /// Opened from a trip to come in Activité: Voyages starts on « Mes réservations ».
  bool _bookings = false;
  /// Voyages was opened from that ride: the phone's back button returns to it instead of leaving the app.
  bool _backToRide = false;

  void _openVoyages([VoyageRoute? route]) {
    _select(1);
    if (route != null) setState(() { _route = route; _routeVisit++; _bookings = false; _backToRide = true; });
  }

  void _openBookings() {
    _select(1);
    setState(() { _route = null; _routeVisit++; _bookings = true; });
  }

  void _showDriving() {
    _select(0);
    // Where one app holds both sides, the first tab must show the driver's.
    if (appVariant == AppVariant.combined && canDriveCityRides(_access) && !_driving) setState(() => _driving = _unplaced = true);
  }

  void _select(int i) {
    if (i != _tab) {
      HapticFeedback.selectionClick();
      if (i != 0 && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) _fade.forward(from: 0);
    }
    setState(() {
      if (i == 1 && _tab != 1) _voyagesVisit++;
      if (i == 2 && _tab != 2) _activityVisit++;
      if (i == 3 && _tab != 3) _accountVisit++;
      _tab = i;
      _backToRide = false;
    });
    if (i == 0) _readAccess();
  }

  /// Read again when the Course tab is shown: an approval or a change of situation shows up without restarting.
  Future<void> _readAccess() async {
    final gateway = widget.login.gateway, session = widget.login.session, client = widget.login.clientInstance;
    if (gateway is! DriverAccessGateway || session == null || client == null) return;
    try {
      final access = await (gateway as DriverAccessGateway).driverAccess(session, client);
      if (mounted) setState(() { _access = access; _accessUnknown = false; if (!canDriveCityRides(access)) _driving = _following = false; });
    } on PhotoProblem {
      // Unknown access: the switch stays hidden, the client side works as usual; the driver app shows the file.
      if (mounted && _access == null) setState(() => _accessUnknown = true);
    }
  }

  Widget _drivingPage(LoginFlow login) => LocationGate(
      onClosed: (closed) { if (mounted && closed != _unplaced) setState(() => _unplaced = closed); },
      child: widget.driver ?? DriverRidePage(login: login, title: ''));

  /// The driver app's first tab: driving once the account may take city rides, the driver's file before that.
  Widget _driverHome(LoginFlow login) {
    if (canDriveCityRides(_access) && login.gateway is DriverRideGateway) {
      return _drivingPage(login);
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
    final full = _tab == 0 && (driving ? _following : _immersive);
    // « Où vas-tu ? » ends about 190 px under the top of the page, the tabs take about 100 px.
    final media = MediaQuery.of(context), room = media.size.height - media.padding.vertical - 290;
    return CallHost(login: login, child: PopScope(
      canPop: !_backToRide,
      onPopInvokedWithResult: (didPop, _) { if (!didPop && _backToRide) _select(0); },
      child: Scaffold(
      // On the map the tabs float over it, in glass; the ride panel stays above them.
      // Not while driving: the navigation panel needs all its height, above a bar of its own.
      extendBody: _tab == 0 && !driving,
      body: FadeTransition(opacity: _tab == 0 ? kAlwaysCompleteAnimation : _opacity, child: IndexedStack(index: _tab, children: [
        Stack(children: [
          Positioned.fill(child: NotificationListener<DrivingNotification>(
              onNotification: (driving) { setState(() => _following = driving.following); return true; },
              child: driverApp
              ? _driverHome(login)
              : _driving
              ? _drivingPage(login)
              : widget.course ?? CityRidePage(login: login, mapBuilder: widget.mapBuilder, readPosition: widget.readPosition,
                  onImmersive: (on) { if (mounted && on != _immersive) setState(() => _immersive = on); },
                  onRest: (on) { if (mounted && on != _atRest) setState(() => _atRest = on); },
                  onOpenVoyages: login.gateway is VoyageGateway ? _openVoyages : null,
                  onOpenOffers: login.gateway is OfferGateway ? () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(builder: (_) => OffersPage(login: login))) : null,
                  topGap: switcher ? 56 : 0))),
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
                  onSelectionChanged: (s) => setState(() { _driving = s.first; _unplaced = true; }),
                ))),
              ),
            ))),
        ]),
        widget.voyages ?? (login.gateway is VoyageGateway ? VoyagesPage(login: login, route: _route, routeVisit: _routeVisit, visit: _voyagesVisit, bookings: _bookings,
            mapBuilder: widget.mapBuilder, readPosition: widget.readPosition) : const SizedBox.shrink()),
        ActivityTab(visit: _activityVisit, login: login, openRide: () => _select(0), openBookings: _openBookings),
        AccountTab(visit: _accountVisit, login: login),
      ])),
      bottomNavigationBar: full ? null : Column(mainAxisSize: MainAxisSize.min, children: [
        ReturnBar(login: login, driving: _tab == 0 && driving && canDriveCityRides(_access) && !_unplaced, listed: _tab == 2,
            drives: driverApp || variant.drives && _access != null && _access!.access != 'none', padding: const EdgeInsets.fromLTRB(ouimoonEdge, 0, ouimoonEdge, 8)),
        AfterRideBar(login: login, padding: const EdgeInsets.fromLTRB(ouimoonEdge, 0, ouimoonEdge, 8)),
        YourTurnBar(login: login, here: _tab == 0 && !driving && _atRest, room: room, padding: const EdgeInsets.fromLTRB(ouimoonEdge, 0, ouimoonEdge, 8)),
        const ControlBar(padding: EdgeInsets.fromLTRB(ouimoonEdge, 0, ouimoonEdge, 8)),
        const NewVersionBar(padding: EdgeInsets.fromLTRB(ouimoonEdge, 0, ouimoonEdge, 8)),
        FloatingTabs(selected: _tab, onSelected: _select, drive: driverApp),
      ]),
    )));
  }
}

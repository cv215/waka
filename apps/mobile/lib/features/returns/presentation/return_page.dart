import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/presentation/ask_before.dart';
import '../../../core/presentation/driving_tab.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/outcome_line.dart';
import '../../../core/presentation/waka_page.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../home/presentation/activity_detail_page.dart' show ActivityDetailPage, ActivityItem;
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/payment_models.dart';
import '../../identity/data/return_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../incidents/presentation/incident_forms.dart' show IncidentSender;
import '../../payments/presentation/pay_dialog.dart';
import '../../rides/data/driving_road.dart' show townMetres, townTime;
import '../../rides/presentation/city_ride_page.dart' show ReadPosition, RideMapBuilder, RidePath, chosenRideMap, devicePosition;
import '../../rides/presentation/road_reports.dart' show metresBetween;
import '../../rides/presentation/way_left.dart';
import '../application/object_returns.dart';
import 'return_driver.dart';
import 'return_place.dart';
import 'return_words.dart';

/// Opens a return on its own page.
Future<void> openReturn(BuildContext context, LoginFlow login, ReturnView view) => Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => ReturnPage(login: login, returnId: view.returnId)));

/// The report of this return, with what was said to the assistance and its answers.
Future<void> openReturnFollowUp(BuildContext context, LoginFlow login, ReturnView view) async {
  final mine = await IncidentSender(login).mine();
  final report = mine.where((i) => i.incidentId == view.incidentId).firstOrNull;
  if (report == null) throw const PhotoProblem(PhotoFailure.notFound);
  if (context.mounted) {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => ActivityDetailPage(login: login, item: ActivityItem.followUp(report))));
  }
}

/// K116 (founder, 31 December 2026: « tout le trajet pour revenir déposer son colis est aux frais du client […] il va juste
/// payer […] le passager va voir à quel niveau le chauffeur est »): one return, from the search to the hand-over.
class ReturnPage extends StatefulWidget {
  const ReturnPage({super.key, required this.login, required this.returnId, this.mapBuilder = chosenRideMap, this.readPosition = devicePosition,
      this.carEvery = const Duration(seconds: 6), this.typingDelay = const Duration(milliseconds: 400)});
  final LoginFlow login;
  final String returnId;
  final RideMapBuilder mapBuilder;
  final ReadPosition readPosition;
  /// How often the car is read while it comes; null in tests.
  final Duration? carEvery;
  final Duration typingDelay;
  @override
  State<ReturnPage> createState() => _ReturnPageState();
}

class _ReturnPageState extends State<ReturnPage> with WidgetsBindingObserver {
  late final _returns = ObjectReturns.of(widget.login);
  Timer? _car, _priceOver;
  bool _busy = false, _inFront = true;
  /// He changes the place of a price already shown.
  bool _choosing = false;
  String? _message;
  /// What was refused is for the assistance to give again.
  bool _helps = false;
  /// How he named the place, on this phone only.
  String? _placeName;
  WayLeft? _way;
  DateTime? _wayAsked;

  ReturnView? get _view => _returns.byId(widget.returnId);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _returns.addListener(_changed);
    _returns.read();
    _follow();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _returns.removeListener(_changed);
    _car?.cancel();
    _priceOver?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _inFront = state == AppLifecycleState.resumed;
    if (_inFront) _readCar();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    _follow();
  }

  /// The car is read while it comes, and only then; a price that runs out is read again at once.
  void _follow() {
    final view = _view, every = widget.carEvery;
    final coming = view != null && view.isClient && view.state == 'on_way';
    if (!coming) {
      _car?.cancel();
      _car = null;
      _way = null;
      _wayAsked = null;
    } else if (_car == null && every != null) {
      _car = Timer.periodic(every, (_) => _readCar());
    }
    if (coming) unawaited(_readWay(view));
    _priceOver?.cancel();
    final left = view?.state == 'priced' ? view!.priceExpiresAt?.difference(DateTime.now()) : null;
    if (left != null) _priceOver = Timer(left.isNegative ? const Duration(seconds: 5) : left + const Duration(seconds: 1), () => _returns.read());
  }

  Future<void> _readCar() async {
    if (!_inFront || _view?.state != 'on_way') return;
    try {
      await _returns.readOne(widget.returnId);
    } on PhotoProblem { /* read again in a few seconds */ }
  }

  /// The road the car still has: asked once, then only when the car left it, twice a minute at most.
  Future<void> _readWay(ReturnView view) async {
    final car = view.driverPosition, now = DateTime.now();
    if (car == null || _way?.from(car) != null || (_wayAsked != null && now.difference(_wayAsked!) < const Duration(seconds: 30))) return;
    _wayAsked = now;
    try {
      final road = await _returns.way(view.returnId);
      if (mounted && _view?.state == 'on_way') setState(() => _way = road == null ? null : WayLeft(road));
    } on PhotoProblem { /* the car alone is drawn */ }
  }

  Future<bool> _run(Future<void> Function() action) async {
    if (_busy) return false;
    setState(() { _busy = true; _message = null; _helps = false; });
    try {
      await action();
      return true;
    } on PhotoProblem catch (problem) {
      if (problem.code == 'RETURN_CHANGED') await _returns.read();
      if (mounted) setState(() { _message = returnMessage(problem); _helps = assistanceHelps(problem); });
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chosen(RidePoint point, String label) => _run(() async {
    await _returns.price(widget.returnId, point);
    if (mounted) setState(() { _placeName = label; _choosing = false; });
  });

  Future<void> _pay(ReturnView view) async {
    if (widget.login.gateway is! PaymentGateway) return;
    await showDialog<PaymentView>(context: context, barrierDismissible: false, builder: (_) => PayDialog(login: widget.login, purpose: 'return',
        targetId: view.returnId, amountXaf: view.priceXaf!, title: tr('Payer le retour'), until: view.priceExpiresAt));
    if (mounted) await _returns.read();
  }

  Future<void> _giveUp(ReturnView view) async {
    final paid = view.state == 'paid';
    final sure = await askBefore(context, title: paid ? tr('Annuler ce retour ?') : tr('Arrêter cette demande ?'),
        text: paid ? tr('Ton chauffeur n’est pas encore parti : tes {money} reviennent tout de suite dans ton crédit Ouimoon.', {'money': francs(view.priceXaf ?? 0)})
            : tr('Ton chauffeur ne rapportera pas ton objet. Tu n’as rien payé.'),
        keep: tr('Non, garder'), act: paid ? tr('Annuler le retour') : tr('Arrêter'));
    if (sure && mounted) await _run(() => _returns.ask(view.returnId, 'cancel'));
  }

  Future<void> _problem(ReturnView view) async {
    final sure = await askBefore(context, title: tr('Un problème avec ce retour ?'),
        text: tr('L’assistance prend la suite : elle te rembourse ou paie ton chauffeur. Ton argent reste gardé jusque-là.'),
        keep: tr('Non'), act: tr('Prévenir l’assistance'));
    if (sure && mounted) await _run(() => _returns.ask(view.returnId, 'problem'));
  }

  Future<void> _assistance(ReturnView view) => _run(() => openReturnFollowUp(context, widget.login, view));

  @override
  Widget build(BuildContext context) {
    final view = _view;
    if (view == null) {
      return WakaPage(title: tr('Retour d’un objet'), child: _returns.readings == 0 ? const WakaLoading() : Text(tr('Ce retour n’existe plus.')));
    }
    if (view.isClient && view.place != null && const {'on_way', 'arrived'}.contains(view.state)) return _onTheMap(view);
    final main = view.isClient ? _main(view) : null;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Retour d’un objet')),
          bottom: _busy ? const PreferredSize(preferredSize: Size.fromHeight(3), child: LinearProgressIndicator(minHeight: 3)) : null),
      bottomNavigationBar: main == null ? null : SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(ouimoonEdge, 8, ouimoonEdge, 12),
          child: Center(heightFactor: 1, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: SizedBox(width: double.infinity, child: main))))),
      body: SafeArea(bottom: main == null, child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(ouimoonEdge, 4, ouimoonEdge, 24),
          child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ReturnSteps(view: view),
        const SizedBox(height: 20),
        ..._head(view),
        if (view.isClient) ..._client(view) else DriverReturn(login: widget.login, view: view, readPosition: widget.readPosition,
            onRoad: showDrivingTab == null ? null : () => openDrivingTab(context)),
        ..._notices(),
      ]))))),
    );
  }

  List<Widget> _notices() => [
    if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true,
        child: Text(_message!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w600)))),
    // « Écris à l'assistance »: the button for it, here, unless the page already has one.
    if (_message != null && _helps && _view?.placesLeft != 0) if (_view case final view?) Padding(padding: const EdgeInsets.only(top: 12),
        child: OutlinedButton(key: const Key('retour-aide'), onPressed: _busy ? null : () => _assistance(view), child: Text(tr('Écrire à l’assistance')))),
    BusyNotice(busy: _busy, bar: false),
  ];

  List<Widget> _head(ReturnView view, {String? title}) {
    final theme = Theme.of(context);
    return [
      Semantics(header: true, liveRegion: true, child: Text(title ?? returnTitle(view), style: theme.textTheme.headlineSmall)),
      const SizedBox(height: 8),
    ];
  }

  /// The one thing to do now, always in reach of the thumb.
  Widget? _main(ReturnView view) => switch (view.state) {
    'priced' when !_choosing => FilledButton.icon(key: const Key('retour-payer'), onPressed: _busy ? null : () => _pay(view), icon: const Icon(Icons.lock_outline),
        label: Text(tr('Payer {money}', {'money': francs(view.priceXaf!)}))),
    'not_found' => FilledButton(onPressed: _busy ? null : () => _assistance(view), child: Text(tr('Écrire à l’assistance'))),
    'delivered' when !handedOver(view) => FilledButton(onPressed: _busy ? null : () => _assistance(view), child: Text(tr('Écrire à l’assistance'))),
    _ => null,
  };

  List<Widget> _client(ReturnView view) {
    final theme = Theme.of(context), body = theme.textTheme.bodyLarge;
    Widget quiet(String text, VoidCallback action) => Padding(padding: const EdgeInsets.only(top: 8),
        child: Center(child: TextButton(onPressed: _busy ? null : action, child: Text(text))));
    final name = yourObject(view.object);
    return switch (view.state) {
      'asked' => [
        Text(tr('Tu es prévenu dès qu’il répond. Après 15 minutes sans réponse, l’assistance s’en occupe.'), style: body),
        const SizedBox(height: 20),
        const ReturnStory(),
        quiet(tr('Je n’en ai plus besoin'), () => _giveUp(view)),
      ],
      'found' || 'priced' when view.state == 'found' || _choosing => [
        Text(tr('Où veux-tu le retrouver ? Tu vois le prix avant de payer.'), style: body),
        if (view.placesLeft case final left? when left < 3) Padding(padding: const EdgeInsets.only(top: 4),
            child: Text(left == 0 ? tr('Tu as choisi 3 lieux, c’est le maximum. Écris à l’assistance, elle peut t’en redonner.') : left == 1 ? tr('Encore 1 lieu possible.') : tr('Encore {n} lieux possibles.', {'n': left}), style: theme.textTheme.bodyMedium)),
        const SizedBox(height: 12),
        ReturnPlace(login: widget.login, mapBuilder: widget.mapBuilder, readPosition: widget.readPosition, onChosen: _chosen, busy: _busy,
            typingDelay: widget.typingDelay),
        if (view.placesLeft == 0) quiet(tr('Écrire à l’assistance'), () => _assistance(view)),
        if (_choosing) quiet(tr('Garder le lieu choisi'), () => setState(() { _choosing = false; _message = null; })),
        if (!_choosing) ...[const SizedBox(height: 16), const ReturnStory(), quiet(tr('Je n’en ai plus besoin'), () => _giveUp(view))],
      ],
      'priced' => [
        _fact(theme, Icons.place_outlined, _placeName ?? tr('Lieu choisi sur la carte')),
        _fact(theme, Icons.route_outlined, view.minutes == null ? tr('{km} km de route', {'km': view.distanceKm}) : tr('{km} km, environ {n} min de route', {'km': view.distanceKm, 'n': view.minutes})),
        _fact(theme, Icons.schedule, view.afterCurrentRide ? tr('Il termine son trajet en cours, puis part') : tr('Il part dès que tu as payé')),
        const SizedBox(height: 16),
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Text(tr('Prix du retour'), style: theme.textTheme.titleMedium)),
          Text(francs(view.priceXaf!), style: theme.textTheme.headlineMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
        const SizedBox(height: 4),
        PayDeadline(until: view.priceExpiresAt!, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 16),
        const ReturnGuarantee(),
        if ((view.placesLeft ?? 0) > 0) quiet(tr('Choisir un autre lieu'), () => setState(() => _choosing = true))
        else quiet(tr('Un autre lieu ? Écris à l’assistance'), () => _assistance(view)),
        quiet(tr('Je n’en ai plus besoin'), () => _giveUp(view)),
      ],
      'not_found' => [
        Text(tr('Il a regardé dans sa voiture. S’il le retrouve plus tard, tu es prévenu ici.'), style: body),
        quiet(tr('Arrêter cette demande'), () => _giveUp(view)),
      ],
      'paid' => [
        Text(view.afterCurrentRide ? tr('Il termine son trajet en cours, puis part vers toi. Tu le verras sur la carte.') : tr('Il part vers toi dès qu’il peut. Tu le verras sur la carte.'), style: body),
        const SizedBox(height: 16),
        ..._code(theme, view),
        _fact(theme, Icons.lock_outline, tr('{money} en sécurité chez Ouimoon', {'money': francs(view.priceXaf ?? 0)})),
        quiet(tr('Annuler le retour'), () => _giveUp(view)),
      ],
      'disputed' => [
        Text(tr('Elle décide : tu es remboursé, ou ton chauffeur est payé. Tes {money} restent gardés jusque-là.', {'money': francs(view.priceXaf ?? 0)}), style: body),
        if (view.code != null) ...[const SizedBox(height: 16),
          Text(tr('Tu as {object} en main ? Donne ton code : le retour est terminé.', {'object': name}), style: body), const SizedBox(height: 12), ..._code(theme, view)],
        quiet(tr('Voir les réponses de l’assistance'), () => _assistance(view)),
      ],
      'delivered' => [
        Text(handedOver(view) ? tr('Ton chauffeur est payé. Merci d’avoir fait confiance à Ouimoon.') : tr('Ton chauffeur est payé. Tu n’as pas ton objet, ou tu n’es pas d’accord ? Écris à l’assistance.'), style: body),
        const SizedBox(height: 12),
        _fact(theme, Icons.payments_outlined, tr('{money} payés pour le retour', {'money': francs(view.priceXaf ?? 0)})),
        if (handedOver(view)) quiet(tr('Un problème ? Écris à l’assistance'), () => _assistance(view)),
      ],
      'refunded' => [
        Text(switch (view.endedBy) {
          'driver' => tr('Ton chauffeur ne peut pas revenir. Tes {money} sont dans ton crédit Ouimoon.', {'money': francs(view.priceXaf ?? 0)}),
          'assistance' => tr('L’assistance a décidé de te rembourser. Tes {money} sont dans ton crédit Ouimoon.', {'money': francs(view.priceXaf ?? 0)}),
          _ => tr('Tes {money} sont dans ton crédit Ouimoon.', {'money': francs(view.priceXaf ?? 0)}),
        }, style: body),
        if (view.endedBy == 'client') Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr('Tu as changé d’avis ? L’assistance peut relancer la demande.'), style: body)),
        if (view.endedBy != 'assistance') quiet(tr('Écrire à l’assistance'), () => _assistance(view)),
      ],
      _ => [
        Text(tr('Tu n’as rien payé.'), style: body),
        if (view.endedBy == 'client') Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr('Tu as changé d’avis ? L’assistance peut relancer la demande.'), style: body)),
        quiet(tr('Écrire à l’assistance'), () => _assistance(view)),
      ],
    };
  }

  Widget _fact(ThemeData theme, IconData icon, String text) => Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(
      crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(icon, size: 22), const SizedBox(width: 12), Expanded(child: Text(text, style: theme.textTheme.bodyLarge))]));

  List<Widget> _code(ThemeData theme, ReturnView view) => [
    if (view.code case final code?) ...[
      Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
        child: Row(children: [
          Expanded(child: Text(tr('Ton code à donner au chauffeur'), style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
          const SizedBox(width: 8),
          SelectableText(code, key: const Key('retour-mon-code'), style: theme.textTheme.headlineSmall?.copyWith(letterSpacing: 4,
              fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      ),
      const SizedBox(height: 8),
      OutcomeLine(tr('Donne ton code seulement quand tu as {object} en main.', {'object': yourObject(view.object)}), Outcome.told,
          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
    ],
  ];

  /// How long before he is there, counted on the road still drawn, as on the page of a ride.
  String _coming(ReturnView view, List<RidePoint>? road) {
    final car = view.driverPosition;
    if (view.state != 'on_way' || car == null) return returnTitle(view);
    var metres = 0.0;
    if (road == null) {
      metres = townMetres(car, view.place!);
    } else {
      for (var i = 1; i < road.length; i++) { metres += metresBetween(road[i - 1], road[i]); }
    }
    final seconds = townTime(metres).inSeconds;
    return seconds < 60 ? tr('Ton chauffeur arrive dans moins d’une minute') : tr('Ton chauffeur arrive dans {n}\u00a0min', {'n': (seconds / 60).ceil()});
  }

  /// The car comes: the map first, the code always in sight under it.
  Widget _onTheMap(ReturnView view) {
    final theme = Theme.of(context), size = MediaQuery.sizeOf(context), lying = size.width > size.height && size.height < 500;
    final car = view.driverPosition, road = car == null ? null : _way?.from(car), until = view.waitUntil;
    final map = SizedBox.expand(child: widget.mapBuilder(context, view.place, null, (_) {}, driver: car, paths: road == null ? null : [RidePath.coming(road)]));
    final words = SingleChildScrollView(padding: const EdgeInsets.fromLTRB(ouimoonEdge, 16, ouimoonEdge, 12), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      ..._head(view, title: _coming(view, road)),
      if (view.state == 'on_way' && car == null) Text(tr('Sa position s’affiche dès que son téléphone l’envoie.'), style: theme.textTheme.bodyLarge),
      if (view.state == 'arrived') Text(until == null || DateTime.now().isAfter(until) ? tr('Rejoins-le vite : il peut dire que tu es absent.')
          : tr('Il t’attend jusqu’à {time}.', {'time': clockTime(until.toLocal())}), style: theme.textTheme.bodyLarge),
      const SizedBox(height: 12),
      ..._code(theme, view),
      ..._notices(),
      Center(child: TextButton(onPressed: _busy ? null : () => _problem(view), child: Text(tr('Un problème')))),
    ]));
    return Scaffold(
      appBar: AppBar(title: Text(tr('Retour d’un objet'))),
      body: lying ? Row(children: [Expanded(child: map), SizedBox(width: size.width * 0.48, child: SafeArea(left: false, top: false, child: words))])
          : Column(children: [Expanded(child: map), ConstrainedBox(constraints: BoxConstraints(maxHeight: size.height * 0.5),
              child: SafeArea(top: false, child: Align(alignment: Alignment.topCenter, heightFactor: 1,
                  child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: words))))]),
    );
  }
}

/// What the client is promised before he pays: only what the server really does.
class ReturnGuarantee extends StatelessWidget {
  const ReturnGuarantee({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.lock_outline, size: 22, color: scheme.onSurface),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
          Text(tr('Ton argent est gardé par Ouimoon'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          Text(tr('Ton chauffeur est payé seulement quand tu as récupéré ton objet.'), style: theme.textTheme.bodyMedium),
          Text(tr('S’il renonce avant de partir, tout t’est rendu.'), style: theme.textTheme.bodyMedium),
          Text(tr('Il t’attend 10 minutes. Si tu n’es pas là, l’assistance décide.'), style: theme.textTheme.bodyMedium),
        ])),
      ]),
    );
  }
}

/// How it goes, for somebody who never did it.
class ReturnStory extends StatelessWidget {
  const ReturnStory({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Semantics(header: true, child: Text(tr('Comment ça se passe'), style: theme.textTheme.titleMedium)),
      for (final (icon, text) in [
        (Icons.search, tr('Ton chauffeur regarde dans sa voiture.')),
        (Icons.place_outlined, tr('Il a ton objet ? Tu choisis où le retrouver, et tu vois le prix de son trajet.')),
        (Icons.lock_outline, tr('Tu paies. Ton argent est gardé par Ouimoon.')),
        (Icons.directions_car_outlined, tr('Il part, et tu le suis sur la carte.')),
        (Icons.pin_outlined, tr('Tu as ton objet en main : tu donnes ton code, et il est payé.')),
      ]) Padding(padding: const EdgeInsets.only(top: 12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 22, color: theme.colorScheme.onSurfaceVariant), const SizedBox(width: 12), Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
      ])),
    ]);
  }
}

/// Where it stands among the four moments of a return.
class ReturnSteps extends StatelessWidget {
  const ReturnSteps({super.key, required this.view});
  final ReturnView view;

  /// How many of the four are behind; the next one is under way. Null once it stopped before the end, or was settled without the code.
  static int? done(ReturnView view) => switch (view.state) {
    'asked' || 'not_found' => 0,
    'found' || 'priced' => 1,
    'paid' => 2,
    'on_way' || 'arrived' || 'disputed' => 3,
    'delivered' when handedOver(view) => 4,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final behind = done(view);
    if (behind == null) return const SizedBox.shrink();
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final names = [tr('Recherche'), tr('Paiement'), tr('En route'), tr('Remis')];
    // Paid, he has still to leave: « En route » is the next one. On his way, it is the one under way.
    final now = view.state == 'on_way' || view.state == 'arrived' || view.state == 'disputed' ? 2 : behind;
    final past = now == 2 ? 2 : behind;
    return Semantics(label: tr('Étape {n} sur 4 : {name}', {'n': (now + 1).clamp(1, 4), 'name': names[now.clamp(0, 3)]}), excludeSemantics: true,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < 4; i++) Expanded(child: Column(children: [
          Row(children: [
            Expanded(child: Container(height: 3, color: i == 0 ? Colors.transparent : i <= now ? scheme.primary : scheme.outlineVariant)),
            Container(width: 26, height: 26, alignment: Alignment.center, decoration: BoxDecoration(shape: BoxShape.circle,
                color: i < past ? scheme.primary : scheme.surface, border: Border.all(width: 2, color: i <= now ? scheme.primary : scheme.outlineVariant)),
                child: i < past ? Icon(Icons.check, size: 16, color: scheme.onPrimary)
                    : i == now ? Container(width: 10, height: 10, decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.primary)) : null),
            Expanded(child: Container(height: 3, color: i == 3 ? Colors.transparent : i < now ? scheme.primary : scheme.outlineVariant)),
          ]),
          const SizedBox(height: 6),
          FittedBox(fit: BoxFit.scaleDown, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: Text(names[i], maxLines: 1,
              style: theme.textTheme.bodySmall?.copyWith(fontSize: 13, fontWeight: i == now ? FontWeight.w700 : null,
                  color: i <= now ? scheme.onSurface : scheme.onSurfaceVariant)))),
        ])),
      ]));
  }
}

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/controls_forms.dart' show PriceTable;
import 'package:waka_admin/src/controls_models.dart';
import 'package:waka_admin/src/controls_page.dart';
import 'package:waka_admin/src/controls_words.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/provider_rates.dart';
import 'package:waka_admin/src/shell.dart' show sectionsFor;
import 'package:waka_admin/src/tasks.dart';

import 'governance_test.dart' as g;
import 'settings_test.dart' show settle;
import 'staff_notices_test.dart' show realTypeface;

const _path = '/api/v1/admin/controls';
final _today = DateTime.utc(2026, 12, 21, 12);
const _messageId = '3f0e8a52-6c1d-4b7e-9a35-1d2c4e6f8a90';

Map<String, Object?> _subscription({bool active = false, int price = 3000, int trial = 7, String? starts, String? until, int drivers = 12,
        int paid = 0}) =>
    {'active': active, 'priceXaf': price, 'trialDays': trial, 'startsAt': starts, 'trialUntil': until,
      'changedAt': active ? '2026-12-21T09:00:00Z' : null, 'privateDrivers': drivers, 'paidPeriods': paid};

Map<String, Object?> _message({String state = 'shown', bool shown = true, String push = 'done', String fr = 'Ouimoon roule aussi demain.'}) =>
    {'id': _messageId, 'fr': fr, 'en': fr, 'audience': 'everyone', 'tone': 'info', 'state': state, 'shown': shown, 'push': push,
      'pushPeople': 40, 'pushSent': 38, 'createdAt': '2026-12-21T09:00:00Z', 'endsAt': '2026-12-24T09:00:00Z'};

/// The server's view, as the contract of 21 December 2026 writes it.
Map<String, Object?> _controls({Set<String> paused = const {}, Map<String, Object?>? subscription, List<Object?> messages = const [],
        List<Object?> changes = const [], int pushes = 3, bool configured = true, int minimum = 0, int latest = 0}) =>
    {
      'services': [for (final s in controlServices) {'service': s, 'paused': paused.contains(s),
        'changedAt': paused.contains(s) ? '2026-12-21T10:00:00Z' : null}],
      'subscription': subscription ?? _subscription(),
      'android': [{'app': 'client', 'minimum': minimum, 'latest': latest, 'changedAt': null},
        {'app': 'driver', 'minimum': 0, 'latest': 0, 'changedAt': null}],
      'messages': messages, 'changes': changes, 'changesLeftToday': 40, 'pushesLeftToday': pushes, 'pushConfigured': configured,
    };

Map<String, Object?> _trip(String km, int seat, int vip, {int left = 20}) => {'kilometres': km, 'seatXaf': seat, 'seatDriverXaf': seat - 60,
  'seatOuimoonXaf': 60, 'seatLeftXaf': left, 'vipXaf': vip, 'vipDriverXaf': vip - 150, 'vipOuimoonXaf': 150, 'vipLeftXaf': 90, 'vipInSeats': 2.7};

Map<String, Object?> _prices({String version = 'launch-v11', String? previous, String? at, int seat = 580, int vip = 900}) =>
    {'version': version, 'previousVersion': previous, 'changedAt': at, 'trips': [_trip('1.5', 250, 700), _trip('4.5', seat, vip)],
      'minPercent': -30, 'maxPercent': 50, 'changesLeftToday': 40};

Map<String, Object?> _in(int rate, int fixed, int above) => {'rate': rate, 'fixedXaf': fixed, 'aboveXaf': above};
Map<String, Object?> _out(int rate, int fixed) => {'rate': rate, 'fixedXaf': fixed};
Map<String, Object?> _price(int perMille, int fixed) => {'perMille': perMille, 'fixedXaf': fixed};
/// The rates of 30 December 2026, then dearer ones on every payment and on Orange's withdrawals.
final _today3012 = {'code': '3000+100>2000 3000+100>2000 2700+100 2700+100', 'mtnIn': _in(3000, 100, 2000), 'orangeIn': _in(3000, 100, 2000),
  'mtnOut': _out(2700, 100), 'orangeOut': _out(2700, 100), 'usable': true, 'leastXaf': 500, 'earningsMtn': _price(37, 100), 'earningsOrange': _price(37, 100),
  'creditMtn': _price(70, 210), 'creditOrange': _price(70, 210)};
final _dearer = {'code': '3500+100>2000 3500+100>2000 2700+100 3200+150', 'mtnIn': _in(3500, 100, 2000), 'orangeIn': _in(3500, 100, 2000),
  'mtnOut': _out(2700, 100), 'orangeOut': _out(3200, 150), 'usable': true, 'leastXaf': 500, 'earningsMtn': _price(37, 100), 'earningsOrange': _price(42, 150),
  'creditMtn': _price(75, 220), 'creditOrange': _price(80, 270)};
final _tooHigh = {..._dearer, 'code': '3500+100>2000 3500+100>2000 2700+100 40000+900', 'orangeOut': _out(40000, 900), 'usable': false, 'leastXaf': null,
  'earningsMtn': null, 'earningsOrange': null, 'creditMtn': null, 'creditOrange': null};
/// A fixed part of 500 F: applicable once the smallest withdrawal is 800 F.
final _raised = {..._tooHigh, 'code': '3500+100>2000 3500+100>2000 2700+100 3200+500', 'orangeOut': _out(3200, 500), 'leastXaf': 800};
const _noticeId = '6b1f7c1e-2d3a-4f5b-8c9d-0e1f2a3b4c5d', _applied = '0f1e2d3c-4b5a-4968-8776-655443322110';

Map<String, Object?> _notice({Object? rates, bool payment = false}) => {'id': _noticeId, 'source': payment ? 'payment' : 'list',
  'rates': payment ? null : rates ?? _dearer, 'incoming': payment ? false : null, 'method': payment ? 'cm.orange' : null,
  'amountXaf': payment ? 10000 : null, 'expectedXaf': payment ? 370 : null, 'takenXaf': payment ? 470 : null, 'foundAt': '2026-12-21T11:00:00Z'};
Map<String, Object?> _ride(String km, int seat, int vip, {int? seatNext, int? vipNext}) => {'km': km, 'seatPriceXaf': 400, 'seatLeftXaf': seat,
  'seatNextXaf': seatNext, 'vipPriceXaf': 900, 'vipLeftXaf': vip, 'vipNextXaf': vipNext};
Map<String, Object?> _rates({Map<String, Object?>? notice, Map<String, Object?>? inForce, String version = 'first', bool listed = true, bool compared = true,
        String? readAt = '2026-12-21T11:30:00Z', String? mute, String? unsaid, List<Object?>? rides}) =>
    {'providerName': 'SasPay', 'listed': listed, 'compared': compared, 'readAt': readAt, 'listSilentSince': mute, 'feesSilentSince': unsaid, 'version': version, 'appliedAt': null, 'inForce': inForce ?? _today3012,
      'notice': notice, 'rides': rides ?? [_ride('3', 12, 78), _ride('4.5', 30, 90)], 'changesLeft': 40};

Iterable<http.Request> _sent(g.Server server) =>
    server.requests.where((r) => r.url.path.startsWith(_path) && r.method != 'GET');

Future<(g.Server, AgentSession)> _ready(WidgetTester tester, {Map<String, Object?>? controls, Map<String, Object?>? prices,
    Map<String, Object?>? rates}) async {
  final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
  server.on('GET $_path', (_) => g.json(200, controls ?? _controls()));
  server.on('GET $_path/prices', (_) => g.json(200, prices ?? _prices()));
  server.on('GET $_path/provider-rates', (_) => g.json(200, rates ?? _rates()));
  return (server, s);
}

/// A small phone, high enough to hold the whole page: nothing may stick out of its width.
Future<void> _open(WidgetTester tester, AgentSession s, {double width = 360}) async {
  tester.view.physicalSize = Size(width, 4200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: ControlsPage(session: s, now: () => _today))));
  await settle(tester);
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.tap(what);
  await tester.pumpAndSettle();
}

Finder _button(String label) => find.widgetWithText(FilledButton, label);
Finder _switch(String key) => find.byKey(ValueKey(key));

void main() {
  test('réservé au super administrateur', () async {
    for (final (functions, seen) in [(['HABILITATIONS'], true), (['ADMISSION', 'AUDIT', 'FINANCE', 'ASSISTANCE'], false)]) {
      final (_, s, _) = await g.ready(functions);
      expect(sectionsFor(s).contains(AdminSection.controls), seen, reason: '$functions');
    }
  });

  test('lecture stricte : rien d’inconnu, rien hors des limites, les parts font le prix', () {
    expect(ControlsView.parse(_controls()).services, hasLength(6));
    final on = SubscriptionControl.parse(_subscription(active: true, starts: '2026-12-21T09:00:00Z', until: '2026-12-28T09:00:00Z'));
    expect((on.started(_today), on.started(DateTime.utc(2026, 12, 21, 8))), (true, true), reason: 'allumé tout de suite, téléphone en retard');
    final planned = SubscriptionControl.parse(_subscription(active: true, starts: '2026-12-22T23:00:00Z', until: '2026-12-29T23:00:00Z'));
    expect((planned.started(_today), planned.started(DateTime.utc(2026, 12, 23))), (false, true));
    final view = _controls();
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('un champ inconnu', {...view, 'token': 'x'}),
      ('un service en moins', {...view, 'services': (view['services']! as List).sublist(1)}),
      ('un service deux fois', {...view, 'services': [(view['services']! as List).first, ...(view['services']! as List).sublist(1, 5),
        (view['services']! as List).first]}),
      ('un service en pause sans date', {...view, 'services': [{'service': 'rides', 'paused': true, 'changedAt': null},
        ...(view['services']! as List).sublist(1)]}),
      ('un abonnement allumé sans premier jour', {...view, 'subscription': _subscription(active: true)}),
      ('un abonnement éteint avec un premier jour', {...view, 'subscription': _subscription(starts: '2026-12-21T09:00:00Z',
        until: '2026-12-28T09:00:00Z')}),
      ('un prix sous 500\u00a0F', {...view, 'subscription': _subscription(price: 499)}),
      ('une version obligatoire jamais publiée', _controls(minimum: 4, latest: 3)),
      ('quatre notifications restantes', _controls(pushes: 4)),
      ('un message sans texte', _controls(messages: [_message(fr: '  ')])),
    ]) {
      expect(() => ControlsView.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
    expect(PricesView.parse(_prices()).trips.last.label, '4,5 km');
    expect(() => PricesView.parse({..._prices(), 'trips': [{..._trip('4.5', 380, 1050), 'seatDriverXaf': 100}]}),
        throwsA(isA<ResponseShapeError>()));
    expect(() => PricesView.parse({..._prices(), 'maxPercent': 100}), throwsA(isA<ResponseShapeError>()));
  });

  test('le journal se lit en français, dates de Douala', () {
    String words(String control, String detail) => changeWords(ControlLine(control, detail, _today));
    expect(words('service', 'withdrawals:paused'), 'Retraits : en pause');
    expect(words('service', 'rides:open'), 'Courses en ville : ouvert à nouveau');
    expect(words('subscription', 'on:4000F:10d:2026-12-31T23:00:00Z'), contains('10 jours d’essai'));
    expect(words('subscription', 'off:3000F:7d'), startsWith('Abonnement éteint'));
    expect(words('android', 'driver:1:3'), 'Ouimoon Chauffeur sur Android : version 3 publiée, version 1 au minimum');
    expect(words('android', 'client:0:0'), endsWith('sur Android : réglage effacé'));
    expect(words('announcement', 'drivers:info:shown:push:2d'), 'Message envoyé : chauffeurs');
    expect(words('announcement', 'withdrawn:$_messageId'), 'Message retiré');
    expect(words('prices', 'seats:10:vip:-5:prix-1'), 'Prix : places +10 %, VIP -5 %');
    expect(words('prices', 'restored:launch-v11'), 'Retour aux prix du 30 décembre');
    expect(words('prices', 'restored:launch-v10'), 'Retour aux prix du 26 décembre', reason: 'before the VIP near Yango');
    expect(words('prices', 'restored:launch-v9'), 'Retour aux prix du 26 décembre', reason: 'the same day, before the table of the seats');
    expect(words('prices', 'restored:launch-v8'), 'Retour aux prix du 25 décembre', reason: 'the day before, 480\u00a0F for 4.5 km');
    expect(words('prices', 'restored:launch-v7'), 'Retour aux prix du 21 décembre', reason: 'an older line keeps its date');
    expect(words('prices', 'restored:prix-1'), 'Retour aux prix d’avant');
    expect(doualaMidnight(DateTime(2027, 1, 1)), DateTime.utc(2026, 12, 31, 23));
  });

  testWidgets('un service se met en pause après confirmation, puis se rouvre ; « Retour » n’envoie rien', (tester) async {
    final (server, s) = await _ready(tester);
    server.on('PUT $_path/services/withdrawals', (_) => g.json(200, _controls(paused: {'withdrawals'})));
    server.on('PUT $_path/services/withdrawals', (_) => g.json(200, _controls()));
    await _open(tester, s);
    expect(find.textContaining('En pause'), findsNothing);
    await _tap(tester, _switch('service-withdrawals'));
    expect(find.text('Mettre en pause : Retraits ?'), findsOneWidget);
    expect(find.textContaining('l’argent reste sur les comptes'), findsOneWidget);
    await _tap(tester, find.text('Retour'));
    expect(_sent(server), isEmpty);
    await _tap(tester, _switch('service-withdrawals'));
    await _tap(tester, _button('Mettre en pause'));
    await settle(tester);
    expect(jsonDecode(_sent(server).single.body), {'paused': true});
    expect(find.text('Retraits : en pause.'), findsOneWidget);
    expect(find.text('En pause : Retraits'), findsOneWidget, reason: 'en haut de la page');
    expect(tester.widget<SwitchListTile>(_switch('service-withdrawals')).value, isFalse);
    await _tap(tester, _switch('service-withdrawals'));
    await _tap(tester, _button('Rouvrir'));
    await settle(tester);
    expect(_sent(server).map((r) => jsonDecode(r.body)['paused']), [true, false]);
    expect(_sent(server).map((r) => r.headers['Idempotency-Key']).toSet(), hasLength(2));
    expect(find.text('En pause : Retraits'), findsNothing);
  });

  testWidgets('réponse perdue : « Réessayer » renvoie la même demande avec la même clé', (tester) async {
    final (server, s) = await _ready(tester);
    server.on('PUT $_path/services/rides', (_) => throw http.ClientException('connexion coupée'));
    server.on('PUT $_path/services/rides', (_) => g.json(200, _controls(paused: {'rides'})));
    await _open(tester, s);
    await _tap(tester, _switch('service-rides'));
    await _tap(tester, _button('Mettre en pause'));
    await settle(tester);
    expect(find.textContaining('Pas de réponse fiable du serveur'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(_switch('service-rides')).value, isTrue, reason: 'rien n’est dit fait');
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Réessayer : Courses en ville, mettre en pause'));
    await settle(tester);
    expect(_sent(server).map((r) => r.headers['Idempotency-Key']).toSet(), hasLength(1));
    expect(_sent(server), hasLength(2));
    expect(find.text('Courses en ville : en pause.'), findsOneWidget);
    expect(find.textContaining('Réessayer'), findsNothing);
  });

  testWidgets('l’abonnement s’allume avec le prix, l’essai et le jour choisis', (tester) async {
    final (server, s) = await _ready(tester);
    server.on('PUT $_path/subscription', (_) => g.json(200, _controls(subscription: _subscription(active: true, price: 2000, trial: 14,
        starts: '2026-12-21T12:00:00Z', until: '2027-01-04T12:00:00Z'))));
    await _open(tester, s);
    expect(find.text('Éteint'), findsOneWidget);
    expect(find.textContaining('12 chauffeurs particuliers validés. Les taxis ne paient jamais.'), findsOneWidget);
    await _tap(tester, _button('Allumer l’abonnement'));
    await _tap(tester, find.widgetWithText(ChoiceChip, francs(2000)));
    await _tap(tester, find.widgetWithText(ChoiceChip, '14 jours'));
    expect(find.textContaining('${francs(24000)} tous les 30 jours'), findsOneWidget, reason: '12 chauffeurs à 2 000\u00a0F');
    await _tap(tester, _button('Continuer'));
    expect(find.text('Allumer l’abonnement ?'), findsOneWidget);
    expect(find.textContaining('commence tout de suite'), findsOneWidget);
    expect(find.textContaining('14 jours d’essai gratuit'), findsOneWidget);
    expect(find.textContaining('Une course en cours va jusqu’à sa fin'), findsOneWidget);
    await _tap(tester, _button('Allumer'));
    await settle(tester);
    expect(jsonDecode(_sent(server).single.body), {'active': true, 'priceXaf': 2000, 'trialDays': 14, 'startsAt': null});
    expect(find.text('Allumé : ${francs(2000)} pour 30 jours'), findsOneWidget);
    expect(find.textContaining('Essai gratuit pour tous jusqu’au'), findsOneWidget);
  });

  testWidgets('hors des limites, « Continuer » reste éteint et rien ne part', (tester) async {
    final (server, s) = await _ready(tester);
    await _open(tester, s);
    await _tap(tester, _button('Allumer l’abonnement'));
    for (final (key, bad, good) in [('subscription-price', '400', '4500'), ('subscription-price', '25000', '4500'),
        ('subscription-trial', '0', '10'), ('subscription-trial', '91', '10'), ('subscription-trial', '', '10')]) {
      await tester.enterText(find.byKey(ValueKey(key)), bad);
      await tester.pump();
      expect(tester.widget<FilledButton>(_button('Continuer')).onPressed, isNull, reason: '$key $bad');
      await tester.enterText(find.byKey(ValueKey(key)), good);
      await tester.pump();
      expect(tester.widget<FilledButton>(_button('Continuer')).onPressed, isNotNull, reason: '$key $good');
    }
    expect(_sent(server), isEmpty);
  });

  testWidgets('un jour choisi part à minuit, heure de Douala', (tester) async {
    final (server, s) = await _ready(tester);
    server.on('PUT $_path/subscription', (_) => g.json(200, _controls(subscription: _subscription(active: true,
        starts: '2026-12-21T23:00:00Z', until: '2026-12-28T23:00:00Z'))));
    await _open(tester, s);
    await _tap(tester, _button('Allumer l’abonnement'));
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Un autre jour'));
    await _tap(tester, find.text('OK'));
    await _tap(tester, _button('Continuer'));
    await _tap(tester, _button('Allumer'));
    await settle(tester);
    expect(jsonDecode(_sent(server).single.body)['startsAt'], '2026-12-21T23:00:00.000Z', reason: 'le 22 décembre à 0 h à Douala');
    expect(find.textContaining('Commence le'), findsOneWidget);
    expect(_button('Changer'), findsOneWidget);
  });

  testWidgets('abonnement commencé : le jour ne se change plus, un nouveau prix ne touche pas une période payée, il s’éteint',
      (tester) async {
    final started = _subscription(active: true, starts: '2026-12-01T09:00:00Z', until: '2026-12-08T09:00:00Z', paid: 5);
    final (server, s) = await _ready(tester, controls: _controls(subscription: started));
    server.on('PUT $_path/subscription', (_) => g.json(200, _controls(subscription: {...started, 'priceXaf': 5000})));
    server.on('PUT $_path/subscription', (_) => g.json(200, _controls(subscription: _subscription(price: 5000))));
    await _open(tester, s);
    expect(find.textContaining('un particulier ne reçoit plus de course'), findsOneWidget);
    await _tap(tester, _button('Changer'));
    expect(find.text('Premier jour'), findsNothing);
    expect(tester.widget<FilledButton>(_button('Continuer')).onPressed, isNull, reason: 'rien n’a changé');
    await _tap(tester, find.widgetWithText(ChoiceChip, francs(5000)));
    await _tap(tester, _button('Continuer'));
    expect(find.textContaining('Une période déjà payée ne change pas'), findsOneWidget);
    await _tap(tester, find.descendant(of: find.byType(AlertDialog), matching: _button('Changer')));
    await settle(tester);
    expect(jsonDecode(_sent(server).last.body), {'active': true, 'priceXaf': 5000, 'trialDays': 7, 'startsAt': null});
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Éteindre'));
    expect(find.textContaining('Les jours déjà payés sont gardés (5 chauffeurs)'), findsOneWidget);
    await _tap(tester, _button('Éteindre'));
    await settle(tester);
    expect(jsonDecode(_sent(server).last.body), {'active': false, 'priceXaf': 5000, 'trialDays': 7, 'startsAt': null});
    expect(find.text('Abonnement éteint : personne ne paie.'), findsOneWidget);
  });

  testWidgets('les prix se voient avant d’être vendus, une perte est dite, et l’on revient aux prix d’avant', (tester) async {
    final (server, s) = await _ready(tester);
    final before = _prices()['trips'], after = [_trip('1.5', 300, 1000, left: -4), _trip('4.5', 520, 900)];
    server.on('POST $_path/prices/preview', (r) => g.json(200, {...jsonDecode(r.body) as Map<String, Object?>, 'before': before, 'after': after}));
    server.on('PUT $_path/prices', (_) => g.json(200, _prices(version: 'prix-20261221-1', previous: 'launch-v11', at: '2026-12-21T12:00:00Z',
        seat: 520)));
    server.on('PUT $_path/prices/previous', (_) => g.json(200, _prices()));
    await _open(tester, s);
    await _tap(tester, _button('Changer les prix'));
    expect(tester.widget<FilledButton>(_button('Voir les nouveaux prix')).onPressed, isNull, reason: 'aucun pourcentage choisi');
    expect(find.textContaining('jamais sous 300\u00a0F, ni le VIP sous 700\u00a0F'), findsOneWidget,
        reason: 'the least of 30 December 2026');
    expect(find.textContaining('Le chauffeur reçoit toujours au moins 85 % du prix, au franc près'), findsOneWidget,
        reason: '« 85 % partout », whatever the percentage');
    for (var i = 0; i < 10; i++) {
      await tester.tap(find.byKey(const ValueKey('seats-less')));
      await tester.pump();
    }
    expect(find.text('-10 %'), findsOneWidget);
    await _tap(tester, _button('Voir les nouveaux prix'));
    await settle(tester);
    expect(find.text('avant ${francs(580)}'.replaceFirst(' F', '\u00a0F')), findsOneWidget);
    expect(find.textContaining('Ouimoon perd de l’argent sur 1,5 km'), findsOneWidget);
    // Another percentage makes the preview old: it goes.
    await _tap(tester, find.byKey(const ValueKey('vip-more')));
    expect(_button('Mettre ces prix en vente'), findsNothing);
    await _tap(tester, find.byKey(const ValueKey('vip-less')));
    await _tap(tester, _button('Voir les nouveaux prix'));
    await settle(tester);
    await _tap(tester, _button('Mettre ces prix en vente'));
    expect(find.textContaining('la place passe de ${francs(580)} à ${francs(520)}'), findsOneWidget);
    await _tap(tester, _button('Mettre en vente'));
    await settle(tester);
    final sold = _sent(server).last;
    expect((sold.method, sold.url.path), ('PUT', '$_path/prices'));
    expect(jsonDecode(sold.body), {'from': 'launch-v11', 'seatPercent': -10, 'vipPercent': 0});
    expect(find.text('Nouveaux prix en vente.'), findsOneWidget);
  });

  testWidgets('revenir aux prix d’avant ; des prix changés entre-temps se relisent', (tester) async {
    final (server, s) = await _ready(tester, prices: _prices(version: 'prix-1', previous: 'launch-v11', at: '2026-12-21T12:00:00Z'));
    server.on('PUT $_path/prices/previous', (_) => g.problem(409, 'PRICES_CHANGED'));
    await _open(tester, s);
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Revenir aux prix d’avant'));
    await _tap(tester, _button('Revenir'));
    await settle(tester);
    expect(jsonDecode(_sent(server).single.body), {'from': 'prix-1'});
    expect(find.textContaining('Les prix ont changé entre-temps'), findsOneWidget);
    expect(find.textContaining('Réessayer'), findsNothing, reason: 'un refus clair ne se renvoie pas');
    expect(server.requests.where((r) => r.method == 'GET' && r.url.path == '$_path/prices'), hasLength(2));
  });

  testWidgets('des prix d’avant pareils à ceux en vente ne se proposent pas', (tester) async {
    final (_, s) = await _ready(tester, prices: _prices(previous: 'launch-v11', at: '2026-12-26T02:00:00Z'));
    await _open(tester, s);
    expect(_button('Changer les prix'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Revenir aux prix d’avant'), findsNothing, reason: 'it would change nothing');
  });

  testWidgets('après plusieurs changements, les prix du 30 décembre reviennent d’un geste', (tester) async {
    final (server, s) = await _ready(tester, prices: _prices(version: 'prix-2', previous: 'prix-1', at: '2026-12-21T12:00:00Z'));
    for (final route in const ['PUT $_path/prices/first', 'GET $_path/prices']) {
      server.on(route, (_) => g.json(200, _prices(previous: 'prix-2', at: '2026-12-22T12:00:00Z')));
    }
    await _open(tester, s);
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Prix du 30 décembre'));
    expect(find.textContaining('580\u00a0F la place et 900\u00a0F le VIP'), findsOneWidget);
    await _tap(tester, _button('Revenir'));
    await settle(tester);
    expect(jsonDecode(_sent(server).single.body), {'from': 'prix-2'});
    expect(find.text('Les prix du 30 décembre sont de nouveau en vente.'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Prix du 30 décembre'), findsNothing);
  });

  testWidgets('une durée d’essai changée après coup dit seulement ce qui bouge', (tester) async {
    // Started two months ago, seven days: the trial of all is over.
    final (_, s) = await _ready(tester, controls: _controls(subscription: _subscription(active: true, starts: '2026-10-21T09:00:00Z',
        until: '2026-10-28T09:00:00Z')));
    await _open(tester, s);
    await _tap(tester, _button('Changer'));
    await _tap(tester, find.widgetWithText(ChoiceChip, '14 jours'));
    await _tap(tester, _button('Continuer'));
    expect(find.text('14 jours d’essai pour les prochains chauffeurs et ceux encore en essai.'), findsOneWidget);
    expect(find.textContaining('prévenus par notification'), findsNothing);
  });

  test('les frais du prestataire : lecture stricte, pourcentages et francs', () {
    final view = RatesView.parse(_rates(notice: _notice()));
    expect((view.inForce.mtnIn.words, view.inForce.orangeOut.words), ('3\u202f%, plus 100\u00a0F au-dessus de 2\u202f000\u00a0F', '2,7\u202f% + 100\u00a0F'));
    expect((rateWords(2705), rateWords(0), rateWords(15000), rateWords(1)), ('2,705\u202f%', '0\u202f%', '15\u202f%', '0,001\u202f%'));
    expect([for (final typed in ['2,7', '2.7', '3', ' 0,05 ', '2,7000', '-1', '', 'x', '2,']) rateFrom(typed)],
        [2700, 2700, 3000, 50, null, null, null, null, null]);
    expect(rateEffects('SasPay', view.inForce, view.notice!.rates!), [
      'Paiement de 3\u202f000\u00a0F : SasPay prend 205\u00a0F au lieu de 190\u00a0F, soit 15\u00a0F de plus.',
      'Retrait de 10\u202f000\u00a0F par Orange : SasPay prend 470\u00a0F au lieu de 370\u00a0F, soit 100\u00a0F de plus.']);
    expect(rateEffects('SasPay', view.notice!.rates!, view.inForce).last, endsWith('soit 100\u00a0F de moins.'));
    // The fixed part starts earlier: nothing moves on the usual sums, the first one where it costs is shown.
    final earlier = ProviderRates.parse({..._today3012, 'code': '3000+100>1000 3000+100>1000 2700+100 2700+100',
      'mtnIn': _in(3000, 100, 1000), 'orangeIn': _in(3000, 100, 1000)});
    expect(rateEffects('SasPay', view.inForce, earlier),
        ['Paiement de 1\u202f500\u00a0F : SasPay prend 145\u00a0F au lieu de 45\u00a0F, soit 100\u00a0F de plus.']);
    final later = ProviderRates.parse({..._today3012, 'code': '3000+100>2300 3000+100>2300 2700+100 2700+100',
      'mtnIn': _in(3000, 100, 2300), 'orangeIn': _in(3000, 100, 2300)});
    expect(rateEffects('SasPay', view.inForce, later).single, startsWith('Paiement de 2\u202f300\u00a0F : SasPay prend 69\u00a0F au lieu de 169\u00a0F'));
    // Small payments win, large ones lose: the two are said, the loss first.
    final mixed = ProviderRates.parse({..._today3012, 'code': '3500+50>2000 3500+50>2000 2700+100 2700+100',
      'mtnIn': _in(3500, 50, 2000), 'orangeIn': _in(3500, 50, 2000)});
    expect(rateEffects('SasPay', view.inForce, mixed), [
      'Paiement de 1\u202f000\u00a0F : SasPay prend 35\u00a0F au lieu de 30\u00a0F, soit 5\u00a0F de plus.',
      'Paiement de 3\u202f000\u00a0F : SasPay prend 155\u00a0F au lieu de 190\u00a0F, soit 35\u00a0F de moins.']);
    expect(RatesView.parse(_rates(version: 'first.$_noticeId')).version, 'first.$_noticeId');
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('un champ inconnu', {..._rates(), 'key': 'x'}),
      ('un code qui ne dit pas les mêmes frais', _rates(inForce: {..._today3012, 'code': _dearer['code']})),
      ('des frais comptés qui ne seraient pas applicables', _rates(inForce: _tooHigh)),
      ('applicables sans prix de retrait', _rates(notice: _notice(rates: {..._dearer, 'earningsMtn': null}))),
      ('applicables sans minimum de retrait', _rates(notice: _notice(rates: {..._dearer, 'leastXaf': null}))),
      ('un écart sans son opérateur', _rates(notice: {..._notice(payment: true), 'method': 'cm.camtel'})),
      ('une version inventée', _rates(version: 'autre')),
      ('une version à trois morceaux', _rates(version: 'first.$_noticeId.$_noticeId')),
      ('aucune course', _rates(rides: [])),
    ]) {
      expect(() => RatesView.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
    String words(String detail) => changeWords(ControlLine('provider_rates', detail, _today));
    expect(words('saspay:${_dearer['code']}'), 'Frais de SasPay : nouveaux frais appliqués');
    expect(words('saspay:kept'), 'Frais de SasPay : gardés comme avant');
  });

  testWidgets('rien n’a bougé : les frais, le dernier relevé et ce qui reste par course', (tester) async {
    final (server, s) = await _ready(tester, rates: _rates(rides: [_ride('3', -4, 78), _ride('4.5', 30, 90)]));
    await _open(tester, s);
    expect(find.text('Frais de SasPay'), findsOneWidget);
    expect(find.text('Relevés chez SasPay le lundi 21 décembre à 12:30, heure de Douala.'), findsOneWidget);
    expect(find.text('3,7\u202f% + 100\u00a0F'), findsOneWidget, reason: 'une seule ligne pour MTN et Orange');
    expect(find.text('7\u202f% + 210\u00a0F'), findsOneWidget);
    expect(find.text('perte 4\u00a0F'), findsOneWidget);
    expect(find.textContaining('Ouimoon perd de l’argent sur une place à 3\u202fkm.'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Garder les frais actuels'), findsNothing);
    expect(tester.getTopLeft(find.text('Frais de SasPay')).dy, greaterThan(tester.getTopLeft(find.text('Prix des courses en ville')).dy));
    expect(_sent(server), isEmpty);
  });

  testWidgets('SasPay change ses frais : ce que ça coûte d’abord, puis « Appliquer » après confirmation', (tester) async {
    final (server, s) = await _ready(tester, rates: _rates(notice: _notice(), rides: [_ride('3', 12, 78, seatNext: -3, vipNext: 70)]));
    server.on('PUT $_path/provider-rates', (_) => g.json(200, _rates(inForce: _dearer, version: _applied)));
    server.on('GET $_path/provider-rates', (_) => g.json(200, _rates(inForce: _dearer, version: _applied)));
    await _open(tester, s);
    expect(find.text('SasPay a changé ses frais'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Frais de SasPay')).dy, lessThan(tester.getTopLeft(find.text('Services')).dy), reason: 'avant tout le reste');
    expect(find.textContaining('soit 100\u00a0F de plus'), findsOneWidget);
    expect(find.text('avant 2,7\u202f% + 100\u00a0F'), findsOneWidget);
    expect(find.text('4,2\u202f% + 150\u00a0F'), findsOneWidget, reason: 'déjà calculé');
    expect(find.textContaining('Ouimoon perdrait de l’argent sur une place à 3\u202fkm.'), findsOneWidget);
    await _tap(tester, _button('Appliquer ces frais'));
    expect(find.textContaining('3,7\u202f% + 100\u00a0F par MTN et 4,2\u202f% + 150\u00a0F par Orange'), findsOneWidget);
    expect(find.textContaining('les prix des courses ne changent pas'), findsOneWidget);
    await _tap(tester, find.text('Retour'));
    expect(_sent(server), isEmpty);
    await _tap(tester, _button('Appliquer ces frais'));
    await _tap(tester, _button('Appliquer'));
    await settle(tester);
    expect(jsonDecode(_sent(server).single.body), {'from': 'first', 'rates': _dearer['code']});
    expect(find.text('Nouveaux frais appliqués, dès le prochain retrait.'), findsOneWidget);
    expect(find.text('SasPay a changé ses frais'), findsNothing);
  });

  testWidgets('garder les frais dit ce que ça coûte ; répondu ailleurs entre-temps, la page se relit', (tester) async {
    final (server, s) = await _ready(tester, rates: _rates(notice: _notice()));
    server.on('PUT $_path/provider-rates/kept', (_) => g.problem(409, 'PRICES_CHANGED'));
    server.on('PUT $_path/provider-rates/kept', (_) => g.json(200, _rates()));
    await _open(tester, s);
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Garder les frais actuels'));
    expect(find.textContaining('c’est Ouimoon qui paie la différence'), findsOneWidget);
    await _tap(tester, _button('Garder'));
    await settle(tester);
    expect(find.text('Ces frais ont changé entre-temps. Regarde ceux affichés avant de recommencer.'), findsOneWidget);
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Garder les frais actuels'));
    await _tap(tester, _button('Garder'));
    await settle(tester);
    expect(_sent(server).map((r) => jsonDecode(r.body)), everyElement({'notice': _noticeId}));
    expect(_sent(server).map((r) => r.headers['Idempotency-Key']).toSet(), hasLength(2), reason: 'un refus clair termine la tentative');
    expect(find.text('Frais gardés comme avant.'), findsOneWidget);
  });

  testWidgets('un montant inattendu : les chiffres, et les frais s’écrivent à la main, vus avant d’être appliqués', (tester) async {
    final (server, s) = await _ready(tester, rates: _rates(notice: _notice(payment: true)));
    const asked = '3000+100>2000 3000+100>2000 2700+100 3700+100';
    server.on('POST $_path/provider-rates/preview', (_) => g.json(200, {'rates': {..._today3012, 'code': asked, 'orangeOut': _out(3700, 100),
      'earningsOrange': _price(47, 100), 'creditOrange': _price(80, 220)}, 'rides': [_ride('3', 12, 78, seatNext: 12, vipNext: 78)]}));
    server.on('PUT $_path/provider-rates', (_) => g.json(200, _rates(version: _applied)));
    await _open(tester, s);
    expect(find.text('SasPay a pris un montant inattendu'), findsOneWidget);
    expect(find.text('470\u00a0F pris sur un retrait de 10\u202f000\u00a0F par Orange, au lieu de 370\u00a0F.'), findsOneWidget);
    expect(_button('Appliquer ces frais'), findsNothing, reason: 'rien à appliquer sans les nouveaux frais');
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Écrire d’autres frais'));
    expect(find.byKey(const ValueKey('rates-orange-out-rate')), findsNothing);
    await _tap(tester, _switch('rates-same'));
    Finder field(String key) => find.byKey(ValueKey('rates-$key'));
    await tester.enterText(field('orange-out-rate'), '16');
    await tester.pump();
    expect(find.text('De 0 à 15\u202f%'), findsOneWidget);
    expect(tester.widget<FilledButton>(_button('Voir ce que ça donne')).onPressed, isNull);
    await tester.enterText(field('orange-out-rate'), '3,7');
    await tester.pump();
    await _tap(tester, _button('Voir ce que ça donne'));
    await settle(tester);
    expect(find.text('4,7\u202f% + 100\u00a0F'), findsOneWidget);
    expect(_sent(server).single.method, 'POST');
    await _tap(tester, _button('Appliquer ces frais'));
    await _tap(tester, _button('Appliquer'));
    await settle(tester);
    expect([for (final r in _sent(server)) jsonDecode(r.body)], [{'rates': asked}, {'from': 'first', 'rates': asked}]);
    expect(find.byType(RatesForm), findsNothing);
  });

  testWidgets('une alerte ouverte ne cache pas que la liste ne se lit plus', (tester) async {
    final (_, s) = await _ready(tester, rates: _rates(notice: _notice(payment: true), readAt: '2026-12-19T11:30:00Z', mute: '2026-12-19T12:30:00Z'));
    await _open(tester, s);
    expect(find.textContaining('SasPay ne donne plus ses frais depuis le'), findsOneWidget);
    expect(find.text('SasPay a pris un montant inattendu'), findsOneWidget);
  });

  testWidgets('écrire les mêmes frais qu’aujourd’hui, c’est les garder, et la page le dit', (tester) async {
    final (server, s) = await _ready(tester, rates: _rates(notice: _notice(payment: true)));
    server.on('POST $_path/provider-rates/preview', (_) => g.json(200, {'rates': _today3012, 'rides': [_ride('3', 12, 78, seatNext: 12, vipNext: 78)]}));
    server.on('PUT $_path/provider-rates/kept', (_) => g.json(200, _rates()));
    await _open(tester, s);
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Écrire d’autres frais'));
    await _tap(tester, _button('Voir ce que ça donne'));
    await settle(tester);
    await _tap(tester, _button('Appliquer ces frais'));
    expect(find.text('Garder les frais actuels ?'), findsOneWidget);
    await _tap(tester, _button('Garder'));
    await settle(tester);
    expect(jsonDecode(_sent(server).last.body), {'notice': _noticeId});
    expect(find.text('Frais gardés comme avant.'), findsOneWidget);
  });

  test('l’accueil dit que les frais ont changé, à qui peut répondre seulement', () async {
    for (final (functions, notice, seen) in [(['HABILITATIONS'], _notice(), true), (['HABILITATIONS'], null, false), (['FINANCE'], _notice(), false)]) {
      final (server, s, _) = await g.ready(functions);
      server.on('GET $_path/provider-rates', (_) => g.json(200, _rates(notice: notice)));
      final board = TaskBoard(s, now: () => _today);
      await board.load();
      final found = board.tasks!.where((t) => t.key == 'provider-rates');
      expect(found, hasLength(seen ? 1 : 0), reason: '$functions');
      if (seen) expect((found.single.title, found.single.section, found.single.urgency), ('SasPay a changé ses frais', AdminSection.controls, Urgency.urgent));
      expect(server.requests.where((r) => r.url.path == '$_path/provider-rates'), hasLength(functions.contains('FINANCE') ? 0 : 1));
    }
  });

  testWidgets('des frais trop hauts se disent et ne s’appliquent pas ; un relevé en retard se voit', (tester) async {
    final (_, s) = await _ready(tester, rates: _rates(notice: _notice(rates: _tooHigh)));
    await _open(tester, s);
    expect(find.textContaining('dépassent ce que l’application peut appliquer'), findsOneWidget);
    expect(_button('Appliquer ces frais'), findsNothing);
    final (_, late) = await _ready(tester, rates: _rates(readAt: '2026-12-21T02:00:00Z'));
    await _open(tester, late);
    await tester.pumpWidget(const SizedBox());
    await _open(tester, late);
    expect(find.text('SasPay ne donne plus ses frais depuis le lundi 21 décembre à 03:00, heure de Douala.'), findsOneWidget);
  });

  testWidgets('une somme fixe plus haute : le minimum à relever d’abord, aussi quand les frais s’écrivent à la main', (tester) async {
    final (server, s) = await _ready(tester, rates: _rates(notice: _notice(rates: _raised)));
    server.on('POST $_path/provider-rates/preview', (_) => g.json(200, {'rates': _raised, 'rides': [_ride('3', 12, 78, seatNext: 12, vipNext: 78)]}));
    await _open(tester, s);
    final first = find.textContaining('Relève d’abord le minimum de retrait à 800\u00a0F dans « Réglages »');
    expect(first, findsOneWidget);
    expect(_button('Appliquer ces frais'), findsNothing);
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Écrire d’autres frais'));
    await _tap(tester, _button('Voir ce que ça donne'));
    await settle(tester);
    expect(first, findsNWidgets(2));
    expect(_button('Appliquer ces frais'), findsNothing, reason: 'le serveur refuserait');
  });

  testWidgets('rien de lu ne se dit jamais comme une bonne nouvelle', (tester) async {
    for (final (rates, text) in [
      (_rates(readAt: null, mute: '2026-12-21T01:00:00Z'), 'Ouimoon n’arrive pas à lire les frais de SasPay depuis le lundi 21 décembre à 02:00, '
          'heure de Douala. Regarde-les dans ton compte SasPay.'),
      (_rates(readAt: null, mute: '2026-12-21T11:00:00Z'), 'Premier relevé dans l’heure.'),
      (_rates(unsaid: '2026-12-21T01:00:00Z'), 'SasPay ne dit plus ce qu’il prend sur chaque opération, depuis le lundi 21 décembre à 02:00, heure de Douala.'),
      (_rates(listed: false, readAt: null), 'SasPay ne publie pas ses frais : ils sont comparés sur chaque paiement.'),
      (_rates(listed: false, compared: false, readAt: null), 'SasPay ne publie pas ses frais et ne dit pas ce qu’il prend : aucune alerte n’est possible. '
          'Regarde-les dans ton compte SasPay, et écris-les ici s’ils changent.'),
      (_rates(readAt: null, notice: _notice(payment: true)), 'Regarde ses frais dans ton compte SasPay : s’ils ont changé, écris-les ici.'),
    ]) {
      final (_, s) = await _ready(tester, rates: rates);
      await tester.pumpWidget(const SizedBox());
      await _open(tester, s);
      expect(find.textContaining(text), findsOneWidget, reason: text);
    }
  });

  testWidgets('les frais illisibles n’emportent ni les pauses ni les prix', (tester) async {
    final (server, s) = await _ready(tester, rates: {'providerName': 'SasPay'});
    await _open(tester, s);
    expect(find.text('Services'), findsOneWidget);
    expect(find.text('Prix des courses en ville'), findsOneWidget);
    expect(find.text('Frais de paiement'), findsOneWidget);
    expect(find.text('Les autres réglages de cette page fonctionnent.'), findsOneWidget);
    // The first answer is used up by this reading, the next one is right.
    server.on('GET $_path/provider-rates', (_) => g.json(200, _rates()));
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Relire les frais'));
    await settle(tester);
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Relire les frais'));
    await settle(tester);
    expect(find.text('Frais de SasPay'), findsOneWidget);
    expect(find.text('Frais de paiement'), findsNothing);
  });

  testWidgets('un message à tous : texte, public, affichage et notification, puis retiré', (tester) async {
    final (server, s) = await _ready(tester);
    server.on('POST $_path/messages', (_) => g.json(200, _controls(messages: [_message(push: 'waiting')], pushes: 2)));
    server.on('PUT $_path/messages/$_messageId', (_) => g.json(200, _controls(messages: [_message(state: 'withdrawn')])));
    await _open(tester, s);
    await _tap(tester, _button('Écrire un message'));
    expect(tester.widget<FilledButton>(_button('Continuer')).onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('message-fr')), 'Ouimoon roule\naussi demain.');
    await tester.pump();
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Chauffeurs'));
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Important'));
    await _tap(tester, find.byKey(const ValueKey('message-push')));
    expect(find.textContaining('même la nuit'), findsOneWidget);
    await _tap(tester, _button('Continuer'));
    expect(find.text('Pour : chauffeurs.'), findsOneWidget);
    await _tap(tester, _button('Envoyer'));
    await settle(tester);
    expect(jsonDecode(_sent(server).single.body), {'fr': 'Ouimoon roule aussi demain.', 'en': null, 'audience': 'drivers',
      'tone': 'important', 'shown': true, 'push': true, 'days': 3});
    expect(find.textContaining('notifications en cours'), findsOneWidget);
    await _tap(tester, find.widgetWithText(TextButton, 'Retirer'));
    await _tap(tester, _button('Retirer'));
    await settle(tester);
    expect(jsonDecode(_sent(server).last.body), {'withdrawn': true});
    expect(find.textContaining('retiré'), findsWidgets);
    expect(find.widgetWithText(TextButton, 'Retirer'), findsNothing);
  });

  testWidgets('trois notifications déjà parties : le message reste possible dans l’application seulement', (tester) async {
    final (server, s) = await _ready(tester, controls: _controls(pushes: 0));
    server.on('POST $_path/messages', (_) => g.json(200, _controls(pushes: 0)));
    await _open(tester, s);
    await _tap(tester, _button('Écrire un message'));
    expect(tester.widget<SwitchListTile>(find.byKey(const ValueKey('message-push'))).onChanged, isNull);
    await tester.enterText(find.byKey(const ValueKey('message-fr')), 'Bonne fête à tous.');
    await tester.pump();
    await _tap(tester, find.byKey(const ValueKey('message-shown')));
    expect(tester.widget<FilledButton>(_button('Continuer')).onPressed, isNull, reason: 'ni affiché ni envoyé');
    await _tap(tester, find.byKey(const ValueKey('message-shown')));
    await _tap(tester, _button('Continuer'));
    await _tap(tester, _button('Envoyer'));
    await settle(tester);
    expect(jsonDecode(_sent(server).single.body)['push'], isFalse);
  });

  testWidgets('les versions Android : jamais obligatoire au-dessus de la dernière publiée', (tester) async {
    final (server, s) = await _ready(tester, controls: _controls(minimum: 1, latest: 2));
    server.on('PUT $_path/android/client', (_) => g.json(200, _controls(minimum: 3, latest: 4)));
    await _open(tester, s);
    expect(find.text('Dernière version : 2. Obligatoire sous la 1.'), findsOneWidget);
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Régler').first);
    await tester.enterText(find.byKey(const ValueKey('version-minimum')), '3');
    await tester.pump();
    expect(tester.widget<FilledButton>(_button('Continuer')).onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('version-latest')), '4');
    await tester.pump();
    await _tap(tester, _button('Continuer'));
    expect(find.textContaining('Vérifie que la version 4 est bien publiée'), findsOneWidget);
    await _tap(tester, find.descendant(of: find.byType(AlertDialog), matching: _button('Changer')));
    await settle(tester);
    expect(jsonDecode(_sent(server).single.body), {'minimum': 3, 'latest': 4});
    expect(find.text('Dernière version : 4. Obligatoire sous la 3.'), findsOneWidget);
  });

  testWidgets('lecture impossible : la raison et « Réessayer », sans parler d’un changement', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => throw http.ClientException('coupé'));
    server.on('GET $_path', (_) => g.json(200, _controls()));
    server.on('GET $_path/prices', (_) => g.json(200, _prices()));
    await _open(tester, s);
    expect(find.text('Pas de réponse du serveur. Vérifie la connexion, puis réessaie.'), findsOneWidget);
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Réessayer'));
    await settle(tester);
    expect(find.text('Éteint'), findsOneWidget);
  });

  testWidgets('sur un petit téléphone, un montant n’est jamais séparé de son « F »', (tester) async {
    await realTypeface(tester);
    final (_, s) = await _ready(tester, prices: _prices(seat: 3400, vip: 9900));
    for (final width in const [320.0, 360.0]) {
      await _open(tester, s, width: width);
      final amounts = find.descendant(of: find.byType(PriceTable), matching: find.byType(RichText));
      var seen = 0;
      for (final e in amounts.evaluate()) {
        final shown = e.renderObject! as RenderParagraph, text = shown.text.toPlainText(), end = text.length;
        if (!text.endsWith('F') || end < 3) continue;
        double line(int at) => shown.getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: at + 1)).first.top;
        expect(line(end - 1), line(end - 3), reason: '$text à $width');
        seen++;
      }
      expect(seen, greaterThan(5));
      await tester.pumpWidget(const SizedBox());
    }
  });

  for (final width in const [320.0, 360.0, 880.0]) {
    testWidgets('chaque formulaire tient sur un écran de $width', (tester) async {
      final (_, s) = await _ready(tester, controls: _controls(paused: {...controlServices}, messages: [_message()]),
          prices: _prices(version: 'prix-1', previous: 'launch-v11', at: '2026-12-21T12:00:00Z', seat: 12340, vip: 45670));
      await _open(tester, s, width: width);
      for (final open in ['Allumer l’abonnement', 'Changer les prix', 'Écrire un message']) {
        await _tap(tester, _button(open));
        expect(tester.takeException(), isNull, reason: '$open à $width');
        await _tap(tester, find.text('Annuler'));
      }
      await _tap(tester, find.widgetWithText(OutlinedButton, 'Régler').last);
      expect(tester.takeException(), isNull);
    });
  }
}

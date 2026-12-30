import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'admin_theme.dart';
import 'agent_session.dart';
import 'controls_words.dart' show francs, readingMessage;
import 'models.dart';

/// Founder, 30 December 2026 (« une alerte sur les frais SasPay ou d'un autre agrégateur … et le mettre dans l'app pour
/// recalculer »): what the payment provider takes, and what a withdrawal costs from it. The contract is K108; read strictly.
/// The bounds are the server's: nothing outside them is sent.
const rateMost = 15000, rateMostFixed = 1000, rateMostAbove = 200000;
/// What a provider may announce, however wrong: read all the same, so that the page can say it.
const _announced = 999999;

int _whole(Object? value, int max) {
  if (value is! int || value < 0 || value > max) throw const ResponseShapeError();
  return value;
}

/// « 2,7 % » from thousandths of a percent.
String rateWords(int rate) {
  final decimals = (rate % 1000).toString().padLeft(3, '0').replaceFirst(RegExp(r'0+$'), '');
  return '${rate ~/ 1000}${decimals.isEmpty ? '' : ',$decimals'}\u202f%';
}

/// « 2,7 » or « 2.7 » in thousandths of a percent; null when it is not a percentage with three decimals at most.
int? rateFrom(String typed) {
  final m = RegExp(r'^([0-9]{1,2})(?:[.,]([0-9]{1,3}))?$').firstMatch(typed.trim());
  return m == null ? null : int.parse(m[1]!) * 1000 + int.parse((m[2] ?? '').padRight(3, '0'));
}

/// What is taken on a payment received: [fixed] only above [above].
class RateIn {
  const RateIn(this.rate, this.fixed, this.above);
  final int rate, fixed, above;
  factory RateIn.parse(Object? value) {
    final m = exact(value, {'rate', 'fixedXaf', 'aboveXaf'});
    return RateIn(_whole(m['rate'], _announced), _whole(m['fixedXaf'], _announced), _whole(m['aboveXaf'], _announced));
  }
  int cost(int xaf) => (xaf * rate + 99999) ~/ 100000 + (xaf > above ? fixed : 0);
  String get words => fixed == 0 ? rateWords(rate) : above == 0 ? '${rateWords(rate)} + ${francs(fixed)}'
      : '${rateWords(rate)}, plus ${francs(fixed)} au-dessus de ${francs(above)}';
  String get code => '$rate+$fixed>$above';
}

/// What is taken on a withdrawal sent.
class RateOut {
  const RateOut(this.rate, this.fixed);
  final int rate, fixed;
  factory RateOut.parse(Object? value) {
    final m = exact(value, {'rate', 'fixedXaf'});
    return RateOut(_whole(m['rate'], _announced), _whole(m['fixedXaf'], _announced));
  }
  int cost(int xaf) => (xaf * rate + 99999) ~/ 100000 + fixed;
  String get words => fixed == 0 ? rateWords(rate) : '${rateWords(rate)} + ${francs(fixed)}';
  String get code => '$rate+$fixed';
}

/// What somebody pays to withdraw, as the phones show it.
class WithdrawalPrice {
  const WithdrawalPrice(this.perMille, this.fixed);
  final int perMille, fixed;
  static WithdrawalPrice? parse(Object? value) {
    if (value == null) return null;
    final m = exact(value, {'perMille', 'fixedXaf'});
    return WithdrawalPrice(_whole(m['perMille'], 1000), _whole(m['fixedXaf'], 10000));
  }
  String get words => '${rateWords(perMille * 100)} + ${francs(fixed)}';
}

class ProviderRates {
  const ProviderRates(this.code, this.mtnIn, this.orangeIn, this.mtnOut, this.orangeOut, this.usable, this.least, this.earningsMtn,
      this.earningsOrange, this.creditMtn, this.creditOrange);
  final String code;
  final RateIn mtnIn, orangeIn;
  final RateOut mtnOut, orangeOut;
  /// False when they cannot be applied here: no withdrawal price follows.
  final bool usable;
  /// The smallest withdrawal that still brings something with them: the minimum has to be raised to it first. Null when they
  /// are out of every bound.
  final int? least;
  final WithdrawalPrice? earningsMtn, earningsOrange, creditMtn, creditOrange;

  static String codeOf(RateIn mtnIn, RateIn orangeIn, RateOut mtnOut, RateOut orangeOut) =>
      '${mtnIn.code} ${orangeIn.code} ${mtnOut.code} ${orangeOut.code}';

  factory ProviderRates.parse(Object? value) {
    final m = exact(value, {'code', 'mtnIn', 'orangeIn', 'mtnOut', 'orangeOut', 'usable', 'leastXaf', 'earningsMtn', 'earningsOrange',
      'creditMtn', 'creditOrange'});
    final usable = m['usable'], least = m['leastXaf'] == null ? null : _whole(m['leastXaf'], withdrawalMinimumHighest);
    final rates = [for (final key in const ['earningsMtn', 'earningsOrange', 'creditMtn', 'creditOrange']) WithdrawalPrice.parse(m[key])];
    final a = RateIn.parse(m['mtnIn']), b = RateIn.parse(m['orangeIn']), c = RateOut.parse(m['mtnOut']), d = RateOut.parse(m['orangeOut']);
    if (usable is! bool || usable && least == null || rates.any((price) => (price != null) != usable) || m['code'] != codeOf(a, b, c, d)) {
      throw const ResponseShapeError();
    }
    return ProviderRates(m['code'] as String, a, b, c, d, usable, least, rates[0], rates[1], rates[2], rates[3]);
  }
}

/// A difference that waits for an answer: the provider's own list changed ([rates]), or a fee was taken that nothing explains.
class RatesNotice {
  const RatesNotice(this.id, this.rates, this.incoming, this.method, this.amount, this.expected, this.taken, this.foundAt);
  final String id;
  final ProviderRates? rates;
  final bool incoming;
  final String? method;
  final int amount, expected, taken;
  final DateTime foundAt;

  static RatesNotice? parse(Object? value) {
    if (value == null) return null;
    final m = exact(value, {'id', 'source', 'rates', 'incoming', 'method', 'amountXaf', 'expectedXaf', 'takenXaf', 'foundAt'});
    final source = m['source'], at = instant(m['foundAt']), id = uuid(m['id']);
    if (source == 'list') return RatesNotice(id, ProviderRates.parse(m['rates']), false, null, 0, 0, 0, at);
    final incoming = m['incoming'], method = m['method'];
    if (source != 'payment' || m['rates'] != null || incoming is! bool || !_networks.containsKey(method)) throw const ResponseShapeError();
    return RatesNotice(id, null, incoming, method as String, _whole(m['amountXaf'], 100000000), _whole(m['expectedXaf'], 100000000),
        _whole(m['takenXaf'], 100000000), at);
  }
}

const _networks = {'cm.mtn': 'MTN', 'cm.orange': 'Orange'};

/// What is left to Ouimoon of a ride in town, the driver and the provider paid; the others with the other rates.
class RideLeft {
  const RideLeft(this.km, this.seat, this.seatNext, this.vip, this.vipNext);
  final String km;
  final int seat, vip;
  final int? seatNext, vipNext;
  String get label => '${km.replaceAll('.', ',')}\u202fkm';
  static RideLeft parse(Object? value) {
    final m = exact(value, {'km', 'seatPriceXaf', 'seatLeftXaf', 'seatNextXaf', 'vipPriceXaf', 'vipLeftXaf', 'vipNextXaf'});
    int left(Object? xaf) => xaf is int && xaf.abs() < 1000000 ? xaf : throw const ResponseShapeError();
    final km = m['km'], seatNext = m['seatNextXaf'], vipNext = m['vipNextXaf'];
    if (km is! String || !RegExp(r'^[0-9]{1,3}(\.[0-9])?$').hasMatch(km) || (seatNext == null) != (vipNext == null)) throw const ResponseShapeError();
    return RideLeft(km, left(m['seatLeftXaf']), seatNext == null ? null : left(seatNext), left(m['vipLeftXaf']), vipNext == null ? null : left(vipNext));
  }
}

List<RideLeft> _rides(Object? value) {
  if (value is! List || value.isEmpty || value.length > 12) throw const ResponseShapeError();
  return List.unmodifiable(value.map(RideLeft.parse));
}

class RatesView {
  const RatesView(this.provider, this.listed, this.compared, this.readAt, this.listSilentSince, this.feesSilentSince, this.version, this.appliedAt,
      this.inForce, this.notice, this.rides);
  final String provider, version;
  /// The provider gives its rates by itself; [readAt], the last time they were read. [compared]: it says what it took on each
  /// operation. [listSilentSince], [feesSilentSince]: since when it no longer does.
  final bool listed, compared;
  final DateTime? readAt, listSilentSince, feesSilentSince, appliedAt;
  final ProviderRates inForce;
  final RatesNotice? notice;
  final List<RideLeft> rides;

  factory RatesView.parse(Object? value) {
    final m = exact(value, {'providerName', 'listed', 'compared', 'readAt', 'listSilentSince', 'feesSilentSince', 'version', 'appliedAt', 'inForce',
      'notice', 'rides', 'changesLeft'});
    final name = m['providerName'], listed = m['listed'], compared = m['compared'], version = m['version'], inForce = ProviderRates.parse(m['inForce']);
    if (name is! String || name.isEmpty || name.length > 40 || listed is! bool || compared is! bool || version is! String ||
        !_version(version) || !inForce.usable) {
      throw const ResponseShapeError();
    }
    _whole(m['changesLeft'], 40);
    return RatesView(name, listed, compared, optionalInstant(m['readAt']), optionalInstant(m['listSilentSince']), optionalInstant(m['feesSilentSince']), version, optionalInstant(m['appliedAt']), inForce, RatesNotice.parse(m['notice']),
        _rides(m['rides']));
  }
}

class RatesPreview {
  const RatesPreview(this.rates, this.rides);
  final ProviderRates rates;
  final List<RideLeft> rides;
  factory RatesPreview.parse(Object? value) {
    final m = exact(value, {'rates', 'rides'});
    final rates = ProviderRates.parse(m['rates']);
    if (!rates.usable && rates.least == null) throw const ResponseShapeError();
    return RatesPreview(rates, _rides(m['rides']));
  }
}

/// What was on the screen: the rates that apply, and the difference that waits.
bool _version(String version) {
  final parts = version.split('.');
  return parts.length <= 2 && (parts.first == 'first' || uuidPattern.hasMatch(parts.first)) && (parts.length == 1 || uuidPattern.hasMatch(parts.last));
}

/// Rates that leave nothing of a small withdrawal, and what to do about it.
String tooHighWords(String provider, ProviderRates rates) => rates.least == null
    ? 'Ces frais dépassent ce que l’application peut appliquer. Vois avec $provider ; en attendant, tu peux mettre les retraits en pause.'
    : 'Avec ces frais, un petit retrait ne laisserait presque rien. Relève d’abord le minimum de retrait à ${francs(rates.least!)} dans '
        '« Réglages », puis reviens ici.';

/// What the change makes of one payment and of one withdrawal, on usual sums, or on the first one where something moves (a fixed
/// part that starts earlier): only what moves, with the franc lost or won.
List<String> rateEffects(String provider, ProviderRates now, ProviderRates next) {
  const payments = [3000, 1000, 1500, 2000, 500, 10000, 50000, 200000], withdrawals = [10000, 50000, 2000, 5000, 1000, 500, 200000];
  (String, bool)? effect(String what, int before, int after) => before == after ? null
      : ('$what : $provider prend ${francs(after)} au lieu de ${francs(before)}, soit ${francs((after - before).abs())} de '
        '${after > before ? 'plus' : 'moins'}.', after > before);
  List<(String, bool)?> both(String what, int xaf, int Function(String) before, int Function(String) after) {
    final same = before('cm.mtn') == before('cm.orange') && after('cm.mtn') == after('cm.orange');
    return same ? [effect('$what de ${francs(xaf)}', before('cm.mtn'), after('cm.mtn'))]
        : [for (final MapEntry(key: code, value: name) in _networks.entries) effect('$what de ${francs(xaf)} par $name', before(code), after(code))];
  }
  RateIn inOf(ProviderRates r, String code) => code == 'cm.mtn' ? r.mtnIn : r.orangeIn;
  RateOut outOf(ProviderRates r, String code) => code == 'cm.mtn' ? r.mtnOut : r.orangeOut;
  List<String> first(List<int> sums, List<(String, bool)?> Function(int) of) {
    final moves = [for (final xaf in sums) of(xaf).nonNulls.toList()].where((lines) => lines.isNotEmpty).toList();
    if (moves.isEmpty) return const [];
    final shown = moves.first, dearer = shown.first.$2;
    // Small sums may win while large ones lose: one of the two alone would mislead him. The loss first.
    final other = shown.every((line) => line.$2 == dearer) ? moves.expand((lines) => lines).where((line) => line.$2 != dearer).firstOrNull : null;
    return [for (final line in [if (other != null && other.$2) other, ...shown, if (other != null && !other.$2) other]) line.$1];
  }
  return [
    // Up to the last of these sums, one of the two has no fixed part yet.
    ...first([...payments, max(now.mtnIn.above, next.mtnIn.above), max(now.orangeIn.above, next.orangeIn.above)],
        (xaf) => both('Paiement', xaf, (c) => inOf(now, c).cost(xaf), (c) => inOf(next, c).cost(xaf))),
    ...first(withdrawals, (xaf) => both('Retrait', xaf, (c) => outOf(now, c).cost(xaf), (c) => outOf(next, c).cost(xaf))),
  ];
}

/// What the provider takes and what the clients pay to withdraw; with [next], the former value above the one that would follow.
class RatesTable extends StatelessWidget {
  const RatesTable({super.key, required this.provider, required this.now, this.next});
  final String provider;
  final ProviderRates now;
  final ProviderRates? next;

  /// One line for the two networks when nothing sets them apart.
  static List<(String, String, String?)> _lines(String what, (String, String?) mtn, (String, String?) orange) =>
      mtn == orange ? [(what, mtn.$1, mtn.$2)] : [('$what par MTN', mtn.$1, mtn.$2), ('$what par Orange', orange.$1, orange.$2)];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, after = next;
    final sections = [
      ('Ce que $provider prend', [
        ..._lines('Paiement reçu', (now.mtnIn.words, after?.mtnIn.words), (now.orangeIn.words, after?.orangeIn.words)),
        ..._lines('Retrait envoyé', (now.mtnOut.words, after?.mtnOut.words), (now.orangeOut.words, after?.orangeOut.words)),
      ]),
      ('Ce que coûte un retrait', [
        ..._lines('Gains d’un chauffeur', (now.earningsMtn!.words, after?.earningsMtn?.words), (now.earningsOrange!.words, after?.earningsOrange?.words)),
        ..._lines('Crédit d’un client', (now.creditMtn!.words, after?.creditMtn?.words), (now.creditOrange!.words, after?.creditOrange?.words)),
      ]),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (title, lines) in sections) ...[
        const SizedBox(height: 14),
        Text(title, style: text.titleSmall),
        for (final (i, (label, before, then)) in lines.indexed) ...[
          if (i > 0) const Divider(height: 1),
          Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 2, child: Text(label, style: text.bodyMedium)),
            const SizedBox(width: 12),
            Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (then != null && then != before) Text('avant $before', style: text.bodySmall, textAlign: TextAlign.end),
              Text(then ?? before, textAlign: TextAlign.end, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w700,
                  color: then != null && then != before ? AdminColors.amber : null)),
            ])),
          ])),
        ],
      ],
    ]);
  }
}

/// What is left of each ride; a loss is red and says so.
class RidesLeft extends StatelessWidget {
  const RidesLeft({super.key, required this.rides, required this.provider});
  final List<RideLeft> rides;
  final String provider;

  static List<String> losing(List<RideLeft> rides) => [
    for (final ride in rides) ...[
      if ((ride.seatNext ?? ride.seat) < 0) 'une place à ${ride.label}',
      if ((ride.vipNext ?? ride.vip) < 0) 'un VIP à ${ride.label}',
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final numbers = text.bodyMedium?.copyWith(fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()]);
    final next = rides.first.seatNext != null, lost = losing(rides);
    Widget cell(Widget child, {bool first = false}) => Padding(padding: EdgeInsets.fromLTRB(first ? 0 : 8, 7, 0, 7), child: child);
    Widget left(int now, int? then) {
      final shown = then ?? now;
      return Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        if (then != null && then != now) Text('avant ${francs(now)}', style: text.bodySmall, textAlign: TextAlign.end),
        Text(shown < 0 ? 'perte ${francs(-shown)}' : francs(shown), textAlign: TextAlign.end,
            style: numbers?.copyWith(color: shown < 0 ? AdminColors.red : null)),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 14),
      Text(next ? 'Ce qui te resterait par course' : 'Ce qui te reste par course', style: text.titleSmall),
      Text('Une fois le chauffeur et $provider payés. Les prix des courses ne bougent pas.', style: text.bodySmall),
      Table(
        columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth(), 2: FlexColumnWidth()},
        border: TableBorder(horizontalInside: BorderSide(color: AdminColors.line)),
        children: [
          TableRow(children: [
            cell(Text('Distance', style: text.bodySmall), first: true),
            cell(Text('Une place', style: text.bodySmall, textAlign: TextAlign.end)),
            cell(Text('VIP', style: text.bodySmall, textAlign: TextAlign.end)),
          ]),
          for (final ride in rides) TableRow(children: [
            cell(Text(ride.label, style: text.bodyMedium), first: true),
            cell(left(ride.seat, ride.seatNext)),
            cell(left(ride.vip, ride.vipNext)),
          ]),
        ],
      ),
      if (lost.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(
          'Attention : Ouimoon ${next ? 'perdrait' : 'perd'} de l’argent sur ${lost.join(', ')}. Les prix se changent dans '
          '« Prix des courses en ville ».', style: text.titleSmall?.copyWith(color: AdminColors.red))),
    ]);
  }
}

final _amount = [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)];
final _percent = [FilteringTextInputFormatter.allow(RegExp('[0-9.,]')), LengthLimitingTextInputFormatter(6)];

/// The rates written by hand, seen with what they make of the withdrawals and of the rides before they are applied.
class RatesForm extends StatefulWidget {
  const RatesForm({super.key, required this.session, required this.view, required this.busy, required this.onApply, required this.onClose});
  final AgentSession session;
  final RatesView view;
  final bool busy;
  final ValueChanged<ProviderRates> onApply;
  final VoidCallback onClose;
  @override
  State<RatesForm> createState() => _RatesFormState();
}

class _RatesFormState extends State<RatesForm> {
  late final ProviderRates _from = widget.view.notice?.rates ?? widget.view.inForce;
  /// One column of fields for both networks as long as nothing sets them apart.
  late bool _same = _from.mtnIn.code == _from.orangeIn.code && _from.mtnOut.code == _from.orangeOut.code;
  late final Map<String, TextEditingController> _fields = {
    for (final (network, rateIn, rateOut) in [('mtn', _from.mtnIn, _from.mtnOut), ('orange', _from.orangeIn, _from.orangeOut)]) ...{
      '$network-in-rate': _typed(rateWords(rateIn.rate).replaceAll('\u202f%', '')),
      '$network-in-fixed': _typed('${rateIn.fixed}'),
      '$network-in-above': _typed('${rateIn.above}'),
      '$network-out-rate': _typed(rateWords(rateOut.rate).replaceAll('\u202f%', '')),
      '$network-out-fixed': _typed('${rateOut.fixed}'),
    },
  };
  RatesPreview? _preview;
  String? _problem;
  bool _reading = false;

  static TextEditingController _typed(String value) => TextEditingController(text: value);

  @override
  void dispose() {
    for (final field in _fields.values) { field.dispose(); }
    super.dispose();
  }

  int? _rate(String field) {
    final rate = rateFrom(_fields[field]!.text);
    return rate == null || rate > rateMost ? null : rate;
  }
  int? _francs(String field, int most) {
    final xaf = int.tryParse(_fields[field]!.text);
    return xaf == null || xaf > most ? null : xaf;
  }

  /// What the fields say, in the server's own writing; null as long as one of them is out of its bounds.
  String? get _code {
    (RateIn, RateOut)? of(String network) {
      final rateIn = _rate('$network-in-rate'), fixedIn = _francs('$network-in-fixed', rateMostFixed), above = _francs('$network-in-above', rateMostAbove);
      final rateOut = _rate('$network-out-rate'), fixedOut = _francs('$network-out-fixed', rateMostFixed);
      return rateIn == null || fixedIn == null || above == null || rateOut == null || fixedOut == null ? null
          : (RateIn(rateIn, fixedIn, fixedIn == 0 ? 0 : above), RateOut(rateOut, fixedOut));
    }
    final mtn = of('mtn'), orange = of(_same ? 'mtn' : 'orange');
    return mtn == null || orange == null ? null : ProviderRates.codeOf(mtn.$1, orange.$1, mtn.$2, orange.$2);
  }

  void _changed() => setState(() { _preview = null; _problem = null; });

  Future<void> _look() async {
    final s = widget.session, code = _code;
    if (code == null) return;
    setState(() { _reading = true; _problem = null; });
    try {
      final preview = await s.api.previewRates(s.client!, s.clientRef, s.admin!, code);
      if (mounted && code == _code) setState(() => _preview = preview);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _problem = readingMessage(problem));
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Widget _field(String key, String label, {bool percent = false, int most = rateMostFixed}) {
    final wrong = percent ? _rate(key) == null : _francs(key, most) == null;
    final bounds = percent ? 'De 0 à ${rateMost ~/ 1000}\u202f%' : 'De 0 à ${francs(most)}';
    return ConstrainedBox(constraints: const BoxConstraints(maxWidth: 190), child: TextField(key: ValueKey('rates-$key'), controller: _fields[key],
        keyboardType: percent ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.number,
        inputFormatters: percent ? _percent : _amount, onChanged: (_) => _changed(),
        decoration: InputDecoration(labelText: label, suffixText: percent ? '%' : 'F', errorText: wrong ? bounds : null, errorMaxLines: 2)));
  }

  List<Widget> _network(String network, String suffix) {
    final text = Theme.of(context).textTheme;
    return [
      const SizedBox(height: 16),
      Text('Sur un paiement reçu$suffix', style: text.titleSmall),
      const SizedBox(height: 8),
      Wrap(spacing: 10, runSpacing: 10, children: [
        _field('$network-in-rate', 'Pourcentage', percent: true),
        _field('$network-in-fixed', 'Somme fixe'),
        _field('$network-in-above', 'Ajoutée au-dessus de', most: rateMostAbove),
      ]),
      const SizedBox(height: 16),
      Text('Sur un retrait envoyé$suffix', style: text.titleSmall),
      const SizedBox(height: 8),
      Wrap(spacing: 10, runSpacing: 10, children: [
        _field('$network-out-rate', 'Pourcentage', percent: true),
        _field('$network-out-fixed', 'Somme fixe'),
      ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, view = widget.view, preview = _preview, code = _code;
    final unchanged = code == view.inForce.code;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 12),
      const Divider(),
      SwitchListTile(key: const ValueKey('rates-same'), contentPadding: EdgeInsets.zero, value: _same,
          title: const Text('Les mêmes frais pour MTN et Orange'), onChanged: (same) { _same = same; _changed(); }),
      ..._network('mtn', _same ? '' : ' par MTN'),
      if (!_same) ..._network('orange', ' par Orange'),
      if (_problem != null) Padding(padding: const EdgeInsets.only(top: 12),
          child: Semantics(liveRegion: true, child: Text(_problem!, style: text.titleSmall))),
      if (preview != null) ...[
        RatesTable(provider: view.provider, now: view.inForce, next: preview.rates),
        RidesLeft(rides: preview.rides, provider: view.provider),
        if (!preview.rates.usable) Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true, child: Text(
            tooHighWords(view.provider, preview.rates), style: text.titleSmall?.copyWith(color: AdminColors.red)))),
      ],
      if (unchanged && view.notice == null) Padding(padding: const EdgeInsets.only(top: 12),
          child: Text('Ce sont déjà les frais comptés aujourd’hui.', style: text.bodySmall)),
      Padding(padding: const EdgeInsets.only(top: 16), child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (preview == null) FilledButton(onPressed: _reading || widget.busy || code == null || (unchanged && view.notice == null) ? null : _look,
            child: Text(_reading ? 'Calcul…' : 'Voir ce que ça donne'))
        else if (preview.rates.usable) FilledButton(onPressed: widget.busy ? null : () => widget.onApply(preview.rates), child: const Text('Appliquer ces frais')),
        TextButton(onPressed: widget.onClose, child: const Text('Annuler')),
      ])),
    ]);
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'admin_theme.dart';
import 'agent_session.dart';
import 'controls_models.dart';
import 'controls_words.dart';

/// What the founder chose in the subscription's form; [startsAt] null: at once.
class SubscriptionChoice {
  const SubscriptionChoice(this.priceXaf, this.trialDays, this.startsAt);
  final int priceXaf, trialDays;
  final DateTime? startsAt;
}

final _digits = [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)];

/// The two buttons under a form.
class _FormButtons extends StatelessWidget {
  const _FormButtons({required this.action, required this.onSubmit, required this.onClose});
  final String action;
  final VoidCallback? onSubmit;
  final VoidCallback onClose;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 16), child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
    FilledButton(onPressed: onSubmit, child: Text(action)),
    TextButton(onPressed: onClose, child: const Text('Annuler')),
  ]));
}

Widget _label(BuildContext context, String words) => Padding(padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Text(words, style: Theme.of(context).textTheme.titleSmall));

/// Price, trial and first day of the subscription. Once it has started its day stays, so it is not asked again.
class SubscriptionForm extends StatefulWidget {
  const SubscriptionForm({super.key, required this.current, required this.started, required this.now, required this.busy,
    required this.onSubmit, required this.onClose});
  final SubscriptionControl current;
  final bool started, busy;
  final DateTime now;
  final ValueChanged<SubscriptionChoice> onSubmit;
  final VoidCallback onClose;
  @override
  State<SubscriptionForm> createState() => _SubscriptionFormState();
}

class _SubscriptionFormState extends State<SubscriptionForm> {
  late final _price = TextEditingController(text: '${widget.current.priceXaf}');
  late final _trial = TextEditingController(text: '${widget.current.trialDays}');
  late DateTime? _start = widget.started ? null : widget.current.startsAt;

  @override
  void dispose() {
    _price.dispose();
    _trial.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final today = widget.now.add(const Duration(hours: 1));
    final first = DateTime(today.year, today.month, today.day + 1), last = DateTime(today.year, today.month, today.day + 360);
    final known = _start?.add(const Duration(hours: 1));
    final asked = known == null ? first : DateTime(known.year, known.month, known.day);
    final picked = await showDatePicker(context: context, initialDate: asked.isBefore(first) ? first : asked, firstDate: first,
        lastDate: last, helpText: 'Premier jour de l’abonnement');
    if (picked != null && mounted) setState(() => _start = doualaMidnight(picked));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final price = int.tryParse(_price.text) ?? 0, trial = int.tryParse(_trial.text) ?? 0;
    final valid = SubscriptionControl.valid(price, trial);
    final now = widget.current, start = _start;
    final same = now.active && price == now.priceXaf && trial == now.trialDays && (widget.started || start == now.startsAt);
    final drivers = now.privateDrivers;
    final bounds = 'De ${francs(subscriptionMinPrice)} à ${francs(subscriptionMaxPrice)}';
    const trialBounds = 'De 1 à $subscriptionMaxTrial jours';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _label(context, 'Prix pour 30 jours'),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final amount in const [1000, 2000, 3000, 5000]) ChoiceChip(label: Text(francs(amount)), selected: price == amount,
            showCheckmark: false, onSelected: (_) => setState(() => _price.text = '$amount')),
      ]),
      const SizedBox(height: 10),
      ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: TextField(key: const ValueKey('subscription-price'),
          controller: _price, keyboardType: TextInputType.number, inputFormatters: _digits, onChanged: (_) => setState(() { }),
          decoration: InputDecoration(labelText: 'Autre prix', suffixText: 'F', helperText: bounds,
              errorText: price < subscriptionMinPrice || price > subscriptionMaxPrice ? bounds : null))),
      if (valid && drivers > 0) Padding(padding: const EdgeInsets.only(top: 8), child: Text(
          'Si ${drivers == 1 ? 'le particulier validé s’abonne' : 'les $drivers particuliers validés s’abonnent tous'} : '
          '${francs(drivers * price)} tous les 30 jours, avant les frais de paiement.', style: text.bodySmall)),
      _label(context, 'Essai gratuit pour tous'),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final days in const [7, 14, 30]) ChoiceChip(label: Text(daysLabel(days)), selected: trial == days, showCheckmark: false,
            onSelected: (_) => setState(() => _trial.text = '$days')),
      ]),
      const SizedBox(height: 10),
      ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: TextField(key: const ValueKey('subscription-trial'),
          controller: _trial, keyboardType: TextInputType.number, inputFormatters: _digits, onChanged: (_) => setState(() { }),
          decoration: InputDecoration(labelText: 'Autre durée', suffixText: 'jours', helperText: trialBounds,
              errorText: trial < 1 || trial > subscriptionMaxTrial ? trialBounds : null))),
      if (!widget.started) ...[
        _label(context, 'Premier jour'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ChoiceChip(label: const Text('Tout de suite'), selected: start == null, showCheckmark: false,
              onSelected: (_) => setState(() => _start = null)),
          ChoiceChip(label: Text(start == null ? 'Un autre jour' : 'Le ${doualaDay(start)}'), selected: start != null, showCheckmark: false,
              onSelected: (_) => _pick()),
        ]),
      ],
      _FormButtons(action: 'Continuer', onSubmit: widget.busy || !valid || same ? null
          : () => widget.onSubmit(SubscriptionChoice(price, trial, widget.started ? null : start)), onClose: widget.onClose),
    ]);
  }
}

/// The prices of a few lengths of ride; with [before], what each one was.
class PriceTable extends StatelessWidget {
  const PriceTable({super.key, required this.trips, this.before});
  final List<TripPrice> trips;
  final List<TripPrice>? before;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final numbers = text.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    Widget cell(Widget child, {bool first = false}) => Padding(padding: EdgeInsets.fromLTRB(first ? 0 : 8, 7, 0, 7), child: child);
    // Seen on a phone of 360 px, 21 December 2026: an amount is never cut from its « F ».
    String money(int xaf) => francs(xaf).replaceAll(' ', '\u00a0');
    Widget price(int now, int? was, int driver, int ouimoon) => Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
      if (was != null && was != now) Text('avant ${money(was)}', style: text.bodySmall, textAlign: TextAlign.end),
      Text(money(now), style: numbers?.copyWith(fontWeight: FontWeight.w700), textAlign: TextAlign.end),
      Text('chauffeur ${money(driver)}', style: text.bodySmall, textAlign: TextAlign.end),
      Text('Ouimoon ${money(ouimoon)}', style: text.bodySmall, textAlign: TextAlign.end),
    ]);
    return Table(
      columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth(), 2: FlexColumnWidth()},
      border: TableBorder(horizontalInside: BorderSide(color: AdminColors.line)),
      children: [
        TableRow(children: [
          cell(Text('Distance', style: text.bodySmall), first: true),
          cell(Text('Une place', style: text.bodySmall, textAlign: TextAlign.end)),
          cell(Text('VIP', style: text.bodySmall, textAlign: TextAlign.end)),
        ]),
        for (var i = 0; i < trips.length; i++) TableRow(children: [
          cell(Text(trips[i].label, style: numbers), first: true),
          cell(price(trips[i].seat, before?[i].seat, trips[i].seatDriver, trips[i].seatOuimoon)),
          cell(price(trips[i].vip, before?[i].vip, trips[i].vipDriver, trips[i].vipOuimoon)),
        ]),
      ],
    );
  }
}

/// The seats and the VIP up or down in whole per cent, seen on real lengths before anything is sold.
class PricesForm extends StatefulWidget {
  const PricesForm({super.key, required this.session, required this.version, required this.busy, required this.onSell,
    required this.onClose});
  final AgentSession session;
  final String version;
  final bool busy;
  final ValueChanged<PricesPreview> onSell;
  final VoidCallback onClose;
  @override
  State<PricesForm> createState() => _PricesFormState();
}

class _PricesFormState extends State<PricesForm> {
  int _seats = 0, _vip = 0;
  PricesPreview? _preview;
  String? _problem;
  bool _reading = false;

  void _set({int? seats, int? vip}) => setState(() {
    _seats = (seats ?? _seats).clamp(priceMinPercent, priceMaxPercent);
    _vip = (vip ?? _vip).clamp(priceMinPercent, priceMaxPercent);
    _preview = null;
    _problem = null;
  });

  Future<void> _look() async {
    final s = widget.session, seats = _seats, vip = _vip;
    setState(() { _reading = true; _problem = null; });
    try {
      final preview = await s.api.previewPrices(s.client!, s.clientRef, s.admin!, widget.version, seats, vip);
      if (mounted && seats == _seats && vip == _vip) setState(() => _preview = preview);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _problem = readingMessage(problem));
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Widget _choice(BuildContext context, String name, String key, int value, ValueChanged<int> onChanged) {
    final text = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 14),
      Row(children: [
        Expanded(child: Text(name, style: text.titleSmall)),
        IconButton(key: ValueKey('$key-less'), tooltip: 'Moins 1 %', onPressed: value > priceMinPercent ? () => onChanged(value - 1) : null,
            icon: const Icon(Icons.remove)),
        SizedBox(width: 64, child: Text(percentLabel(value), key: ValueKey('$key-value'), textAlign: TextAlign.center,
            style: text.titleMedium)),
        IconButton(key: ValueKey('$key-more'), tooltip: 'Plus 1 %', onPressed: value < priceMaxPercent ? () => onChanged(value + 1) : null,
            icon: const Icon(Icons.add)),
      ]),
      Slider(value: value.toDouble(), min: priceMinPercent.toDouble(), max: priceMaxPercent.toDouble(),
          divisions: priceMaxPercent - priceMinPercent, label: percentLabel(value),
          semanticFormatterCallback: (v) => percentLabel(v.round()), onChanged: (v) => onChanged(v.round())),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, preview = _preview;
    final loses = preview == null ? const <String>[]
        : [for (final trip in preview.after) if (trip.seatLeft < 0 || trip.vipLeft < 0) trip.label];
    final jumps = _seats.abs() > 20 || _vip.abs() > 20;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _choice(context, 'Places partagées', 'seats', _seats, (v) => _set(seats: v)),
      _choice(context, 'VIP', 'vip', _vip, (v) => _set(vip: v)),
      Text('Par rapport aux prix en vente aujourd’hui. Le chauffeur reçoit toujours au moins 85 % du prix, au franc près. '
          'Une place ne descend jamais sous ${francs(seatFloor)}, ni le VIP sous ${francs(vipFloor)}.', style: text.bodySmall),
      if (_problem != null) Padding(padding: const EdgeInsets.only(top: 12),
          child: Semantics(liveRegion: true, child: Text(_problem!, style: text.titleSmall))),
      if (preview != null) ...[
        const SizedBox(height: 14),
        Text('Ce que ça donnerait', style: text.titleSmall),
        PriceTable(trips: preview.after, before: preview.before),
        if (loses.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(
            'Attention : une fois les frais de paiement retirés, Ouimoon perd de l’argent sur ${loses.join(', ')}.',
            style: text.titleSmall?.copyWith(color: AdminColors.red))),
        if (jumps) Padding(padding: const EdgeInsets.only(top: 8), child: Text(
            'C’est un grand changement : les passagers le verront tout de suite.',
            style: text.titleSmall?.copyWith(color: AdminColors.amber))),
      ],
      Padding(padding: const EdgeInsets.only(top: 16), child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (preview == null) FilledButton(onPressed: _reading || widget.busy || (_seats == 0 && _vip == 0) ? null : _look,
            child: Text(_reading ? 'Calcul…' : 'Voir les nouveaux prix'))
        else FilledButton(onPressed: widget.busy ? null : () => widget.onSell(preview), child: const Text('Mettre ces prix en vente')),
        TextButton(onPressed: widget.onClose, child: const Text('Annuler')),
      ])),
    ]);
  }
}

/// A message ready to be confirmed.
class MessageDraft {
  const MessageDraft(this.fr, this.en, this.audience, this.tone, this.shown, this.push, this.days);
  final String fr, audience, tone;
  final String? en;
  final bool shown, push;
  final int days;
}

class MessageForm extends StatefulWidget {
  const MessageForm({super.key, required this.pushesLeft, required this.pushConfigured, required this.busy, required this.onSubmit,
    required this.onClose});
  final int pushesLeft;
  final bool pushConfigured, busy;
  final ValueChanged<MessageDraft> onSubmit;
  final VoidCallback onClose;
  @override
  State<MessageForm> createState() => _MessageFormState();
}

class _MessageFormState extends State<MessageForm> {
  final _fr = TextEditingController(), _en = TextEditingController();
  String _audience = 'everyone', _tone = 'info';
  bool _shown = true, _push = false;
  int _days = 3;

  @override
  void dispose() {
    _fr.dispose();
    _en.dispose();
    super.dispose();
  }

  Widget _text(String key, TextEditingController controller, String label, String? helper) => TextField(
    key: ValueKey(key), controller: controller, minLines: 2, maxLines: 4, maxLength: messageMax, onChanged: (_) => setState(() { }),
    // One line of plain text: the server refuses a line break.
    inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'[\r\n]'), replacementString: ' ')],
    decoration: InputDecoration(labelText: label, helperText: helper, helperMaxLines: 2));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final canPush = widget.pushConfigured && widget.pushesLeft > 0, push = _push && canPush;
    final english = _en.text.trim();
    final valid = ControlMessage.valid(_fr.text) && (english.isEmpty || ControlMessage.valid(english)) && (_shown || push);
    Widget choice(String value, String group, String label, ValueChanged<String> onChanged) => ChoiceChip(label: Text(label),
        selected: value == group, showCheckmark: false, onSelected: (_) => setState(() => onChanged(value)));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 14),
      _text('message-fr', _fr, 'Message en français', null),
      const SizedBox(height: 8),
      _text('message-en', _en, 'En anglais (facultatif)', 'Vide : les personnes en anglais lisent le texte français.'),
      _label(context, 'Pour qui'),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final audience in controlAudiences) choice(audience, _audience, audienceWords(audience), (v) => _audience = v),
      ]),
      _label(context, 'Genre'),
      Wrap(spacing: 8, runSpacing: 8, children: [
        choice('info', _tone, 'Information', (v) => _tone = v),
        choice('important', _tone, 'Important', (v) => _tone = v),
      ]),
      const SizedBox(height: 8),
      SwitchListTile(key: const ValueKey('message-shown'), contentPadding: EdgeInsets.zero, value: _shown,
          onChanged: (on) => setState(() => _shown = on), title: const Text('En haut de l’application')),
      if (_shown) Wrap(spacing: 8, runSpacing: 8, children: [
        for (final days in const [1, 3, 7, 30]) ChoiceChip(label: Text(daysLabel(days)), selected: _days == days, showCheckmark: false,
            onSelected: (_) => setState(() => _days = days)),
      ]),
      SwitchListTile(key: const ValueKey('message-push'), contentPadding: EdgeInsets.zero, value: push,
          onChanged: canPush ? (on) => setState(() => _push = on) : null,
          title: const Text('Par notification'),
          subtitle: Text(!widget.pushConfigured ? 'Les notifications ne sont pas réglées sur ce serveur.'
              : widget.pushesLeft == 0 ? '$controlPushesPerDay par jour au plus : réessaie demain.'
              : _tone == 'important' ? 'Vers tous les téléphones inscrits, tout de suite, même la nuit. Garde ça pour ce qui compte vraiment.'
              : 'Vers les personnes qui les acceptent, entre 8 h et 21 h.', style: text.bodySmall)),
      _FormButtons(action: 'Continuer', onSubmit: widget.busy || !valid ? null : () => widget.onSubmit(MessageDraft(_fr.text.trim(),
          english.isEmpty ? null : english, _audience, _tone, _shown, push, _shown ? _days : 1)), onClose: widget.onClose),
    ]);
  }
}

class VersionsForm extends StatefulWidget {
  const VersionsForm({super.key, required this.current, required this.busy, required this.onSubmit, required this.onClose});
  final BuildControl current;
  final bool busy;
  final void Function(int minimum, int latest) onSubmit;
  final VoidCallback onClose;
  @override
  State<VersionsForm> createState() => _VersionsFormState();
}

class _VersionsFormState extends State<VersionsForm> {
  late final _latest = TextEditingController(text: '${widget.current.latest}');
  late final _minimum = TextEditingController(text: '${widget.current.minimum}');

  @override
  void dispose() {
    _latest.dispose();
    _minimum.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final latest = int.tryParse(_latest.text), minimum = int.tryParse(_minimum.text);
    final valid = latest != null && minimum != null && latest <= buildMax && minimum <= latest;
    final same = latest == widget.current.latest && minimum == widget.current.minimum;
    Widget field(TextEditingController controller, String key, String label, String helper, {String? error}) => Padding(
        padding: const EdgeInsets.only(top: 12), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: TextField(
            key: ValueKey(key), controller: controller, keyboardType: TextInputType.number, inputFormatters: _digits,
            onChanged: (_) => setState(() { }),
            decoration: InputDecoration(labelText: label, helperText: helper, helperMaxLines: 2, errorText: error, errorMaxLines: 2))));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      field(_latest, 'version-latest', 'Dernière version publiée', 'En dessous, l’application propose la mise à jour.'),
      field(_minimum, 'version-minimum', 'Version obligatoire', 'En dessous, il faut se mettre à jour pour continuer. 0 : jamais.',
          error: latest != null && minimum != null && minimum > latest ? 'Pas au-dessus de la dernière version publiée.' : null),
      _FormButtons(action: 'Continuer', onSubmit: widget.busy || !valid || same ? null : () => widget.onSubmit(minimum, latest),
          onClose: widget.onClose),
    ]);
  }
}

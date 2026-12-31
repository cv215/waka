import 'dart:async';

import 'package:flutter/material.dart';

import 'language_choice.dart';
import 'waka_theme.dart';

/// How it went: [told] is only information; [toRead] waits for this person.
enum Outcome { good, waiting, bad, told, toRead }

/// Review of 28 December 2026: « Paiement confirmé » and « Paiement refusé » looked alike. A sign says it before the words
/// are read, by its shape first and by its colour.
class OutcomeLine extends StatelessWidget {
  const OutcomeLine(this.text, this.outcome, {super.key, this.style});
  final String text;
  final Outcome outcome;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = this.style ?? DefaultTextStyle.of(context).style;
    final line = (style.fontSize ?? 14) * (style.height ?? 1.3);
    final (icon, colour) = switch (outcome) {
      Outcome.good => (Icons.check_circle, successColor(scheme)),
      Outcome.waiting => (Icons.hourglass_top_rounded, scheme.onSurface),
      Outcome.bad => (Icons.cancel, scheme.error),
      Outcome.told => (Icons.info_outline, scheme.onSurfaceVariant),
      Outcome.toRead => (Icons.mark_chat_unread_outlined, scheme.primary),
    };
    final height = MediaQuery.textScalerOf(context).scale(line);
    return Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(height: height, child: Icon(icon, color: colour, size: height.clamp(16, 28))),
      const SizedBox(width: 8),
      Flexible(child: Text(text, style: style)),
    ]);
  }
}

/// « Encore 2 min 40 pour payer »: the seat or the ride is lost after that, and nothing said so.
class PayDeadline extends StatefulWidget {
  const PayDeadline({super.key, required this.until, this.style, this.now = DateTime.now});
  final TextStyle? style;
  final DateTime until;
  final DateTime Function() now;
  @override
  State<PayDeadline> createState() => _PayDeadlineState();
}

class _PayDeadlineState extends State<PayDeadline> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted) setState(() {}); });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.until.difference(widget.now()).inSeconds;
    if (left > 3600) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return OutcomeLine(
      left <= 0 ? tr('Le délai de paiement est passé.')
          : tr('Encore {time} pour payer', {'time': '${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}'}),
      left <= 0 ? Outcome.bad : Outcome.waiting,
      style: (widget.style ?? theme.textTheme.titleMedium)?.copyWith(fontWeight: FontWeight.w700, color: left < 60 ? theme.colorScheme.error : null,
          fontFeatures: const [FontFeature.tabularFigures()]),
    );
  }
}

/// « 1 place », « 3 places ».
String seatsText(int seats) => seats == 1 ? tr('1 place') : tr('{n} places', {'n': seats});

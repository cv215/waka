import 'package:flutter/material.dart';

import '../../../core/presentation/waka_theme.dart';

/// One offer: the amount first, large, then what it covers and until when.
class OfferCard extends StatelessWidget {
  const OfferCard({super.key, required this.title, required this.amount, required this.detail, required this.icon});
  final String title, amount, detail;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), ink = theme.colorScheme.onInverseSurface;
    return Semantics(
      container: true,
      label: '$title. $amount. $detail.',
      child: ExcludeSemantics(child: Container(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        decoration: BoxDecoration(color: theme.colorScheme.inverseSurface, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: theme.textTheme.titleMedium?.copyWith(color: ink, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(amount, style: theme.textTheme.headlineSmall?.copyWith(color: ink, fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()])),
            const SizedBox(height: 6),
            Text(detail, style: theme.textTheme.bodySmall?.copyWith(color: ink.withValues(alpha: 0.78))),
          ])),
          const SizedBox(width: 12),
          Icon(icon, color: ink, size: 30),
        ]),
      )),
    );
  }
}

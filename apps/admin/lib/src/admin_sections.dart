part of 'admin_theme.dart';

/// Equal-width, labelled touch targets. On narrow screens the actions stack
/// rather than collapsing to icons or truncating the label.
class AdminActions extends StatelessWidget {
  const AdminActions({super.key, required this.children, this.minWidth = 160, this.gap = 8});
  final List<Widget> children;
  final double minWidth;
  final double gap;
  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    // Side by side, the three kinds of buttons have one height: the filled one's.
    return TextButtonTheme(
      data: TextButtonThemeData(style: (theme.textButtonTheme.style ?? const ButtonStyle()).copyWith(
        backgroundColor: WidgetStatePropertyAll(AdminColors.chip),
        minimumSize: const WidgetStatePropertyAll(Size(44, 52)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
      )),
      child: OutlinedButtonTheme(
        data: OutlinedButtonThemeData(style: (theme.outlinedButtonTheme.style ?? const ButtonStyle()).copyWith(
          minimumSize: const WidgetStatePropertyAll(Size(48, 52)),
        )),
        child: AdminColumns(minWidth: minWidth, gap: gap, children: children),
      ),
    );
  }
}

/// The label always gets a full line when there isn't space beside the action.
class AdminHeading extends StatelessWidget {
  const AdminHeading(this.title, {super.key, this.icon, this.count, this.trailing, this.subtitle});
  final String title;
  final IconData? icon;
  final String? count;
  final Widget? trailing;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final heading = Semantics(header: true, child: Row(children: [
      if (icon != null) ...[
        Icon(icon, size: 20, color: AdminColors.soft),
        const SizedBox(width: 9),
      ],
      Flexible(child: Text(title, style: text.titleMedium)),
      if (count != null) ...[
        const SizedBox(width: 8),
        _AdminCount(count!),
      ],
    ]));
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (trailing == null) heading else LayoutBuilder(builder: (context, box) {
        final large = MediaQuery.textScalerOf(context).scale(16) > 20;
        if ((box.maxWidth < 270 || large) && trailing is! IconButton) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading, trailing!]);
        }
        return Row(children: [
          Expanded(child: heading),
          const SizedBox(width: 8),
          ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * 0.46), child: trailing),
        ]);
      }),
      if (subtitle != null) ...[
        const SizedBox(height: 4),
        Text(subtitle!, style: text.bodySmall),
      ],
    ]);
  }
}

class _AdminCount extends StatelessWidget {
  const _AdminCount(this.value);
  final String value;
  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 88),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: AdminColors.chip, borderRadius: AdminRadii.control),
    child: Text(value, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelMedium),
  );
}

/// One surface for a group of closely related controls, with shared dividers.
class AdminPanel extends StatelessWidget {
  const AdminPanel({super.key, required this.children, this.padding = 14, this.gap = 8});
  final List<Widget> children;
  final double padding;
  final double gap;
  @override
  Widget build(BuildContext context) => Material(
    color: AdminColors.wash, clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(borderRadius: AdminRadii.tile),
    child: Padding(padding: EdgeInsets.all(padding), child: Column(
      mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: gap, children: children,
    )),
  );
}

/// Read-only facts. Avoid horizontal scrolling and preserve large text.
class AdminFacts extends StatelessWidget {
  const AdminFacts(this.items, {super.key});
  final List<(String, String)> items;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final text = Theme.of(context).textTheme;
    final stack = box.maxWidth < MediaQuery.textScalerOf(context).scale(14) * 16;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (i, pair) in items.indexed) ...[
        if (i > 0) const Divider(height: 1),
        Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Builder(builder: (context) {
          final label = Text(pair.$1, style: text.bodySmall);
          final value = Text(pair.$2, textAlign: stack ? TextAlign.start : TextAlign.end,
              style: text.titleSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]));
          return stack ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [label, value])
              : Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                  Expanded(flex: 5, child: label), const SizedBox(width: 12), Expanded(flex: 6, child: value),
                ]);
        })),
      ],
    ]);
  });
}

class AdminNotice extends StatelessWidget {
  const AdminNotice(this.message, {super.key, this.urgent = false, this.icon});
  final String message;
  final bool urgent;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final color = urgent ? AdminColors.red : AdminColors.amber;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: urgent ? AdminColors.redWash : AdminColors.amberWash,
          borderRadius: AdminRadii.control),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon ?? (urgent ? Icons.error_outline_rounded : Icons.info_outline_rounded), color: color, size: 20),
        const SizedBox(width: 9),
        Expanded(child: Text(message, style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: color, fontSize: 14, fontWeight: FontWeight.w600))),
      ]),
    );
  }
}

class AdminLink extends StatelessWidget {
  const AdminLink({super.key, required this.title, required this.icon, required this.onTap, this.subtitle, this.count});
  final String title;
  final IconData icon;
  final VoidCallback? onTap;
  final String? subtitle;
  final String? count;
  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Semantics(button: true, enabled: onTap != null, child: Material(
      color: Colors.transparent,
      child: InkWell(onTap: onTap, borderRadius: AdminRadii.control,
        child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 52), child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          child: Row(children: [
            Icon(icon, size: 21, color: onTap == null ? AdminColors.mute : AdminColors.soft),
            const SizedBox(width: 11),
            Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: text.titleSmall?.copyWith(color: onTap == null ? AdminColors.mute : AdminColors.ink)),
              if (subtitle != null) ...[const SizedBox(height: 3), Text(subtitle!, style: text.bodySmall)],
            ])),
            if (count != null) ...[const SizedBox(width: 6), _AdminCount(count!)],
            if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, color: AdminColors.mute, size: 20),
            ],
          ]),
        )),
      ),
    ));
  }
}

/// Preserves natural height and reading order as the available width changes.
class AdminColumns extends StatelessWidget {
  const AdminColumns({super.key, required this.children, this.minWidth = 290, this.gap = 12});
  final List<Widget> children;
  final double minWidth;
  final double gap;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    if (children.isEmpty) return const SizedBox.shrink();
    final min = minWidth * (MediaQuery.textScalerOf(context).scale(15) / 15).clamp(1.0, 1.65);
    if (!box.hasBoundedWidth || box.maxWidth < 2 * min + gap) {
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: gap, children: children);
    }
    final columns = ((box.maxWidth + gap) / (min + gap)).floor().clamp(1, children.length);
    final width = (box.maxWidth - gap * (columns - 1)) / columns;
    return Wrap(spacing: gap, runSpacing: gap, children: [
      for (final child in children) SizedBox(width: width, child: child),
    ]);
  });
}

import 'package:flutter/material.dart';

/// The body of a dialog with fields: it scrolls, and what stops the person comes first, in red, the body going back to its
/// top to show it. Founder, 15 December 2026 (« aucun message ne s'est affiché meme pas un message d'erreur »): at the end
/// of the scrolled part, in plain text, the reason was hidden under the phone's keyboard, then missed once it was closed.
class DialogBody extends StatefulWidget {
  const DialogBody({super.key, required this.children, this.notice, this.asked = 0});
  final List<Widget> children;
  final String? notice;
  /// Changes at each touch of the button: the same reason fades in again instead of looking like a dead button.
  final int asked;

  @override
  State<DialogBody> createState() => _DialogBodyState();
}

class _DialogBodyState extends State<DialogBody> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(DialogBody old) {
    super.didUpdateWidget(old);
    if (widget.notice != null && widget.asked != old.asked && _scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _notice(ColorScheme scheme) => TweenAnimationBuilder<double>(
    key: ValueKey(widget.asked),
    tween: Tween(begin: 0.2, end: 1),
    duration: const Duration(milliseconds: 250),
    builder: (context, seen, child) => Opacity(opacity: seen, child: child),
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(8)),
      child: Semantics(liveRegion: true, child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.error_outline, size: 20, color: scheme.onErrorContainer),
        const SizedBox(width: 8),
        Expanded(child: Text(widget.notice!, style: TextStyle(color: scheme.onErrorContainer, fontWeight: FontWeight.w600))),
      ])),
    ),
  );

  @override
  Widget build(BuildContext context) => SingleChildScrollView(controller: _scroll,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.notice != null)
          Padding(padding: const EdgeInsets.only(bottom: 12), child: _notice(Theme.of(context).colorScheme)),
        ...widget.children,
      ]));
}

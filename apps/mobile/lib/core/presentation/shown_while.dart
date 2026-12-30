import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Closes the window [context] is in, even under another one, and only once: nothing else is ever closed instead.
void closeWindowOf(BuildContext context) {
  final window = ModalRoute.of(context);
  if (window == null || !window.isActive) return;
  window.isCurrent ? Navigator.of(context).pop() : Navigator.of(context).removeRoute(window);
}

/// The content of a window that only makes sense for a while (the client's boarding code): it closes by itself as soon as
/// [waiting] is false. The tester's recording, 16 December 2026: the client was on board and his QR code stayed open.
class ShownWhile extends StatefulWidget {
  const ShownWhile({super.key, required this.waiting, required this.child});
  final ValueListenable<bool> waiting;
  final Widget child;
  @override
  State<ShownWhile> createState() => _ShownWhileState();
}

class _ShownWhileState extends State<ShownWhile> {
  void _check() { if (mounted && !widget.waiting.value) closeWindowOf(context); }

  @override
  void initState() {
    super.initState();
    widget.waiting.addListener(_check);
    // It may have ended while the window was opening.
    if (!widget.waiting.value) WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    widget.waiting.removeListener(_check);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

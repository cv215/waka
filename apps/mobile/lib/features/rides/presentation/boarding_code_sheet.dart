import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/ouimoon_glass.dart';
import '../../../core/presentation/shown_while.dart';
import '../../../core/presentation/waka_theme.dart';

/// The six digits the client reads out, on big keys of our own: the phone's keyboard is small, covers half of the page and
/// does not open by itself on an iPhone. The sixth digit sends them. [send] answers null once the client is in, else why
/// not: it is read here and the digits are asked again. [who]: the client's first name, when known. [onHelp]: the way out
/// after a refusal. Closes by itself once the code is no longer [waiting] (the client cancelled). [locked]: after ten
/// wrong codes no code is taken any more, so the keys leave their place to the only way out, [onCancel].
Future<void> askBoardingCode(BuildContext context, {required String? who, required ValueListenable<bool> waiting,
        required Future<String?> Function(String code) send, VoidCallback? onHelp, bool Function()? locked, VoidCallback? onCancel}) =>
    showModalBottomSheet<void>(context: context, showDragHandle: true, isScrollControlled: true, useSafeArea: true,
        builder: (_) => ShownWhile(waiting: waiting, child: _BoardingCode(who: who, send: send, onHelp: onHelp, locked: locked,
            onCancel: onCancel)));

class _BoardingCode extends StatefulWidget {
  const _BoardingCode({required this.who, required this.send, required this.onHelp, required this.locked, required this.onCancel});
  final String? who;
  final Future<String?> Function(String code) send;
  final VoidCallback? onHelp, onCancel;
  final bool Function()? locked;
  @override
  State<_BoardingCode> createState() => _BoardingCodeState();
}

class _BoardingCodeState extends State<_BoardingCode> {
  static const _length = 6;
  String _digits = '';
  String? _refusal;
  bool _sending = false;
  bool get _locked => widget.onCancel != null && _refusal != null && (widget.locked?.call() ?? false);

  Future<void> _type(int digit) async {
    if (_sending || _locked || _digits.length >= _length) return;
    HapticFeedback.selectionClick();
    setState(() { _digits += '$digit'; _refusal = null; });
    if (_digits.length < _length) return;
    setState(() => _sending = true);
    final refusal = await widget.send(_digits);
    if (!mounted) return;
    if (refusal == null) return closeWindowOf(context);
    setState(() { _sending = false; _refusal = refusal; _digits = ''; });
  }

  void _erase() {
    if (!_sending && _digits.isNotEmpty) setState(() => _digits = _digits.substring(0, _digits.length - 1));
  }

  static final _keyboard = {
    for (final (digit, (top, pad)) in [
      (LogicalKeyboardKey.digit0, LogicalKeyboardKey.numpad0), (LogicalKeyboardKey.digit1, LogicalKeyboardKey.numpad1),
      (LogicalKeyboardKey.digit2, LogicalKeyboardKey.numpad2), (LogicalKeyboardKey.digit3, LogicalKeyboardKey.numpad3),
      (LogicalKeyboardKey.digit4, LogicalKeyboardKey.numpad4), (LogicalKeyboardKey.digit5, LogicalKeyboardKey.numpad5),
      (LogicalKeyboardKey.digit6, LogicalKeyboardKey.numpad6), (LogicalKeyboardKey.digit7, LogicalKeyboardKey.numpad7),
      (LogicalKeyboardKey.digit8, LogicalKeyboardKey.numpad8), (LogicalKeyboardKey.digit9, LogicalKeyboardKey.numpad9),
    ].indexed) ...{top: digit, pad: digit},
  };

  /// A computer's keyboard works as well.
  KeyEventResult _pressed(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // The character first: on a French keyboard the top row gives digits with Shift only.
    final digit = int.tryParse(event.character ?? '') ?? _keyboard[event.logicalKey];
    if (digit != null) {
      _type(digit);
    } else if (event.logicalKey == LogicalKeyboardKey.backspace) {
      _erase();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _boxes(ThemeData theme) => Semantics(
    label: tr('{count} chiffres sur 6', {'count': _digits.length}),
    excludeSemantics: true,
    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      for (var i = 0; i < _length; i++) Flexible(child: Container(
        constraints: const BoxConstraints(maxWidth: 46), height: 52, margin: const EdgeInsets.symmetric(horizontal: 4),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(OuimoonRadius.small),
          border: Border.all(width: 2, color: _refusal != null ? theme.colorScheme.error
              : i == _digits.length ? theme.colorScheme.primary : Colors.transparent),
        ),
        child: Text(i < _digits.length ? _digits[i] : '', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()])),
      )),
    ]),
  );

  /// What to ask for, then what went wrong: scrolls when there is little room, the keys never do.
  List<Widget> _words(ThemeData theme) => [
    Text(widget.who == null ? tr('Demande son code au client') : tr('Demande son code à {who}', {'who': widget.who}),
        textAlign: TextAlign.center, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
    if (_refusal == null)
      Padding(padding: const EdgeInsets.only(top: 4), child: Text(tr('6 chiffres, affichés sur son téléphone.'), textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)))
    else ...[
      Padding(padding: const EdgeInsets.only(top: 6), child: Semantics(liveRegion: true, child: Text(_refusal!, textAlign: TextAlign.center,
          style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w600)))),
      if (widget.onHelp != null)
        Center(child: TextButton.icon(onPressed: widget.onHelp, icon: const Icon(Icons.report_outlined), label: Text(tr('Signaler un problème')))),
    ],
  ];

  Widget _key(ThemeData theme, double height, {Key? key, required String label, required VoidCallback onPressed, required Widget child}) =>
      Expanded(child: Padding(padding: const EdgeInsets.all(3), child: Tooltip(message: label, excludeFromSemantics: true,
        triggerMode: TooltipTriggerMode.manual,
        child: SizedBox(height: height, child: FilledButton.tonal(
          key: key,
          style: FilledButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(48, 44), tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              backgroundColor: theme.colorScheme.surfaceContainerHigh, foregroundColor: theme.colorScheme.onSurface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OuimoonRadius.medium))),
          onPressed: _sending ? null : onPressed,
          child: Semantics(label: label, excludeSemantics: true, child: child),
        )),
      )));

  Widget _keys(ThemeData theme, double height) {
    Widget digit(int n) => _key(theme, height, key: Key('chiffre-$n'), label: '$n', onPressed: () => _type(n),
        child: Text('$n', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)));
    return Column(mainAxisSize: MainAxisSize.min, children: [
      for (final row in const [[1, 2, 3], [4, 5, 6], [7, 8, 9]]) Row(children: [for (final n in row) digit(n)]),
      Row(children: [
        const Expanded(child: SizedBox.shrink()),
        digit(0),
        _key(theme, height, label: tr('Effacer le dernier chiffre'), onPressed: _erase, child: const Icon(Icons.backspace_outlined)),
      ]),
    ]);
  }

  /// No code is taken any more: the window goes, the ride is ended from the question that follows.
  Widget _wayOut() => FilledButton.icon(
    key: const Key('annuler-course-bloquee'),
    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
    onPressed: () { closeWindowOf(context); widget.onCancel!(); },
    icon: const Icon(Icons.close), label: Text(tr('Annuler la course')),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), media = MediaQuery.of(context);
    final waiting = SizedBox(height: 4, child: _sending ? const LinearProgressIndicator() : null);
    // Like the rest of what a driver touches: large by itself, so the phone's largest text does not push the keys away.
    return MapShield(child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: Focus(
      autofocus: true,
      onKeyEvent: _pressed,
      child: SafeArea(top: false, child: Padding(key: const Key('code-client'), padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: LayoutBuilder(builder: (context, room) {
          if (_locked) {
            return Column(mainAxisSize: MainAxisSize.min, children: [
              Flexible(child: SingleChildScrollView(child: Column(children: _words(theme)))),
              const SizedBox(height: 14), _wayOut(),
            ]);
          }
          // A phone lying down: the code on the left, the keys on the right.
          if (media.size.width > media.size.height && media.size.height < 500) {
            final height = ((room.maxHeight - 24) / 4).clamp(44.0, 60.0);
            return Row(children: [
              Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: SingleChildScrollView(child: Column(children: _words(theme)))),
                const SizedBox(height: 10), _boxes(theme), const SizedBox(height: 8), waiting,
              ])),
              const SizedBox(width: 12),
              SizedBox(width: math.min(300, room.maxWidth / 2), child: _keys(theme, height)),
            ]);
          }
          return Column(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: SingleChildScrollView(child: Column(children: _words(theme)))),
            const SizedBox(height: 14), _boxes(theme), const SizedBox(height: 10), waiting, const SizedBox(height: 6),
            ConstrainedBox(constraints: const BoxConstraints(maxWidth: 400), child: _keys(theme, media.size.height < 640 ? 52 : 62)),
          ]);
        }))),
    )));
  }
}

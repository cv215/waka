import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/presentation/language_choice.dart';

/// The fields shared by the e-mail sign-up, the sign-in, the forgotten password and the withdrawal number.
/// Colours and shapes come from the theme only.

/// A button label that keeps its width while a request runs: the words stay in place, hidden, under the spinner.
class BusyLabel extends StatelessWidget {
  const BusyLabel(this.text, {super.key, required this.busy});
  final String text;
  final bool busy;
  @override
  Widget build(BuildContext context) => Stack(alignment: Alignment.center, children: [
    Opacity(opacity: busy ? 0 : 1, child: Text(text)),
    if (busy)
      SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, semanticsLabel: tr('Demande en cours'))),
  ]);
}

/// One screen of the sign-up, and of the number asked later: a back arrow or none, a title, one field, one action at the
/// bottom.
class AccountStep extends StatelessWidget {
  const AccountStep({super.key, required this.title, required this.field, required this.action, this.back, this.subtitle, this.intro});
  final String title;
  final String? subtitle;
  /// In the place of [subtitle], when what it says changes with what is typed.
  final Widget? intro;
  final Widget field, action;
  final VoidCallback? back;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: LayoutBuilder(builder: (context, box) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      // The action stays at the bottom of the screen; on a short screen everything scrolls.
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 480, minHeight: (box.maxHeight - 40).clamp(0, double.infinity)),
          child: IntrinsicHeight(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(height: 48, child: Align(alignment: Alignment.centerLeft, child: back != null
                ? IconButton(tooltip: tr('Retour'), onPressed: back, icon: const Icon(Icons.arrow_back))
                : const SizedBox.shrink())),
            const SizedBox(height: 48),
            Semantics(header: true, child: Text(title,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700))),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(subtitle!, style: Theme.of(context).textTheme.bodyLarge),
            ],
            if (intro != null) ...[const SizedBox(height: 8), intro!],
            const SizedBox(height: 24),
            field,
            const Spacer(),
            const SizedBox(height: 24),
            action,
          ])),
        ),
      ),
    ))),
  );
}

/// The e-mail address, with the keyboard and the autofill of an address.
class EmailField extends StatelessWidget {
  const EmailField({super.key, required this.controller, this.readOnly = false, this.errorText, this.autofocus = false,
      this.onSubmitted, this.label});
  final TextEditingController controller;
  final bool readOnly, autofocus;
  final String? errorText, label;
  final ValueChanged<String>? onSubmitted;
  @override
  Widget build(BuildContext context) => TextField(
    key: const ValueKey('email'),
    controller: controller,
    autofocus: autofocus,
    readOnly: readOnly,
    keyboardType: TextInputType.emailAddress,
    textInputAction: TextInputAction.next,
    autocorrect: false,
    enableSuggestions: false,
    autofillHints: const [AutofillHints.email],
    maxLength: 254,
    onSubmitted: onSubmitted,
    decoration: InputDecoration(labelText: label ?? tr('Adresse e-mail'), hintText: 'prenom.nom@gmail.com', counterText: '',
        errorText: errorText),
  );
}

/// The longest password the server takes (PasswordHasher.MAX_LENGTH), and the shortest one that may be chosen.
const passwordMax = 128, passwordMin = 10;

/// What was typed, in plain words (founder, 26 December 2026: « savoir si le problème c'est une lettre minuscule ou
/// majuscule mal placé »): the one thing worth looking at, so the line never grows while someone types. A space at an end
/// first, then what a new password still needs, then where the capitals are. Worked out on the phone from the typed text
/// alone: nothing here says anything about the right password.
String passwordNotes(String typed, {bool choosing = false}) {
  final letters = typed.characters.toList();
  if (letters.isEmpty) {
    return choosing ? tr('De {min} à {max} caractères', {'min': passwordMin, 'max': passwordMax})
        : tr('{max} caractères au maximum', {'max': passwordMax});
  }
  if (letters.first.trim().isEmpty) return tr('Attention, espace au début');
  if (letters.last.trim().isEmpty) return tr('Attention, espace à la fin');
  if (letters.length >= passwordMax) return tr('Maximum atteint : {max} caractères', {'max': passwordMax});
  final left = passwordMin - typed.runes.length; // counted as the server does
  if (choosing && left > 0) return left == 1 ? tr('Encore 1 caractère') : tr('Encore {n} caractères', {'n': left});
  final cased = letters.where((c) => c.toUpperCase() != c.toLowerCase()).length;
  if (cased == 0) return '';
  final at = [for (final (i, c) in letters.indexed) if (c == c.toUpperCase() && c != c.toLowerCase()) i + 1];
  return switch (at.length) {
    0 => tr('Aucune majuscule'),
    final n when n == cased && n > 2 => tr('Tout est en majuscules'),
    1 => at.first == 1 ? tr('Majuscule : 1er caractère') : tr('Majuscule : {n}e caractère', {'n': at.first}),
    2 || 3 => tr('Majuscules : caractères {list}', {'list': at.join(', ')}),
    final n => tr('{n} majuscules', {'n': n}),
  };
}

/// A password, seen while it is typed (founder, 26 December 2026: « permet à celui qui le rempli de voir son mot de passe
/// tout le long »); the eye hides it. Under it, what was typed and how long it may be ([passwordNotes]). Its text is never
/// kept outside the field's controller.
class PasswordField extends StatefulWidget {
  const PasswordField({super.key, required this.controller, this.label, this.newPassword = false,
      this.hidden = false, this.readOnly = false, this.errorText, this.onSubmitted});
  final TextEditingController controller;
  /// The field’s name; « Mot de passe » when none is given.
  final String? label;
  /// A password being chosen (sign-up, reset): the phone's password manager may propose a strong one.
  final bool newPassword;
  /// Hidden until the eye is touched: the current password asked again before a change of the account.
  final bool hidden;
  final bool readOnly;
  final String? errorText;
  final ValueChanged<String>? onSubmitted;
  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> with WidgetsBindingObserver {
  /// What the eye was last asked; null until then.
  bool? _asked;
  bool _away = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Out of sight in the phone's list of recent apps (someone goes and reads a code in their e-mail). A browser tells it
  /// at every loss of focus: nothing is hidden there.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final away = !kIsWeb && state != AppLifecycleState.resumed;
    if (away != _away && mounted) setState(() => _away = away);
  }

  /// A phone that reads the screen aloud would say every letter: hidden there until the eye is touched.
  bool get _shown => _asked ?? !(widget.hidden || MediaQuery.accessibleNavigationOf(context));
  bool get _visible => _shown && !_away;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.controller,
    // Hidden, the field tells nobody around what it holds: its length only.
    builder: (context, typed, _) => TextField(
      key: ValueKey(widget.label ?? 'Mot de passe'),
      controller: widget.controller,
      readOnly: widget.readOnly,
      obscureText: !_visible,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      // An iPhone would turn « -- » or a straight quote into another character.
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      keyboardType: TextInputType.visiblePassword,
      textInputAction: TextInputAction.done,
      maxLength: passwordMax,
      autofillHints: [widget.newPassword ? AutofillHints.newPassword : AutofillHints.password],
      onSubmitted: widget.onSubmitted,
      decoration: InputDecoration(
        labelText: widget.label ?? tr('Mot de passe'),
        helperText: passwordNotes(_visible ? typed.text : '', choosing: widget.newPassword),
        helperMaxLines: 2,
        errorText: widget.errorText,
        errorMaxLines: 3,
        suffixIcon: IconButton(
          tooltip: _shown ? tr('Masquer le mot de passe') : tr('Afficher le mot de passe'),
          onPressed: () => setState(() => _asked = !_shown),
          icon: Icon(_shown ? Icons.visibility_off_outlined : Icons.visibility_outlined),
        ),
      ),
    ),
  );
}

/// The 6 digits of a code received by e-mail. [onChanged] receives every change; a caller checks the sixth digit.
class CodeField extends StatelessWidget {
  const CodeField({super.key, required this.controller, this.readOnly = false, this.errorText, this.onChanged,
      this.autofocus = true, this.label});
  final TextEditingController controller;
  final bool readOnly, autofocus;
  final String? errorText, label;
  final ValueChanged<String>? onChanged;
  @override
  Widget build(BuildContext context) => TextField(
    key: const ValueKey('code'),
    controller: controller,
    autofocus: autofocus,
    readOnly: readOnly,
    keyboardType: TextInputType.number,
    autofillHints: const [AutofillHints.oneTimeCode],
    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
    style: const TextStyle(fontSize: 30, letterSpacing: 14, fontWeight: FontWeight.w600),
    onChanged: onChanged,
    decoration: InputDecoration(labelText: label, hintText: '······', errorText: errorText, errorMaxLines: 3),
  );
}

/// « Renvoyer le code », usable 60 seconds after each code sent. [codeKey] changes with each new code and restarts the
/// wait. The wait counts timer ticks, not the phone's clock.
class ResendCodeButton extends StatefulWidget {
  const ResendCodeButton({super.key, required this.codeKey, required this.onResend, this.wait = 60});
  final Object? codeKey;
  final VoidCallback? onResend;
  final int wait;
  @override
  State<ResendCodeButton> createState() => _ResendCodeButtonState();
}

class _ResendCodeButtonState extends State<ResendCodeButton> {
  Timer? _ticker;
  late int _left;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(ResendCodeButton old) {
    super.didUpdateWidget(old);
    if (old.codeKey != widget.codeKey) _start();
  }

  void _start() {
    _ticker?.cancel();
    _left = widget.wait;
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return timer.cancel();
      setState(() => _left--);
      if (_left <= 0) timer.cancel();
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: _left > 0 ? null : widget.onResend,
    child: Text(_left > 0 ? tr('Renvoyer le code dans {_left} s', {'_left': _left}) : tr('Renvoyer le code')),
  );
}

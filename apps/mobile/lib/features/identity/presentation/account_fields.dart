import 'dart:async';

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

/// A password, hidden by default; the eye shows or hides it. Its text is never kept outside the field's controller.
class PasswordField extends StatefulWidget {
  const PasswordField({super.key, required this.controller, this.label, this.newPassword = false,
      this.readOnly = false, this.errorText, this.helperText, this.onSubmitted});
  final TextEditingController controller;
  /// The field’s name; « Mot de passe » when none is given.
  final String? label;
  /// A password being chosen (sign-up, reset): the phone's password manager may propose a strong one.
  final bool newPassword;
  final bool readOnly;
  final String? errorText, helperText;
  final ValueChanged<String>? onSubmitted;
  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _visible = false;
  @override
  Widget build(BuildContext context) => TextField(
    key: ValueKey(widget.label ?? 'Mot de passe'),
    controller: widget.controller,
    readOnly: widget.readOnly,
    obscureText: !_visible,
    autocorrect: false,
    enableSuggestions: false,
    keyboardType: TextInputType.visiblePassword,
    textInputAction: TextInputAction.done,
    maxLength: 128,
    autofillHints: [widget.newPassword ? AutofillHints.newPassword : AutofillHints.password],
    onSubmitted: widget.onSubmitted,
    decoration: InputDecoration(
      labelText: widget.label ?? tr('Mot de passe'),
      helperText: widget.helperText,
      errorText: widget.errorText,
      errorMaxLines: 3,
      counterText: '',
      suffixIcon: IconButton(
        tooltip: _visible ? tr('Masquer le mot de passe') : tr('Afficher le mot de passe'),
        onPressed: () => setState(() => _visible = !_visible),
        icon: Icon(_visible ? Icons.visibility_off_outlined : Icons.visibility_outlined),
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

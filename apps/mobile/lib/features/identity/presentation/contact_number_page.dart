import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/presentation/language_choice.dart';
import '../application/login_flow.dart';
import '../data/contact_number_models.dart';
import '../data/examiner_client.dart' show refusedSession;
import '../data/login_client.dart';
import '../data/login_models.dart';
import '../data/vehicle_photo_models.dart';
import 'account_fields.dart';
import 'invitation_code.dart' show openSession;

/// On the screen now: nothing else is asked over it.
bool get contactNumberOpen => _open > 0;
int _open = 0;

/// Opens the screen over the current one; what the server keeps once saved, null when the person put it off or went back.
/// [current]: what the account holds, to change it. [later]: « Plus tard » from the start. [back]: an arrow leaves it.
Future<ContactNumber?> askContactNumber(BuildContext context, LoginFlow login, {ContactNumber? current, bool later = false,
    bool back = true, bool autofocus = true}) =>
    Navigator.of(context).push<ContactNumber>(MaterialPageRoute<ContactNumber>(builder: (page) {
      // An answer that comes while the screen is already closing takes nothing else away.
      void leave([ContactNumber? saved]) { if (page.mounted && (ModalRoute.of(page)?.isCurrent ?? false)) Navigator.of(page).pop(saved); }
      return ContactNumberPage(login: login, current: current, later: later, autofocus: autofocus, onDone: leave,
          onBack: back ? leave : null);
    }));

/// Founder, 26 December 2026: « demande le numero actuel de préférence le numero whatsapp actif pour une eventuel relance ».
/// One number and whether WhatsApp answers on it. Whatever happens to the network, this screen never locks the app: an
/// outage brings « Plus tard ».
class ContactNumberPage extends StatefulWidget {
  const ContactNumberPage({super.key, required this.login, required this.onDone, this.current, this.later = false, this.onBack,
      this.autofocus = true});
  final LoginFlow login;
  /// What the account holds already, when it comes to change it.
  final ContactNumber? current;
  /// Saved, or null: put off.
  final void Function(ContactNumber? saved) onDone;
  final bool later, autofocus;
  final VoidCallback? onBack;
  @override
  State<ContactNumberPage> createState() => _ContactNumberPageState();
}

class _ContactNumberPageState extends State<ContactNumberPage> {
  late final _number = TextEditingController(text: switch (widget.current?.number) {
    final kept? => nationalContactNumber(kept), null => ''});
  late bool _whatsapp = widget.current?.whatsapp ?? true;
  bool _busy = false, _outage = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _open++;
  }

  @override
  void dispose() {
    _open--;
    _number.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final number = normalizeContactNumber(_number.text);
    setState(() => _error = number == null ? _wrong : null);
    if (number == null) return;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      final (session, client) = openSession(widget.login);
      final saved = await (widget.login.gateway as ContactNumberGateway).giveContactNumber(session, client, number, whatsapp: _whatsapp);
      if (mounted) widget.onDone(saved);
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() { _error = _reason(problem); _outage = _outage || problem.failure != PhotoFailure.invalid; });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String get _wrong => tr('Vérifie ce numéro. Au Cameroun : 9 chiffres, le premier est 6. Ailleurs : + puis l’indicatif du pays.');

  static String _reason(PhotoProblem problem) => switch (problem.failure) {
    PhotoFailure.invalid => _wrong,
    PhotoFailure.tooManyAttempts => tooManyRequestsText(problem.retryAfter, tr('Trop de changements aujourd’hui. Réessaie demain.')),
    PhotoFailure.unavailable => tr('Service indisponible. Réessaie plus tard.'),
    PhotoFailure.denied => refusedSession(),
    PhotoFailure.invalidResponse => tr('Réponse illisible. Réessaie.'),
    _ => tr('Pas de réponse. Réessaie.'),
  };

  /// +237 stands before what is typed until a country code is typed.
  static final _countryCode = RegExp(r'^[\s(]*(\+|0\s*0|2\s*3\s*7)');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final later = widget.later || _outage;
    // The phone's own « back » does what the screen offers; on the first screen of the app it leaves the app, as elsewhere.
    return PopScope(canPop: widget.onBack != null || later || (ModalRoute.of(context)?.isFirst ?? true), child: AccountStep(
      back: _busy ? null : widget.onBack,
      title: tr('Ton numéro WhatsApp'),
      field: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ValueListenableBuilder(valueListenable: _number, builder: (context, typed, _) => TextField(
          key: const Key('contact-number'),
          controller: _number,
          autofocus: widget.autofocus,
          readOnly: _busy,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.telephoneNumber],
          inputFormatters: [LengthLimitingTextInputFormatter(40)],
          style: const TextStyle(fontSize: 20),
          onChanged: (_) { if (_error != null) setState(() => _error = null); },
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(
            labelText: tr('Numéro de téléphone'),
            hintText: _countryCode.hasMatch(typed.text) ? null : tr('6XX XX XX XX'),
            prefixText: _countryCode.hasMatch(typed.text) ? null : '+237 ',
            floatingLabelBehavior: FloatingLabelBehavior.always,
            error: _error == null ? null : Semantics(liveRegion: true, child: Text(_error!,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.error))),
          ),
        )),
        const SizedBox(height: 12),
        Text(tr('Pour te joindre si ton inscription est bloquée, si tu as besoin d’aide ou pour savoir si tu es bien arrivé après une course. Seule l’équipe Ouimoon peut le voir.'),
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
        const SizedBox(height: 16),
        MergeSemantics(child: InkWell(
          key: const Key('contact-whatsapp'),
          onTap: _busy ? null : () => setState(() => _whatsapp = !_whatsapp),
          child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 56), child: Row(children: [
            Expanded(child: Text(tr('J’utilise WhatsApp sur ce numéro'), style: theme.textTheme.bodyLarge)),
            const SizedBox(width: 12),
            Switch(value: _whatsapp, onChanged: _busy ? null : (on) => setState(() => _whatsapp = on)),
          ])),
        )),
      ]),
      action: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        FilledButton(onPressed: _busy ? null : _save,
            child: BusyLabel(widget.current == null ? tr('Continuer') : tr('Enregistrer'), busy: _busy)),
        if (later) ...[
          const SizedBox(height: 8),
          TextButton(style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: _busy ? null : () => widget.onDone(null),
              child: Text(tr('Plus tard'))),
        ],
      ]),
    ));
  }
}

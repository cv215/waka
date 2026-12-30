import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models.dart' show EndDateEntry;

/// « 31/01/2030 ».
String frenchDay(DateTime day) => '${day.day.toString().padLeft(2, '0')}/${day.month.toString().padLeft(2, '0')}/${day.year}';

/// Digits only: the slashes write themselves.
class _DayFormatter extends TextInputFormatter {
  const _DayFormatter();
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    String digitsOf(String text) => text.replaceAll(RegExp(r'[^0-9]'), '');
    final all = digitsOf(newValue.text), digits = all.length > 8 ? all.substring(0, 8) : all;
    // The cursor stays after the same digit, even in the middle of a date being corrected.
    final end = newValue.selection.end;
    final before = end < 0 ? digits.length : digitsOf(newValue.text.substring(0, end)).length.clamp(0, digits.length);
    int place(int count) => count + (count > 2 ? 1 : 0) + (count > 4 ? 1 : 0);
    final text = [digits.substring(0, digits.length.clamp(0, 2)), if (digits.length > 2) digits.substring(2, digits.length.clamp(2, 4)),
      if (digits.length > 4) digits.substring(4)].join('/');
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: place(before)));
  }
}

/// The last day read on an identity document or a licence, typed by the examiner before accepting it (founder,
/// 16 December 2026): the one the driver typed is shown to compare, never copied.
class EndDateField extends StatefulWidget {
  const EndDateField({super.key, required this.entry, required this.driver, required this.onChanged});
  final EndDateEntry entry;
  final DateTime? driver;
  final VoidCallback onChanged;
  @override
  State<EndDateField> createState() => _EndDateFieldState();
}

class _EndDateFieldState extends State<EndDateField> {
  late final _text = TextEditingController(text: widget.entry.text);
  EndDateEntry get entry => widget.entry;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _change(VoidCallback change) {
    setState(change);
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final driver = widget.driver, small = Theme.of(context).textTheme.bodySmall;
    final other = entry.wire != null && (entry.none ? driver != null : driver != entry.day);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 8),
      ConstrainedBox(constraints: const BoxConstraints(maxWidth: 360), child: TextField(
        controller: _text,
        enabled: !entry.none,
        keyboardType: TextInputType.number,
        inputFormatters: const [_DayFormatter()],
        onChanged: (value) => _change(() => entry.text = value),
        decoration: InputDecoration(labelText: 'Date de fin lue sur la pièce', hintText: 'JJ/MM/AAAA', helperMaxLines: 3, errorMaxLines: 3,
            helperText: driver == null ? 'Le chauffeur n’a écrit aucune date.' : 'Le chauffeur a écrit ${frenchDay(driver)}.',
            errorText: entry.problem),
      )),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: entry.none,
        onChanged: (value) => _change(() => entry.none = value ?? false),
        title: const Text('Aucune date de fin sur la pièce'),
        subtitle: const Text('Certains anciens permis. Regarde le recto et le verso.'),
      ),
      if (other) Semantics(liveRegion: true, child: Text(driver == null
          ? 'La date que tu as lue sera enregistrée.'
          : entry.none ? 'Le chauffeur avait écrit ${frenchDay(driver)} : elle sera effacée.'
          : 'Différente de celle du chauffeur : c’est la tienne qui sera gardée.', style: small)),
    ]);
  }
}

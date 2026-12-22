import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../data/account_email_models.dart';
import '../data/login_models.dart';

/// Under an address being typed: the address probably meant when its domain looks mistyped, taken with one touch. Never a
/// refusal, and nothing while the address looks right.
class AddressSuggestion extends StatelessWidget {
  const AddressSuggestion({super.key, required this.controller, this.enabled = true, this.gap = 16});
  final TextEditingController controller;
  final bool enabled;

  /// The space before the next field, which the proposal takes when there is one.
  final double gap;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<TextEditingValue>(valueListenable: controller, builder: (context, typed, _) {
    final meant = suggestedAddress(typed.text);
    if (meant == null) return SizedBox(height: gap);
    return Semantics(liveRegion: true, child: Align(alignment: Alignment.centerLeft, child: TextButton.icon(
      onPressed: enabled ? () => useAddress(controller, meant) : null,
      icon: const Icon(Icons.auto_fix_high_outlined),
      label: Text(tr('Utiliser {address} ?', {'address': meant})),
    )));
  });
}

void useAddress(TextEditingController controller, String address) =>
    controller.value = TextEditingValue(text: address, selection: TextSelection.collapsed(offset: address.length));

/// The address in clear while it is typed, seen on the same screen as the button that uses it; [before] is there until the
/// address is complete. Two lines in the place of the usual sentence: the button is not pushed off a small screen.
class AddressInClear extends StatelessWidget {
  const AddressInClear({super.key, required this.controller, required this.label, required this.before});
  final TextEditingController controller;
  final String label, before;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<TextEditingValue>(valueListenable: controller, builder: (context, typed, _) {
    final style = Theme.of(context).textTheme.bodyLarge;
    if (!isEmailAddress(typed.text)) return Text(before, style: style);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(label, style: style),
      Text(typed.text.trim(), key: const ValueKey('address-in-clear'), style: style?.copyWith(fontWeight: FontWeight.w700)),
    ]);
  });
}

/// The address looks mistyped and is about to be used: asked once, both answers go on. Null: neither, the person goes back.
Future<String?> chooseAddress(BuildContext context, String typed) async {
  final meant = suggestedAddress(typed);
  if (meant == null) return typed;
  return showDialog<String>(context: context, builder: (context) => AlertDialog(
    scrollable: true,
    title: Text(tr('C’est bien ton adresse ?')),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(tr('Tu as écrit :')),
      Text(typed.trim(), style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 12),
      Text(tr('Tu voulais peut-être dire :')),
      Text(meant, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, typed), child: Text(tr('Garder mon adresse'))),
      FilledButton(onPressed: () => Navigator.pop(context, meant), child: Text(tr('Corriger'))),
    ],
  ));
}

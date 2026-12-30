import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/ouimoon_glass.dart';
import '../application/new_version.dart';

/// « Nouvelle version d'Ouimoon · Mettre à jour » (founder, 17 December 2026). Takes no room at all the rest of the time.
class NewVersionBar extends StatefulWidget {
  const NewVersionBar({super.key, this.padding = EdgeInsets.zero});
  final EdgeInsets padding;
  @override
  State<NewVersionBar> createState() => _NewVersionBarState();
}

class _NewVersionBarState extends State<NewVersionBar> {
  final _version = newVersion;
  bool _opening = false, _unreached = false;

  Future<void> _open() async {
    setState(() { _opening = true; _unreached = false; });
    final opened = await _version.open();
    // Opened: the page is leaving, the button stays as it is.
    if (mounted && !opened) setState(() { _opening = false; _unreached = true; });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: _version, builder: (context, _) {
    if (!_version.offered) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    // As wide as the page at most, as « Où vas-tu ? » on a phone lying down or a computer.
    return Padding(padding: widget.padding, child: Center(heightFactor: 1, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 608), child: OuimoonGlass(
      radius: 22,
      // The grey of « Où vas-tu ? »: on the black page of the night, the plain surface had no edge at all.
      child: ColoredBox(color: scheme.surfaceContainerHigh, child: Padding(padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
          child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.4, child: Material(type: MaterialType.transparency,
          child: LayoutBuilder(builder: (context, space) => Row(children: [
        Expanded(child: Semantics(liveRegion: true, child: Text(
            _unreached ? tr('Pas de connexion. Réessaie dans un instant.') : tr('Nouvelle version d’Ouimoon'),
            style: TextStyle(fontSize: 14, height: 1.25, fontWeight: FontWeight.w600, color: scheme.onSurface)))),
        const SizedBox(width: 10),
        // On the narrowest phones the word is made a little smaller, never cut.
        ConstrainedBox(constraints: BoxConstraints(maxWidth: space.maxWidth * 0.6), child: FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48), padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
          onPressed: _opening ? null : _open,
          child: FittedBox(fit: BoxFit.scaleDown, child: Text(_opening ? tr('Un instant…') : tr('Mettre à jour'), maxLines: 1, softWrap: false)),
        )),
      ])))))),
    ))));
  });
}

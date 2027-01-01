import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../identity/data/driver_application_models.dart';
import '../../identity/data/vehicle_photo_models.dart';

/// The parts of the driver's file (K94): a short header, one photo per screen, one line per step before the sending.

/// « Étape 2 sur 4 » and its bar. Without [step], the last look before the sending: the whole bar is full.
class FileProgress extends StatelessWidget {
  const FileProgress({super.key, required this.count, this.step, this.done, this.text});
  final int count;
  final int? step;
  /// Elsewhere than on a step: how many are finished, with its own words.
  final int? done;
  final String? text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final full = done ?? (step == null ? count : step! + 1);
    final text = this.text ?? (step == null ? tr('Dernière vérification') : tr('Étape {v1} sur {v2}', {'v1': step! + 1, 'v2': count}));
    final words = Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600));
    final bar = Row(children: [
      for (var i = 0; i < count; i++) ...[
        if (i > 0) const SizedBox(width: 4),
        Expanded(child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220),
          height: 5,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(3), color: i < full ? scheme.primary : scheme.outlineVariant),
        )),
      ],
    ]);
    // Side by side where both have room; the words above the bar on a small phone or with a larger text.
    return Semantics(label: text, container: true, child: ExcludeSemantics(child: LayoutBuilder(builder: (context, box) =>
        box.maxWidth < 300 || MediaQuery.textScalerOf(context).scale(14) > 17
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [words, const SizedBox(height: 8), bar])
            : Row(children: [words, const SizedBox(width: 14), Expanded(child: bar)]))));
  }
}

/// The title of a screen and the one sentence it needs.
class FileTitle extends StatelessWidget {
  const FileTitle(this.title, {super.key, this.text});
  final String title;
  final String? text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text(title, style: theme.textTheme.headlineSmall)),
      if (text != null) ...[
        const SizedBox(height: 6),
        Text(text!, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    ]);
  }
}

/// A refusal or something to redo: an icon with the words, never the colour alone.
class FileAlert extends StatelessWidget {
  const FileAlert(this.text, {super.key, this.action, this.onAction});
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    return Semantics(liveRegion: true, child: Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(OuimoonRadius.medium),
          color: scheme.error.withValues(alpha: 0.08)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.error_outline, size: 22, color: scheme.error),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(text, style: theme.textTheme.bodyLarge),
          if (action != null) TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(48, 48), alignment: Alignment.centerLeft),
              onPressed: onAction, child: Text(action!)),
        ])),
      ]),
    ));
  }
}

/// Where the image of one piece stands.
enum PieceState { missing, sending, received, failed, toCorrect }

/// The big frame of one photo: empty, it shows what to photograph; then the photo itself, and whether it has arrived.
/// Touching it takes the photo.
class PieceFrame extends StatelessWidget {
  const PieceFrame({super.key, required this.icon, required this.hint, required this.state, this.shot, this.onTap, this.small = false});
  final IconData icon;
  /// What must be readable on it, in a few words.
  final String hint;
  final PieceState state;
  final Uint8List? shot;
  final VoidCallback? onTap;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final given = state == PieceState.received || state == PieceState.sending;
    final image = shot;
    return Semantics(
      button: onTap != null,
      label: '$hint. ${_words(state)}',
      child: ExcludeSemantics(child: Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(OuimoonRadius.large),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: AspectRatio(aspectRatio: small ? 1.25 : 1.5, child: Stack(fit: StackFit.expand, children: [
          if (image != null)
            Image.memory(image, fit: BoxFit.cover, cacheWidth: small ? 480 : 1000, gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink())
          else ...[
            if (!small) CustomPaint(painter: _Corners(scheme.onSurfaceVariant)),
            // A very large text shrinks to the frame rather than running over it; the same words are said above it.
            Padding(padding: EdgeInsets.all(small ? 10 : 30), child: LayoutBuilder(builder: (context, box) => FittedBox(fit: BoxFit.scaleDown,
                child: SizedBox(width: box.maxWidth, child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(given ? Icons.check_circle : icon, size: small ? 30 : 56, color: given ? successColor(scheme) : scheme.onSurfaceVariant),
              SizedBox(height: small ? 4 : 10),
              Text(hint, textAlign: TextAlign.center, maxLines: small ? 2 : 3, overflow: TextOverflow.ellipsis,
                  style: small ? theme.textTheme.bodyMedium : theme.textTheme.bodyLarge),
            ]))))),
          ],
          if (state != PieceState.missing) Positioned(left: small ? 6 : 12, bottom: small ? 6 : 12, right: small ? 6 : 12,
              child: Align(alignment: Alignment.bottomLeft, child: _Badge(state, small: small))),
        ]))),
      )),
    );
  }

  static String _words(PieceState state) => switch (state) {
    PieceState.missing => tr('À photographier'),
    PieceState.sending => tr('Envoi en cours…'),
    PieceState.received => tr('Reçue'),
    PieceState.failed => tr('Pas envoyée'),
    PieceState.toCorrect => tr('À refaire'),
  };
}

class _Badge extends StatelessWidget {
  const _Badge(this.state, {required this.small});
  final PieceState state;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final wrong = state == PieceState.failed || state == PieceState.toCorrect;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: small ? 8 : 12, vertical: small ? 4 : 7),
      decoration: BoxDecoration(color: scheme.surface, borderRadius: BorderRadius.circular(OuimoonRadius.small)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (state == PieceState.sending) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
        else Icon(wrong ? Icons.error_outline : Icons.check_circle, size: 18, color: wrong ? scheme.error : successColor(scheme)),
        const SizedBox(width: 6),
        Flexible(child: Text(PieceFrame._words(state), maxLines: 1, overflow: TextOverflow.ellipsis,
            style: (small ? theme.textTheme.bodySmall : theme.textTheme.bodyMedium)?.copyWith(fontWeight: FontWeight.w600))),
      ]),
    );
  }
}

/// The four corners of a viewfinder: this frame is for a photo.
class _Corners extends CustomPainter {
  const _Corners(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 18.0, arm = 26.0, bend = 10.0;
    final paint = Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 2.5..strokeCap = StrokeCap.round;
    for (final (sx, sy) in const [(1.0, 1.0), (-1.0, 1.0), (1.0, -1.0), (-1.0, -1.0)]) {
      final x = sx > 0 ? inset : size.width - inset, y = sy > 0 ? inset : size.height - inset;
      canvas.drawPath(Path()
        ..moveTo(x, y + sy * arm)
        ..lineTo(x, y + sy * bend)
        ..quadraticBezierTo(x, y, x + sx * bend, y)
        ..lineTo(x + sx * arm, y), paint);
    }
  }

  @override
  bool shouldRepaint(_Corners old) => old.color != color;
}

/// One step on the last screen (or one thing left once the file is sent): what it holds, touched to open it again.
class FileRow extends StatelessWidget {
  const FileRow({super.key, required this.title, required this.text, required this.done, this.wrong = false, this.busy = false, this.onTap});
  final String title, text;
  final bool done, wrong, busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    return Material(color: Colors.transparent, child: InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: scheme.outlineVariant))),
        child: Row(children: [
          if (busy) const Padding(padding: EdgeInsets.all(2), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5)))
          else Icon(wrong ? Icons.error_outline : done ? Icons.check_circle : Icons.radio_button_unchecked, size: 24,
              color: wrong ? scheme.error : done ? successColor(scheme) : scheme.onSurfaceVariant),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 2),
            Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: wrong ? scheme.error : scheme.onSurfaceVariant)),
          ])),
          if (onTap != null) Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
        ]),
      ),
    ));
  }
}

/// The colours most cars wear, in the French word every client's screen shows; « Autre » opens a field.
const carColors = [('Blanc', Color(0xFFFFFFFF)), ('Noir', Color(0xFF111111)), ('Gris', Color(0xFF9A9A9A)), ('Jaune', Color(0xFFF5C518)),
    ('Rouge', Color(0xFFC62828)), ('Bleu', Color(0xFF1F4FA8)), ('Vert', Color(0xFF2E7D32))];

String _colorWord(String color) => switch (color) {
  'Blanc' => tr('Blanc'),
  'Noir' => tr('Noir'),
  'Gris' => tr('Gris'),
  'Jaune' => tr('Jaune'),
  'Rouge' => tr('Rouge'),
  'Bleu' => tr('Bleu'),
  _ => tr('Vert'),
};

/// One touch for the colour. A colour already written another way (« Blanche ») stays as it is, in the field.
class ColorChoice extends StatefulWidget {
  const ColorChoice({super.key, required this.controller, required this.onChanged, this.error});
  final TextEditingController controller;
  final VoidCallback onChanged;
  final String? error;

  @override
  State<ColorChoice> createState() => _ColorChoiceState();
}

class _ColorChoiceState extends State<ColorChoice> {
  bool _typing = false;
  bool get _other => _typing || (widget.controller.text.isNotEmpty && !carColors.any((c) => c.$1 == widget.controller.text));

  void _choose(String value, {required bool typing}) {
    setState(() => _typing = typing);
    widget.controller.text = value;
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    Widget chip(String text, bool selected, VoidCallback onTap, [Color? dot]) => ChoiceChip(
      showCheckmark: false,
      selected: selected,
      onSelected: (_) => onTap(),
      materialTapTargetSize: MaterialTapTargetSize.padded,
      avatar: dot == null ? null : Container(decoration: BoxDecoration(color: dot, shape: BoxShape.circle,
          border: Border.all(color: scheme.outline))),
      // Chosen, it fills like the number of seats below: seen at once, in every theme.
      selectedColor: scheme.primary,
      label: Text(text, style: TextStyle(color: selected ? scheme.onPrimary : scheme.onSurface)),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('Couleur'), style: theme.textTheme.titleSmall),
      const SizedBox(height: 4),
      Wrap(spacing: 8, children: [
        for (final (name, dot) in carColors)
          chip(_colorWord(name), !_other && widget.controller.text == name, () => _choose(name, typing: false), dot),
        chip(tr('Autre'), _other, () => _choose(_other ? widget.controller.text : '', typing: true)),
      ]),
      if (_other) Padding(padding: const EdgeInsets.only(top: 6), child: TextField(
          controller: widget.controller, maxLength: 40, onChanged: (_) => widget.onChanged(),
          decoration: InputDecoration(labelText: tr('Quelle couleur ?'), counterText: ''))),
      if (widget.error != null) FieldError(widget.error!),
    ]);
  }
}

/// What a car of four or five seats takes in town, told where the number is chosen; null for a smaller one.
String? townSeats(String seats) => switch (seats) {
  '5' => tr('En ville, le partagé prend 3 passagers au plus, et un VIP un groupe de 4. La cinquième place sert aux voyages.'),
  '4' => tr('En ville, le partagé prend 3 passagers au plus, et un VIP un groupe de 4.'),
  _ => null,
};

/// The seats offered to clients: one touch, 1 to 5.
class SeatsChoice extends StatelessWidget {
  const SeatsChoice({super.key, required this.controller, required this.onChanged, this.error});
  final TextEditingController controller;
  final VoidCallback onChanged;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('Places pour les clients, sans compter la tienne'), style: theme.textTheme.titleSmall),
      const SizedBox(height: 8),
      Row(children: [
        for (var n = 1; n <= maxWakaPassengers; n++) ...[
          if (n > 1) const SizedBox(width: 8),
          Expanded(child: Semantics(
            button: true, selected: controller.text == '$n', label: n == 1 ? tr('1 place') : tr('{v1} places', {'v1': n}),
            child: ExcludeSemantics(child: Material(
              color: controller.text == '$n' ? scheme.primary : scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(OuimoonRadius.small),
              clipBehavior: Clip.antiAlias,
              child: InkWell(key: Key('places-$n'), onTap: () { controller.text = '$n'; onChanged(); },
                child: SizedBox(height: 52, child: Center(child: Text('$n', style: theme.textTheme.titleMedium?.copyWith(
                    color: controller.text == '$n' ? scheme.onPrimary : scheme.onSurface))))),
            )),
          )),
        ],
      ]),
      // K93, K107: a ride in town never takes five, and four only in VIP.
      if (error == null) if (townSeats(controller.text) case final limit?)
        Padding(padding: const EdgeInsets.only(top: 6, left: 2), child: Text(limit, style: theme.textTheme.bodySmall)),
      if (error != null) FieldError(error!),
    ]);
  }
}

class FieldError extends StatelessWidget {
  const FieldError(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 6, left: 2), child: Text(text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)));
}

/// The makes seen most on the roads here, and their usual models: a few letters are enough. Anything else is typed.
const carMakes = <String, List<String>>{
  'Toyota': ['Corolla', 'Yaris', 'Carina', 'Avensis', 'Camry', 'Starlet', 'RAV4', 'Hilux', 'Prado', 'Highlander', 'Venza', 'Matrix'],
  'Hyundai': ['Accent', 'Elantra', 'i10', 'i20', 'Tucson', 'Santa Fe', 'Creta'],
  'Kia': ['Picanto', 'Rio', 'Cerato', 'Sportage', 'Sorento'],
  'Mercedes': ['C 180', 'C 200', 'C 220', 'E 200', 'E 220', '190'],
  'Nissan': ['Almera', 'Primera', 'Sunny', 'Micra', 'Qashqai', 'X-Trail'],
  'Peugeot': ['206', '207', '208', '301', '307', '308', '406', '407'],
  'Renault': ['Clio', 'Logan', 'Duster', 'Mégane', 'Symbol'],
  'Honda': ['Civic', 'Accord', 'CR-V', 'Fit'],
  'Volkswagen': ['Golf', 'Passat', 'Polo', 'Jetta'],
  'Suzuki': ['Alto', 'Swift', 'Dzire', 'Vitara'],
  'Mazda': ['323', '626', '3', '6', 'CX-5'],
  'Mitsubishi': ['Lancer', 'Pajero', 'Carisma'],
  'Ford': ['Focus', 'Fiesta', 'Escape'],
  'Opel': ['Astra', 'Corsa', 'Vectra'],
  'BMW': ['318', '320', 'X3', 'X5'],
  'Lexus': ['RX 300', 'RX 330', 'ES 300'],
};

/// A field that proposes while one types.
class SuggestedField extends StatefulWidget {
  const SuggestedField({super.key, required this.controller, required this.options, required this.decoration, required this.onChanged});
  final TextEditingController controller;
  final List<String> Function() options;
  final InputDecoration decoration;
  final VoidCallback onChanged;

  @override
  State<SuggestedField> createState() => _SuggestedFieldState();
}

class _SuggestedFieldState extends State<SuggestedField> {
  final _focus = FocusNode();
  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) => RawAutocomplete<String>(
    textEditingController: widget.controller,
    focusNode: _focus,
    optionsBuilder: (typed) {
      final start = typed.text.trim().toLowerCase();
      final found = widget.options().where((o) => o.toLowerCase().startsWith(start)).toList();
      return found.length == 1 && found.single.toLowerCase() == start ? const [] : found;
    },
    onSelected: (_) => widget.onChanged(),
    fieldViewBuilder: (context, controller, focus, submit) => TextField(controller: controller, focusNode: focus, maxLength: 40,
        textCapitalization: TextCapitalization.words, textInputAction: TextInputAction.next,
        onChanged: (_) => widget.onChanged(), decoration: widget.decoration),
    optionsViewBuilder: (context, choose, options) => Align(alignment: Alignment.topLeft, child: Material(
      elevation: 6, borderRadius: BorderRadius.circular(OuimoonRadius.medium), clipBehavior: Clip.antiAlias,
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: ConstrainedBox(constraints: BoxConstraints(maxHeight: 216, maxWidth: box.maxWidth), child: ListView(
        padding: EdgeInsets.zero, shrinkWrap: true,
        children: [for (final o in options) ListTile(title: Text(o), minTileHeight: 48, onTap: () => choose(o))],
      )),
    )),
  ));
}

/// Why an image did not go through, in words, beside the image concerned.
String pieceRefusal(PhotoFailure failure, {required bool document}) => switch (failure) {
  PhotoFailure.denied => tr('La session est refusée. Reconnecte-toi.'),
  PhotoFailure.notFound => tr('Ce dossier n’est pas accessible.'),
  PhotoFailure.rejectedFile => document
      ? tr('Cette image a été refusée : photographie le document en entier, net et lisible (JPEG ou PNG).')
      : tr('Cette photo a été refusée : utilise une photo JPEG ou PNG nette, d’au moins 320 × 240 pixels.'),
  PhotoFailure.keyReused => tr('Cette demande ne correspond plus au serveur. Choisis la photo à nouveau.'),
  PhotoFailure.notEditable => document
      ? tr('Cette pièce ne peut pas être changée maintenant : elle est déjà acceptée et valable, un agent la regarde, ou le dossier est fermé.')
      : tr('Cette photo ne peut pas être changée maintenant : un agent la regarde, ou le dossier est fermé.'),
  PhotoFailure.tooLarge => tr('La photo dépasse 10 Mo. Choisis une photo plus légère.'),
  PhotoFailure.unsupported => tr('Format non accepté : seules les photos JPEG ou PNG sont possibles.'),
  PhotoFailure.unavailable => tr('L’envoi des photos est momentanément indisponible. Réessaie plus tard.'),
  PhotoFailure.uncertain => tr('Le réseau a coupé. Ta photo est gardée ici : réessaie.'),
  PhotoFailure.invalidResponse => tr('La réponse n’a pas pu être vérifiée. Réessaie ou relis l’état des photos.'),
  PhotoFailure.notApplicable => tr('Cette pièce n’est pas demandée pour ta situation.'),
  PhotoFailure.registrationRequired => tr('Écris d’abord l’immatriculation de ta voiture : cette pièce s’y rattache.'),
  PhotoFailure.expired => tr('La date de fin de validité est déjà passée : il faut une pièce en cours de validité.'),
  _ => tr('Cette action n’est pas possible maintenant.'),
};

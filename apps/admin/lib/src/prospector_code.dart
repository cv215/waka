import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'admin_theme.dart';
import 'qr_square.dart';

/// The site with the prospector's code already in the box: the driver's one, or the client's one (K119).
String commercialLink(String code, {bool client = false}) =>
    client ? 'https://ouimoon.com/inscription?c=$code' : 'https://chauffeur.ouimoon.com/?c=$code';

/// A prospector's code: one QR for a driver, one for a client, the code in large letters, and the link to copy.
class ProspectorCode extends StatefulWidget {
  const ProspectorCode({super.key, required this.code, required this.name, this.size = 220});
  final String code, name;
  final double size;
  @override
  State<ProspectorCode> createState() => _ProspectorCodeState();
}

class _ProspectorCodeState extends State<ProspectorCode> {
  bool _client = false, _copied = false, _refused = false;

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: commercialLink(widget.code, client: _client)));
      if (mounted) setState(() { _copied = true; _refused = false; });
    } on Object {
      if (mounted) setState(() { _copied = false; _refused = true; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, link = commercialLink(widget.code, client: _client);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      // On the narrowest phones (280), smaller rather than « Chauffe / ur ».
      FittedBox(fit: BoxFit.scaleDown, child: SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: false, label: Text('Chauffeur'), icon: Icon(Icons.local_taxi_outlined)),
          ButtonSegment(value: true, label: Text('Client'), icon: Icon(Icons.person_outline)),
        ],
        selected: {_client},
        onSelectionChanged: (value) => setState(() { _client = value.first; _copied = _refused = false; }),
      )),
      const SizedBox(height: 14),
      Semantics(label: 'QR code de ${widget.name} pour ${_client ? 'un client' : 'un chauffeur'}', image: true,
          child: ClipRRect(borderRadius: AdminRadii.tile, child: QrSquare(key: ValueKey(link), data: link, size: widget.size))),
      const SizedBox(height: 12),
      SelectableText(widget.code, textAlign: TextAlign.center, style: text.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 4)),
      const SizedBox(height: 4),
      Text(_client ? 'Le client scanne, puis crée son compte.' : 'Le chauffeur scanne, puis commence son dossier.', textAlign: TextAlign.center, style: text.bodySmall),
      const SizedBox(height: 10),
      OutlinedButton.icon(onPressed: _copy, icon: Icon(_copied ? Icons.check : Icons.copy, size: 18), label: Text(_copied ? 'Lien copié' : 'Copier le lien')),
      if (_refused) Padding(padding: const EdgeInsets.only(top: 8), child: SelectableText(link, textAlign: TextAlign.center)),
    ]);
  }
}

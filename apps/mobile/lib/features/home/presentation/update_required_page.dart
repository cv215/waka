import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

import '../../../core/app_build.dart';
import '../../../core/app_variant.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_logo.dart';
import '../../rides/presentation/navigation_links.dart';
import '../application/app_controls.dart';
import '../application/new_version.dart';

/// « Mets à jour Ouimoon » (founder, 21 December 2026): the installed Android app is older than the build the
/// administration asks for. It covers everything, but never while a ride, a search or a driver online would be
/// disturbed. The website updates itself (NewVersionBar): nothing there.
class UpdateGate extends StatefulWidget {
  const UpdateGate({super.key, required this.child, this.open = openExternally, this.android});
  final Widget child;
  final OpenLink open;
  /// Null: the phone itself says; tests choose.
  final bool? android;
  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends State<UpdateGate> {
  bool _unopened = false;
  /// A ride found under way at the opening is finished first: until the app is closed.
  bool _letIn = false;

  bool get _android => widget.android ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  Future<void> _open() async {
    setState(() => _unopened = false);
    final opened = await widget.open(Uri.parse(appVariant == AppVariant.driver ? driverAppStoreLink : clientAppStoreLink));
    if (mounted && !opened) setState(() => _unopened = true);
  }

  @override
  Widget build(BuildContext context) => !_android ? widget.child : ListenableBuilder(
    listenable: Listenable.merge([appControls, newVersion]),
    child: widget.child,
    builder: (context, child) {
      final needed = !_letIn && appControls.view.minimumBuild > appBuild && newVersion.quiet;
      return Stack(fit: StackFit.expand, children: [
        // Kept as it is behind, but out of reach of a finger, the keyboard and a screen reader.
        ExcludeSemantics(excluding: needed, child: ExcludeFocus(excluding: needed, child: child!)),
        if (needed) _page(context),
      ]);
    },
  );

  Widget _page(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(body: SafeArea(child: LayoutBuilder(builder: (context, box) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
      child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 480, minHeight: (box.maxHeight - 56).clamp(0, double.infinity)),
        child: IntrinsicHeight(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Align(alignment: Alignment.centerLeft, child: WakaInfinityMark()),
          const SizedBox(height: 40),
          Semantics(header: true, child: Text(tr('Mets à jour Ouimoon'),
              style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700))),
          const SizedBox(height: 8),
          Text(tr('Cette version ne marche plus. La mise à jour est gratuite et ton compte reste connecté.'), style: theme.textTheme.bodyLarge),
          if (_unopened) Padding(padding: const EdgeInsets.only(top: 16), child: Semantics(liveRegion: true, child: Text(
              tr('Le Play Store ne s’ouvre pas. Ouvre-le toi-même et cherche « Ouimoon ».'), style: TextStyle(color: theme.colorScheme.error)))),
          const Spacer(),
          const SizedBox(height: 32),
          FilledButton(onPressed: _open, child: Text(tr('Mettre à jour'))),
          const SizedBox(height: 8),
          TextButton(onPressed: () => setState(() => _letIn = true), child: Text(tr('J’ai une course en cours'))),
        ])),
      )),
    ))));
  }
}

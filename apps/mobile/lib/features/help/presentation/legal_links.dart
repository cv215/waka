import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../core/config/local_api_configuration.dart';
import '../../../core/presentation/language_choice.dart';
import '../../rides/presentation/navigation_links.dart';

/// The site's own pages, the same for the apps and the website.
enum LegalPage {
  terms('/conditions.html'),
  privacy('/confidentialite.html'),
  /// One short video per feature (founder, 30 December 2026: « Aussi dans l’application »). Added to the website without a
  /// new version of the app.
  videos('/comment-ca-marche.html');

  const LegalPage(this.path);
  final String path;
}

/// On the server this app talks to; ouimoon.com for a build without one.
Uri legalPage(LegalPage page, {Uri? base}) {
  final server = base ?? LocalApiConfiguration.fromDefines().baseUri;
  return (server != null && server.scheme == 'https' ? server : Uri.https('ouimoon.com')).resolve(page.path);
}

/// Opens a page in the browser; tests replace it and put it back.
OpenLink openLegalLink = openExternally;
void resetLegalLink() => openLegalLink = openExternally;

Future<void> showLegalPage(BuildContext context, LegalPage page) async {
  final link = legalPage(page);
  if (await openLegalLink(link) || !context.mounted) return;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(
      tr('La page ne s’ouvre pas. Elle est sur {address}.', {'address': '${link.host}${link.path}'}))));
}

/// Founder, 21 December 2026: who creates an account is told the age asked and what they accept, just before the button.
/// One short sentence with its two links, so that the button stays on the screen of a small phone.
class AcceptedTerms extends StatefulWidget {
  const AcceptedTerms({super.key});
  @override
  State<AcceptedTerms> createState() => _AcceptedTermsState();
}

class _AcceptedTermsState extends State<AcceptedTerms> {
  late final _links = {
    'terms': (LegalPage.terms, TapGestureRecognizer()..onTap = () => showLegalPage(context, LegalPage.terms)),
    'privacy': (LegalPage.privacy, TapGestureRecognizer()..onTap = () => showLegalPage(context, LegalPage.privacy)),
  };

  @override
  void dispose() {
    for (final (_, touch) in _links.values) { touch.dispose(); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final labels = {'terms': tr('conditions d’utilisation'), 'privacy': tr('règles de confidentialité')};
    final sentence = tr('En créant ton compte, tu confirmes avoir 18 ans ou plus et tu acceptes les {terms} et les {privacy}.');
    final parts = <InlineSpan>[];
    sentence.splitMapJoin(RegExp(r'\{(terms|privacy)\}'),
      onMatch: (match) {
        final name = match[1]!;
        parts.add(TextSpan(text: labels[name], recognizer: _links[name]!.$2, style: TextStyle(color: theme.colorScheme.onSurface,
            fontWeight: FontWeight.w600, decoration: TextDecoration.underline)));
        return '';
      },
      onNonMatch: (text) { parts.add(TextSpan(text: text)); return ''; });
    return Text.rich(TextSpan(children: parts), textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.5));
  }
}

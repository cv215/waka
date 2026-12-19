/// Links opened outside the app (an e-mail to the assistance). The driver no longer leaves Ouimoon to be guided
/// (founder, 19 December 2026: no Waze, no Google Maps).
library;

import 'package:url_launcher/url_launcher.dart';

/// Opens a link outside the app; tests replace it.
typedef OpenLink = Future<bool> Function(Uri link);

Future<bool> openExternally(Uri link) async {
  try {
    return await launchUrl(link, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false; // no app for this link: the page says so
  }
}

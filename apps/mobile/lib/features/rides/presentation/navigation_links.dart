/// Opens a link in the phone's own app (e-mail, browser). Since 20 December 2026 no maps app is offered to the driver
/// (founder: « faut enlever l'option google map et l'option waze que ma map »): the Ouimoon map guides him.
library;

import 'package:url_launcher/url_launcher.dart';

/// Opens a link in the phone's own app; tests replace it.
typedef OpenLink = Future<bool> Function(Uri link);

Future<bool> openExternally(Uri link) async {
  try {
    return await launchUrl(link, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false; // no app for this link: the page says so
  }
}

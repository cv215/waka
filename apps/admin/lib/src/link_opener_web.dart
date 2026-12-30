import 'package:web/web.dart' as web;

/// Opens WhatsApp in a new tab, which learns nothing of the administration (no opener, no referrer), or hands a « tel: »
/// link to the telephone. Only those two: any other address is ignored.
void openLink(String url, {required bool newTab}) {
  if (!url.startsWith('https://wa.me/') && !url.startsWith('tel:+')) return;
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..rel = 'noopener noreferrer';
  if (newTab) anchor.target = '_blank';
  anchor.style.display = 'none';
  web.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
}

import 'browser_location_base.dart';

Future<(BrowserFix, double, double)> readBrowserPosition({Duration timeout = const Duration(seconds: 10), bool precise = true, double? within}) async =>
    (BrowserFix.notFound, 0.0, 0.0);
Future<String?> browserLocationState() async => null;
BrowserDevice get browserDevice => BrowserDevice.computer;
WebBrowser get webBrowser => WebBrowser.other;
void reloadPage() {}

/// Only a browser is asked.
bool get browserReadsQr => false;

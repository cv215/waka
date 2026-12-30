import 'package:http/browser_client.dart';
import 'package:http/http.dart' as http;

/// The trusted-device routes only: the browser sends and keeps their HttpOnly cookie, which the page never reads.
/// Every other call goes through a client without credentials.
http.Client? deviceClient() => BrowserClient()..withCredentials = true;

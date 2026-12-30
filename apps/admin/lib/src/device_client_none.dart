import 'package:http/http.dart' as http;

/// Outside a browser there is no cookie to keep: the trusted device is a browser feature only.
http.Client? deviceClient() => null;

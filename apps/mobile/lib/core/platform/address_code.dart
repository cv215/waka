// What the address of the website may carry: a code (?c=…, the commercial's of his QR code or the sponsor's of the link he
// shares) and the direct way to the sign-up (/inscription). On the website only.
export 'address_code_io.dart' if (dart.library.js_interop) 'address_code_web.dart';

/// The address that opens the sign-up at once (founder, 31 December 2026). A capital or a final slash changes nothing.
const signUpPath = '/inscription';
bool isSignUpPath(String path) {
  final low = path.toLowerCase();
  return low == signUpPath || low == '$signUpPath/';
}

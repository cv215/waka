import 'dart:js_interop';

@JS('WAKA_MAPBOX_TOKEN')
external JSAny? get _token;

/// Only a public token: a secret one (sk.…) must never reach a page, so it is not used even if someone puts it there.
String get mapboxToken {
  final value = _token;
  final text = value != null && value.isA<JSString>() ? (value as JSString).toDart : '';
  return text.startsWith('pk.') ? text : '';
}

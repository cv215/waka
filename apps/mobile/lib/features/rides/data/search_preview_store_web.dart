import 'package:web/web.dart' as web;

// Scope the preview to this tab. Never put coordinates into localStorage.
const _key = 'ouimoon.search-preview.v1';

String? read() => web.window.sessionStorage.getItem(_key);
void write(String value) => web.window.sessionStorage.setItem(_key, value);
void remove() => web.window.sessionStorage.removeItem(_key);

import 'dart:io' show Platform;

// The phone must not keep an extra copy. Tests emulate a single browser tab.
String? _testValue;

String? read() => _testValue;
void write(String value) {
  if (Platform.environment.containsKey('FLUTTER_TEST')) _testValue = value;
}

void remove() => _testValue = null;

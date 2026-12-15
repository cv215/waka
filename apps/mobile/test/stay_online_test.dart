import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/platform/stay_online_io.dart';

/// Founder, 15 December 2026 (« que ça fonctionne téléphone éteint »): Ouimoon Chauffeur stays online phone locked.
void main() {
  const locations = MethodChannel('flutter.baseflow.com/geolocator_updates');
  const stay = PhoneStayOnline();
  final native = <String>[];
  final started = <Object?>[];
  var ready = true;

  void enter(WidgetTester tester, List<AppLifecycleState> states) {
    for (final state in states) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  Future<void> open(WidgetTester tester) async {
    native.clear();
    started.clear();
    ready = true;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(PhoneStayOnline.channel, (call) async {
      native.add(call.method);
      return call.method == 'ready' ? ready : null;
    });
    messenger.setMockMethodCallHandler(locations, (call) async {
      if (call.method == 'listen') started.add(call.arguments);
      if (call.method == 'cancel') started.add('cancel');
      return null;
    });
    enter(tester, [AppLifecycleState.resumed]);
    addTearDown(() async {
      await stay.stop();
      messenger.setMockMethodCallHandler(PhoneStayOnline.channel, null);
      messenger.setMockMethodCallHandler(locations, null);
    });
  }

  testWidgets('en ligne : un seul service, avec sa notification et le téléphone gardé éveillé ; arrêté hors ligne', (tester) async {
    await open(tester);
    await stay.start();
    await stay.start();
    await tester.pump();
    expect(PhoneStayOnline.running, isTrue);
    expect(started, hasLength(1));
    final asked = (started.single as Map)['foregroundNotificationConfig'] as Map;
    expect(asked['notificationTitle'], 'Tu es en ligne');
    expect(asked['enableWakeLock'], isTrue);
    expect(asked['setOngoing'], isTrue);
    await stay.stop();
    await tester.pump();
    expect(PhoneStayOnline.running, isFalse);
    expect(started.last, 'cancel');
  });

  testWidgets('jamais lancé quand l’application n’est pas devant : Android la fermerait', (tester) async {
    await open(tester);
    enter(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
    await stay.start();
    expect(PhoneStayOnline.running, isFalse);
    expect(started, isEmpty);
    enter(tester, [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await stay.start();
    expect(PhoneStayOnline.running, isTrue);
  });

  testWidgets('application client : le service n’y est pas déclaré, rien n’est lancé', (tester) async {
    await open(tester);
    ready = false;
    await stay.start();
    expect(PhoneStayOnline.running, isFalse);
    expect(started, isEmpty);
  });

  test('seule l’application chauffeur demande ce service, et jamais la position « tout le temps »', () {
    final driver = File('android/app/src/driver/AndroidManifest.xml').readAsStringSync();
    final common = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(driver, contains('android.permission.FOREGROUND_SERVICE_LOCATION'));
    expect(common, isNot(contains('FOREGROUND_SERVICE')));
    for (final manifest in [driver, common]) {
      expect(manifest, isNot(contains('ACCESS_BACKGROUND_LOCATION')));
    }
  });
}

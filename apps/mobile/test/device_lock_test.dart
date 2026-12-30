import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/platform/device_lock.dart';
import 'package:waka_mobile/core/presentation/app_lock.dart';
import 'package:waka_mobile/features/payments/presentation/wallet_page.dart';

import 'payments_test.dart' show open;
import 'voyages_page_test.dart' show settle;

/// Stands for the phone: says whether it has a lock, and answers its own question (face, fingerprint or code).
class FakeDeviceLock implements DeviceLock {
  bool secure = true;
  DeviceLockAnswer answer = DeviceLockAnswer.confirmed;
  final asked = <String>[];

  @override
  Future<bool> ready() async => secure;
  @override
  Future<DeviceLockAnswer> confirm(String title, String reason) async {
    asked.add('$title|$reason');
    return secure ? answer : DeviceLockAnswer.none;
  }
}

/// Founder, 25 December 2026 (« Retraits et ouverture ») : the face, the fingerprint or the phone's code before each
/// withdrawal, and a lock at the opening that each person may switch on, off at the start.
void main() {
  late FakeDeviceLock phone;
  setUp(() {
    phone = FakeDeviceLock();
    deviceLock = phone;
    appLock = AppLock();
  });
  tearDown(() => deviceLock = const PhoneDeviceLock());

  Future<void> askWithdrawal(WidgetTester tester) async {
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Mon numéro de retrait'), '670000000');
    await tester.enterText(find.widgetWithText(TextField, 'De 2 000 à 200 000\u00a0F, frais compris.'), '2000');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await settle(tester);
  }

  testWidgets('retirer : le téléphone confirme d’abord que c’est la personne, puis le retrait part une seule fois', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: 5000);
    await askWithdrawal(tester);
    expect(phone.asked, hasLength(1));
    expect(phone.asked.single, contains('2 000\u00a0F'), reason: 'the person sees what they confirm');
    expect(gateway.calls.where((c) => c.startsWith('withdraw:')), hasLength(1));
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('retirer : non confirmé, rien ne part, c’est dit, et rien n’est à réécrire', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: 5000);
    phone.answer = DeviceLockAnswer.refused;
    await askWithdrawal(tester);
    expect(gateway.calls.where((c) => c.startsWith('withdraw:')), isEmpty);
    expect(gateway.earnings, 5000);
    expect(find.textContaining('Rien n’est parti'), findsOneWidget);
    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '+237670000000'), findsOneWidget, reason: 'the number was kept');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('retirer : un téléphone sans aucun verrou garde le retrait d’avant', (tester) async {
    final (login, gateway) = await open(tester, (login) => WalletPage(login: login, pollEvery: null), earnings: 5000);
    phone.secure = false;
    await askWithdrawal(tester);
    expect(gateway.calls.where((c) => c.startsWith('withdraw:')), hasLength(1));
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  Future<void> gate(WidgetTester tester, {bool Function()? quiet, DateTime Function()? clock}) => tester.pumpWidget(MaterialApp(
      builder: (context, child) => AppLockGate(quiet: quiet ?? () => true, clock: clock, child: child!),
      home: const Scaffold(body: Text('Mon argent\u00a0: 5 000\u00a0F'))));

  testWidgets('verrou à l’ouverture : éteint au départ, rien n’est demandé', (tester) async {
    await gate(tester);
    await tester.pumpAndSettle();
    expect(phone.asked, isEmpty);
    expect(find.text('Déverrouiller'), findsNothing);
  });

  testWidgets('verrou allumé : l’écran est couvert, puis s’ouvre quand le téléphone confirme', (tester) async {
    appLock.value = true;
    phone.answer = DeviceLockAnswer.refused;
    final semantics = tester.ensureSemantics();
    await gate(tester);
    await tester.pumpAndSettle();
    expect(phone.asked, hasLength(1), reason: 'asked at once, without a tap');
    expect(find.text('Déverrouiller'), findsOneWidget);
    expect(find.bySemanticsLabel('Mon argent\u00a0: 5 000\u00a0F'), findsNothing, reason: 'a screen reader says nothing of what is behind');
    phone.answer = DeviceLockAnswer.confirmed;
    await tester.tap(find.text('Déverrouiller'));
    await tester.pumpAndSettle();
    expect(find.text('Déverrouiller'), findsNothing);
    semantics.dispose();
  });

  testWidgets('verrou allumé puis code du téléphone retiré : la personne n’est jamais enfermée dehors', (tester) async {
    appLock.value = true;
    phone.secure = false;
    await gate(tester);
    await tester.pumpAndSettle();
    expect(find.text('Déverrouiller'), findsNothing);
  });

  void leaveAndComeBack(WidgetTester tester, void Function() meanwhile) {
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    meanwhile();
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  }

  testWidgets('de retour : redemandé après cinq minutes, pas avant, jamais pendant une course', (tester) async {
    var now = DateTime(2026, 12, 26, 8), quiet = true;
    appLock.value = true;
    await gate(tester, quiet: () => quiet, clock: () => now);
    await tester.pumpAndSettle();
    expect(phone.asked, hasLength(1));
    leaveAndComeBack(tester, () => now = now.add(const Duration(minutes: 4)));
    await tester.pumpAndSettle();
    expect(phone.asked, hasLength(1), reason: 'a short look elsewhere');
    quiet = false;
    leaveAndComeBack(tester, () => now = now.add(const Duration(minutes: 40)));
    await tester.pumpAndSettle();
    expect(phone.asked, hasLength(1), reason: 'a driver online has 30 seconds to answer a ride');
    quiet = true;
    leaveAndComeBack(tester, () => now = now.add(const Duration(minutes: 6)));
    await tester.pumpAndSettle();
    expect(phone.asked, hasLength(2));
    leaveAndComeBack(tester, () => now = now.subtract(const Duration(hours: 1)));
    await tester.pumpAndSettle();
    expect(phone.asked, hasLength(3), reason: 'a clock turned back does not open the app');
  });

  test('allumer ou éteindre le verrou demande la même confirmation', () async {
    phone.answer = DeviceLockAnswer.refused;
    expect(await appLock.change(true), DeviceLockAnswer.refused);
    expect(appLock.value, isFalse);
    phone.answer = DeviceLockAnswer.confirmed;
    expect(await appLock.change(true), DeviceLockAnswer.confirmed);
    expect(appLock.value, isTrue);
    phone.answer = DeviceLockAnswer.refused;
    await appLock.change(false);
    expect(appLock.value, isTrue, reason: 'someone holding the unlocked phone cannot take the lock off');
    phone.secure = false;
    expect(await AppLock().change(true), DeviceLockAnswer.none, reason: 'nothing to lock with');
  });

  testWidgets('le bouton de Compte : absent sans verrou sur le téléphone, et il dit quand rien n’a changé', (tester) async {
    Future<void> show() => tester.pumpWidget(const MaterialApp(home: Scaffold(body: AppLockSwitch())));
    phone.secure = false;
    await show();
    await tester.pumpAndSettle();
    expect(find.text('Verrou de l’application'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    phone.secure = true;
    phone.answer = DeviceLockAnswer.refused;
    await show();
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(appLock.value, isFalse);
    expect(find.text('Non confirmé\u00a0: le verrou n’a pas changé.'), findsOneWidget);
    phone.answer = DeviceLockAnswer.confirmed;
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    // The choice is written on the phone's disk, outside the simulated clock of this check.
    await tester.runAsync(appLock.forget);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse, reason: 'signed out: the next person chooses');
  });

  group('le pont vers le téléphone', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(PhoneDeviceLock.channel, null));
    Future<DeviceLockAnswer> answered(Object? Function() native) {
      messenger.setMockMethodCallHandler(PhoneDeviceLock.channel, (call) async => native());
      return const PhoneDeviceLock().confirm('Titre', 'Raison');
    }

    test('seul « confirmed » ouvre ; un mot inconnu ou une erreur du téléphone refuse', () async {
      expect(await answered(() => 'confirmed'), DeviceLockAnswer.confirmed);
      expect(await answered(() => 'refused'), DeviceLockAnswer.refused);
      expect(await answered(() => 'none'), DeviceLockAnswer.none);
      expect(await answered(() => 'autre'), DeviceLockAnswer.refused);
      expect(await answered(() => null), DeviceLockAnswer.refused);
      expect(await answered(() => throw PlatformException(code: 'panne')), DeviceLockAnswer.refused);
    });
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/rides/presentation/boarding_code_sheet.dart';

/// The tester's recording of 16 December 2026: on the driver's iPhone, the client's six digits took 32 seconds (a panel
/// to open, a small field to find in it, the phone's keyboard over half of it, then another button to find).
void main() {
  final sent = <String>[];

  Future<void> open(WidgetTester tester, {Size size = const Size(390, 844), double text = 1, required Future<String?> Function(String) send,
      ValueNotifier<bool>? waiting, VoidCallback? onHelp}) async {
    sent.clear();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final open = waiting ?? ValueNotifier(true);
    if (waiting == null) addTearDown(open.dispose);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(body: Center(child: FilledButton(
        onPressed: () => askBoardingCode(context, who: 'Awa', waiting: open, onHelp: onHelp, send: (code) { sent.add(code); return send(code); }),
        child: const Text('ouvrir')))))));
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String digits) async {
    for (final digit in digits.split('')) {
      await tester.tap(find.byKey(Key('chiffre-$digit')));
      await tester.pump();
    }
  }

  final sheet = find.byKey(const Key('code-client'));

  testWidgets('six gros chiffres et le client monte : rien d’autre à toucher', (tester) async {
    await open(tester, send: (_) async => null);
    expect(find.text('Demande son code à Awa'), findsOneWidget);
    await type(tester, '04821');
    expect(sent, isEmpty, reason: 'not before the sixth digit');
    await type(tester, '3');
    await tester.pumpAndSettle();
    expect(sent, ['048213']);
    expect(sheet, findsNothing, reason: 'the client is in');
  });

  testWidgets('un chiffre de trop s’efface', (tester) async {
    await open(tester, send: (_) async => null);
    await type(tester, '0489');
    await tester.tap(find.byTooltip('Effacer le dernier chiffre'));
    await tester.pump();
    await type(tester, '213');
    await tester.pumpAndSettle();
    expect(sent, ['048213']);
  });

  testWidgets('un mauvais code se lit ici, les chiffres s’effacent, et on recommence tout de suite', (tester) async {
    var asked = 0;
    await open(tester, send: (_) async => ++asked == 1 ? 'Ce code ne correspond pas.' : null, onHelp: () {});
    await type(tester, '111111');
    await tester.pumpAndSettle();
    expect(find.text('Ce code ne correspond pas.').hitTestable(), findsOneWidget);
    expect(find.text('Signaler un problème'), findsOneWidget, reason: 'a way out when the code never works');
    await type(tester, '048213');
    await tester.pumpAndSettle();
    expect(sent, ['111111', '048213']);
    expect(sheet, findsNothing);
  });

  testWidgets('pendant l’envoi, un autre chiffre ne part pas deux fois', (tester) async {
    final answer = Completer<String?>();
    await open(tester, send: (_) => answer.future);
    await type(tester, '048213');
    await type(tester, '77');
    expect(sent, ['048213']);
    answer.complete(null);
    await tester.pumpAndSettle();
    expect(sent, ['048213']);
    expect(sheet, findsNothing);
  });

  testWidgets('avec un vrai clavier aussi', (tester) async {
    await open(tester, send: (_) async => null);
    for (final key in [LogicalKeyboardKey.digit0, LogicalKeyboardKey.numpad4, LogicalKeyboardKey.digit9, LogicalKeyboardKey.backspace,
        LogicalKeyboardKey.digit8, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit1, LogicalKeyboardKey.numpad3]) {
      await tester.sendKeyEvent(key);
    }
    await tester.pumpAndSettle();
    expect(sent, ['048213']);
  });

  testWidgets('le client annule pendant ce temps : la fenêtre se ferme seule', (tester) async {
    final waiting = ValueNotifier(true);
    addTearDown(waiting.dispose);
    await open(tester, send: (_) async => null, waiting: waiting);
    expect(sheet, findsOneWidget);
    waiting.value = false;
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(find.text('ouvrir'), findsOneWidget, reason: 'only the sheet went');
  });

  for (final (size, text) in const [(Size(280, 653), 1.0), (Size(320, 568), 1.0), (Size(320, 568), 2.0), (Size(390, 844), 1.3),
      (Size(844, 390), 1.0), (Size(800, 360), 1.3), (Size(568, 320), 1.0)]) {
    testWidgets('tous les chiffres sont sous le pouce : $size, texte ×$text', (tester) async {
      await open(tester, size: size, text: text, send: (_) async => 'Ce code ne correspond pas\u00a0: demande au client le code affiché sur son téléphone.');
      await type(tester, '111111');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (var digit = 0; digit <= 9; digit++) {
        final key = find.byKey(Key('chiffre-$digit')), box = tester.getRect(key);
        expect(key.hitTestable(), findsOneWidget, reason: '$digit');
        expect(box.width, greaterThanOrEqualTo(48), reason: '$digit $box');
        expect(box.height, greaterThanOrEqualTo(44), reason: '$digit $box');
      }
    });
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/presentation/account_fields.dart';

/// Founder, 26 December 2026: « savoir si le problème c'est une lettre minuscule ou majuscule mal placé ». The field
/// describes what was typed; it never says anything about the right password.
void main() {
  test('ce qui est tapé est décrit, majuscules et espaces', () {
    expect(passwordNotes(''), '128 caractères au maximum');
    expect(passwordNotes('marche-du-matin7'), 'Aucune majuscule');
    expect(passwordNotes('Marche-du-matin7'), 'Majuscule\u00a0: 1er caractère');
    expect(passwordNotes('marche-Du-matin7'), 'Majuscule\u00a0: 8e caractère');
    expect(passwordNotes('Marche-Du-Matin7'), 'Majuscules\u00a0: caractères 1, 8, 11');
    expect(passwordNotes('MArChe-Du-Matin7'), '5 majuscules');
    expect(passwordNotes('MARCHE-DU-MATIN7'), 'Tout est en majuscules');
    expect(passwordNotes('1234567890'), '', reason: 'no letter, nothing to say');
    expect(passwordNotes('École-du-matin'), 'Majuscule\u00a0: 1er caractère', reason: 'an accented capital counts');
    expect(passwordNotes('😀Marche'), 'Majuscule\u00a0: 2e caractère', reason: 'one drawing is one character');
    expect(passwordNotes('marche7 '), 'Attention, espace à la fin');
    expect(passwordNotes(' marche7'), 'Attention, espace au début');
  });

  test('un nouveau mot de passe dit sa longueur', () {
    expect(passwordNotes('', choosing: true), 'De 10 à 128 caractères');
    expect(passwordNotes('Marche7', choosing: true), 'Encore 3 caractères');
    expect(passwordNotes('Marche-78', choosing: true), 'Encore 1 caractère');
    expect(passwordNotes('marche-du-matin', choosing: true), 'Aucune majuscule');
  });

  testWidgets('au-delà de 128 caractères, rien ne s’ajoute et le champ le dit', (tester) async {
    final typed = TextEditingController();
    addTearDown(typed.dispose);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PasswordField(controller: typed))));
    await tester.enterText(find.byType(TextField), 'a' * 140);
    await tester.pump();
    expect(typed.text.length, 128);
    expect(find.text('Maximum atteint\u00a0: 128 caractères'), findsOneWidget);
    expect(find.text('128/128'), findsOneWidget);
  });

  Future<void> show(WidgetTester tester, {bool hidden = false, bool readAloud = false}) async {
    final typed = TextEditingController(text: 'Marche-du-matin7');
    addTearDown(typed.dispose);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(accessibleNavigation: readAloud),
        child: Scaffold(body: PasswordField(controller: typed, hidden: hidden))))));
  }
  bool obscured(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField)).obscureText;

  testWidgets('caché dans la liste des applications ouvertes, revu au retour', (tester) async {
    await show(tester);
    expect(obscured(tester), isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(obscured(tester), isTrue);
    expect(find.textContaining('Majuscule'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(obscured(tester), isFalse);
  });

  testWidgets('lu à voix haute, ou redemandé dans Compte : caché jusqu’à l’œil', (tester) async {
    for (final aloud in [true, false]) {
      await show(tester, hidden: !aloud, readAloud: aloud);
      expect(obscured(tester), isTrue);
      await tester.tap(find.byTooltip('Afficher le mot de passe'));
      await tester.pump();
      expect(obscured(tester), isFalse);
      await tester.pumpWidget(const SizedBox());
    }
  });
}

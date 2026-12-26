import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/presentation/account_fields.dart';

/// Founder, 26 December 2026: « savoir si le problème c'est une lettre minuscule ou majuscule mal placé ». The field
/// describes what was typed; it never says anything about the right password.
void main() {
  test('ce qui est tapé est décrit, majuscules et espaces', () {
    expect(passwordNotes(''), '128 caractères au maximum');
    expect(passwordNotes('marche-du-matin7'), 'Aucune majuscule');
    expect(passwordNotes('Marche-du-matin7'), 'Majuscule : 1er caractère');
    expect(passwordNotes('marche-Du-matin7'), 'Majuscule : 8e caractère');
    expect(passwordNotes('Marche-Du-Matin7'), 'Majuscules : caractères 1, 8, 11');
    expect(passwordNotes('MArChe-Du-Matin7'), '5 majuscules');
    expect(passwordNotes('MARCHE-DU-MATIN7'), 'Tout est en majuscules');
    expect(passwordNotes('1234567890'), '', reason: 'no letter, nothing to say');
    expect(passwordNotes('École-du-matin'), 'Majuscule : 1er caractère', reason: 'an accented capital counts');
    expect(passwordNotes('😀Marche'), 'Majuscule : 2e caractère', reason: 'one drawing is one character');
    expect(passwordNotes('marche7 '), 'Attention, espace à la fin');
    expect(passwordNotes(' marche7'), 'Attention, espace au début');
    expect(passwordNotes('marche', capsLock: true), 'Verr. Maj est allumé');
    expect(passwordNotes('', capsLock: true), 'Verr. Maj est allumé');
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
    expect(find.text('Maximum atteint : 128 caractères'), findsOneWidget);
    expect(find.text('128/128'), findsOneWidget);
  });

  testWidgets('Verr. Maj allumé sur un clavier d’ordinateur se voit', (tester) async {
    final typed = TextEditingController(text: 'marche');
    addTearDown(typed.dispose);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PasswordField(controller: typed))));
    expect(find.textContaining('Verr. Maj'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.capsLock);
    await tester.pump();
    expect(find.text('Verr. Maj est allumé'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.capsLock);
    await tester.pump();
    expect(find.textContaining('Verr. Maj'), findsNothing);
  });
}

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/l10n/english.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/core/presentation/language_step.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/presentation/welcome_page.dart';

import 'login_flow_test.dart' show MemoryStore;
import 'navigation_test.dart' show SignUpGateway;

/// Every French text given to tr() in lib/, as written in the source (one literal, in single quotes).
Set<String> _sourceTexts() {
  final call = RegExp(r"""\btr\(\s*'((?:[^'\\]|\\.)*)'""");
  return {
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart') && !f.path.contains('l10n')))
      for (final m in call.allMatches(file.readAsStringSync())) _unescape(m.group(1)!),
  };
}

/// The text a Dart literal stands for: \' \$ \n and \uXXXX as the app shows them.
String _unescape(String literal) => literal.replaceAllMapped(RegExp(r'\\(u[0-9a-fA-F]{4}|.)'), (m) {
      final code = m.group(1)!;
      if (code.length == 5) return String.fromCharCode(int.parse(code.substring(1), radix: 16));
      return code == 'n' ? '\n' : code;
    });

Set<String> _holes(String text) => {for (final m in RegExp(r'\{(\w+)\}').allMatches(text)) m.group(1)!};

void main() {
  tearDown(() {
    appLanguage.value = AppLanguage.fr;
    languageChosen = true;
  });

  test('chaque texte traduit de l’application a sa version anglaise, avec les mêmes parties à remplir', () {
    final texts = _sourceTexts();
    expect(texts, isNotEmpty);
    final missing = texts.where((t) => !english.containsKey(t)).toList()..sort();
    expect(missing, isEmpty, reason: 'French texts without English: ${missing.join(' | ')}');
    for (final entry in english.entries) {
      expect(_holes(entry.value), _holes(entry.key), reason: entry.key);
      expect(entry.value.contains('—'), isFalse, reason: 'no em dash: ${entry.value}');
    }
  });

  test('le français reste la langue écrite ; l’anglais remplit les parties à leur place', () {
    expect(tr('Bienvenue sur {app}', {'app': 'Ouimoon'}), 'Bienvenue sur Ouimoon');
    appLanguage.value = AppLanguage.en;
    expect(tr('Bienvenue sur {app}', {'app': 'Ouimoon'}), 'Welcome to Ouimoon');
    expect(tr('Texte pas encore traduit'), 'Texte pas encore traduit', reason: 'a missing text stays readable, in French');
  });

  testWidgets('à l’ouverture, la langue d’abord ; « English » ouvre l’accueil en anglais', (tester) async {
    languageChosen = false;
    appLanguage.value = AppLanguage.fr;
    final flow = LoginFlow(SignUpGateway(), MemoryStore());
    addTearDown(flow.dispose);
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: WelcomePage(flow: flow)));
    await tester.pumpAndSettle();
    expect(find.byType(LanguageStep), findsOneWidget);
    expect(find.text('Choisis ta langue'), findsOneWidget);
    expect(find.text('Choose your language'), findsOneWidget);
    expect(find.text('Bienvenue sur Ouimoon'), findsNothing, reason: 'nothing else before the language');

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(languageChosen, isTrue);
    expect(appLanguage.value, AppLanguage.en);
    expect(find.text('Welcome to Ouimoon'), findsOneWidget);
    expect(find.text('Create an account'), findsOneWidget);
    expect(find.text('I already have an account'), findsOneWidget);

    await tester.tap(find.text('Create an account'));
    await tester.pumpAndSettle();
    expect(find.text('Create your account'), findsOneWidget);
    expect(find.text('Create my account'), findsOneWidget);
  });

  testWidgets('changer de langue redessine les écrans déjà ouverts', (tester) async {
    final flow = LoginFlow(SignUpGateway(), MemoryStore());
    addTearDown(flow.dispose);
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: WelcomePage(flow: flow)));
    await tester.pumpAndSettle();
    expect(find.text('Créer un compte'), findsOneWidget, reason: 'a phone that already chose is not asked again');
    await tester.runAsync(() => chooseLanguage(AppLanguage.en));
    await tester.pump();
    expect(find.text('Create an account'), findsOneWidget);
    await tester.runAsync(() => chooseLanguage(AppLanguage.fr));
    await tester.pump();
    expect(find.text('Créer un compte'), findsOneWidget);
  });
}

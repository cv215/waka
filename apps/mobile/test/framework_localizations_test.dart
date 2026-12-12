import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/l10n/framework_localizations.dart';

/// The framework's words in French and English only (lighter web app): exactly what Flutter's own delegates give.
void main() {
  Future<T> ours<T>(Locale locale) async =>
      await frameworkLocalizations.firstWhere((d) => d.type == T).load(locale) as T;

  final day = DateTime(2026, 12, 12, 15, 4);

  for (final locale in const [Locale('fr'), Locale('en')]) {
    test('Material, Cupertino et Widgets en ${locale.languageCode} : mêmes mots et mêmes dates que Flutter', () async {
      final material = await ours<MaterialLocalizations>(locale);
      final flutter = await GlobalMaterialLocalizations.delegate.load(locale);
      expect(material.runtimeType, flutter.runtimeType);
      expect(material.okButtonLabel, flutter.okButtonLabel);
      expect(material.cancelButtonLabel, flutter.cancelButtonLabel);
      expect(material.copyButtonLabel, flutter.copyButtonLabel);
      expect(material.formatFullDate(day), flutter.formatFullDate(day));
      expect(material.formatMediumDate(day), flutter.formatMediumDate(day));
      expect(material.formatMonthYear(day), flutter.formatMonthYear(day));
      expect(material.formatShortMonthDay(day), flutter.formatShortMonthDay(day));
      expect(material.formatCompactDate(day), flutter.formatCompactDate(day));
      expect(material.formatDecimal(1234567), flutter.formatDecimal(1234567));
      expect(material.formatTimeOfDay(const TimeOfDay(hour: 15, minute: 4)),
          flutter.formatTimeOfDay(const TimeOfDay(hour: 15, minute: 4)));
      expect(material.narrowWeekdays, flutter.narrowWeekdays);

      final cupertino = await ours<CupertinoLocalizations>(locale);
      final flutterCupertino = await GlobalCupertinoLocalizations.delegate.load(locale);
      expect(cupertino.runtimeType, flutterCupertino.runtimeType);
      expect(cupertino.pasteButtonLabel, flutterCupertino.pasteButtonLabel);
      expect(cupertino.datePickerMediumDate(day), flutterCupertino.datePickerMediumDate(day));
      expect(cupertino.datePickerHour(15), flutterCupertino.datePickerHour(15));
      expect(cupertino.datePickerMinute(4), flutterCupertino.datePickerMinute(4));

      final widgets = await ours<WidgetsLocalizations>(locale);
      final flutterWidgets = await GlobalWidgetsLocalizations.delegate.load(locale);
      expect(widgets.runtimeType, flutterWidgets.runtimeType);
      expect(widgets.textDirection, flutterWidgets.textDirection);
      expect(widgets.reorderItemUp, flutterWidgets.reorderItemUp);
    });
  }

  test('seuls le français et l’anglais sont proposés', () {
    for (final delegate in frameworkLocalizations) {
      expect(delegate.isSupported(const Locale('fr')), isTrue);
      expect(delegate.isSupported(const Locale('en')), isTrue);
      expect(delegate.isSupported(const Locale('de')), isFalse);
    }
  });
}

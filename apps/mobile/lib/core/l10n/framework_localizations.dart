import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
// The date names Flutter's own delegates load (already in the app before: they are not what made it heavy), the only way
// to give the date formats below the same French and English month and day names.
// ignore: implementation_imports
import 'package:flutter_localizations/src/utils/date_localizations.dart' as dates;
import 'package:intl/intl.dart' as intl;

/// The framework's own words (OK, Annuler, the date picker, Couper / Copier / Coller…) in French and English only.
///
/// `GlobalMaterialLocalizations.delegates` would bring the translations of about 80 languages into the web app
/// (about 300 KB of the 4.9 MB of main.dart.js), although Ouimoon speaks two. These delegates build the very same
/// French and English classes as Flutter's, with the same date and number formats, and nothing else.
const List<LocalizationsDelegate<Object>> frameworkLocalizations = [
  _MaterialDelegate(),
  _CupertinoDelegate(),
  _WidgetsDelegate(),
];

bool _french(Locale locale) => locale.languageCode == 'fr';
bool _supported(Locale locale) => locale.languageCode == 'fr' || locale.languageCode == 'en';

/// The language name intl knows for [locale], as Flutter's delegates choose it: the full name, else the language,
/// else intl's default.
String? _intlName(Locale locale, bool Function(String) exists) {
  final full = intl.Intl.canonicalizedLocale(locale.toString());
  if (exists(full)) return full;
  if (exists(locale.languageCode)) return locale.languageCode;
  return null;
}

class _MaterialDelegate extends LocalizationsDelegate<MaterialLocalizations> {
  const _MaterialDelegate();

  @override
  bool isSupported(Locale locale) => _supported(locale);

  static final Map<Locale, Future<MaterialLocalizations>> _loaded = {};

  @override
  Future<MaterialLocalizations> load(Locale locale) => _loaded.putIfAbsent(locale, () {
    dates.loadDateIntlDataIfNotLoaded();
    final date = _intlName(locale, intl.DateFormat.localeExists);
    final number = _intlName(locale, intl.NumberFormat.localeExists);
    final fullYear = intl.DateFormat.y(date), compact = intl.DateFormat.yMd(date), short = intl.DateFormat.yMMMd(date),
        medium = intl.DateFormat.MMMEd(date), long = intl.DateFormat.yMMMMEEEEd(date), yearMonth = intl.DateFormat.yMMMM(date),
        shortMonthDay = intl.DateFormat.MMMd(date);
    final decimal = intl.NumberFormat.decimalPattern(number), twoDigits = intl.NumberFormat('00', number);
    return SynchronousFuture<MaterialLocalizations>(_french(locale)
        ? MaterialLocalizationFr(fullYearFormat: fullYear, compactDateFormat: compact,
            shortDateFormat: short, mediumDateFormat: medium, longDateFormat: long, yearMonthFormat: yearMonth,
            shortMonthDayFormat: shortMonthDay, decimalFormat: decimal, twoDigitZeroPaddedFormat: twoDigits)
        : MaterialLocalizationEn(fullYearFormat: fullYear, compactDateFormat: compact,
            shortDateFormat: short, mediumDateFormat: medium, longDateFormat: long, yearMonthFormat: yearMonth,
            shortMonthDayFormat: shortMonthDay, decimalFormat: decimal, twoDigitZeroPaddedFormat: twoDigits));
  });

  @override
  bool shouldReload(_MaterialDelegate old) => false;
}

class _CupertinoDelegate extends LocalizationsDelegate<CupertinoLocalizations> {
  const _CupertinoDelegate();

  @override
  bool isSupported(Locale locale) => _supported(locale);

  static final Map<Locale, Future<CupertinoLocalizations>> _loaded = {};

  @override
  Future<CupertinoLocalizations> load(Locale locale) => _loaded.putIfAbsent(locale, () {
    dates.loadDateIntlDataIfNotLoaded();
    // Flutter's Cupertino delegate takes its number format from the same language as its dates.
    final date = _intlName(locale, intl.DateFormat.localeExists);
    final fullYear = intl.DateFormat.y(date), day = intl.DateFormat.d(date), weekday = intl.DateFormat.E(date),
        medium = intl.DateFormat.MMMEd(date), hour = intl.DateFormat('HH', date), minute = intl.DateFormat.m(date),
        twoDigitMinute = intl.DateFormat('mm', date), second = intl.DateFormat.s(date);
    final decimal = intl.NumberFormat.decimalPattern(date);
    return SynchronousFuture<CupertinoLocalizations>(_french(locale)
        ? CupertinoLocalizationFr(fullYearFormat: fullYear, dayFormat: day, weekdayFormat: weekday,
            mediumDateFormat: medium, singleDigitHourFormat: hour, singleDigitMinuteFormat: minute,
            doubleDigitMinuteFormat: twoDigitMinute, singleDigitSecondFormat: second, decimalFormat: decimal)
        : CupertinoLocalizationEn(fullYearFormat: fullYear, dayFormat: day, weekdayFormat: weekday,
            mediumDateFormat: medium, singleDigitHourFormat: hour, singleDigitMinuteFormat: minute,
            doubleDigitMinuteFormat: twoDigitMinute, singleDigitSecondFormat: second, decimalFormat: decimal));
  });

  @override
  bool shouldReload(_CupertinoDelegate old) => false;
}

class _WidgetsDelegate extends LocalizationsDelegate<WidgetsLocalizations> {
  const _WidgetsDelegate();

  @override
  bool isSupported(Locale locale) => _supported(locale);

  @override
  Future<WidgetsLocalizations> load(Locale locale) =>
      SynchronousFuture<WidgetsLocalizations>(_french(locale) ? const WidgetsLocalizationFr() : const WidgetsLocalizationEn());

  @override
  bool shouldReload(_WidgetsDelegate old) => false;
}

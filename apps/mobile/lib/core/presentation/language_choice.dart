import 'package:flutter/widgets.dart';

import '../l10n/english.dart';
import 'preference_store.dart';

/// The two languages of Ouimoon (founder, 7 December 2026): chosen on the first screen when the app opens, changed later
/// in Compte > Langue. French is the language the texts are written in; English comes from [english].
enum AppLanguage {
  fr('Français'),
  en('English');

  const AppLanguage(this.label);
  final String label;
  Locale get locale => Locale(name);
}

/// The language in use, for the whole app.
final ValueNotifier<AppLanguage> appLanguage = ValueNotifier(AppLanguage.fr);

/// False only on a phone that never chose: the first screen asks. Tests and callers that never load the choice see the
/// app as before, in French, without the question.
bool languageChosen = true;

const _key = 'ouimoon_language';

Future<void> loadLanguageChoice() async {
  final name = await readPreference(_key);
  final saved = AppLanguage.values.where((l) => l.name == name).firstOrNull;
  languageChosen = saved != null;
  appLanguage.value = saved ?? _phoneLanguage();
}

/// Before any choice, the phone's own language preselects English for an English-speaking phone.
AppLanguage _phoneLanguage() =>
    WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'en' ? AppLanguage.en : AppLanguage.fr;

Future<void> chooseLanguage(AppLanguage language) async {
  languageChosen = true;
  final changed = appLanguage.value != language;
  appLanguage.value = language;
  // Every screen already open is drawn again in the new language (texts are read when a screen is built).
  if (changed) _redrawAll();
  await writePreference(_key, language.name);
}

void _redrawAll() {
  final root = WidgetsBinding.instance.rootElement;
  if (root == null) return;
  void mark(Element element) {
    element.markNeedsBuild();
    element.visitChildren(mark);
  }
  root.visitChildren(mark);
}

const _monthsFr = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
const _monthsFrShort = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
const _monthsEn = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _monthsEnShort = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// The month [month] (1 to 12) in the chosen language, in full (« décembre », « December ») or [short] (« déc. », « Dec »).
String monthName(int month, {bool short = false}) {
  final en = appLanguage.value == AppLanguage.en;
  return (en ? (short ? _monthsEnShort : _monthsEn) : (short ? _monthsFrShort : _monthsFr))[month - 1];
}

/// A decimal number as each language writes it: « 2,5 » in French, « 2.5 » in English.
String decimalText(num value, int digits) {
  final text = value.toStringAsFixed(digits);
  return appLanguage.value == AppLanguage.en ? text : text.replaceAll('.', ',');
}

/// « 1 600 F »: every sum is written alike, its thousands apart, its « F » never alone on the next line.
String francs(int amount) => '${_grouped(amount)}\u00a0F';

String _grouped(int amount) {
  final digits = '${amount.abs()}', out = StringBuffer(amount < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write('\u202f');
    out.write(digits[i]);
  }
  return '$out';
}

/// The text in the chosen language. [french] is the French text, also the key of its English version; `{name}` parts
/// are filled from [values], after translation, so a sentence keeps its own word order in each language. A number written
/// before « F » is a sum (« {min} à {max} F » too): it is written as [francs] does.
String tr(String french, [Map<String, Object?> values = const {}]) {
  var text = appLanguage.value == AppLanguage.en ? (english[french] ?? french) : french;
  values.forEach((name, value) {
    if (value is int) text = text.replaceAll(RegExp('\\{$name\\}(?=(?: (?:à|et|to|and) [{}\\w\u202f]+)?[ \u00a0]F(?![A-Za-z]))'), _grouped(value));
    text = text.replaceAll('{$name}', '${value ?? ''}');
  });
  return text.replaceAll(_apart, '\u00a0');
}

/// The spaces a line never breaks at: before the « F » of a sum (cut in two, it is misread) and, in French, before « ? »,
/// « ! », « : », « ; », « » » and after « « » (alone at the start of a line, they look like a mistake).
final _apart = RegExp(r'(?<=\d) (?=F(?![A-Za-zÀ-ÿ’]))| (?=[?!:;»])|(?<=«) ');

/// The clock [momentText] reads; the tests stop it, so that they do not change with the year.
DateTime Function() momentClock = DateTime.now;

/// « 29 déc. à 00:33 », « 1er janv. à 09:00 »; another year than this one is said (« 29 déc. 2025 à 00:33 »).
String momentText(DateTime at) {
  final l = at.toLocal(), day = {'day': l.day == 1 ? tr('1er') : l.day, 'month': monthName(l.month, short: true), 'time': clockTime(l)};
  return l.year == momentClock().year ? tr('{day} {month} à {time}', day)
      : tr('{day} {month} {year} à {time}', {...day, 'year': l.year});
}

/// « 14:32 », the same in both languages and on every screen.
String clockTime(DateTime at) => '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

/// « d’Aline », not « de Aline »: French shortens « de » before a vowel.
String withElision(String sentence, String name) =>
    appLanguage.value == AppLanguage.en || !RegExp('^[aeiouàâäéèêëîïôöùûü]', caseSensitive: false).hasMatch(name)
        ? sentence : sentence.replaceFirst(' de $name', ' d’$name');

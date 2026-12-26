import 'vehicle_photo_models.dart';

/// K100 (founder, 26 December 2026: « demande le numero actuel de préférence le numero whatsapp actif pour une eventuel
/// relance »): the number the Ouimoon team can call this person back on. It opens no account, receives no money and is
/// never shown to anybody else. Read strictly: an unknown shape is refused.
class ContactNumber {
  const ContactNumber(this.number, this.whatsapp, {this.required = false});
  /// Null: none given yet; [whatsapp] is null then too.
  final String? number;
  final bool? whatsapp;
  /// A new account that has not given its number yet: asked without « Plus tard ».
  final bool required;

  static ContactNumber parse(Object? value) {
    if (value is Map && value.length == 3 && const ['number', 'whatsapp', 'required'].every(value.containsKey)) {
      final number = value['number'], whatsapp = value['whatsapp'], required = value['required'];
      if (required is bool && (number == null ? whatsapp == null : isContactNumber(number) && whatsapp is bool && !required)) {
        return ContactNumber(number as String?, whatsapp as bool?, required: required);
      }
    }
    throw const PhotoProblem(PhotoFailure.invalidResponse);
  }

  /// Never the number in a log.
  @override
  String toString() => 'ContactNumber(${number == null ? 'none' : 'given'})';
}

/// The form the server keeps: + and 8 to 15 digits; a Cameroonian one is a mobile.
bool isContactNumber(Object? value) => value is String && value.length <= 16 &&
    (value.startsWith('+237') ? _cameroon : _anywhere).hasMatch(value);
final _cameroon = RegExp(r'^\+2376[0-9]{8}$'), _anywhere = RegExp(r'^\+[1-9][0-9]{7,14}$');

/// Spaces, dots, dashes, and the marks a number copied from a contact card brings along unseen.
final _between = RegExp(r'[-\s.\u2010-\u2015\u2212\u200b-\u200f\u202a-\u202f\u2060-\u2069\ufeff]');
/// « +33 (0)6 … »: that zero is not dialled from abroad.
final _homeZero = RegExp(r'^((?:\+|00)[1-9][0-9]{0,2})\(0\)');

/// « 6 50 00 00 00 », « 237650000000 », « 00237 650 000 000 », « +33 6 12 34 56 78 »: the one form of [isContactNumber], or
/// null. Without + or 00, a number is Cameroonian.
String? normalizeContactNumber(String typed) {
  var number = typed.replaceAll(_between, '').replaceFirstMapped(_homeZero, (m) => m[1]!).replaceAll(RegExp('[()]'), '');
  if (number.startsWith('00')) {
    number = '+${number.substring(2)}';
  } else if (!number.startsWith('+')) {
    number = number.length == 12 && number.startsWith('237') ? '+$number' : '+237$number';
  }
  return isContactNumber(number) ? number : null;
}

/// « +237 6 50 00 00 00 »; a number of another country as it is.
String shownContactNumber(String number) => number.startsWith('+237') ? '+237 ${nationalContactNumber(number)}' : number;

/// « 6 50 00 00 00 », what is typed after +237; a number of another country whole.
String nationalContactNumber(String number) {
  if (!_cameroon.hasMatch(number)) return number;
  final n = number.substring(4);
  return [n[0], for (var i = 1; i < 9; i += 2) n.substring(i, i + 2)].join(' ');
}

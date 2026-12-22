import 'vehicle_photo_models.dart';
import '../../../core/presentation/language_choice.dart';

/// Same shape as the server (K43): 4 to 20 capital letters or digits, typed in any case.
final offerCodePattern = RegExp(r'^[A-Z0-9]{4,20}$');

/// What a person types, as the server reads it: spaces and dashes removed, capital letters.
String normalizeOfferCode(String typed) => typed.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();

/// A launch offer this account may use on its next city rides (K43). Ouimoon pays it; the driver keeps his price.
class OfferView {
  const OfferView(this.id, this.kind, this.label, this.discountKind, this.discountValue, this.maxDiscountXaf, this.ridesLeft,
      this.endsAt);
  final String id, kind, label, discountKind;
  final int discountValue, maxDiscountXaf, ridesLeft;
  final DateTime endsAt;

  /// « −50 % (jusqu’à 1 000 F) » or « −300 F ».
  String get amountText => discountKind == 'percent'
      ? tr('−{discountValue} % (jusqu’à {v1})', {'discountValue': discountValue, 'v1': francs(maxDiscountXaf)})
      : '−${francs(discountValue)}';

  /// « Sur tes 2 prochaines courses » / « Sur ta prochaine course ».
  String get ridesText => ridesLeft <= 1 ? tr('Sur ta prochaine course') : tr('Sur tes {ridesLeft} prochaines courses', {'ridesLeft': ridesLeft});

  static List<OfferView> parseList(Object? value) {
    try {
      if (value is! List || value.length > 50) throw const FormatException();
      return List.unmodifiable(value.map(_one));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  static OfferView parse(Object? value) {
    try {
      return _one(value);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  static OfferView _one(Object? value) {
    if (value is! Map<String, dynamic> || value.length != 8 || !value.keys.every(const {'id', 'kind', 'label', 'discountKind',
        'discountValue', 'maxDiscountXaf', 'ridesLeft', 'endsAt'}.contains)) {
      throw const FormatException();
    }
    final id = value['id'], kind = value['kind'], label = value['label'], discountKind = value['discountKind'];
    final amount = value['discountValue'], cap = value['maxDiscountXaf'], left = value['ridesLeft'], ends = value['endsAt'];
    if (id is! String || !RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$').hasMatch(id) ||
        !{'code', 'first_rides'}.contains(kind) || label is! String || label.isEmpty || label.length > 80 ||
        !{'percent', 'amount'}.contains(discountKind) || amount is! int || amount < 1 || amount > 50000 ||
        cap is! int || cap < 1 || cap > 50000 || left is! int || left < 0 || left > 10 || ends is! String || !ends.endsWith('Z')) {
      throw const FormatException();
    }
    return OfferView(id, kind as String, label, discountKind as String, amount, cap, left, DateTime.parse(ends).toUtc());
  }
}

/// « 1 000 F », as every offer writes it.
String francs(int amount) {
  final digits = amount.toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write('\u202f');
    out.write(digits[i]);
  }
  return '$out F';
}

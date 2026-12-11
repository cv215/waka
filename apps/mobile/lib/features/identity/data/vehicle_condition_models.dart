import '../../../core/presentation/language_choice.dart';

/// Founder, 11 December 2026: « un système à 3 niveaux simple et efficace ». The driver classes the condition of his car
/// (bodywork, cleanliness, tyres, interior); Ouimoon checks it on the car's photos. It changes nothing in what he earns.
const vehicleConditionLevels = [1, 2, 3];
const vehicleConditionReasons = {'LEVEL_TOO_HIGH', 'PHOTOS_UNCLEAR', 'VEHICLE_MISMATCH'};
const maxVehicleConditionDeclarations = 5;

/// The name of a level, as the driver and the client read it.
String vehicleConditionName(int level) => switch (level) {
      1 => tr('Correct'),
      2 => tr('Bon'),
      _ => tr('Excellent'),
    };

/// What a level means, in one line.
String vehicleConditionCriterion(int level) => switch (level) {
      1 => tr('Propre, roule bien, quelques traces d’usure'),
      2 => tr('Carrosserie et intérieur soignés, pneus en bon état'),
      _ => tr('Comme neuve, aucune trace, climatisation qui marche'),
    };

/// Why the examiner refused: the server sends a code, the app writes the sentence.
String vehicleConditionRefusal(String code) => switch (code) {
      'LEVEL_TOO_HIGH' => tr('Le niveau choisi est plus haut que ce que montrent les photos.'),
      'PHOTOS_UNCLEAR' => tr('Les photos de ta voiture ne permettent pas de juger son état.'),
      _ => tr('Les photos ne correspondent pas à la voiture de ton dossier.'),
    };

/// The driver's own state, read from the server only. [validatedLevel] is what the clients see; [pendingLevel] waits
/// for an examiner; [refusedLevel] is told while it is the latest decision and nothing new waits.
class VehicleConditionView {
  const VehicleConditionView({this.validatedLevel, this.validatedAt, this.pendingLevel, this.pendingSince, this.refusedLevel,
      this.refusalReasonCode, this.refusedAt, required this.declarationsLeft});
  final int? validatedLevel, pendingLevel, refusedLevel;
  final DateTime? validatedAt, pendingSince, refusedAt;
  final String? refusalReasonCode;
  final int declarationsLeft;

  static const _fields = {'validatedLevel', 'validatedAt', 'pendingLevel', 'pendingSince', 'refusedLevel', 'refusalReasonCode',
      'refusedAt', 'declarationsLeft'};

  /// Exactly the eight fields, each pair complete or empty; anything else is a FormatException.
  static VehicleConditionView parse(Object? value) {
    if (value is! Map<String, dynamic> || value.length != _fields.length || !value.keys.every(_fields.contains)) {
      throw const FormatException();
    }
    int? level(Object? v) {
      if (v == null) return null;
      if (v is! int || v < 1 || v > 3) throw const FormatException();
      return v;
    }
    DateTime? instant(Object? v) {
      if (v == null) return null;
      if (v is! String || !v.endsWith('Z')) throw const FormatException();
      return DateTime.parse(v).toUtc();
    }
    final validated = level(value['validatedLevel']), pending = level(value['pendingLevel']), refused = level(value['refusedLevel']);
    final validatedAt = instant(value['validatedAt']), pendingSince = instant(value['pendingSince']), refusedAt = instant(value['refusedAt']);
    final reason = value['refusalReasonCode'], left = value['declarationsLeft'];
    if ((validated == null) != (validatedAt == null) || (pending == null) != (pendingSince == null)) throw const FormatException();
    if ((refused == null) != (refusedAt == null) || (refused == null) != (reason == null)) throw const FormatException();
    if (reason != null && (reason is! String || !vehicleConditionReasons.contains(reason))) throw const FormatException();
    if (refused != null && pending != null) throw const FormatException();
    if (left is! int || left < 0 || left > maxVehicleConditionDeclarations) throw const FormatException();
    return VehicleConditionView(validatedLevel: validated, validatedAt: validatedAt, pendingLevel: pending, pendingSince: pendingSince,
        refusedLevel: refused, refusalReasonCode: reason as String?, refusedAt: refusedAt, declarationsLeft: left);
  }
}

import 'login_models.dart';
import 'vehicle_photo_models.dart';

/// K94 (founder, 25 December 2026): what a driver gives before sending his file; the rest is asked afterwards. The
/// founder moves each thing from the administration and the server decides; this list, his own starting choice, only
/// serves when the server could not be read (its answer to a sending then says what is still missing).
const defaultBeforeSending = ['brand', 'model', 'color', 'registration', 'offeredPassengerSeats', 'PH01', 'IDENTITY',
    'DRIVING_LICENCE'];

final _item = RegExp(r'^[A-Za-z][A-Za-z0-9_]{1,47}$');

/// `{"beforeSending": [...]}`. Identity and licence are always in it: a list without them is not the server's.
List<String> parseBeforeSending(Object? value) {
  try {
    final list = exactObject(value, {'beforeSending'})['beforeSending'];
    if (list is! List || list.length > 64 || list.any((e) => e is! String || !_item.hasMatch(e)) ||
        list.toSet().length != list.length || !list.contains('IDENTITY') || !list.contains('DRIVING_LICENCE')) {
      throw const FormatException();
    }
    return List.unmodifiable(list.cast<String>());
  } on FormatException {
    throw const PhotoProblem(PhotoFailure.invalidResponse);
  } on LoginProblem {
    throw const PhotoProblem(PhotoFailure.invalidResponse);
  }
}

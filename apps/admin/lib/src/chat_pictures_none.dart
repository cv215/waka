import 'chat_pictures.dart';

/// Outside a browser (automated checks) there is no chooser.
Future<ChosenPictures> pickPictures(int most, void Function() reading) async => const ChosenPictures([]);

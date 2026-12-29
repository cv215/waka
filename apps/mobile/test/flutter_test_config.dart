import 'dart:async';

import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/home/data/connection_zone.dart';

/// Every test file: the phone's position is allowed (no location plugin in the tests). The tests of the position
/// screen set it themselves and put it back.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  locationAccess = ({bool ask = false}) async => LocationAccess.granted;
  openLocationSettings = (_) async => false;
  momentClock = () => DateTime(2026, 12, 29);
  await testMain();
}

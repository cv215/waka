import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/data/street_index.dart';

/// 28 December 2026: Ouimoon Chauffeur on Android carries the same public street names as the website, so that its voice
/// can say them, without asking anyone and without using the driver's data.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const yaounde = RidePoint(3.86, 11.52);
  final asked = <String>[];
  String? file;

  setUp(() {
    asked.clear();
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      asked.add(Uri.decodeFull(utf8.decode(message!.buffer.asUint8List(message.offsetInBytes, message.lengthInBytes))));
      final content = file;
      return content == null ? null : ByteData.sublistView(utf8.encode(content));
    });
  });
  tearDown(() => messenger.setMockMessageHandler('flutter/assets', null));

  test('L’application lit les noms de rues qu’elle contient', () async {
    file = '[["Rue Joffre",0,386000,1152000,386060,1152000]]';
    final streets = StreetIndex();
    expect(await streets.load(yaounde), isTrue);
    expect(asked, ['web/guide-cm-v1/${StreetIndex.area(yaounde)}.json']);
    expect(streets.near(yaounde, driving: true), 'Rue Joffre');
    expect(await streets.load(yaounde), isFalse, reason: 'une seule lecture par zone');
    expect(asked, hasLength(1));
  });

  test('Sans ce fichier (application passager) : aucun nom, aucune erreur', () async {
    file = null;
    final streets = StreetIndex();
    expect(await streets.load(yaounde), isFalse);
    expect(streets.near(yaounde), isNull);
  });

  test('Hors du Cameroun, rien n’est lu', () async {
    expect(await StreetIndex().load(const RidePoint(50.63, 3.06)), isFalse);
    expect(asked, isEmpty);
  });
}

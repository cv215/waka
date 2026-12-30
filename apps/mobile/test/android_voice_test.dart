import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/platform/alert_io.dart';
import 'package:waka_mobile/core/platform/driver_voice.dart';
import 'package:waka_mobile/core/platform/speech_io.dart';

/// Founder, 28 December 2026: « Oui, prépare-la », the driver's voice in the Android app, as on the website.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late List<Map<String, Object>> installed;
  Completer<void>? slow;
  var works = true;

  Map<String, Object> voice(String name, String lang, {int quality = 400, bool network = false, bool present = true}) =>
      {'name': name, 'lang': lang, 'quality': quality, 'network': network, 'installed': present};
  List<Map<Object?, Object?>> said() => [for (final c in calls) if (c.method == 'say') c.arguments as Map<Object?, Object?>];
  int read() => calls.where((c) => c.method == 'voices').length;

  setUp(() {
    calls.clear();
    slow = null;
    works = true;
    installed = [voice('fr-fr-x-frd-local', 'fr-FR'), voice('fr-fr-x-frc-local', 'fr-FR'), voice('en-gb-x-gba-local', 'en-GB')];
    forgetVoicesForTests();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(voiceChannel, (call) async {
      calls.add(call);
      if (call.method == 'voices') {
        await slow?.future;
        return installed;
      }
      return call.method == 'say' ? works : null;
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(voiceChannel, null);
  });

  test('Les voix d’Android sont reconnues par leur nom technique, jamais une voix d’homme', () {
    int rank(String name, String language, {bool english = false}) => driverVoicePriority(name, language, english: english);
    for (final name in ['fr-fr-x-fra-local', 'fr-fr-x-frc-local', 'fr-fr-x-vlf-local']) {
      expect(rank(name, 'fr-FR'), greaterThan(rank('indéterminée', 'fr-FR')), reason: name);
    }
    expect(rank('fr-ca-x-caa-local', 'fr-CA'), greaterThan(rank('indéterminée', 'fr-FR')));
    for (final name in ['fr-fr-x-frb-local', 'fr-fr-x-frd-local', 'fr-ca-x-cab-local', 'fr-ca-x-cad-local', 'fr-fr-x-frc#male_1-local']) {
      expect(rank(name, 'fr-FR'), -1, reason: name);
    }
    expect(rank('en-gb-x-gba-local', 'en-GB', english: true), greaterThan(rank('indéterminée', 'en-GB', english: true)));
    for (final name in ['en-gb-x-rjs-local', 'en-gb-x-gbb-local', 'en-gb-x-gbd-local', 'en-us-x-iom-local', 'en-us-x-tpd-local']) {
      expect(rank(name, 'en-GB', english: true), -1, reason: name);
    }
  });

  test('Une phrase part avec une voix de femme du téléphone, sans réseau', () async {
    installed = [
      voice('fr-fr-x-fra-network', 'fr-FR', quality: 500, network: true),
      voice('fr-fr-x-vlf-local', 'fr-FR', present: false),
      ...installed,
    ];
    expect(speak('Arrivée dans 5 minutes.', english: false), isTrue);
    await pumpEventQueue();
    expect(said().single, {'text': 'Arrivée dans 5 minutes.', 'voice': 'fr-fr-x-frc-local', 'lang': 'fr-FR', 'clip': null, 'then': false});
  });

  test('À égalité, la voix de meilleure qualité', () async {
    installed = [voice('fr-fr-x-fra-local', 'fr-FR', quality: 300), voice('fr-fr-x-frc-local', 'fr-FR', quality: 400)];
    speak('Aline dans 2 minutes.', english: false);
    await pumpEventQueue();
    expect(said().single['voice'], 'fr-fr-x-frc-local');
  });

  test('Une nouvelle course : l’enregistrement, puis ce qu’elle rapporte', () async {
    speak('Nouvelle course\u00a0: tu gagnes 255 francs.', english: false);
    await pumpEventQueue();
    expect(said().single['clip'], 'new');
    expect(said().single['then'], isTrue);
    expect(said().single['text'], 'Nouvelle course\u00a0: tu gagnes 255 francs.');
  });

  test('Une rue enregistrée : la voix du téléphone seulement si l’enregistrement ne part pas', () async {
    speak('Tu roules sur Boulevard du 20 Mai.', english: false);
    await pumpEventQueue();
    expect(said().single['clip'], 'st1');
    expect(said().single['then'], isFalse);
    expect(said().single['text'], 'Tu roules sur Boulevard du 20 Mai.');
  });

  test('Sans voix française : les enregistrements qui disent la même chose, rien d’autre', () async {
    installed = [voice('fr-fr-x-frd-local', 'fr-FR'), voice('en-gb-x-gba-local', 'en-GB')];
    speak('Tourne à gauche sur Rue Joffre.', english: false);
    await pumpEventQueue();
    expect(said().single, {'text': null, 'voice': null, 'lang': null, 'clip': 'left', 'then': false});
    speak('Tu es arrivé au point de rendez-vous de Aline.', english: false);
    await pumpEventQueue();
    expect(said().last['clip'], 'arrive');
    speak('Arrivée dans 5 minutes.', english: false);
    await pumpEventQueue();
    expect(said(), hasLength(2), reason: 'aucun enregistrement ne le dit : l’écran l’écrit');
  });

  test('En anglais, jamais un enregistrement français', () async {
    speak('New ride: you earn 255 francs.', english: true);
    await pumpEventQueue();
    expect(said().single, {'text': 'New ride: you earn 255 francs.', 'voice': 'en-gb-x-gba-local', 'lang': 'en-GB', 'clip': null, 'then': false});
  });

  test('Le bouton son coupe aussi une phrase qui attendait encore la voix', () async {
    slow = Completer<void>();
    speak('Arrivée dans 5 minutes.', english: false);
    await pumpEventQueue();
    stopDriverVoice();
    slow!.complete();
    await pumpEventQueue();
    expect(said(), isEmpty);
    expect(calls.last.method, 'stop');
  });

  test('La voix trouvée est gardée ; si elle échoue, elle est cherchée de nouveau', () async {
    speak('Arrivée dans 10 minutes.', english: false);
    await pumpEventQueue();
    works = false;
    speak('Arrivée dans 5 minutes.', english: false);
    await pumpEventQueue();
    expect(read(), 1);
    works = true;
    speak('Arrivée dans 2 minutes.', english: false);
    await pumpEventQueue();
    expect(read(), 2);
  });

  test('« En ligne » réveille la voix, sans rien dire : la première course est annoncée en entier', () async {
    prepareNewRideAlert();
    await pumpEventQueue();
    expect(calls.map((c) => c.method), ['voices']);
    expect(calls.single.arguments, {'lang': 'fr'});
    speak('Nouvelle course\u00a0: tu gagnes 255 francs.', english: false);
    await pumpEventQueue();
    expect(read(), 1, reason: 'déjà trouvée');
    expect(said().single['voice'], 'fr-fr-x-frc-local');
  });

  test('Ailleurs que sur Android, ou sans la partie Android : rien, et aucune erreur', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(speak('Arrivée dans 5 minutes.', english: false), isFalse);
    stopDriverVoice();
    await pumpEventQueue();
    expect(calls, isEmpty);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(voiceChannel, null);
    speak('Arrivée dans 5 minutes.', english: false);
    stopDriverVoice();
    await pumpEventQueue();
  });
}

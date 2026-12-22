import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/l10n/framework_localizations.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_models.dart';
import 'package:waka_mobile/features/voyages/presentation/voyages_page.dart';

// Founder, 22 December 2026: « l'heure de départ du voyage je comprends mais l'heure d'arrivée devrait être calculée par
// l'app directement (la map) [...] si une escale est prévue faudrait juste indiquer la durée de l'escale ».

const yaounde = VoyagePlace('yde', 'Yaoundé', 'Centre'), edea = VoyagePlace('eda', 'Edéa', 'Littoral');
const douala = VoyagePlace('dla', 'Douala', 'Littoral'), nkolbisson = VoyagePlace('nkb', 'Nkolbisson', 'Centre', 'Yaoundé');
const _list = [yaounde, edea, douala, nkolbisson];

DateTime tomorrowAt(int hour, [int minute = 0]) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day + 1, hour, minute);
}

/// The server, faked: two hours 25 of road to the first stop after the departure, 1 h 25 to the next ones.
class Server {
  final searched = <String>[];
  final computed = <DateTime>[];
  final published = <(DateTime, List<StopChoice>, int, Map<String, int>, int, int)>[];
  PhotoProblem? timesProblem;
  Completer<void>? held;
  var departures = [tomorrowAt(7)];

  Future<List<VoyagePlace>> search(String query) async {
    searched.add(query);
    return [for (final p in _list) if (p.name.toLowerCase().startsWith(query.toLowerCase())) p];
  }

  Future<List<PlannedStop>> compute(DateTime departure, List<StopChoice> stops, int shortBreaks, int mealBreaks) async {
    computed.add(departure);
    final hold = held;
    held = null;
    if (hold != null) await hold.future;
    if (timesProblem case final problem?) throw problem;
    final planned = <PlannedStop>[PlannedStop(stops.first.place.name, departure, departure, 0)];
    for (var i = 1; i < stops.length; i++) {
      final arrives = planned.last.leavesAt.add(Duration(minutes: i == 1 ? 145 : 85));
      planned.add(PlannedStop(stops[i].place.name, arrives, arrives.add(Duration(minutes: stops[i].waitMinutes)), stops[i].waitMinutes));
    }
    return planned;
  }

  Future<String?> publish(DateTime departure, List<StopChoice> stops, int seats, Map<String, int> prices, int shortBreaks,
      int mealBreaks) async {
    published.add((departure, stops, seats, prices, shortBreaks, mealBreaks));
    return null;
  }
}

/// A phone 400 points wide, tall enough for the whole form without scrolling (3 pixels per point in tests).
void tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 4500);
  addTearDown(tester.view.reset);
}

Future<Server> open(WidgetTester tester, {Server? server}) async {
  final s = server ?? Server();
  var picks = 0;
  await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => TextButton(
    onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PublishVoyagePage(
      pickDateTime: (_, {initial, earliest}) async => s.departures[(picks++).clamp(0, s.departures.length - 1)],
      onPublish: (stops, seats, prices, shortBreaks, mealBreaks) async => 'l’ancien formulaire ne doit pas servir',
      searchPlaces: s.search, computeTimes: s.compute, onPublishPlanned: s.publish,
    ))),
    child: const Text('ouvrir'),
  ))));
  await tester.tap(find.text('ouvrir'));
  await tester.pumpAndSettle();
  return s;
}

Future<void> choose(WidgetTester tester, String field, String typed, String place) async {
  await tester.enterText(find.widgetWithText(TextField, field), typed);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ListTile, place));
  await tester.pumpAndSettle();
}

Future<void> times(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

/// Yaoundé, Edéa (half an hour), Douala, leaving tomorrow at 7:00.
Future<void> fill(WidgetTester tester) async {
  await choose(tester, 'Lieu de départ', 'Yao', 'Yaoundé');
  await choose(tester, 'Lieu d’arrivée', 'Dou', 'Douala');
  await tester.tap(find.text('Ajouter une escale'));
  await tester.pumpAndSettle();
  await choose(tester, 'Escale 1', 'Ed', 'Edéa');
  await tester.tap(find.byType(DropdownButtonFormField<int>).first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('30 min').last);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Choisir – départ'));
  await tester.pumpAndSettle();
  await times(tester);
}

Future<void> prices(WidgetTester tester) async {
  for (final pair in ['Yaoundé – Edéa (F)', 'Yaoundé – Douala (F)', 'Edéa – Douala (F)']) {
    await tester.enterText(find.widgetWithText(TextField, pair), '3000');
  }
  await tester.pump();
}

void main() {
  testWidgets('un lieu tapé sans être choisi dans la liste ne permet pas de publier', (tester) async {
    tall(tester);
    final server = await open(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Lieu de départ'), 'Yaoundé');
    await tester.enterText(find.widgetWithText(TextField, 'Lieu d’arrivée'), 'Douala');
    await tester.tap(find.text('Choisir – départ'));
    await tester.pumpAndSettle();
    await times(tester);
    expect(find.text('Choisis chaque lieu dans la liste.'), findsOneWidget);
    expect(server.computed, isEmpty, reason: 'nothing to calculate without places of the list');
    expect(find.widgetWithText(ListTile, 'Yaoundé'), findsOneWidget, reason: 'the list answers what was typed');
    await tester.tap(find.widgetWithText(ListTile, 'Yaoundé'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Douala'));
    await tester.pumpAndSettle();
    await times(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Yaoundé – Douala (F)'), '6000');
    await tester.pump();
    expect(find.text('Choisis chaque lieu dans la liste.'), findsNothing);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Publier')).onPressed, isNotNull);
    await tester.enterText(find.widgetWithText(TextField, 'Lieu d’arrivée'), 'Douala centre');
    await tester.pump();
    expect(find.text('Choisis chaque lieu dans la liste.'), findsOneWidget, reason: 'a place changed by hand must be chosen again');
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Publier')).onPressed, isNull);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('seul le départ a une heure à choisir ; un village dit près de quelle ville', (tester) async {
    tall(tester);
    await open(tester);
    await tester.tap(find.text('Ajouter une escale'));
    await tester.pumpAndSettle();
    expect(find.text('Choisir – départ'), findsOneWidget);
    expect(find.textContaining('Choisir – arrêt'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Escale 1'), 'Nko');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('près de Yaoundé · Centre'), findsOneWidget);
  });

  testWidgets('une escale dure 15 min, 30 min, 45 min, 1 h, 1 h 30 ou 2 h', (tester) async {
    tall(tester);
    await open(tester);
    await tester.tap(find.text('Ajouter une escale'));
    await tester.pumpAndSettle();
    expect(find.text('Durée de l’escale'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<int>).first);
    await tester.pumpAndSettle();
    for (final length in ['15 min', '30 min', '45 min', '1 h', '1 h 30', '2 h']) {
      expect(find.text(length), findsWidgets, reason: length);
    }
  });

  testWidgets('les heures viennent du serveur : arrivée, reprise de la route, arrivée finale', (tester) async {
    tall(tester);
    final server = await open(tester);
    await fill(tester);
    expect(find.text('arrivée vers 9 h 25 · reprise de la route 9 h 55'), findsOneWidget);
    expect(find.text('arrivée vers 11 h 20'), findsOneWidget);
    expect(find.text('Temps de trajet : 4 h 20'), findsOneWidget);
    expect(server.computed, [tomorrowAt(7)], reason: 'one calculation once everything is chosen, not one per change');
  });

  testWidgets('le dernier calcul demandé est le seul affiché', (tester) async {
    tall(tester);
    final server = Server()..departures = [tomorrowAt(7), tomorrowAt(8)];
    final slow = server.held = Completer<void>();
    await open(tester, server: server);
    await fill(tester);
    expect(find.text('Calcul des heures…'), findsOneWidget);
    await tester.tap(find.text('Choisir – départ'));
    await tester.pumpAndSettle();
    await times(tester);
    expect(find.text('arrivée vers 10 h 25 · reprise de la route 10 h 55'), findsOneWidget);
    slow.complete();
    await tester.pumpAndSettle();
    expect(find.text('arrivée vers 10 h 25 · reprise de la route 10 h 55'), findsOneWidget);
    expect(find.text('arrivée vers 9 h 25 · reprise de la route 9 h 55'), findsNothing, reason: 'the answer to 7:00 came too late');
  });

  testWidgets('notre moteur muet : le message sous le bouton, et « Réessayer » relance le calcul', (tester) async {
    tall(tester);
    final server = Server()..timesProblem = const PhotoProblem(PhotoFailure.routeUnavailable);
    await open(tester, server: server);
    await fill(tester);
    await prices(tester);
    expect(find.text('Le temps de route ne peut pas être calculé pour l’instant. Réessaie dans un moment.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Publier')).onPressed, isNull);
    server.timesProblem = null;
    await tester.tap(find.widgetWithText(OutlinedButton, 'Réessayer'));
    await tester.pumpAndSettle();
    expect(find.text('arrivée vers 11 h 20'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Publier')).onPressed, isNotNull);
    expect(server.computed, hasLength(2));
  });

  testWidgets('publier envoie le départ, les lieux, les précisions et les durées, jamais une autre heure', (tester) async {
    tall(tester);
    final server = await open(tester);
    await fill(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Précision (facultatif)').at(1), 'gare routière');
    await prices(tester);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Publier'));
    await tester.tap(find.widgetWithText(FilledButton, 'Publier'));
    await tester.pumpAndSettle();
    final (departure, stops, seats, sent, shortBreaks, mealBreaks) = server.published.single;
    expect(departure, tomorrowAt(7));
    expect(stops.map((s) => (s.place.id, s.detail, s.waitMinutes)), [('yde', '', 0), ('eda', 'gare routière', 30), ('dla', '', 0)]);
    expect((seats, shortBreaks, mealBreaks), (1, 0, 0));
    expect(sent, {'0-1': 3000, '0-2': 3000, '1-2': 3000});
    expect(find.text('ouvrir'), findsOneWidget, reason: 'published: the form closes');
  });

  // Android trial, 22 December 2026: on a phone set to 12 hours, « 14 » typed was refused and « 6 » could become 18.
  testWidgets('téléphone réglé sur 12 heures : l’heure du départ se tape sur 24 heures', (tester) async {
    for (final (typed, hour) in [('14', 14), ('6', 6)]) {
      DateTime? picked;
      await tester.pumpWidget(MaterialApp(locale: const Locale('fr'), supportedLocales: const [Locale('fr'), Locale('en')],
        localizationsDelegates: frameworkLocalizations,
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: false), child: child!),
        home: Builder(builder: (context) => TextButton(
            onPressed: () async => picked = await pickWithDialogs(context, initial: tomorrowAt(15), earliest: DateTime.now()),
            child: const Text('ouvrir')))));
      await tester.tap(find.text('ouvrir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, typed);
      await tester.enterText(find.byType(TextField).last, '10');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(picked, tomorrowAt(hour, 10), reason: typed);
      await tester.pumpWidget(const SizedBox());
    }
  });
}

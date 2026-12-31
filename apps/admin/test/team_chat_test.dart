import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/chat_pictures.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/shell.dart';
import 'package:waka_admin/src/tasks.dart';
import 'package:waka_admin/src/team_chat.dart';
import 'package:waka_admin/src/team_chat_page.dart';

import 'governance_test.dart' as g;
import 'staff_notices_test.dart' as n;

/// Founder, 31 December 2026: « fais un chat dans la partie de ouimoon me permettant d'ecrire au groupe ou d'envoyer des images
/// et d'ecrire aussi à chacun individuellement ». A server played by the test.
const root = '/api/v1/admin/team-chat';
final team = g.id(), service = g.id(), amina = g.id(), bruno = g.id();

Map<String, Object?> person(String? name, String post, {bool you = false}) => {'name': name, 'post': post, 'you': you};
Map<String, Object?> last(String? text, {String kind = 'text', String by = 'Amina', bool mine = false, Duration age = const Duration(minutes: 5)}) =>
    {'kind': kind, 'text': text, 'by': by, 'mine': mine, 'at': DateTime.now().toUtc().subtract(age).toIso8601String()};
Map<String, Object?> group({int unread = 0, Object? latest}) => {'id': team, 'kind': 'team', 'title': 'Toute l’équipe', 'post': null,
  'people': [person(null, 'Fondateur', you: true), person('Amina', 'Marketing (responsable)'), person('Bruno', 'Finances')], 'unread': unread, 'last': latest};
Map<String, Object?> direct(String id, String name, String? post, {int unread = 0, Object? latest}) => {'id': id, 'kind': 'direct', 'title': name, 'post': post,
  'people': [person(null, 'Fondateur', you: true), person(post == null ? null : name, post ?? name)], 'unread': unread, 'last': latest};
Map<String, Object?> home(List<Object?> all, {bool removesAny = true}) => {'conversations': all, 'removesAny': removesAny};

Map<String, Object?> message(int seq, {String kind = 'text', String? text, bool mine = false, String by = 'Amina', String? post = 'Marketing (responsable)', String? removedBy,
    bool? removable, String? id, Duration age = Duration.zero, int width = 1200, int height = 800}) => {
  'id': id ?? g.id(), 'seq': seq, 'by': mine ? 'Fondateur' : by, 'post': mine ? null : post, 'mine': mine, 'kind': kind, 'text': kind == 'text' ? text ?? 'Message $seq' : null,
  'width': kind == 'photo' ? width : null, 'height': kind == 'photo' ? height : null, 'at': DateTime.now().toUtc().subtract(age).toIso8601String(), 'removedBy': removedBy,
  'removable': removable ?? kind != 'removed', 'idempotentReplay': false};
Map<String, Object?> page(List<Map<String, Object?>> all, {bool more = false}) => {
  'stamp': '${all.isEmpty ? 0 : all.last['seq']}-${all.length}-${all.where((m) => m['kind'] == 'removed').length}', 'messages': all, 'more': more};

/// The conversations the played server holds; each message sent joins them.
class Team {
  Team(this.server) {
    server.on('GET $root/unread', (_) => g.json(200, {'count': unread}));
    server.on('GET $root', (_) => g.json(200, home(conversations)));
    for (final id in [team, service, amina, bruno]) {
      server.on('GET $root/$id/messages', (request) {
        final all = said[id] ?? const [], now = page(all);
        if (request.url.queryParameters['known'] == now['stamp']) return n.empty();
        return g.json(200, now);
      });
      server.on('POST $root/$id/reads', (_) {
        unread = 0;
        conversations = [for (final one in conversations.cast<Map<String, Object?>>()) one['id'] == id ? {...one, 'unread': 0} : one];
        return n.empty();
      });
      server.on('POST $root/$id/messages', (request) {
        if (refuses != null) return refuses!;
        final sent = message(++seq, text: (jsonDecode(request.body) as Map)['text'] as String, mine: true);
        said.putIfAbsent(id, () => []).add(sent);
        return g.json(201, sent);
      });
      server.on('POST $root/$id/pictures', (_) {
        final sent = message(++seq, kind: 'photo', mine: true);
        said.putIfAbsent(id, () => []).add(sent);
        return g.json(201, sent);
      });
    }
  }
  final g.Server server;
  int unread = 0, seq = 100;
  http.Response? refuses;
  List<Object?> conversations = [];
  final Map<String, List<Map<String, Object?>>> said = {};
  List<http.Request> sent(String end) => server.requests.where((r) => r.method == 'POST' && r.url.path.endsWith(end)).toList();
}

Future<(Team, AgentSession, n.FakePush)> ready(WidgetTester tester, {List<String> functions = const ['ADMISSION'], n.FakePush? push}) async {
  final (server, s, phone) = await n.ready(tester, functions: functions, unread: 0, push: push);
  final all = Team(server)..conversations = [group(unread: 2, latest: last('Les affiches sont prêtes')), direct(amina, 'Amina', 'Marketing (responsable)'), direct(bruno, 'Suppléant', null)];
  all.said[team] = [message(1, text: 'Bonjour à tous', age: const Duration(minutes: 9)), message(2, text: 'Les affiches sont prêtes', age: const Duration(minutes: 5))];
  return (all, s, phone);
}

/// The administration closed: its clocks stop with it.
Future<void> leave(WidgetTester tester) => tester.pumpWidget(const SizedBox());

Future<void> openChat(WidgetTester tester) async {
  await tester.tap(find.byTooltip(RegExp('Messages de l’équipe')));
  await n.settle(tester);
}

void main() {
  test('lecture stricte : rien d’inattendu, aucun champ en plus', () {
    expect(ChatHome.parse(home([group(), direct(amina, 'Amina', 'Finances')])).conversations.last.direct, isTrue);
    expect(() => ChatHome.parse(home([{...group(), 'accountId': g.id()}])), throwsA(isA<ResponseShapeError>()));
    expect(() => ChatHome.parse(home([{...group(), 'kind': 'secret'}])), throwsA(isA<ResponseShapeError>()));
    expect(ChatPage.parse(page([message(1), message(2, kind: 'photo'), message(3, kind: 'removed', removedBy: 'founder')])).messages.map((m) => m.kind), ['text', 'photo', 'removed']);
    for (final wrong in [{...message(1), 'email': 'x'}, {...message(1), 'text': null}, {...message(1, kind: 'photo'), 'width': 0}, {...message(1), 'removedBy': 'amina'},
      {...message(1, kind: 'removed'), 'removedBy': null}]) {
      expect(() => ChatMessage.parse(wrong), throwsA(isA<ResponseShapeError>()), reason: '$wrong');
    }
    expect(() => ChatPage.parse({...page([]), 'stamp': '1&account=2'}), throwsA(isA<ResponseShapeError>()));
  });

  test('ce que le serveur refuserait est nettoyé ou arrêté avant', () {
    expect(chatClean('a\r\nb\tc\u0000d\u202Ee\u2066'), 'a\nb cde');
    expect(chatTextAccepted('  \n '), isFalse);
    expect(chatTextAccepted('é' * chatMaxText), isTrue);
    expect(chatTextAccepted('é' * (chatMaxText + 1)), isFalse);
    expect(chatTextAccepted('a\n' * chatMaxLines + 'b'), isFalse);
  });

  testWidgets('la bulle dit combien de messages attendent, et ouvre les groupes puis les personnes', (tester) async {
    final (all, s, _) = await ready(tester);
    all.unread = 2;
    await n.show(tester, s);
    expect(find.byTooltip('Messages de l’équipe, 2 non lus'), findsOneWidget);
    await openChat(tester);
    expect(find.text('Groupes'), findsOneWidget);
    expect(find.text('En privé'), findsOneWidget);
    expect(find.text('Amina : Les affiches sont prêtes'), findsOneWidget);
    expect(find.text('Suppléant'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await n.settle(tester);
    expect(find.text('Bonjour à tous'), findsOneWidget);
    expect(find.textContaining('Amina', findRichText: true), findsOneWidget, reason: 'son nom une seule fois au-dessus de deux messages de suite');
    expect(find.byType(NavigationBar), findsNothing, reason: 'la conversation prend tout l’écran du téléphone');
    expect(jsonDecode(all.sent('/reads').single.body), {'upTo': '2'});
    await tester.tap(find.byTooltip('Toutes les conversations'));
    await n.settle(tester);
    expect(find.byTooltip('Messages de l’équipe'), findsOneWidget, reason: 'tout est lu');
    await leave(tester);
  });

  testWidgets('écrire : le message part une fois, le champ se vide, il reste à l’écran', (tester) async {
    final (all, s, _) = await ready(tester);
    await n.show(tester, s);
    await openChat(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$amina')));
    await n.settle(tester);
    expect(find.textContaining('Seuls Amina (Marketing (responsable)) et toi'), findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(const Key('chat-send'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('chat-text')), '  Merci Amina  ');
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat-send')));
    await n.settle(tester);
    expect(jsonDecode(all.sent('$amina/messages').single.body), {'text': 'Merci Amina'});
    expect(find.text('Merci Amina'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('chat-text'))).controller!.text, isEmpty);
    expect(find.text('Envoi…'), findsNothing);
    await leave(tester);
  });

  testWidgets('un message qui ne part pas reste là, et repart avec la même clé', (tester) async {
    final (all, s, _) = await ready(tester);
    await n.show(tester, s);
    await openChat(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await n.settle(tester);
    all.refuses = g.problem(503, 'SERVICE_UNAVAILABLE');
    await tester.enterText(find.byKey(const Key('chat-text')), 'Réunion à 15 h');
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat-send')));
    await n.settle(tester);
    expect(find.text('Service momentanément indisponible.'), findsOneWidget);
    expect(find.text('Réunion à 15 h'), findsOneWidget);
    all.refuses = g.problem(429, 'RATE_LIMITED');
    await tester.tap(find.text('Réessayer'));
    await n.settle(tester);
    expect(find.textContaining('Trop de messages d’un coup'), findsOneWidget);
    all.refuses = null;
    await tester.tap(find.text('Réessayer'));
    await n.settle(tester);
    expect(find.text('Réessayer'), findsNothing);
    expect(find.text('Réunion à 15 h'), findsOneWidget);
    expect(all.sent('$team/messages').map((r) => r.headers['Idempotency-Key']).toSet(), hasLength(1));
    await leave(tester);
  });

  testWidgets('un texte commencé est encore là en revenant, ici et dans les autres pages', (tester) async {
    final (_, s, _) = await ready(tester);
    await n.show(tester, s);
    await openChat(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await n.settle(tester);
    await tester.enterText(find.byKey(const Key('chat-text')), 'Je finis plus tard');
    await tester.tap(find.byTooltip('Toutes les conversations'));
    await n.settle(tester);
    expect(find.text('Brouillon : Je finis plus tard'), findsOneWidget);
    await tester.tap(find.text('Candidatures').last);
    await n.settle(tester);
    await openChat(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await n.settle(tester);
    expect(find.text('Je finis plus tard'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('les images choisies se voient avant de partir, puis partent dans l’ordre avec le texte', (tester) async {
    final (all, s, _) = await ready(tester);
    final chat = TeamChat(s), picture = (await tester.runAsync(() => dot()))!;
    chat..visible(true)..openConversation(team);
    int? asked;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TeamChatPage(chat: chat, picker: (most) async {
      asked = most;
      return ChosenPictures([ChatPicture('a.png', picture), ChatPicture('b.png', picture)], unreadable: 1);
    }))));
    await n.settle(tester);
    await tester.tap(find.byTooltip('Envoyer une image'));
    await n.settle(tester);
    expect(asked, chatPicturesAtOnce);
    expect(find.text('Une image n’a pas pu être lue. Choisis une photo JPEG ou PNG.'), findsOneWidget);
    expect(find.byTooltip('Enlever l’image 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Enlever l’image 2'));
    await n.settle(tester);
    expect(all.sent('/pictures'), isEmpty, reason: 'rien ne part sans « Envoyer »');
    await tester.enterText(find.byKey(const Key('chat-text')), 'La nouvelle affiche');
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat-send')));
    await n.settle(tester);
    final posts = all.server.requests.where((r) => r.method == 'POST' && r.url.path.contains(team) && !r.url.path.endsWith('/reads')).toList();
    expect(posts.map((r) => r.url.path.split('/').last), ['pictures', 'messages']);
    expect(posts.first.headers['Content-Type'], 'image/png');
    expect(posts.first.bodyBytes, picture);
    expect(find.byTooltip(RegExp('Enlever l’image')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    chat.dispose();
  });

  testWidgets('une image se lit quand elle arrive à l’écran, se rouvre, et dit quand elle manque', (tester) async {
    final (all, s, _) = await ready(tester);
    final photo = message(3, kind: 'photo');
    all.said[team]!.add(photo);
    var answers = 0;
    all.server.on('GET $root/$team/messages/${photo['id']}/picture', (_) => ++answers == 1 ? g.problem(503, 'SERVICE_UNAVAILABLE')
        : http.Response.bytes([0xFF, 0xD8, 0xFF, 0xD9], 200, headers: {'content-type': 'image/jpeg', 'cache-control': 'no-store'}));
    await n.show(tester, s);
    await openChat(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await n.settle(tester);
    expect(find.text('Toucher pour réessayer'), findsOneWidget);
    await tester.tap(find.text('Toucher pour réessayer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump();
    tester.takeException(); // four bytes are not a picture for the drawing: only the reading is checked here
    expect(answers, 2);
    expect(find.text('Toucher pour réessayer'), findsNothing);
    await leave(tester);
    tester.takeException();
  });

  testWidgets('retirer demande d’abord, puis efface pour tous ; ce qui n’est pas à soi n’a pas le bouton', (tester) async {
    final (all, s, _) = await ready(tester);
    final hers = all.said[team]!.first, gone = {...message(1, kind: 'removed', removedBy: 'founder', id: hers['id'] as String)};
    all.said[team]![1] = {...all.said[team]![1], 'removable': false};
    all.server.on('POST $root/$team/messages/${hers['id']}/removals', (_) { all.said[team]![0] = gone; return g.json(200, gone); });
    await n.show(tester, s);
    await openChat(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await n.settle(tester);
    await tester.tap(find.text('Les affiches sont prêtes'));
    await n.settle(tester);
    expect(find.text('Copier'), findsOneWidget);
    expect(find.text('Retirer'), findsNothing);
    await tester.tap(find.text('Bonjour à tous'));
    await n.settle(tester);
    await tester.tap(find.text('Retirer'));
    await n.settle(tester);
    expect(find.text('Retirer ce message ?'), findsOneWidget);
    await tester.tap(find.text('Garder'));
    await n.settle(tester);
    expect(all.sent('/removals'), isEmpty);
    await tester.tap(find.text('Retirer'));
    await n.settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await n.settle(tester);
    expect(find.text('Bonjour à tous'), findsNothing);
    expect(find.text('Message retiré par le fondateur'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('une conversation ouverte se met à jour seule, sauf quand personne n’est là', (tester) async {
    final (all, s, _) = await ready(tester);
    var clock = DateTime.now();
    final chat = TeamChat(s, now: () => clock);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TeamChatPage(chat: chat))));
    chat..start()..visible(true)..openConversation(team);
    await n.settle(tester);
    all.said[team]!.add(message(9, text: 'Tu es là ?'));
    clock = clock.add(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    await n.settle(tester);
    expect(find.text('Tu es là ?'), findsOneWidget);
    // Nothing touched for more than five minutes: an administration left alone is not kept open.
    clock = clock.add(const Duration(minutes: 6));
    final before = all.server.requests.length;
    await tester.pump(const Duration(seconds: 30));
    await n.settle(tester);
    expect(all.server.requests.length, before);
    chat.arrived();
    expect(chat.news, isTrue);
    chat.touch();
    await n.settle(tester);
    expect(all.server.requests.length, greaterThan(before));
    // Somewhere else, only the number, once a minute.
    chat.visible(false);
    final asked = all.server.requests.length;
    for (var i = 0; i < 11; i++) { clock = clock.add(const Duration(seconds: 5)); await tester.pump(const Duration(seconds: 5)); }
    await n.settle(tester);
    expect(all.server.requests.length - asked, lessThanOrEqualTo(1));
    await tester.pumpWidget(const SizedBox());
    chat.dispose();
  });

  testWidgets('retiré d’un service pendant la lecture : la conversation se ferme', (tester) async {
    final (all, s, _) = await ready(tester);
    await n.show(tester, s);
    await openChat(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await n.settle(tester);
    all.conversations = [direct(amina, 'Amina', 'Marketing (responsable)')];
    await tester.pump(const Duration(seconds: 5));
    await n.settle(tester);
    await tester.tap(find.byTooltip('Toutes les conversations'));
    await n.settle(tester);
    expect(find.text('Toute l’équipe'), findsNothing);
    expect(find.text('Amina'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('une notification de message ouvre « Messages »', (tester) async {
    final (_, s, phone) = await ready(tester);
    await n.show(tester, s);
    phone.opened!('messages');
    await n.settle(tester);
    expect(find.text('Groupes'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('sur un ordinateur, la liste à côté de la conversation ; Entrée envoie, Maj + Entrée passe à la ligne', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final (all, s, _) = await ready(tester);
      await n.show(tester, s, size: const Size(1366, 768));
      await openChat(tester);
      expect(find.text('Choisis une conversation'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('chat-row-$team')));
      await n.settle(tester);
      expect(find.text('Groupes'), findsOneWidget);
      expect(find.text('Bonjour à tous'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('chat-text')), 'Bien reçu');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await n.settle(tester);
      expect(all.sent('$team/messages'), isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await n.settle(tester);
      expect(all.sent('$team/messages'), hasLength(1));
      await leave(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('chaque personne de l’équipe a « Messages », et arrive quand même sur son travail', (tester) async {
    for (final functions in [['ADMISSION'], ['MEDIA'], ['HABILITATIONS', 'TEAM', 'AUDIT']]) {
      final (_, s, _) = await n.ready(tester, functions: functions, unread: 0);
      expect(pagesFor(s).last, AdminSection.messages);
      expect(pagesFor(s).first, isNot(AdminSection.messages));
    }
  });

  testWidgets('quatre outils : aucun ne part dans « Plus », la bulle suffit et aucun onglet n’est allumé', (tester) async {
    final (_, s, _) = await ready(tester, functions: const ['STATISTICS', 'MEDIA', 'TEAM']);
    await n.show(tester, s);
    expect(find.text('Plus'), findsNothing);
    expect(find.byType(NavigationDestination), findsNWidgets(4));
    await openChat(tester);
    expect(find.text('Groupes'), findsOneWidget);
    expect(find.descendant(of: find.byType(NavigationBar), matching: find.byIcon(Icons.home)), findsNothing);
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.byType(NavigationDestination)).first);
    await n.settle(tester);
    expect(find.text('Groupes'), findsNothing, reason: 'le premier onglet répond même depuis « Messages »');
    await leave(tester);
  });

  testWidgets('rien ne déborde, du plus petit téléphone à l’ordinateur, en clair et en sombre, en grand texte', (tester) async {
    await n.realTypeface(tester);
    addTearDown(() => buildAdminTheme());
    for (final dark in [true, false]) {
      for (final (size, scale) in const [(Size(280, 653), 1.0), (Size(320, 568), 1.0), (Size(360, 640), 1.6), (Size(390, 844), 1.0), (Size(800, 360), 1.0), (Size(1024, 768), 1.0), (Size(1440, 900), 1.3)]) {
        final (all, s, _) = await ready(tester, functions: const ['HABILITATIONS', 'TEAM', 'AUDIT']);
        all.unread = 12;
        all.said[team]!.addAll([message(3, text: 'https://ouimoon.com/${'a' * 90} puis un texte assez long pour passer à la ligne plusieurs fois sur un petit écran.'), message(4, mine: true, text: 'Oui'),
          message(5, kind: 'removed', removedBy: 'founder'), message(6, kind: 'photo', mine: true, width: 400, height: 1900), message(7, kind: 'photo', width: 2000, height: 300)]);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await n.show(tester, s, size: size, theme: buildAdminTheme(dark: dark));
        await openChat(tester);
        expect(tester.takeException(), isNull, reason: 'liste $size $scale');
        await tester.tap(find.byKey(ValueKey('chat-row-$team')));
        await n.settle(tester);
        await tester.enterText(find.byKey(const Key('chat-text')), 'Un texte\nsur\nplusieurs\nlignes');
        await tester.pump();
        await tester.drag(find.byType(ListView).last, const Offset(0, 300));
        await n.settle(tester);
        expect(tester.takeException(), isNull, reason: 'conversation $size $scale');
        await leave(tester);
      }
    }
  });
}

/// A real picture of two pixels.
Future<Uint8List> dot() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 2, 2), Paint()..color = const Color(0xFF0A7A3B));
  final image = await recorder.endRecording().toImage(2, 2);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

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
  'stamp': '${all.isEmpty ? 0 : all.last['seq']}-${all.where((m) => m['kind'] == 'removed').length}', 'messages': all, 'more': more};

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
    expect(find.textContaining('Vous êtes deux à lire ici : Amina et toi.'), findsOneWidget);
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
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TeamChatPage(chat: chat, picker: (most, reading) async {
      reading();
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
    all.server.routes['GET $root/$team/messages'] = [(_) => g.problem(404, 'NOT_FOUND')];
    await tester.pump(const Duration(seconds: 5));
    await n.settle(tester);
    await tester.pump(const Duration(seconds: 5));
    await n.settle(tester);
    expect(find.text('Toute l’équipe'), findsNothing);
    expect(find.text('Amina'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('la session se ferme pendant l’envoi : rien n’est perdu, et le message part seul au retour', (tester) async {
    final (all, s, _) = await ready(tester);
    await n.show(tester, s);
    await openChat(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$amina')));
    await n.settle(tester);
    await tester.enterText(find.byKey(const Key('chat-text')), 'Un brouillon pour Amina');
    await tester.tap(find.byTooltip('Toutes les conversations'));
    await n.settle(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await n.settle(tester);
    all.refuses = g.problem(401, 'INVALID_ADMIN_SESSION');
    await tester.enterText(find.byKey(const Key('chat-text')), 'La réunion est à 16 h');
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat-send')));
    await n.settle(tester);
    expect(s.admin, isNull);
    await leave(tester);
    all.refuses = null;
    await tester.runAsync(() => s.openWithAuthenticator('123456'));
    await n.show(tester, s);
    expect(find.text('La réunion est à 16 h'), findsOneWidget, reason: 'on revient dans la conversation, pas sur l’accueil');
    expect(find.text('Réessayer'), findsNothing);
    final sent = all.sent('$team/messages');
    expect(sent, hasLength(2));
    expect(sent.map((r) => r.headers['Idempotency-Key']).toSet(), hasLength(1));
    await tester.tap(find.byTooltip('Toutes les conversations'));
    await n.settle(tester);
    expect(find.text('Brouillon : Un brouillon pour Amina'), findsOneWidget);
    // « Se déconnecter » forgets everything that was begun here.
    await leave(tester);
    await tester.runAsync(s.logout);
    await tester.runAsync(() async { await s.signIn('paul.etoa@gmail.com', 'Ndole-et-plantain-2026'); await s.openWithAuthenticator('123456'); });
    await n.show(tester, s);
    await openChat(tester);
    expect(find.textContaining('Brouillon'), findsNothing);
    await leave(tester);
  });

  testWidgets('sans réponse, le même envoi repart seul deux fois avant de dire quelque chose', (tester) async {
    final (all, s, _) = await ready(tester);
    await n.show(tester, s);
    await openChat(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await n.settle(tester);
    var lost = 0;
    final route = all.server.routes['POST $root/$team/messages']!;
    all.server.routes['POST $root/$team/messages'] = [(request) { if (lost++ == 0) throw http.ClientException('coupé'); return route.first(request); }];
    await tester.enterText(find.byKey(const Key('chat-text')), 'Je suis en route');
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat-send')));
    await n.settle(tester);
    await tester.pump(const Duration(seconds: 2));
    await n.settle(tester);
    expect(find.text('Je suis en route'), findsOneWidget);
    expect(find.text('Réessayer'), findsNothing);
    expect(all.sent('$team/messages').map((r) => r.headers['Idempotency-Key']).toSet(), hasLength(1));
    await leave(tester);
  });

  testWidgets('ce qui arrive sous les yeux est dit lu tout de suite, sans attendre la liste', (tester) async {
    final (all, s, _) = await ready(tester);
    await n.show(tester, s);
    await openChat(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await n.settle(tester);
    final before = all.sent('$team/reads').length;
    all.said[team]!.add(message(9, text: 'Tu es là ?'));
    await tester.pump(const Duration(seconds: 5));
    await n.settle(tester);
    expect(all.sent('$team/reads').length, before + 1);
    expect(jsonDecode(all.sent('$team/reads').last.body), {'upTo': '9'});
    await tester.pump(const Duration(seconds: 5));
    await n.settle(tester);
    expect(all.sent('$team/reads').length, before + 1, reason: 'une fois suffit');
    await leave(tester);
  });

  testWidgets('un ancien message retiré disparaît aussi chez qui l’avait remonté', (tester) async {
    final (all, s, _) = await ready(tester);
    final old = message(1, text: 'Le code du coffre'), recent = [for (var i = 2; i <= 6; i++) message(i)];
    var removed = 0;
    Map<String, Object?> first() => removed == 0 ? old : {...message(1, kind: 'removed', removedBy: 'author', id: old['id'] as String)};
    all.server.routes['GET $root/$team/messages'] = [(request) {
      final asked = request.url.queryParameters;
      if (asked['before'] != null) return g.json(200, {...page([first()]), 'stamp': '6-$removed'});
      return asked['known'] == '6-$removed' ? n.empty() : g.json(200, {...page(recent, more: true), 'stamp': '6-$removed'});
    }];
    await n.show(tester, s);
    await openChat(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await n.settle(tester);
    await tester.tap(find.text('Messages plus anciens'));
    await n.settle(tester);
    expect(find.text('Le code du coffre'), findsOneWidget);
    removed = 7;
    await tester.pump(const Duration(seconds: 5));
    await n.settle(tester);
    expect(find.text('Le code du coffre'), findsNothing);
    expect(find.text('Message retiré'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('entre téléphone et ordinateur, on peut toujours sortir de la conversation', (tester) async {
    for (final size in const [Size(700, 1000), Size(859, 1000), Size(860, 1000), Size(880, 1000), Size(899, 1000), Size(900, 1000), Size(844, 390), Size(932, 430)]) {
      final (_, s, _) = await ready(tester);
      await n.show(tester, s, size: size);
      await openChat(tester);
      await tester.tap(find.byKey(ValueKey('chat-row-$team')));
      await n.settle(tester);
      final back = find.byTooltip('Toutes les conversations').evaluate().isNotEmpty, menu = find.text('Candidatures').evaluate().isNotEmpty;
      expect(back || menu, isTrue, reason: '$size');
      expect(tester.takeException(), isNull, reason: '$size');
      if (back) {
        await tester.binding.handlePopRoute();
        await n.settle(tester);
        expect(find.text('Groupes'), findsOneWidget, reason: 'le retour du téléphone ramène à la liste, $size');
      }
      await leave(tester);
    }
  });

  testWidgets('un message arrive pendant qu’on lit plus haut : rien ne bouge, puis la flèche ramène en bas', (tester) async {
    final (all, s, _) = await ready(tester);
    all.said[team] = [for (var i = 1; i <= 40; i++) message(i)];
    await n.show(tester, s);
    await openChat(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await n.settle(tester);
    expect(find.text('Message 40'), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView).last, const Offset(0, 900));
    await n.settle(tester);
    final read = find.textContaining(RegExp(r'^Message \d+$')).evaluate().map((e) => (e.widget as Text).data!).toList(), marker = find.text(read[read.length ~/ 2]);
    final place = tester.getTopLeft(marker);
    all.said[team]!.addAll([message(41), message(42)]);
    await tester.pump(const Duration(seconds: 5));
    await n.settle(tester);
    expect(tester.getTopLeft(marker), place);
    await tester.tap(find.byIcon(Icons.arrow_downward));
    await n.settle(tester);
    expect(find.text('Message 42'), findsOneWidget);
    expect(find.text('Message 40'), findsOneWidget);
    // At the bottom, the next one shows by itself.
    all.said[team]!.add(message(43));
    await tester.pump(const Duration(seconds: 5));
    await n.settle(tester);
    expect(find.text('Message 43'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('en lisant un peu plus haut, ce qui arrive est annoncé, et n’est dit lu qu’une fois vu', (tester) async {
    final (all, s, _) = await ready(tester);
    all.said[team] = [for (var i = 1; i <= 40; i++) message(i)];
    await n.show(tester, s);
    await openChat(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await n.settle(tester);
    final before = all.sent('$team/reads').length;
    // Only a little: no arrow for so short a way.
    await tester.drag(find.byType(CustomScrollView).last, const Offset(0, 170));
    await n.settle(tester);
    expect(find.byIcon(Icons.arrow_downward), findsNothing);
    all.said[team]!.add(message(41));
    await tester.pump(const Duration(seconds: 5));
    await n.settle(tester);
    expect(find.text('1 nouveau message'), findsOneWidget);
    expect(all.sent('$team/reads').length, before, reason: 'pas encore vu : le téléphone peut encore prévenir');
    all.said[team]!.add(message(42));
    await tester.pump(const Duration(seconds: 5));
    await n.settle(tester);
    await tester.tap(find.text('2 nouveaux messages'));
    await n.settle(tester);
    expect(find.text('Message 42'), findsOneWidget);
    expect(find.textContaining(RegExp('nouveaux? message')), findsNothing);
    expect(jsonDecode(all.sent('$team/reads').last.body), {'upTo': '42'});
    expect(all.sent('$team/reads').length, before + 1);
    await leave(tester);
  });

  testWidgets('sur un téléphone, une panne de la liste se dit aussi dans la conversation', (tester) async {
    final (all, s, _) = await ready(tester);
    await n.show(tester, s);
    await openChat(tester);
    all.server.routes['GET $root'] = [(_) => throw http.ClientException('coupé')];
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump();
    expect(find.text('Réessayer'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing, reason: 'jamais un rond qui tourne sans rien dire');
    all.server.routes['GET $root'] = [(_) => g.json(200, home(all.conversations))];
    await tester.tap(find.text('Réessayer'));
    await n.settle(tester);
    expect(find.text('Réessayer'), findsNothing);
    expect(find.text('Bonjour à tous'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('une image restée longtemps sans réponse le dit au lieu de recommencer seule', (tester) async {
    final (all, s, _) = await ready(tester);
    final picture = (await tester.runAsync(() => dot()))!;
    var clock = DateTime.now(), asked = 0;
    final chat = TeamChat(s, now: () => clock)..visible(true)..openConversation(team);
    await n.settle(tester);
    all.server.routes['POST $root/$team/pictures'] = [(_) { asked++; clock = clock.add(const Duration(minutes: 1)); throw http.ClientException('coupé'); }];
    final one = chat.thread(team)..pictures.add(ChatPicture('a.png', picture));
    // The list is cut too: nothing says that the server is back.
    all.server.routes['GET $root'] = [(_) => throw http.ClientException('coupé')];
    all.server.routes['GET $root/$team/messages'] = [(_) => throw http.ClientException('coupé')];
    chat.send(team);
    await n.settle(tester);
    expect(asked, 1);
    expect(one.outgoing.single.problem, contains('rien ne partira en double'));
    chat.dispose();
  });

  testWidgets('arrivé sans que la réponse revienne : la ligne rouge s’en va seule, et rien ne part en double', (tester) async {
    final (all, s, _) = await ready(tester);
    var clock = DateTime.now();
    final chat = TeamChat(s, now: () => clock)..visible(true)..openConversation(team);
    await n.settle(tester);
    final route = all.server.routes['POST $root/$team/messages']!.first;
    Map<String, Object?>? arrived;
    var answers = false;
    all.server.routes['POST $root/$team/messages'] = [(request) async {
      if (arrived == null) { arrived = jsonDecode((await route(request)).body) as Map<String, Object?>; } else if (answers) { return g.json(201, {...arrived!, 'idempotentReplay': true}); }
      throw http.ClientException('coupé');
    }];
    final list = all.server.routes['GET $root']!;
    all.server.routes['GET $root'] = [(_) => throw http.ClientException('coupé')];
    final one = chat.thread(team)..draft.text = 'Je suis en route';
    chat.send(team);
    for (var i = 0; i < 3; i++) { await n.settle(tester); await tester.pump(const Duration(seconds: 2)); }
    expect(one.outgoing.single.failed, isTrue);
    answers = true;
    all.server.routes['GET $root'] = list;
    final asked = all.sent('$team/messages').length;
    await chat.refresh(byPerson: true);
    await n.settle(tester);
    expect(all.sent('$team/messages'), hasLength(asked), reason: 'pas tout de suite : le serveur souffle');
    clock = clock.add(const Duration(seconds: 16));
    await chat.refresh(byPerson: true);
    await n.settle(tester);
    expect(one.outgoing, isEmpty);
    expect(one.messages.where((m) => m.text == 'Je suis en route'), hasLength(1));
    expect(all.sent('$team/messages').map((r) => r.headers['Idempotency-Key']).toSet(), hasLength(1));
    chat.dispose();
  });

  testWidgets('envoyé pendant une lecture : le message d’un autre, pas encore là, n’est pas dit lu', (tester) async {
    final (all, s, _) = await ready(tester);
    final chat = TeamChat(s)..visible(true)..openConversation(team);
    await n.settle(tester);
    all.conversations = [group(), ...all.conversations.skip(1)];
    final one = chat.thread(team);
    expect(one.reported, 2);
    // Another one's message 100 is on the server; the answers to the reads are still those of before.
    all.server.routes['GET $root/$team/messages'] = [(_) => n.empty()];
    one.draft.text = 'Bonjour';
    chat.send(team);
    await n.settle(tester);
    expect(one.messages.last.seq, 101);
    expect(one.reported, 2);
    all.said[team]!.insert(2, message(100, text: 'Et l’affiche ?'));
    all.server.routes['GET $root/$team/messages'] = [(_) => g.json(200, page(all.said[team]!))];
    await chat.refresh(byPerson: true);
    await n.settle(tester);
    expect(one.messages.map((m) => m.seq), [1, 2, 100, 101]);
    expect(jsonDecode(all.sent('$team/reads').last.body), {'upTo': '101'});
    chat.dispose();
  });

  testWidgets('la liste : un message retiré n’accuse personne, et des images pas encore parties sont un brouillon', (tester) async {
    final (all, s, _) = await ready(tester);
    final picture = (await tester.runAsync(() => dot()))!;
    all.conversations = [group(latest: last(null, kind: 'removed')), direct(amina, 'Amina', 'Marketing (responsable)')];
    final chat = TeamChat(s)..visible(true);
    chat.thread(amina).pictures.addAll([ChatPicture('a.png', picture), ChatPicture('b.png', picture)]);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TeamChatPage(chat: chat))));
    chat.refresh();
    await n.settle(tester);
    expect(find.text('Message retiré'), findsOneWidget);
    expect(find.text('Brouillon : 2 images'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    chat.dispose();
  });

  testWidgets('trop d’images d’un coup : le nombre laissé de côté est dit', (tester) async {
    final (_, s, _) = await ready(tester);
    final picture = (await tester.runAsync(() => dot()))!, chat = TeamChat(s)..visible(true)..openConversation(team);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TeamChatPage(chat: chat, picker: (most, reading) async =>
        ChosenPictures([for (var i = 0; i < most; i++) ChatPicture('$i.png', picture)], tooMany: 4)))));
    await n.settle(tester);
    await tester.tap(find.byTooltip('Envoyer une image'));
    await n.settle(tester);
    expect(find.text('10 images au plus à la fois : les 4 dernières n’ont pas été prises.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    chat.dispose();
  });

  testWidgets('téléphone couché, clavier ouvert : le texte et « Envoyer » restent entiers', (tester) async {
    for (final size in const [Size(844, 390), Size(932, 430), Size(800, 360)]) {
      final (_, s, _) = await ready(tester);
      await n.show(tester, s, size: size);
      await openChat(tester);
      await tester.tap(find.byKey(ValueKey('chat-row-$team')));
      await n.settle(tester);
      await tester.enterText(find.byKey(const Key('chat-text')), 'Un texte\nsur\nplusieurs\nlignes');
      final room = 160.0;
      tester.view.viewInsets = FakeViewPadding(bottom: size.height - room);
      await n.settle(tester);
      expect(tester.takeException(), isNull, reason: '$size');
      final send = tester.getRect(find.byKey(const Key('chat-send'))), field = tester.getRect(find.byKey(const Key('chat-text')));
      expect(send.top >= 0 && send.bottom <= room, isTrue, reason: '$size : $send');
      expect(field.top >= 0 && field.bottom <= room, isTrue, reason: '$size : $field');
      expect((tester.widget<TextField>(find.byKey(const Key('chat-text')))).controller!.text, contains('plusieurs'));
      tester.view.resetViewInsets();
      await n.settle(tester);
      expect(find.text('Toute l’équipe'), findsWidgets, reason: 'la barre revient avec la place');
      await leave(tester);
    }
  });

  testWidgets('trop de lignes : la raison est écrite, le bouton reste fermé', (tester) async {
    final (_, s, _) = await ready(tester);
    await n.show(tester, s);
    await openChat(tester);
    await tester.tap(find.byKey(ValueKey('chat-row-$team')));
    await n.settle(tester);
    await tester.enterText(find.byKey(const Key('chat-text')), 'a\n' * chatMaxLines + 'b');
    await n.settle(tester);
    expect(find.text('Trop de lignes : $chatMaxLines au plus dans un message.'), findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(const Key('chat-send'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('chat-text')), 'a' * (chatMaxText - 1));
    await n.settle(tester);
    expect(find.text('Encore 1 caractère.'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('une notification de message ouvre « Messages »', (tester) async {
    final (_, s, phone) = await ready(tester);
    await n.show(tester, s);
    phone.opened!('messages');
    await n.settle(tester);
    expect(find.text('Groupes'), findsOneWidget);
    await leave(tester);
    // Touched while the number of the bubble is still being asked: the list does not wait for the next round.
    final (all, again, other) = await ready(tester);
    final slow = Completer<http.Response>();
    all.server.routes['GET $root/unread'] = [(_) => slow.future];
    await n.show(tester, again);
    other.opened!('messages');
    await tester.pump();
    slow.complete(g.json(200, {'count': 2}));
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
        await tester.drag(find.byType(CustomScrollView).last, const Offset(0, 300));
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

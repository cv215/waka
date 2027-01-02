import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/home/presentation/account_tab.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/commercial_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/referral_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/referrals/presentation/referral_page.dart';
import 'package:waka_mobile/features/referrals/presentation/sponsor_code.dart';

import 'login_flow_test.dart' show MemoryStore, paulEmail, paulPassword;
import 'navigation_test.dart' show SignUpGateway;

/// Mirrors K109: open until a code is kept or a ride is paid; asked until an answer.
class SponsorServer extends SignUpGateway implements ReferralGateway, SponsorInvitationGateway {
  static const sponsor = 'BCDFGH78';
  bool open = true, answered = false, failing = false, silent = false, unsaid = false;
  /// How long the server takes to keep a code.
  Duration slow = Duration.zero;
  final calls = <String>[];

  @override
  Future<SponsorInvitation> sponsorInvitation(LoginSession s, String client) async {
    if (silent) await Future<void>.delayed(const Duration(minutes: 1));
    if (failing) throw const PhotoProblem(PhotoFailure.uncertain);
    calls.add('read');
    return SponsorInvitation(open: open, ask: open && !answered);
  }
  @override
  Future<void> answerSponsorInvitation(LoginSession s, String client, String answer) async {
    if (unsaid) throw const PhotoProblem(PhotoFailure.uncertain);
    calls.add(answer);
    answered = true;
  }
  @override
  Future<ReferralView> referral(LoginSession s, String client) async => ReferralView('WAKA2345', !open, open ? null : DateTime.utc(2026, 12, 30));
  @override
  Future<LinkageView> attachReferrer(LoginSession s, String client, String code) async {
    calls.add('sponsor:$code');
    if (slow > Duration.zero) await Future<void>.delayed(slow);
    if (code != sponsor) throw const PhotoProblem(PhotoFailure.codeNotRecognized);
    open = false;
    return LinkageView(DateTime.utc(2026, 12, 30), true);
  }
}

/// K119 (founder, 1 January 2027): the same server, which knows the prospectors too.
class _ProspectorServer extends SponsorServer implements WelcomeGateway {
  String? prospector;
  /// He left, or is on a break.
  bool gone = false;
  @override
  Future<WelcomeView> welcome(LoginSession s, String client) async => WelcomeView(ask: false, commercial: prospector, codeOpen: open);
  @override
  Future<void> answerWelcome(LoginSession s, String client, String source) async {}
  @override
  Future<CommercialName> lookCommercial(LoginSession s, String client, String code) async {
    if (!gone) return const CommercialName('Serge N.', 'DOUALA');
    calls.add('look:$code');
    throw const PhotoProblem(PhotoFailure.codeNotRecognized);
  }
  @override
  Future<String> attachCommercial(LoginSession s, String client, String code, CodeSide side) async {
    calls.add('prospector:$code');
    open = false;
    return prospector = 'Serge N.';
  }
  @override
  Future<ReferralView> referral(LoginSession s, String client) async => const ReferralView('WAKA2345', false, null);
}

final _title = find.text('Tu as un code de parrainage\u00a0?');
final _field = find.byKey(const Key('sponsor-code'));

Future<LoginFlow> _signedIn(SponsorServer server) async {
  server.name = 'Paul Etoa';
  final flow = LoginFlow(server, MemoryStore());
  addTearDown(flow.dispose);
  await flow.initialize();
  await flow.signInWithEmail(paulEmail, paulPassword);
  await flow.checkAccount();
  return flow;
}

/// A page whose button orders the first ride, as « Commander » does.
Future<List<String>> _firstRide(WidgetTester tester, SponsorServer server, {Size size = const Size(390, 844), LoginFlow? login}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final flow = login ?? await _signedIn(server), orders = <String>[];
  await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: Scaffold(body: Builder(builder: (context) => TextButton(
      onPressed: () async => orders.add(await sponsorCodeFirst(context, flow, next: 'Ta commande continue juste après.') ? 'ordered' : 'kept back'), child: const Text('Commander'))))));
  return orders;
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('lecture stricte de la réponse du serveur', () {
    expect(SponsorInvitation.parse({'open': true, 'ask': false}).open, isTrue);
    for (final bad in [{'open': true}, {'open': 1, 'ask': false}, {'open': false, 'ask': true}, {'open': true, 'ask': true, 'code': 'X'}, null]) {
      expect(() => SponsorInvitation.parse(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
  });

  testWidgets('première course : le code du prospecteur scanné puis remis à plus tard est déjà dans la case', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'ouimoon.commercialCode': 'EMBRGA', 'ouimoon.sponsorCode': 'BCDFGH78'});
    final server = SponsorServer(), orders = await _firstRide(tester, server, size: const Size(320, 568));
    await _tap(tester, 'Commander');
    expect(_title, findsNothing, reason: 'a prospector is not a sponsor');
    expect(find.text('On t’a donné un code\u00a0?'), findsOneWidget);
    expect(find.textContaining('avec lui tu n’as pas de parrain'), findsOneWidget);
    expect(tester.widget<TextField>(_field).controller!.text, 'EMBRGA');
    expect(orders, isEmpty, reason: 'nothing leaves before the person says yes');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());

    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: SponsorCodePage(login: await _signedIn(SponsorServer()))));
    await tester.pumpAndSettle();
    expect(find.textContaining('avec lui tu n’as pas de parrain'), findsOneWidget);
    expect(find.textContaining('reçoit un bonus'), findsNothing);
    expect(tester.widget<TextField>(_field).controller!.text, 'EMBRGA');
  });

  testWidgets('le code scanné d’un prospecteur parti ne revient plus, et laisse la place à celui du lien d’un parrain', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'ouimoon.commercialCode': 'EMBRGA', 'ouimoon.sponsorCode': 'BCDFGH78'});
    final server = _ProspectorServer()..gone = true, login = await _signedIn(server);
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: SponsorCodePage(login: login)));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_field).controller!.text, 'EMBRGA');
    await _tap(tester, 'Enregistrer ce code');
    expect(find.textContaining('n’est pas reconnu'), findsOneWidget);
    await _tap(tester, 'Enregistrer ce code');
    expect(find.textContaining('n’est pas reconnu'), findsOneWidget, reason: 'the same answer, without using up another try');
    expect(server.calls.where((call) => call == 'look:EMBRGA'), hasLength(1));
    await tester.pumpWidget(const SizedBox());

    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: SponsorCodePage(login: login)));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_field).controller!.text, 'BCDFGH78');
    expect(find.textContaining('avec lui tu n’as pas de parrain'), findsNothing);
  });

  testWidgets('première course : le code est demandé, gardé, puis la course part', (tester) async {
    final server = SponsorServer(), orders = await _firstRide(tester, server);
    await _tap(tester, 'Commander');
    expect(_title, findsOneWidget);
    expect(find.textContaining('dès que ta première course est payée'), findsOneWidget);
    expect(find.textContaining('Ta commande continue juste après.'), findsOneWidget, reason: 'what the two buttons do is said');
    expect(orders, isEmpty);
    await tester.enterText(_field, 'abc');
    await _tap(tester, 'Enregistrer et continuer');
    expect(find.textContaining('8 caractères'), findsOneWidget);
    await tester.enterText(_field, 'ZZZZ ZZZZ');
    await _tap(tester, 'Enregistrer et continuer');
    expect(find.textContaining('n’est pas reconnu'), findsOneWidget);
    await tester.enterText(_field, 'bcdf-gh78');
    await _tap(tester, 'Enregistrer et continuer');
    expect(_title, findsNothing);
    expect(orders, ['ordered']);
    expect(server.calls, ['read', 'sponsor:ZZZZZZZZ', 'sponsor:BCDFGH78']);
    expect(find.text('Parrain enregistré.'), findsOneWidget, reason: 'the person sees that it is done');
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('le code d’un prospecteur est pris ici aussi, après un oui ; « Non » garde la fenêtre et la course attend', (tester) async {
    final server = _ProspectorServer(), orders = await _firstRide(tester, server);
    await _tap(tester, 'Commander');
    await tester.enterText(_field, 'krt-wpq');
    // The button turns while the name is shown: time passes instead of waiting for it to stop.
    Future<void> keep() async {
      await tester.ensureVisible(find.text('Enregistrer et continuer'));
      await tester.tap(find.text('Enregistrer et continuer'));
      for (var i = 0; i < 6; i++) { await tester.pump(const Duration(milliseconds: 100)); }
    }
    await keep();
    expect(find.text('Serge N. · Douala'), findsOneWidget);
    await _tap(tester, 'Non, corriger');
    expect(_title, findsOneWidget);
    expect(server.calls, ['read']);
    expect(orders, isEmpty);
    await keep();
    await _tap(tester, 'Oui, enregistrer');
    expect(_title, findsNothing);
    expect(server.calls, ['read', 'prospector:KRTWPQ']);
    expect(orders, ['ordered']);
    expect(find.text('Inscrit avec Serge N.'), findsOneWidget);
    expect(find.text('Parrain enregistré.'), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('« Parrainage » d’une personne inscrite par un prospecteur : elle sait pourquoi elle n’a pas de parrain', (tester) async {
    final server = _ProspectorServer()..open = false..prospector = 'Serge N.', flow = await _signedIn(server);
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: ReferralPage(login: flow)));
    await tester.pumpAndSettle();
    final told = find.textContaining('Tu t’es inscrit avec Serge N.');
    await tester.scrollUntilVisible(told, 200, scrollable: find.byType(Scrollable).first);
    expect(told, findsOneWidget);
    expect(find.text('Mettre le code de mon parrain'), findsNothing);
  });

  testWidgets('« Plus tard » et « Je n’ai pas de code » ne se ressemblent pas, et disent ce qu’ils font', (tester) async {
    await _firstRide(tester, SponsorServer());
    await _tap(tester, 'Commander');
    expect(find.widgetWithText(OutlinedButton, 'Plus tard'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Je n’ai pas de code'), findsOneWidget);
    expect(find.text('Tu le mettras toi-même dans Compte.'), findsOneWidget);
    expect(find.text('On ne te le demandera plus.'), findsOneWidget);
  });

  testWidgets('premier voyage : la fenêtre parle du voyage, pas de la course', (tester) async {
    final flow = await _signedIn(SponsorServer());
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: Scaffold(body: Builder(builder: (context) => TextButton(
        onPressed: () => sponsorCodeFirst(context, flow, trip: true, next: 'Ta réservation continue juste après.'), child: const Text('Réserver'))))));
    await _tap(tester, 'Réserver');
    expect(find.textContaining('dès que ton premier voyage est payé'), findsOneWidget);
  });

  testWidgets('pendant l’enregistrement, rien d’autre ne se touche ; la fenêtre tirée vers le bas ne ferme pas l’écran', (tester) async {
    final server = SponsorServer()..slow = const Duration(seconds: 3), orders = await _firstRide(tester, server);
    await _tap(tester, 'Commander');
    await tester.enterText(_field, SponsorServer.sponsor);
    await tester.ensureVisible(find.text('Enregistrer et continuer'));
    await tester.tap(find.text('Enregistrer et continuer'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Plus tard')).onPressed, isNull);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Je n’ai pas de code')).onPressed, isNull);
    // Pulled down just before the answer: it is still sliding away when the code is kept.
    await tester.pump(const Duration(milliseconds: 2710));
    await tester.fling(_title, const Offset(0, 150), 900);
    expect(orders, ['kept back'], reason: 'the window left before the answer');
    expect(server.open, isTrue);
    for (var i = 0; i < 12; i++) { await tester.pump(const Duration(milliseconds: 20)); }
    await tester.pumpAndSettle();
    await tester.pumpAndSettle(const Duration(seconds: 6));
    expect(find.text('Commander'), findsOneWidget, reason: 'the page of the ride is still there');
    expect(server.open, isFalse, reason: 'the code was kept all the same');
    expect(orders, hasLength(1));
  });

  testWidgets('« Je n’ai pas de code » sans réseau : le serveur l’apprend à la course suivante', (tester) async {
    final server = SponsorServer()..unsaid = true, orders = await _firstRide(tester, server);
    await _tap(tester, 'Commander');
    await _tap(tester, 'Je n’ai pas de code');
    expect(orders, ['ordered']);
    expect(server.calls, ['read']);
    server.unsaid = false;
    await _tap(tester, 'Commander');
    expect(_title, findsNothing);
    expect(server.calls, ['read', 'NONE']);
    await _tap(tester, 'Commander');
    expect(server.calls, ['read', 'NONE'], reason: 'once is enough');
  });

  for (final (label, answer) in [('Plus tard', 'LATER'), ('Je n’ai pas de code', 'NONE')]) {
    testWidgets('« $label » à la première course : la course part, et la question ne revient pas', (tester) async {
      final server = SponsorServer(), orders = await _firstRide(tester, server);
      await _tap(tester, 'Commander');
      await _tap(tester, label);
      expect(orders, ['ordered']);
      expect(server.calls, ['read', answer]);
      await _tap(tester, 'Commander');
      expect(_title, findsNothing);
      expect(orders, ['ordered', 'ordered']);
      expect(server.calls, ['read', answer], reason: 'this phone remembers: no more call before a ride');
    });
  }

  testWidgets('fermer la fenêtre revient à l’écran sans commander, et la question revient', (tester) async {
    final server = SponsorServer(), orders = await _firstRide(tester, server);
    await _tap(tester, 'Commander');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(orders, ['kept back']);
    await _tap(tester, 'Commander');
    expect(_title, findsOneWidget);
  });

  testWidgets('sans réponse du serveur, la course part quand même', (tester) async {
    final server = SponsorServer()..failing = true, orders = await _firstRide(tester, server);
    await _tap(tester, 'Commander');
    expect(orders, ['ordered']);
    server..failing = false..silent = true;
    await tester.tap(find.text('Commander'));
    await tester.pump(const Duration(seconds: 4));
    expect(orders, ['ordered', 'ordered']);
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('une autre personne sur le même téléphone est questionnée à son tour', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'ouimoon.sponsorSettled': 'un-autre-compte'});
    final server = SponsorServer();
    await _firstRide(tester, server);
    await _tap(tester, 'Commander');
    expect(_title, findsOneWidget);
  });

  for (final size in const [Size(280, 653), Size(320, 568), Size(844, 390)]) {
    testWidgets('la fenêtre tient sur un écran de ${size.width.toInt()} × ${size.height.toInt()}', (tester) async {
      await _firstRide(tester, SponsorServer(), size: size);
      await _tap(tester, 'Commander');
      await _tap(tester, 'Enregistrer et continuer');
      expect(tester.takeException(), isNull);
      await _tap(tester, 'Je n’ai pas de code');
      expect(_title, findsNothing);
    });
  }

  testWidgets('l’onglet de Compte : là tant que le code peut être mis, fermé pour toujours ensuite', (tester) async {
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = SponsorServer()..answered = true, login = await _signedIn(server);
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: AccountTab(login: login)));
    await tester.pumpAndSettle();
    expect(find.text('À mettre avant ta première course ou ton premier voyage'), findsOneWidget, reason: '« Plus tard » and « pas de code » keep the tab');
    await _tap(tester, 'Code de mon parrain');
    expect(find.textContaining('tu ne paies rien de plus'), findsOneWidget);
    await tester.enterText(_field, SponsorServer.sponsor);
    await _tap(tester, 'Enregistrer ce code');
    expect(find.text('Parrain enregistré.'), findsOneWidget);
    expect(find.text('Code de mon parrain'), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('Parrainage, une fois la première course payée : plus de case, la raison est dite', (tester) async {
    final server = _Closed(), login = await _signedIn(server);
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: ReferralPage(login: login)));
    await tester.pumpAndSettle();
    expect(find.text('Mettre le code de mon parrain'), findsNothing);
    expect(find.textContaining('il ne peut plus être ajouté'), findsOneWidget);
  });
}

class _Closed extends SponsorServer {
  _Closed() { open = false; }
  @override
  Future<ReferralView> referral(LoginSession s, String client) async => const ReferralView('WAKA2345', false, null);
}

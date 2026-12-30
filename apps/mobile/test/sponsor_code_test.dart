import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/home/presentation/account_tab.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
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
  bool open = true, answered = false, failing = false, silent = false;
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
    calls.add(answer);
    answered = true;
  }
  @override
  Future<ReferralView> referral(LoginSession s, String client) async => ReferralView('WAKA2345', !open, open ? null : DateTime.utc(2026, 12, 30));
  @override
  Future<LinkageView> attachReferrer(LoginSession s, String client, String code) async {
    calls.add('sponsor:$code');
    if (code != sponsor) throw const PhotoProblem(PhotoFailure.codeNotRecognized);
    open = false;
    return LinkageView(DateTime.utc(2026, 12, 30), true);
  }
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
      onPressed: () async => orders.add(await sponsorCodeFirst(context, flow) ? 'ordered' : 'kept back'), child: const Text('Commander'))))));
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

  testWidgets('première course : le code est demandé, gardé, puis la course part', (tester) async {
    final server = SponsorServer(), orders = await _firstRide(tester, server);
    await _tap(tester, 'Commander');
    expect(_title, findsOneWidget);
    expect(find.textContaining('dès que ta première course est payée'), findsOneWidget);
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
    expect(find.text('À mettre avant ta première course'), findsOneWidget, reason: '« Plus tard » and « pas de code » keep the tab');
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

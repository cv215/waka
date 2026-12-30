import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_gateways.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/profile_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';

import 'city_ride_test.dart' show RideFixture;
import 'driver_document_test.dart' as fixture;
import 'voyages_page_test.dart' show settle;

/// A signed-in client whose server keeps the nickname, as the real one does.
class _NicknameServer extends RideFixture implements NicknameGateway {
  _NicknameServer(super.session);
  final sent = <String?>[];
  NicknameView kept = const NicknameView(nickname: null, shown: 'Paul');
  PhotoProblem? refuse;

  @override
  Future<NicknameView> nickname(LoginSession session, String client) async => kept;

  @override
  Future<NicknameView> setNickname(LoginSession session, String client, String? nickname) async {
    sent.add(nickname);
    if (refuse != null) throw refuse!;
    return kept = NicknameView(nickname: nickname, shown: nickname ?? 'Paul');
  }
}

/// Founder, 12 December 2026: « Franck » gave « Pas de réponse. Réessaie. »; then « rends le choix vraiment libre »
/// (answer « Libre sauf numéros »). The whole dialog, signed in, from the Compte tab.
void main() {
  testWidgets('un surnom libre s’enregistre ; un numéro est refusé sans rien envoyer ; un gros mot est refusé par le serveur',
      (tester) async {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, server) = (await tester.runAsync(() async {
      final session = fixture.grant();
      final store = fixture.MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: session));
      final server = _NicknameServer(session);
      final login = LoginFlow(server, store);
      await login.initialize();
      return (login, server);
    }))!;
    await tester.pumpWidget(MaterialApp(home: HomeShell(login: login, course: const Text('carte'), voyages: const Text('voyages'))));
    await settle(tester);
    await tester.tap(find.text('Compte'));
    await settle(tester);

    Future<void> save(String typed) async {
      await tester.tap(find.text('Comment le chauffeur t’appelle'));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, typed);
      await tester.tap(find.text('Enregistrer'));
      await settle(tester);
    }

    await save('Franck \u{1F60E}');
    expect(server.sent, ['Franck \u{1F60E}']);
    expect(find.text('Pas de réponse. Réessaie.'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing, reason: 'saved, the dialog closes');
    expect(find.text('Franck \u{1F60E}'), findsOneWidget, reason: 'the account shows what the driver will see');

    await save('699 00 00 00');
    expect(server.sent, ['Franck \u{1F60E}'], reason: 'a phone number never leaves the phone');
    expect(find.text('Ce surnom n’est pas accepté\u00a0: pas de gros mots, de numéro, d’e-mail ni de lien.'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await settle(tester);

    server.refuse = const PhotoProblem(PhotoFailure.invalid);
    await save('Connard');
    expect(server.sent.last, 'Connard', reason: 'swear words are the server’s to judge');
    expect(find.text('Ce surnom n’est pas accepté\u00a0: pas de gros mots, de numéro, d’e-mail ni de lien.'), findsOneWidget);
  });
}

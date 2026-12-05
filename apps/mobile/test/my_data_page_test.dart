import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/privacy/presentation/delete_account_page.dart';
import 'package:waka_mobile/features/privacy/presentation/my_data_page.dart';

import 'delete_account_page_test.dart' as deletion;
import 'driver_document_test.dart' as fixture;

void main() {
  testWidgets('une demande d’accès est annoncée comme reçue ; « Supprimer mon compte » ouvre la suppression', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, gateway) = (await tester.runAsync(() async {
      final session = fixture.grant();
      final LoginStore store = fixture.MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: session));
      final gateway = deletion.DeletionFixture(session);
      final login = LoginFlow(gateway, store);
      await login.initialize();
      return (login, gateway);
    }))!;
    await tester.pumpWidget(MaterialApp(home: MyDataPage(login: login)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Aucune activité pour l’instant.'), findsOneWidget);
    expect(find.text('Demander la suppression'), findsNothing, reason: 'la suppression se fait maintenant dans l’application');

    await tester.tap(find.text('Demander mes données'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Demande d’accès reçue. Rien n’a encore été supprimé.'), findsOneWidget);
    expect(gateway.sent.single.kind, 'access');

    await tester.tap(find.text('Supprimer mon compte'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.byType(DeleteAccountPage), findsOneWidget);
    expect(find.text('Ce qui se passe'), findsOneWidget);
    expect(find.text('Recevoir le code par e-mail'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });
}

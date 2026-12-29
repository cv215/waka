import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_application_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_hub_page.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/driver_application_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';

import 'contact_number_test.dart' show NumberServer;
import 'driver_alerts_test.dart' show AlertHubFixture;
import 'driver_document_test.dart' as fixture;
import 'driver_file_test.dart' show FileServer;
import 'voyages_page_test.dart' show settle;

/// The file of a driver, everything ready, on a server that wants the number before a first sending (K100).
class NumberFileServer extends FileServer with NumberServer {
  NumberFileServer(super.session);
  /// Whoever sent a file before is never stopped.
  bool sentBefore = false;
  @override
  Future<DriverApplicationSnapshot> sendApplication(LoginSession s, String client, ApplicationCommand command) {
    if (command is SubmitApplicationCommand && number == null && !sentBefore && !cut) {
      sent.add(command);
      return Future.error(const ApplicationProblem(ApplicationFailure.contactNumberRequired));
    }
    return super.sendApplication(s, client, command);
  }
  int get sendings => sent.whereType<SubmitApplicationCommand>().length;
}

class OrderHubServer extends AlertHubFixture implements OrderAlertGateway {
  OrderHubServer(super.session) { access = 'active'; accessCategory = 'taxi'; }
  bool orders = true;
  PhotoProblem? ordersUnread;
  final orderChanges = <bool>[];
  @override
  Future<bool> orderAlerts(LoginSession s, String c) async => ordersUnread == null ? orders : throw ordersUnread!;
  @override
  Future<bool> changeOrderAlerts(LoginSession s, String c, bool on) async {
    orderChanges.add(on);
    if (failing) throw const PhotoProblem(PhotoFailure.unavailable);
    return orders = on;
  }
}

final _title = find.text('Ton numéro WhatsApp');
final _field = find.byKey(const Key('contact-number'));
const _missing = 'Il manque ton numéro\u00a0: l’équipe en a besoin pour te joindre au sujet de ton dossier. Rien n’est perdu.';

Future<(LoginFlow, T)> _login<T extends LoginGateway>(WidgetTester tester, T Function(LoginSession session) make,
    [void Function(T server)? before]) async {
  final (login, server) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final server = make(session);
    before?.call(server);
    final login = LoginFlow(server, store);
    await login.initialize();
    return (login, server);
  }))!;
  addTearDown(login.dispose);
  return (login, server);
}

Future<(LoginFlow, NumberFileServer)> _file(WidgetTester tester, [void Function(NumberFileServer s)? before]) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, server) = await _login(tester, NumberFileServer.new, (s) {
    s..id = randomLoginId()..category = 'taxi'..version = 1;
    s.vehicle = const VehicleData(brand: 'Toyota', model: 'Corolla', color: 'Blanc', registration: 'CE 123 AB', offeredPassengerSeats: 4);
    s.photos['PH01'] = randomLoginId();
    for (final c in ['IDENTITY', 'DRIVING_LICENCE']) { s.papers[c] = randomLoginId(); }
    before?.call(s);
  });
  await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: Builder(builder: (context) => Scaffold(body: TextButton(
      onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DriverApplicationPage(flow: login,
          pickPhoto: ({required bool camera}) async => null, pickDate: (_) async => null, lostPhoto: () async => null))),
      child: const Text('Mon dossier'))))));
  await tester.tap(find.text('Mon dossier'));
  await settle(tester);
  await settle(tester);
  return (login, server);
}

Future<void> _press(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.tap(what);
  await settle(tester);
  await settle(tester);
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  group('envoyer son dossier', () {
    testWidgets('numéro connu comme manquant : demandé d’abord, puis le dossier part tout seul', (tester) async {
      final (_, server) = await _file(tester);
      expect(find.text('Tout est prêt'), findsOneWidget);
      await _press(tester, find.text('Envoyer mon dossier'));
      expect(_title, findsOneWidget);
      expect(server.sendings, 0, reason: 'asked before the sending');
      await tester.enterText(_field, '650000000');
      await _press(tester, find.text('Continuer'));
      expect(server.given, [('+237650000000', true)]);
      expect(server.sendings, 1);
      expect(find.text('Dossier envoyé'), findsOneWidget);
    });

    testWidgets('refusé par le serveur : l’écran s’ouvre, puis le dossier repart sans retoucher le bouton', (tester) async {
      // Not known here as missing: the number could not be read when the page opened.
      final (_, server) = await _file(tester, (s) => s.unread = const PhotoProblem(PhotoFailure.uncertain));
      await _press(tester, find.text('Envoyer mon dossier'));
      expect(server.sendings, 1);
      expect(_title, findsOneWidget);
      await tester.enterText(_field, '650000000');
      await _press(tester, find.text('Continuer'));
      expect(server.sendings, 2);
      expect(server.sent.whereType<SubmitApplicationCommand>().map((c) => c.key).toSet(), hasLength(2), reason: 'a new request, not the refused one');
      expect(find.text('Dossier envoyé'), findsOneWidget);
    });

    testWidgets('l’écran fermé sans numéro : le refus se voit, avec le bouton qui répare', (tester) async {
      final (_, server) = await _file(tester);
      await _press(tester, find.text('Envoyer mon dossier'));
      await _press(tester, find.byTooltip('Retour'));
      expect(_title, findsNothing);
      expect(server.sendings, 1, reason: 'the server alone says whether it is needed');
      expect(find.text(_missing), findsOneWidget);
      expect(find.text('Envoyer mon dossier'), findsNothing);

      await _press(tester, find.text('Donner mon numéro et envoyer'));
      expect(_title, findsOneWidget);
      await _press(tester, find.byTooltip('Retour'));
      expect(server.sendings, 1, reason: 'known as refused: not sent again for nothing');
      expect(find.text(_missing), findsOneWidget);

      await _press(tester, find.text('Donner mon numéro et envoyer'));
      await tester.enterText(_field, '650000000');
      await _press(tester, find.text('Continuer'));
      expect(find.text(_missing), findsNothing);
      expect(find.text('Dossier envoyé'), findsOneWidget);
    });

    testWidgets('l’enregistrement du numéro tombe en panne : « Plus tard » ramène au dossier, rien n’est perdu', (tester) async {
      final (_, server) = await _file(tester, (s) => s.refusal = const PhotoProblem(PhotoFailure.unavailable));
      await _press(tester, find.text('Envoyer mon dossier'));
      await tester.enterText(_field, '650000000');
      await _press(tester, find.text('Continuer'));
      expect(find.text('Service indisponible. Réessaie plus tard.'), findsOneWidget);
      await _press(tester, find.text('Plus tard'));
      expect(find.text(_missing), findsOneWidget);
      expect(find.text('Donner mon numéro et envoyer'), findsOneWidget);
      expect(server.state, 'draft');
    });

    testWidgets('quelqu’un qui a déjà envoyé un dossier n’est jamais arrêté', (tester) async {
      final (_, server) = await _file(tester, (s) => s.sentBefore = true);
      await _press(tester, find.text('Envoyer mon dossier'));
      expect(_title, findsOneWidget);
      await _press(tester, find.byTooltip('Retour'));
      expect(server.given, isEmpty);
      expect(find.text('Dossier envoyé'), findsOneWidget);
    });

    testWidgets('une correction repart sans rien demander', (tester) async {
      final (_, server) = await _file(tester, (s) { s.sentBefore = true; s.state = 'correction_requested'; });
      await _press(tester, find.text('Envoyer mon dossier'));
      expect(_title, findsNothing);
      expect(server.state, 'submitted');
    });

    testWidgets('l’envoi sans réponse, puis refusé à la reprise : même écran, puis envoyé', (tester) async {
      final (login, server) = await _file(tester, (s) { s.cut = true; s.unread = const PhotoProblem(PhotoFailure.uncertain); });
      await _press(tester, find.text('Envoyer mon dossier'));
      expect(login.pendingApplication, isA<SubmitApplicationCommand>());
      server.cut = false;
      await _press(tester, find.text('Réessayer l’envoi'));
      expect(_title, findsOneWidget);
      await tester.enterText(_field, '650000000');
      await _press(tester, find.text('Continuer'));
      expect(find.text('Dossier envoyé'), findsOneWidget);
    });

    testWidgets('numéro déjà donné, ou ancien serveur : l’envoi reste ce qu’il était', (tester) async {
      for (final before in <void Function(NumberFileServer)>[
        (s) { s.number = '+237650000000'; s.whatsapp = true; },
        (s) { s.sentBefore = true; s.unread = const PhotoProblem(PhotoFailure.notFound); },
      ]) {
        final (_, server) = await _file(tester, before);
        await _press(tester, find.text('Envoyer mon dossier'));
        expect(_title, findsNothing);
        expect(server.sendings, 1);
        expect(find.text('Dossier envoyé'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('« Me prévenir de chaque course commandée »', () {
    final title = find.text('Me prévenir de chaque course commandée');
    Future<OrderHubServer> hub(WidgetTester tester, [void Function(OrderHubServer s)? before]) async {
      tester.view.physicalSize = const Size(360, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final (login, server) = await _login(tester, OrderHubServer.new, before);
      await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: DriverHubPage(login: login)));
      await settle(tester);
      return server;
    }

    testWidgets('sous l’interrupteur des courses proches ; coupé puis remis', (tester) async {
      final server = await hub(tester);
      expect(title, findsOneWidget);
      expect(find.text('Une notification avec la ville, toutes les 10 minutes au plus.'), findsOneWidget);
      expect(tester.getTopLeft(title).dy, greaterThan(tester.getTopLeft(find.text('Me prévenir des courses près de moi')).dy));
      SwitchListTile tile() => tester.widget<SwitchListTile>(find.ancestor(of: title, matching: find.byType(SwitchListTile)));
      expect(tile().value, isTrue);
      await tester.tap(title);
      await settle(tester);
      expect(server.orderChanges, [false]);
      expect(tile().value, isFalse);
      expect(server.changes, isEmpty, reason: 'the other switch is left alone');
      await tester.tap(title);
      await settle(tester);
      expect(tile().value, isTrue);

      server.failing = true;
      await tester.tap(title);
      await settle(tester);
      expect(tile().value, isTrue, reason: 'not saved: shown as it was');
      expect(find.text('Le réglage n’a pas pu être enregistré. Réessaie.'), findsOneWidget);
    });

    testWidgets('un ancien serveur ou une lecture impossible : pas d’interrupteur, l’autre reste', (tester) async {
      for (final failure in [PhotoFailure.notFound, PhotoFailure.uncertain]) {
        await hub(tester, (s) => s.ordersUnread = PhotoProblem(failure));
        expect(title, findsNothing);
        expect(find.text('Me prévenir des courses près de moi'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });
}

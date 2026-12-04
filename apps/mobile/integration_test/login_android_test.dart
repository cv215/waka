import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/presentation/sign_in_page.dart';

/// An isolated native namespace avoids touching any application's saved session.
class NativeTestStore implements LoginStore {
  NativeTestStore()
    : storage = FlutterSecureStorage(
        aOptions: AndroidOptions(
          resetOnError: false,
          migrateOnAlgorithmChange: false,
          storageNamespace: 'waka_test_${randomLoginId()}',
        ),
      );
  final FlutterSecureStorage storage;
  static const key = 'isolated-login-record';
  @override
  Future<LoginSnapshot?> read() async {
    final value = await storage.read(key: key);
    return value == null ? null : LoginSnapshot.parse(value);
  }

  @override
  Future<void> write(LoginSnapshot snapshot) =>
      storage.write(key: key, value: jsonEncode(snapshot.toJson()));
  Future<void> clean() => storage.delete(key: key);
}

Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String description,
  required String Function() diagnostic,
}) async {
  const interval = Duration(milliseconds: 50);
  const maxPumps = 200;
  for (var pump = 0; pump < maxPumps; pump++) {
    if (condition()) return;
    await tester.pump(interval);
  }
  expect(
    condition(),
    isTrue,
    reason: 'Délai dépassé en attendant $description. ${diagnostic()}',
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android chiffre, relit et efface le seul enregistrement technique',
    (tester) async {
      final store = NativeTestStore();
      try {
        final first = LoginSnapshot(randomLoginId());
        await store.write(first);
        final reopened = FlutterSecureStorage(aOptions: store.storage.aOptions);
        final stored = (await reopened.read(key: NativeTestStore.key))!;
        final actual = LoginSnapshot.parse(stored);
        expect(actual.client, first.client);
        expect(actual.session, isNull);
        expect(stored.contains('Ndole'), isFalse, reason: 'no password is ever stored');
        await store.clean();
        expect(await store.read(), isNull);
      } finally {
        await store.clean();
      }
    },
  );

  testWidgets(
    'Écrans et stockage Android traversent le transport HTTP réservé au test',
    (tester) async {
      final store = NativeTestStore();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final now = DateTime.now().toUtc();
      var signIns = 0, revocations = 0;
      final token = base64Url.encode(List.filled(32, 9)).replaceAll('=', '');
      final subscription = server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        request.response.headers.set('Cache-Control', 'no-store');
        request.response.headers.contentType = ContentType.json;
        if (request.uri.path == '/api/v1/auth/email-sessions') {
          signIns++;
          final sent = jsonDecode(body) as Map<String, dynamic>;
          final known = sent['email'] == 'paul.etoa@gmail.com' && sent['password'] == 'Ndole-et-plantain-2026';
          request.response.statusCode = known ? 200 : 401;
          request.response.write(
            known
                ? jsonEncode({
                    'sessionId': randomLoginId(),
                    'accountId': randomLoginId(),
                    'tokenType': 'Bearer',
                    'token': token,
                    'absoluteExpiresAt': now
                        .add(const Duration(hours: 1))
                        .toIso8601String(),
                    'idleExpiresAt': now
                        .add(const Duration(minutes: 10))
                        .toIso8601String(),
                  })
                : jsonEncode({'status': 401}),
          );
        } else if (request.uri.path.endsWith('/revocations')) {
          revocations++;
          request.response.statusCode = 204;
        } else {
          request.response.statusCode = 404;
        }
        await request.response.close();
      });
      final flow = LoginFlow(
        LoginClient(
          LocalApiConfiguration.parse(
            environment: 'dev',
            baseUrl: 'http://127.0.0.1:${server.port}',
            releaseMode: false,
          ),
        ),
        store,
      );
      try {
        await tester.pumpWidget(MaterialApp(home: SignInPage(flow: flow)));
        await pumpUntil(
          tester,
          () => flow.ready || (!flow.busy && flow.failure != null),
          description: 'la fin de la lecture du stockage natif',
          diagnostic: () =>
              'ready=${flow.ready}, busy=${flow.busy}, '
              'failure=${flow.failure?.name ?? 'aucune'}',
        );
        expect(
          flow.ready,
          isTrue,
          reason:
              'L’initialisation native a échoué: '
              '${flow.failure?.name ?? 'état prêt absent'}',
        );
        await tester.pumpAndSettle();
        expect(find.text('Connecte-toi à Ouimoon'), findsOneWidget);
        await flow.signInWithEmail('paul.etoa@gmail.com', 'pas-le-bon-2026');
        expect(flow.failure, LoginFailure.denied);
        expect(flow.session, isNull);
        await flow.signInWithEmail('paul.etoa@gmail.com', 'Ndole-et-plantain-2026');
        await pumpUntil(
          tester,
          () => !flow.busy && (flow.session != null || flow.failure != null),
          description: 'la réponse du serveur HTTP local à la connexion',
          diagnostic: () =>
              'busy=${flow.busy}, session=${flow.session != null}, '
              'failure=${flow.failure?.name ?? 'aucune'}, signIns=$signIns',
        );
        expect(
          flow.failure,
          isNull,
          reason:
              'La connexion HTTP locale a échoué: '
              '${flow.failure?.name ?? 'erreur inconnue'}',
        );
        expect(flow.session, isNotNull);
        expect(flow.busy, isFalse);
        await tester.pumpAndSettle();
        expect(find.text('Connexion confirmée'), findsOneWidget);
        expect((await store.read())!.session!.token, token);
        await tester.tap(find.text('Se déconnecter'));
        await pumpUntil(
          tester,
          () => !flow.busy && (flow.session == null || flow.failure != null),
          description: 'la réponse du serveur HTTP local à la déconnexion',
          diagnostic: () =>
              'busy=${flow.busy}, session=${flow.session != null}, '
              'failure=${flow.failure?.name ?? 'aucune'}, '
              'revocations=$revocations',
        );
        expect(
          flow.failure,
          isNull,
          reason:
              'La déconnexion HTTP locale a échoué: '
              '${flow.failure?.name ?? 'erreur inconnue'}',
        );
        expect(flow.session, isNull);
        expect(flow.busy, isFalse);
        await tester.pumpAndSettle();
        expect(find.text('Déconnexion confirmée.'), findsOneWidget);
        expect((await store.read())!.session, isNull);
        expect([signIns, revocations], [2, 1]);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        flow.dispose();
        await store.clean();
        await subscription.cancel();
        await server.close(force: true);
      }
    },
  );
}

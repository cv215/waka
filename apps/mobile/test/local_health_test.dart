import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';

void main() {
  test('Une cible locale exige environnement, port et absence de secret', () {
    expect(
      LocalApiConfiguration.parse(
        environment: 'dev',
        baseUrl: 'http://10.0.2.2:8080',
        releaseMode: false,
      ).isConfigured,
      isTrue,
    );
    for (final url in [
      'http://10.0.2.2',
      'http://example.com:8080',
      'https://10.0.2.2:8080',
      'http://user:secret@127.0.0.1:8080',
      'http://127.0.0.1:8080/path',
      'http://127.0.0.1:8080?key=value',
      'http://127.0.0.1:8080#fragment',
    ]) {
      expect(
        LocalApiConfiguration.parse(
          environment: 'dev',
          baseUrl: url,
          releaseMode: false,
        ).isConfigured,
        isFalse,
        reason: url,
      );
    }
    for (final env in ['', 'prod', 'staging', 'test']) {
      expect(
        LocalApiConfiguration.parse(
          environment: env,
          baseUrl: 'http://127.0.0.1:8080',
          releaseMode: false,
        ).isConfigured,
        isFalse,
      );
    }
    expect(
      LocalApiConfiguration.parse(
        environment: 'dev',
        baseUrl: 'http://127.0.0.1:8080',
        releaseMode: true,
      ).isConfigured,
      isFalse,
    );
  });

  test('Production : seulement une version release, en https, vers un nom de domaine', () {
    bool ok(String env, String url, bool release) =>
        LocalApiConfiguration.parse(environment: env, baseUrl: url, releaseMode: release).isConfigured;
    expect(ok('prod', 'https://waka-cm.com', true), isTrue);
    expect(ok('prod', 'https://api.waka-cm.com', true), isTrue);
    expect(ok('prod', 'https://waka-cm.com', false), isFalse, reason: 'jamais dans une version de developpement');
    expect(ok('dev', 'https://waka-cm.com', true), isFalse);
    for (final url in [
      'http://waka-cm.com',
      'https://waka-cm.com:8443',
      'https://waka-cm.com/api',
      'https://203.0.113.7',
      'https://abc-def.trycloudflare.com',
      'https://user@waka-cm.com',
      'https://waka-cm.com?x=1',
    ]) {
      expect(ok('prod', url, true), isFalse, reason: url);
    }
  });
}

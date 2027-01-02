import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_variant.dart';

/// The public pages (founder, 1 January 2027: « fais le référencement de ouimoon »): what a search engine reads without
/// running the app, and what WhatsApp shows when somebody shares an address.
void main() {
  const address = 'https://ouimoon.com/';
  const services = ['course-en-ville.html', 'voyages.html', 'devenir-chauffeur.html', 'questions.html'];
  const others = ['comment-ca-marche.html', 'conditions.html', 'confidentialite.html', 'supprimer-mon-compte.html'];
  String read(String name) => File('web/$name').readAsStringSync();
  String plain(String html) => html.replaceAll(RegExp(r'<[^>]+>'), '').replaceAll(RegExp(r'\s+'), ' ');

  test('each page names itself, in a title and a description of its own', () {
    final titles = <String>{}, descriptions = <String>{};
    for (final name in ['index.html', ...services, ...others]) {
      final page = read(name);
      expect(page, contains('<html lang="fr">'), reason: name);
      expect(RegExp('<link rel="canonical" href="([^"]+)">').allMatches(page).map((m) => m[1]),
          [name == 'index.html' ? address : '$address$name'], reason: name);
      expect(page, isNot(contains('noindex')), reason: name);
      titles.add(RegExp('<title>([^<]+)</title>').firstMatch(page)![1]!);
      descriptions.add(RegExp('<meta name="description" content="([^"]+)">').firstMatch(page)![1]!);
      if (services.contains(name)) expect('<h1>'.allMatches(page), hasLength(1), reason: name);
    }
    expect(titles, hasLength(9));
    expect(descriptions, hasLength(9));
  });

  test('the site map lists these pages and robots.txt gives its address', () {
    final listed = RegExp('<loc>([^<]+)</loc>').allMatches(read('sitemap.xml')).map((m) => m[1]!.replaceFirst(address, '')).toSet();
    expect(listed, {'', ...services, ...others});
    expect(read('robots.txt'), contains('Sitemap: ${address}sitemap.xml'));
  });

  test('no page is online that nobody keeps up to date', () {
    // An old simulation stayed there with four shared seats and past prices (founder, 2 January 2027: « La retirer du site »).
    final pages = {for (final file in Directory('web').listSync()) if (file.path.endsWith('.html')) file.uri.pathSegments.last};
    expect(pages, {'index.html', ...services, ...others, 'voitures-credits.html'});
  });

  test('a shared address shows an image that exists', () {
    for (final name in ['index.html', ...services, ...others]) {
      final page = read(name);
      for (final key in ['og:title', 'og:description', 'og:url']) {
        expect(page, contains('<meta property="$key" content="'), reason: '$name $key');
      }
      final image = RegExp('<meta property="og:image" content="([^"]+)">').firstMatch(page)![1]!;
      expect(image, startsWith(address));
      final file = File('web/${image.substring(address.length)}');
      expect(file.existsSync(), isTrue, reason: image);
      // WhatsApp leaves out a picture over 300 kB.
      expect(file.lengthSync(), lessThan(300 * 1024), reason: image);
    }
  });

  test('every link and every image of a page is there', () {
    for (final name in ['index.html', ...services, ...others]) {
      for (final m in RegExp('(?:href|src)="([^"#]+)"').allMatches(read(name))) {
        final target = m[1]!.startsWith(address) ? m[1]!.substring(address.length) : m[1]!;
        // Made by the build, kept out of Git, written on the server, or somewhere else.
        if (target.isEmpty || target == '/' || target.contains(':') || target.startsWith(RegExp(r'assets/|videos/|maps-config|\$FLUTTER'))) continue;
        expect(File('web/$target').existsSync(), isTrue, reason: '$name: $target');
      }
      for (final m in RegExp(r'pages/[a-z0-9-]+\.webp(?= \d+w)').allMatches(read(name))) {
        expect(File('web/${m[0]}').existsSync(), isTrue, reason: '$name: ${m[0]}');
      }
    }
  });

  test('what is written for the machines is written for the people too', () {
    for (final name in ['index.html', ...services]) {
      final page = read(name);
      final graph = (jsonDecode(RegExp('<script type="application/ld\\+json">(.*?)</script>', dotAll: true).firstMatch(page)![1]!)
          as Map<String, Object?>)['@graph']! as List<Object?>;
      expect((graph.first! as Map)['@type'], 'Organization', reason: name);
      // Nobody has rated Ouimoon on these pages: no mark and no review may be claimed.
      expect(page, isNot(anyOf(contains('aggregateRating'), contains('"Review"'))), reason: name);
      if (name != 'questions.html') continue;
      final faq = graph.cast<Map<String, Object?>>().firstWhere((e) => e['@type'] == 'FAQPage');
      final body = plain(page.substring(page.indexOf('<main>')));
      for (final q in (faq['mainEntity']! as List).cast<Map<String, Object?>>()) {
        expect(body, contains(plain(q['name']! as String)));
        expect(body, contains(plain((q['acceptedAnswer']! as Map)['text'] as String)));
      }
    }
  });

  test('no fare is written: they change, and the app shows the right one', () {
    for (final name in ['index.html', ...services]) {
      final body = plain(read(name));
      expect(RegExp(r'\d[\s\u00a0\u202f]?(F|FCFA|XAF)\b').hasMatch(body), isFalse, reason: name);
    }
  });

  test('the app keeps the title of the page', () {
    expect(read('index.html'), contains('<title>${AppVariant.client.pageTitle}</title>'));
    expect(AppVariant.driver.pageTitle, startsWith('Ouimoon Chauffeur'));
  });
}

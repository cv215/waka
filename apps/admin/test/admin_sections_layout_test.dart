import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/commercials_page.dart';
import 'package:waka_admin/src/email_budget_page.dart';
import 'package:waka_admin/src/founder_notes_page.dart';
import 'package:waka_admin/src/governance_pages.dart';
import 'package:waka_admin/src/maps_page.dart';
import 'package:waka_admin/src/media_page.dart';
import 'package:waka_admin/src/people_page.dart';
import 'package:waka_admin/src/promotions_page.dart';
import 'package:waka_admin/src/settings_page.dart';
import 'package:waka_admin/src/staff_notices.dart';
import 'package:waka_admin/src/staff_notices_page.dart';
import 'package:waka_admin/src/support_mail.dart';
import 'package:waka_admin/src/team_page.dart';
import 'package:waka_admin/src/zones_page.dart';

import 'activity_notifications_test.dart' as activity;
import 'commercials_test.dart' as sales;
import 'connection_zones_test.dart' as zones;
import 'email_budget_test.dart' as budget;
import 'governance_test.dart' as g;
import 'team_fixtures.dart' as f;
import 'maps_page_test.dart' as maps;
import 'media_test.dart' as media;
import 'monthly_offers_test.dart' as monthly;
import 'people_page_test.dart' as people;
import 'promotions_test.dart' as promos;
import 'settings_test.dart' as settings;
import 'withdrawal_minimum_test.dart' as minimum;
import 'staff_notices_test.dart' as notices;

void _answer(g.Server server, String path, Object body, {String method = 'GET'}) =>
    server.on('$method /api/v1/admin/$path', (_) => g.json(200, body));

Future<void> _open(WidgetTester tester, Size size, Widget page) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await notices.realTypeface(tester);
  await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(dark: size.width < 600), home: Scaffold(body: page)));
  await notices.settle(tester);
  expect(tester.takeException(), isNull);
}

// Scroll through lazy lists too. A failed request must not pass as a valid empty page.
Future<void> _walk(WidgetTester tester, List<Finder> content) async {
  final remaining = [...content];
  void check() {
    expect(tester.takeException(), isNull);
    remaining.removeWhere((f) => f.evaluate().isNotEmpty);
  }
  check();
  final scrolls = tester.stateList<ScrollableState>(find.byType(Scrollable)).where(
      (s) => s.position.axisDirection == AxisDirection.down && s.position.hasContentDimensions &&
          s.position.maxScrollExtent > 0).toList();
  for (final scroll in scrolls) {
    for (var i = 0; i < 40 && scroll.mounted; i++) {
      final p = scroll.position;
      if (p.extentAfter < 1 || p.viewportDimension < 1) break;
      p.jumpTo((p.pixels + p.viewportDimension * 0.75).clamp(0, p.maxScrollExtent).toDouble());
      await tester.pump();
      await tester.pump();
      check();
    }
  }
  await notices.settle(tester);
  check();
  expect(remaining, isEmpty, reason: 'Contenu absent après défilement');
}

void main() {
  for (final size in const [Size(320, 568), Size(768, 1024)]) {
    group('${size.width.toInt()}x${size.height.toInt()}', () {
      void view(String name, List<String> roles, (Widget, List<Finder>) Function(g.Server, AgentSession) make) {
        testWidgets(name, (tester) async {
          final (server, s, _) = (await tester.runAsync(() => g.ready(roles)))!;
          final (page, markers) = make(server, s);
          await _open(tester, size, page);
          await _walk(tester, markers);
        });
      }

      view('Personnes', ['ASSISTANCE'], (server, s) {
        final account = g.id();
        _answer(server, 'people', people.pageJson([
          people.line(account, kind: 'taxi'),
          people.line(g.id(), name: 'Jean Pierre Alexandre Mballa', kind: 'private', state: 'suspended'),
          people.line(g.id(), name: null, email: null),
        ]), method: 'POST');
        return (PeoplePage(session: s), [find.byKey(ValueKey('person-$account')), find.text('Nom non renseigné')]);
      });

      view('Équipe', ['TEAM', 'HABILITATIONS'], (server, s) {
        final member = g.id();
        _answer(server, 'grants', []);
        _answer(server, 'team', f.team([
            f.member('SUPER_ADMIN', null, accountId: s.client!.accountId, you: true),
            f.member('SERVICE_CLIENT', 'MEMBRE', accountId: member, email: 'membre.service.client@example.org', manageable: true, accesses: [f.access('ASSISTANCE')]),
            f.member('PROSPECTEUR', 'MEMBRE', email: 'serge.ndongo@example.org', name: 'Serge Ndongo', manageable: true, pausedAt: g.now(), resumable: true, accesses: []),
          ], invitations: [{
            'invitationId': g.id(), 'email': 'invitation@example.org', 'post': 'SERVICE_CLIENT', 'level': 'MEMBRE',
            'createdAt': g.now(), 'expiresAt': g.now(), 'state': 'pending', 'cancellable': true,
          }],
          assignable: [f.assignable('SERVICE_CLIENT'), f.assignable('PROSPECTEUR')], giveable: f.everyGiveable, posts: [f.post('SERVICE_CLIENT', 'MEMBRE', ['ASSISTANCE'], people: 1)]));
        return (TeamPage(session: s), [find.byKey(ValueKey('member-$member'))]);
      });

      view('Offres et remises mensuelles', ['PROMOTIONS', 'PROMOTION_APPROVAL', 'HABILITATIONS'], (server, s) {
        _answer(server, 'monthly-offers', monthly.months([monthly.campaign()]));
        _answer(server, 'promotions', [promos.promotion(spent: 1000), promos.promotion(kind: 'code', code: 'LANCEMENT')]);
        return (PromotionsPage(session: s), [find.text('Janvier 2027'), find.text('Code de lancement')]);
      });

      view('Cartes', ['HABILITATIONS'], (server, s) {
        _answer(server, 'maps', maps.maps());
        return (MapsPage(session: s), [find.byKey(const ValueKey('france'))]);
      });

      view('Connexions par ville', ['CONNECTION_ZONES'], (server, s) {
        _answer(server, 'statistics/zones', zones.zones());
        return (ZonesPage(session: s), [find.text('Carte du Cameroun'), find.text('Par région')]);
      });

      view('Prospecteurs', ['HABILITATIONS', 'PROMOTION_APPROVAL', 'ADMISSION'], (server, s) {
        _answer(server, 'commercials/months/2026-12', sales.month([sales.commercial(toCheck: 2)]));
        return (CommercialsPage(session: s, clock: () => DateTime.utc(2026, 12, 24)), [find.text('Emile Mballa')]);
      });

      view('Journal', ['AUDIT'], (server, s) {
        _answer(server, 'audit', [for (var i = 6; i > 0; i--) g.auditJson(i)]);
        return (AuditPage(session: s), [find.textContaining('ADMIN_GRANT')]);
      });

      view('Budget des e-mails', ['EMAIL_BUDGET'], (server, s) {
        _answer(server, 'email-budget', budget.budget(usedHour: 380, usedDay: 1700, alert: 'near',
            raised: budget.raise(2000, '24h', until: '2026-12-07T08:00:00Z')));
        return (EmailBudgetPage(session: s), [find.text('Dernière heure')]);
      });

      view('Boîte assistance', ['SUPPORT_MAIL'], (server, s) {
        final id = g.id();
        _answer(server, 'support-mail/threads', {
          'threads': [{
            'id': id, 'reference': 'K7M2QX9B', 'correspondent': 'contact.service.clients@example.org',
            'subject': 'Remboursement du deuxième paiement de ma course de mardi',
            'lastMessageAt': '2026-12-13T09:05:00Z', 'lastDirection': 'in', 'messageCount': 1, 'verified': true,
          }],
          'next': null, 'canManageAccess': false,
        });
        return (SupportMailPage(session: s), [find.byKey(ValueKey('mail-thread-$id'))]);
      });

      view('Carnet du fondateur', ['HABILITATIONS'], (server, s) {
        _answer(server, 'founder-notes', {
          'present': true, 'updatedAt': g.now(),
          'text': '# Carnet du fondateur\n\n## Suivi des essais\n\n'
              '| Format | Largeur | Hauteur |\n| --- | --- | --- |\n| Téléphone | 320 | 568 |\n| Tablette | 768 | 1024 |\n\n'
              '- Vérifier la lisibilité des titres sur les écrans les plus étroits.',
        });
        return (FounderNotesPage(session: s), [find.text('Suivi des essais', findRichText: true)]);
      });

      view('Réglages et notifications d’activité', ['HABILITATIONS'], (server, s) {
        _answer(server, 'settings/payment-dispute-window', settings.window());
        _answer(server, 'settings/activity-notifications', activity.setting());
        _answer(server, 'settings/withdrawal-minimum', minimum.minimum());
        return (SettingsPage(session: s), [find.textContaining('4\u202fh'), find.textContaining('5 par jour'), find.text('Minimum de retrait')]);
      });

      view('Médiathèque', ['MEDIA'], (server, s) {
        final id = g.id();
        _answer(server, 'media', [
          media.media(name: 'Programme formation chauffeurs', type: 'application/pdf'),
          media.media(id: id, name: 'Affiche lancement Yaoundé', mine: true),
        ]);
        server.on('GET /api/v1/admin/media/$id/content', (_) => media.bytes(media.png, 'image/png'));
        return (MediaPage(session: s), [find.text('Programme formation chauffeurs')]);
      });

      for (final choices in [false, true]) {
        testWidgets(choices ? 'Réglages des notifications' : 'Notifications', (tester) async {
          final (_, s, _) = await notices.ready(tester, notices: [notices.file(), notices.file(read: true, done: true)],
              answers: notices.settings(devices: [notices.device(g.id(), label: 'Navigateur Samsung Internet · Android')]));
          final bell = NoticeBell(s);
          addTearDown(bell.dispose);
          await _open(tester, size, NoticesView(session: s, bell: bell));
          if (choices) {
            await tester.tap(find.byTooltip('Réglages des notifications'));
            await notices.settle(tester);
          }
          await _walk(tester, [find.text(choices ? 'Dossiers de chauffeurs' : 'Nouveau dossier de chauffeur à examiner')]);
        });
      }
    });
  }
}

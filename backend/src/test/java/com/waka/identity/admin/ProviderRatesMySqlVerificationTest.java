package com.waka.identity.admin;

import com.waka.finance.LedgerGuard;
import com.waka.finance.MoneySeals;
import com.waka.finance.PaymentProvider;
import com.waka.finance.ProviderRateWatch;
import com.waka.finance.ProviderRates;
import com.waka.finance.RatesInForce;
import com.waka.controls.AppControls;
import com.waka.identity.api.AdminProviderRatesController;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.EmailBudget;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.pricing.infrastructure.JdbcFareScheduleRepository;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import java.util.regex.Pattern;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.test.web.servlet.RequestBuilder;
import org.springframework.test.web.servlet.request.AbstractMockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import static com.waka.identity.admin.StaffPost.Level.CHEF;
import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;

/**
 * K108, founder, 30 December 2026: « il faut aussi faire une alerte sur les frais saspay ou d'un autre agrégateur de paiement
 * dans le cas où ça change et le mettre dans l'app pour recalculer au cas où », « Prévenir, je valide ». On the real MySQL:
 * what the provider announces and takes, who is told and when, and the answer given from the administration. Security points
 * 1, 4, 5, 6, 7, 8, 11 and 14: the rights before anything else, bounds held by the server, a repeated request done once, a
 * line written by hand that decides nothing. The provider is a stand-in in memory; synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class ProviderRatesMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, char[] adminToken) { }
    private static final String NOW = "3000+100>2000 3000+100>2000 2700+100 2700+100", DEARER = "3500+100>2000 3500+100>2000 2700+100 3200+150";
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@exemple.cm", PAUL = "paul.etoa@exemple.cm";
    private static final String AMINA = "amina.nkoulou@exemple.cm", CHRISTIAN = "christian.ndzana@exemple.cm";
    private static final String BRUNO = "bruno.mbarga@exemple.cm";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofDays(1), Duration.ofDays(1), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private static final String ROUTE = "/api/v1/admin/controls/provider-rates", ADMIN_HEADER = "X-Waka-Admin-Session";
    private static final JsonMapper JSON = new JsonMapper();
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentAdminService admin;
    private AdminTeam team;
    private EmailBudget budget;
    private SasPay saspay;
    private ProviderRateWatch watch;
    private PersistentSessionService sessions;
    private MockMvc mvc;
    private byte[] adminEnc, adminMac;
    private String gate;
    private long auditStart;

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        var source = new DriverManagerDataSource(url, required("WAKA_DB_USER"), required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        var manager = new DataSourceTransactionManager(source);
        var random = new SecureRandom();
        byte[] otpMac = new byte[32], otpEnc = new byte[32], lookup = new byte[32], vaultEnc = new byte[32], vaultMac = new byte[32];
        adminEnc = new byte[32]; adminMac = new byte[32];
        for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, vaultEnc, vaultMac, adminEnc, adminMac }) random.nextBytes(key);
        clock = new MutableClock(); mailbox = new Mailbox();
        try {
            sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(otpMac, otpEnc, random), clock),
                    new SessionCrypto(lookup, random), SessionPolicy.mobile(), clock);
            gate = sessions.identityGateHash();
            budget = EmailBudget.standard(clock::millis);
            emails = new EmailAccounts(sessions, new ProfileCrypto(vaultEnc, vaultMac, "email-local", random),
                    new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random, budget);
            admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), POLICY, clock,
                    FOUNDER);
            team = new AdminTeam(admin, mailbox);
            byte[] seal = new byte[32];
            random.nextBytes(seal);
            LedgerGuard.open(jdbc, manager, gate, seal, clock);
            saspay = new SasPay();
            watch = new ProviderRateWatch(jdbc, gate, saspay, new FounderNotices(admin, emails, clock), clock);
            var controls = new FounderControls(admin, new AppControls(jdbc, gate, clock), () -> true);
            var beans = new DefaultListableBeanFactory();
            beans.registerSingleton("rates", new ProviderRatesAdmin(admin, controls, new FounderPrices(admin, controls, new JdbcFareScheduleRepository(jdbc), "saspay"), saspay));
            mvc = MockMvcBuilders.standaloneSetup(new AdminProviderRatesController(beans.getBeanProvider(ProviderRatesAdmin.class)))
                    .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
            auditStart = jdbc.queryForObject("SELECT COALESCE(MAX(id),0) FROM audit_event", Long.class);
        } finally {
            for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, vaultEnc, vaultMac }) Arrays.fill(key, (byte) 0);
        }
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        try {
            if (jdbc != null && gate != null) {
                List<String> refs = new ArrayList<>(jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_invitation WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_grant WHERE gate_hash=?", String.class, gate));
                for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
                jdbc.update("DELETE FROM audit_event WHERE id>? AND event_type LIKE 'PROVIDER_RATES%'", auditStart);
                for (String table : List.of("money_seal", "provider_rates", "provider_rates_read", "provider_rates_notice", "founder_control_change", "fare_choice",
                        "founder_notice", "platform_setting_change", "platform_setting", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal", "ledger_entry", "payment", "withdrawal", "staff_notice_recipient", "staff_notice", "admin_staff_post", "admin_invitation", "admin_session", "admin_totp",
                        "admin_grant", "identity_email_code", "identity_password_failure", "identity_session_recovery", "identity_session",
                        "identity_account", "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            for (byte[] key : new byte[][] { adminEnc, adminMac }) if (key != null) Arrays.fill(key, (byte) 0);
        }
    }

    /** Read twice, an hour apart at most, before anybody is told; told once; ended by itself when the provider goes back. */
    @Test void aChangeOfThePriceListIsToldOnceAndNothingChangesByItself() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        int before = mailbox.size();
        assertEquals(new ProviderRateWatch.Round(true, 0, 0, false), watch.run());
        assertNull(watch.run(), "once an hour");
        clock.advance(3_600);
        assertEquals(new ProviderRateWatch.Round(true, 0, 0, false), watch.run());
        assertTrue(view(founder).get("notice").isNull(), "the same rates: nothing to say");

        saspay.rates = ProviderRates.parse(DEARER);
        clock.advance(3_600);
        assertEquals(new ProviderRateWatch.Round(true, 0, 0, false), watch.run(), "read once: not sure yet");
        clock.advance(900);
        assertEquals(new ProviderRateWatch.Round(true, 0, 1, true), watch.run(), "read again a quarter of an hour later");
        clock.advance(3_600);
        assertEquals(new ProviderRateWatch.Round(true, 0, 0, false), watch.run(), "told once");

        var told = mailbox.since(before);
        assertEquals(1, told.size());
        assertEquals(FOUNDER, told.getFirst().to());
        assertEquals("SasPay a changé ses frais", told.getFirst().subject());
        String text = told.getFirst().text().replace('\u00a0', ' ');
        assertTrue(text.contains("Paiement MTN et Orange : 3 %, plus 100 F au-dessus de 2 000 F devient 3,5 %, plus 100 F au-dessus de 2 000 F."), text);
        assertTrue(text.contains("Retrait Orange : 2,7 % + 100 F devient 3,2 % + 150 F."), text);
        assertFalse(text.contains("Retrait MTN"), text);
        assertTrue(text.contains("Sur un retrait de 50 000 F par Orange, SasPay prend 1 750 F au lieu de 1 450 F : 300 F de perdus pour toi."), text);
        assertTrue(text.contains("Rien n’a changé dans Ouimoon"), text);

        // Nothing moved: the same withdrawal prices, the notice beside them with those that would follow.
        JsonNode seen = view(founder);
        assertEquals(List.of("first." + seen.get("notice").get("id").asString(), NOW, 37, 70), List.of(seen.get("version").asString(), seen.get("inForce").get("code").asString(),
                seen.get("inForce").get("earningsOrange").get("perMille").asInt(), seen.get("inForce").get("creditOrange").get("perMille").asInt()));
        JsonNode next = seen.get("notice").get("rates");
        assertEquals(List.of(DEARER, true, 42, 150), List.of(next.get("code").asString(), next.get("usable").asBoolean(),
                next.get("earningsOrange").get("perMille").asInt(), next.get("earningsOrange").get("fixedXaf").asInt()));
        assertEquals(ProviderRates.DEFAULT, RatesInForce.of(jdbc, gate, "saspay"));
        for (JsonNode ride : seen.get("rides")) assertTrue(ride.get("seatNextXaf").asLong() < ride.get("seatLeftXaf").asLong(), "each ride leaves a little less");

        saspay.rates = ProviderRates.DEFAULT;
        clock.advance(3_600);
        watch.run();
        assertTrue(view(founder).get("notice").isNull(), "SasPay went back: the question is over");
        assertEquals(1, mailbox.since(before).size());
    }

    @Test void onlyThoseWhoMayDecideReadAndApplyAndOnceIsEnough() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.FINANCES, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.SUPPLEANT, CHEF);
        Staff paul = staff(signUp(PAUL)), amina = staff(signUp(AMINA));
        UUID notice = waiting();
        String apply = asks("first." + notice, DEARER);
        // Rates typed on a page that did not show this question yet: it is read first.
        expect(change(founder, UUID.randomUUID(), asks("first", DEARER)), 409, "PRICES_CHANGED");
        expect(change(founder, UUID.randomUUID(), asks("first." + UUID.randomUUID(), DEARER)), 409, "PRICES_CHANGED");
        for (var asked : List.<java.util.function.Supplier<MockHttpServletRequestBuilder>>of(() -> as(paul, get(ROUTE)), () -> change(paul, UUID.randomUUID(), apply),
                () -> change(paul, UUID.randomUUID(), "{\"from\":\"first\",\"rates\":\"n’importe quoi\"}"), () -> as(paul, preview(DEARER)),
                () -> as(paul, kept(UUID.randomUUID(), UUID.randomUUID().toString())))) expect(asked.get(), 403, "ACTION_NOT_ALLOWED");
        assertEquals(401, mvc.perform(get(ROUTE)).andReturn().getResponse().getStatus());
        assertEquals(0, count("SELECT COUNT(*) FROM provider_rates WHERE gate_hash=?"));

        // The deputy decides too; the founder reads it in his bell (CONTROL_CHANGED, from the journal).
        UUID key = UUID.randomUUID();
        JsonNode done = json(expect(change(amina, key, apply), 200, null));
        assertEquals(DEARER, done.get("inForce").get("code").asString());
        assertTrue(done.get("notice").isNull());
        assertNotEquals("first", done.get("version").asString());
        assertEquals(ProviderRates.parse(DEARER), RatesInForce.of(jdbc, gate, "saspay"));
        expect(change(amina, key, apply), 200, null);
        expect(change(amina, key, apply.replace("3500", "3600")), 409, "IDEMPOTENCY_KEY_REUSED");
        expect(change(founder, UUID.randomUUID(), apply), 409, "PRICES_CHANGED", "he was looking at the former ones");
        assertEquals(1, count("SELECT COUNT(*) FROM provider_rates WHERE gate_hash=?"));
        assertEquals(List.of("CONTROLS|FOUNDER_CHOICE"), jdbc.queryForList("SELECT CONCAT(actor_scope,'|',reason_code) FROM audit_event WHERE id>? "
                + "AND event_type='PROVIDER_RATES_APPLIED' AND object_ref='saspay' AND actor_ref=?", String.class, auditStart, amina.person.account.toString()));
        // The next readings say the same as Ouimoon: nothing more to tell.
        int before = mailbox.size();
        for (int i = 0; i < 3; i++) { clock.advance(3_600); watch.run(); }
        assertTrue(view(founder).get("notice").isNull());
        assertEquals(before, mailbox.size());
    }

    @Test void whatIsWrittenByHandStaysWithinWhatTheAppCanSell() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        for (String wrong : List.of("", "3000", NOW + " ", "3000+100>2000 3000+100>2000 2700+100", "-1+100>2000 3000+100>2000 2700+100 2700+100",
                "3000+100>2000 3000+100>2000 2700+1001 2700+100", "15001+0>0 3000+0>0 2700+100 2700+100", "3000+100>200001 3000+100>2000 2700+100 2700+100",
                "3000+100>2000 3000+100>2000 2700+100 2700+100;DROP TABLE payment", "03000+100>2000 3000+100>2000 2700+100 2700+100")) {
            expect(change(founder, UUID.randomUUID(), "{\"from\":\"first\",\"rates\":\"" + wrong + "\"}"), 422, "SETTING_OUT_OF_RANGE", wrong);
            expect(as(founder, preview(wrong)), 422, "SETTING_OUT_OF_RANGE", wrong);
        }
        for (String body : List.of("{}", "{\"rates\":\"" + NOW + "\"}", "{\"from\":\"first\",\"rates\":3000}", "{\"from\":\"first\",\"rates\":\"" + NOW + "\",\"x\":1}", "")) {
            expect(change(founder, UUID.randomUUID(), body), 400, null, body);
        }
        expect(change(founder, null, "{\"from\":\"first\",\"rates\":\"" + DEARER + "\"}"), 400, null, "no Idempotency-Key");
        assertEquals(0, count("SELECT COUNT(*) FROM provider_rates WHERE gate_hash=?"));

        // Looked at first: nothing is kept.
        JsonNode looked = json(expect(as(founder, preview(DEARER)), 200, null));
        assertEquals(DEARER, looked.get("rates").get("code").asString());
        assertFalse(looked.get("rides").get(0).get("vipNextXaf").isNull());
        assertEquals(0, count("SELECT COUNT(*) FROM provider_rates WHERE gate_hash=?"));
        // The same as today: nothing to write.
        assertEquals("first", json(expect(change(founder, UUID.randomUUID(), "{\"from\":\"first\",\"rates\":\"" + NOW + "\"}"), 200, null)).get("version").asString());
        assertEquals(0, count("SELECT COUNT(*) FROM founder_control_change WHERE gate_hash=?"));
    }

    @Test void aLineWrittenByHandInTheDatabaseChangesNoWithdrawal() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        forged("0+0>0 0+0>0 0+0 0+0");
        assertEquals(ProviderRates.DEFAULT, RatesInForce.of(jdbc, gate, "saspay"), "no seal: it does not count");
        String mine = json(expect(change(founder, UUID.randomUUID(), "{\"from\":\"first\",\"rates\":\"" + DEARER + "\"}"), 200, null)).get("version").asString();
        for (int i = 0; i < 25; i++) forged("0+0>0 0+0>0 0+0 0+0");
        assertEquals(mine, RatesInForce.last(jdbc, gate, "saspay").id(), "however many come after");
        jdbc.update("UPDATE provider_rates SET rates='0+0>0 0+0>0 0+0 0+0' WHERE gate_hash=? AND id=?", gate, mine);
        assertEquals(ProviderRates.DEFAULT, RatesInForce.of(jdbc, gate, "saspay"), "a line changed after its seal is worth nothing either");
        assertEquals(ProviderRates.DEFAULT, RatesInForce.of(jdbc, gate, "fapshi"), "each provider has its own");
        assertFalse(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PROVIDER_RATES, mine));
    }

    /** « Garder mes tarifs »: said once, and asked again only when the provider moves again. */
    @Test void keepingHisRatesIsAnAnswerToo() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID notice = waiting();
        expect(as(founder, kept(UUID.randomUUID(), UUID.randomUUID().toString())), 409, "PRICES_CHANGED", "another question");
        UUID key = UUID.randomUUID();
        JsonNode kept = json(expect(as(founder, kept(key, notice.toString())), 200, null));
        assertTrue(kept.get("notice").isNull());
        assertEquals(NOW, kept.get("inForce").get("code").asString());
        expect(as(founder, kept(key, notice.toString())), 200, null);
        int before = mailbox.size();
        for (int i = 0; i < 5; i++) { clock.advance(3_600); watch.run(); }
        assertTrue(view(founder).get("notice").isNull());
        assertEquals(before, mailbox.size());
        saspay.rates = ProviderRates.parse("4000+100>2000 4000+100>2000 2700+100 3200+150");
        for (int i = 0; i < 3; i++) { clock.advance(3_600); watch.run(); }
        assertEquals("4000+100>2000 4000+100>2000 2700+100 3200+150", view(founder).get("notice").get("rates").get("code").asString());
        assertEquals(before + 1, mailbox.size());
    }

    /** A fixed part that would eat the smallest withdrawal he allows: he raises that minimum, then applies; and it cannot go back under. */
    @Test void aHigherFixedPartAsksForAHigherMinimumFirst() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        String rates = "3000+100>2000 3000+100>2000 2700+500 2700+500";
        minimum(founder, 500);
        saspay.rates = ProviderRates.parse(rates);
        for (int i = 0; i < 2; i++) { clock.advance(3_600); watch.run(); }
        JsonNode next = view(founder).get("notice").get("rates");
        assertEquals(List.of(false, 800), List.of(next.get("usable").asBoolean(), next.get("leastXaf").asInt()));
        assertFalse(view(founder).get("rides").get(0).get("seatNextXaf").isNull(), "what he loses by ride is said even so");
        expect(change(founder, UUID.randomUUID(), asks(seen(founder), rates)), 422, "SETTING_OUT_OF_RANGE");
        minimum(founder, 800);
        assertTrue(view(founder).get("notice").get("rates").get("usable").asBoolean());
        expect(change(founder, UUID.randomUUID(), asks(seen(founder), rates)), 200, null);
        var settings = new PlatformSettingsAdmin(admin, team, "saspay");
        assertEquals(800, settings.withdrawalMinimum(founder.person.token, client, founder.adminToken).lowestXaf());
        assertEquals(AdminException.Code.SETTING_OUT_OF_RANGE, assertThrows(AdminException.class, () -> settings.changeWithdrawalMinimum(founder.person.token, client,
                founder.adminToken, UUID.randomUUID(), 700L)).code());
        assertEquals(900, settings.changeWithdrawalMinimum(founder.person.token, client, founder.adminToken, UUID.randomUUID(), 900L).minimumXaf());
    }
    private void minimum(Staff founder, int xaf) {
        jdbc.update("INSERT INTO platform_setting (gate_hash,name,int_value,updated_at,updated_by) VALUES (?,?,?,UTC_TIMESTAMP(6),?) ON DUPLICATE KEY UPDATE int_value=?",
                gate, com.waka.finance.WithdrawalMinimum.SETTING, xaf, founder.person.account.toString(), xaf);
    }

    /** Nobody must believe that all is well when nothing is read: the page says since when, and he gets one e-mail a day later. */
    @Test void aListThatWasNeverReadIsSaidToo() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        int before = mailbox.size();
        saspay.silent = true;
        Instant start = clock.instant();
        for (int i = 0; i < 23; i++) { assertThrows(PaymentProvider.ProviderUnavailable.class, () -> watch.run()); clock.advance(3_600); }
        JsonNode seen = view(founder);
        assertTrue(seen.get("readAt").isNull());
        assertEquals(start.truncatedTo(java.time.temporal.ChronoUnit.MICROS), Instant.parse(seen.get("listSilentSince").asString()));
        assertEquals(before, mailbox.size(), "not for an outage of a few hours");
        for (int i = 0; i < 30; i++) { clock.advance(3_600); assertThrows(PaymentProvider.ProviderUnavailable.class, () -> watch.run()); }
        assertEquals(1, mailbox.since(before).size(), "once");
        assertEquals("SasPay ne dit plus ses frais", mailbox.since(before).getFirst().subject());
        assertTrue(mailbox.since(before).getFirst().text().contains("n’arrive pas à lire la liste de frais de SasPay"), mailbox.since(before).getFirst().text());
        saspay.silent = false;
        clock.advance(3_600);
        watch.run();
        founder = again(founder);
        assertTrue(view(founder).get("listSilentSince").isNull());
        assertFalse(view(founder).get("readAt").isNull());
        // A failure nobody foresaw is a silence too, and does not stop the comparison of what was taken.
        saspay.broken = true;
        clock.advance(3_600);
        operation(signUp(PAUL).account, false, "cm.orange", 10_000, 470L);
        assertThrows(PaymentProvider.ProviderUnavailable.class, () -> watch.run());
        assertFalse(view(founder).get("listSilentSince").isNull());
        assertEquals("payment", view(founder).get("notice").get("source").asString());
    }

    /** It still lists the operations, without what it took on them: said on the page, then by e-mail. */
    @Test void aProviderThatNoLongerSaysWhatItTakesIsSaidToo() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        int before = mailbox.size();
        for (int i = 0; i < 26; i++) { operation(person, true, "cm.mtn", 3_000, null); watch.run(); clock.advance(3_600); }
        founder = again(founder);
        assertFalse(view(founder).get("feesSilentSince").isNull());
        assertEquals(1, mailbox.since(before).size());
        assertTrue(mailbox.since(before).getFirst().text().contains("SasPay ne dit plus ce qu’il prend sur chaque opération"), mailbox.since(before).getFirst().text());
        operation(person, true, "cm.mtn", 3_000, 190L);
        watch.run();
        assertTrue(view(founder).get("feesSilentSince").isNull());
    }

    /** What he wrote by hand against an unchanged list is his answer: the old list never comes back as « news » that would cost him. */
    @Test void ratesWrittenByHandAreNotContradictedByTheListHeAlreadyKnew() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        for (int i = 0; i < 2; i++) { watch.run(); clock.advance(3_600); }
        operation(person, false, "cm.orange", 10_000, 470L);
        assertEquals(1, watch.run().opened());
        clock.advance(60);
        expect(change(founder, UUID.randomUUID(), asks(seen(founder), "3000+100>2000 3000+100>2000 2700+100 3700+100")), 200, null);
        int before = mailbox.size();
        for (int i = 0; i < 4; i++) { clock.advance(3_600); operation(person, false, "cm.orange", 10_000, 470L); watch.run(); }
        assertTrue(view(founder).get("notice").isNull(), "the list says what it said when he decided");
        assertEquals(before, mailbox.size());
        // SasPay goes back to its list without a word: the list explains nothing any more, he is told.
        clock.advance(3_600);
        operation(person, false, "cm.orange", 10_000, 370L);
        assertEquals(1, watch.run().opened());
        assertEquals(List.of(470, 370), List.of(view(founder).get("notice").get("expectedXaf").asInt(), view(founder).get("notice").get("takenXaf").asInt()));
        // And when the list itself moves, it is news again.
        saspay.rates = ProviderRates.parse(DEARER);
        for (int i = 0; i < 2; i++) { clock.advance(3_600); watch.run(); }
        assertEquals(DEARER, view(founder).get("notice").get("rates").get("code").asString());
    }

    /** « Garder » a small difference: never asked again, while a larger one, or one on something else, still is. */
    @Test void aDifferenceHeAcceptedHidesNoOther() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        watch.run();
        clock.advance(3_600);
        operation(person, false, "cm.orange", 10_000, 380L);
        assertEquals(1, watch.run().opened());
        String notice = view(founder).get("notice").get("id").asString();
        expect(as(founder, kept(UUID.randomUUID(), notice)), 200, null);
        for (int i = 0; i < 8; i++) {
            clock.advance(86_400);
            operation(person, false, "cm.orange", 10_000, 380L);
            operation(person, false, "cm.orange", 20_000, 660L);
            assertEquals(0, watch.run().opened(), "the same one, day " + i);
        }
        founder = again(founder);
        clock.advance(3_600);
        operation(person, false, "cm.mtn", 10_000, 380L);
        assertEquals(1, watch.run().opened(), "the other operator");
        expect(as(founder, kept(UUID.randomUUID(), view(founder).get("notice").get("id").asString())), 200, null);
        clock.advance(3_600);
        operation(person, false, "cm.orange", 10_000, 900L);
        assertEquals(1, watch.run().opened(), "a larger one");
        assertEquals(900, view(founder).get("notice").get("takenXaf").asInt());
    }

    /** A fixed part he accepted on a small sum never excuses a real rise on a large one; and a gain never hides a loss. */
    @Test void whatHeAcceptedOnASmallSumExcusesNothingOnALargeOne() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        watch.run();
        clock.advance(3_600);
        operation(person, false, "cm.orange", 2_000, 254L);
        assertEquals(1, watch.run().opened());
        expect(as(founder, kept(UUID.randomUUID(), view(founder).get("notice").get("id").asString())), 200, null);
        clock.advance(3_600);
        operation(person, false, "cm.orange", 10_000, 470L);
        assertEquals(0, watch.run().opened(), "the same 100 F");
        clock.advance(3_600);
        operation(person, false, "cm.orange", 10_000, 670L);
        assertEquals(1, watch.run().opened(), "300 F are more than what he accepted");
        expect(as(founder, kept(UUID.randomUUID(), view(founder).get("notice").get("id").asString())), 200, null);
        saspay.exact = true;
        clock.advance(3_600);
        operation(person, false, "cm.mtn", 10_000, 300L);
        assertEquals(1, watch.run().opened(), "in his favour");
        clock.advance(3_600);
        operation(person, false, "cm.mtn", 10_000, 420L);
        assertEquals(1, watch.run().opened(), "a loss, while the gain still waits");
        assertEquals(420, view(founder).get("notice").get("takenXaf").asInt());
    }

    /** Its withdrawals no longer say their fee, its payments still do: that silence is not hidden by the others. */
    @Test void withdrawalsThatNoLongerSayTheirFeeAreASilenceEvenWhenPaymentsDo() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        int before = mailbox.size();
        for (int i = 0; i < 26; i++) {
            operation(person, true, "cm.mtn", 3_000, 190L);
            if (i % 5 == 0) operation(person, false, "cm.mtn", 10_000, null);
            watch.run();
            clock.advance(3_600);
        }
        founder = again(founder);
        assertFalse(view(founder).get("feesSilentSince").isNull());
        assertEquals(1, mailbox.since(before).size());
        operation(person, false, "cm.mtn", 10_000, 370L);
        watch.run();
        assertTrue(view(founder).get("feesSilentSince").isNull());
    }

    /** The first hour: the list was read once and says what is already counted. Rates written by hand are not contradicted by it. */
    @Test void aListReadOnceThatSaysWhatIsCountedIsKnown() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        int before = mailbox.size();
        watch.run();
        clock.advance(60);
        expect(change(founder, UUID.randomUUID(), asks(seen(founder), "3000+100>2000 3000+100>2000 2700+100 3700+100")), 200, null);
        for (int i = 0; i < 3; i++) { clock.advance(3_600); assertEquals(0, watch.run().opened()); }
        assertTrue(view(founder).get("notice").isNull());
        assertEquals(before, mailbox.size());
    }

    /** Small payments win and large ones lose: both are said, the loss first. */
    @Test void aGainOnSmallSumsNeverHidesALossOnLargeOnes() throws Exception {
        staff(signUp(FOUNDER));
        int before = mailbox.size();
        saspay.rates = ProviderRates.parse("3500+50>2000 3500+50>2000 2700+100 2700+100");
        for (int i = 0; i < 2; i++) { watch.run(); clock.advance(3_600); }
        String loss = "Sur un paiement de 1 000 F par MTN, SasPay prend 35 F au lieu de 30 F : 5 F de perdus pour toi.", gain = "Sur un paiement de 3 000 F par MTN, SasPay prend 155 F au lieu de 190 F : 35 F de gagnés pour toi.";
        String text = mailbox.since(before).getFirst().text().replace('\u00a0', ' ');
        assertTrue(text.contains(loss) && text.contains(gain), text);
        assertTrue(jdbc.queryForObject("SELECT summary FROM provider_rates_notice WHERE gate_hash=? AND state='open'", String.class, gate).replace('\u00a0', ' ').startsWith(loss + " " + gain));
    }

    /** Several tiers are counted as the dearest: a sum that costs less than that is no news, one that costs more is. */
    @Test void aCheaperTierOfTheListRaisesNothing() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        for (int i = 0; i < 2; i++) { watch.run(); clock.advance(3_600); }
        operation(person, false, "cm.orange", 10_000, 300L);
        assertEquals(0, watch.run().opened());
        clock.advance(3_600);
        operation(person, false, "cm.orange", 10_000, 400L);
        assertEquals(1, watch.run().opened());
        assertNotNull(view(founder).get("notice").get("id"));
        expect(as(founder, kept(UUID.randomUUID(), view(founder).get("notice").get("id").asString())), 200, null);
        // A list with one price for each sum hides nothing: less than it says is news too, even in his favour.
        saspay.exact = true;
        clock.advance(3_600);
        operation(person, false, "cm.orange", 10_000, 300L);
        assertEquals(1, watch.run().opened());
        assertTrue(jdbc.queryForObject("SELECT summary FROM provider_rates_notice WHERE gate_hash=? AND state='open'", String.class, gate).contains("a pris 300"));
    }

    /** SasPay publishes new rates while he writes others by hand: read once only, they were never shown to him, so they still are. */
    @Test void aListReadOnlyOnceIsNotTakenForKnown() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        for (int i = 0; i < 2; i++) { watch.run(); clock.advance(3_600); }
        operation(person, false, "cm.orange", 10_000, 470L);
        assertEquals(1, watch.run().opened());
        clock.advance(3_600);
        saspay.rates = ProviderRates.parse(DEARER);
        assertEquals(0, watch.run().opened(), "read once");
        clock.advance(60);
        expect(change(founder, UUID.randomUUID(), asks(seen(founder), "3000+100>2000 3000+100>2000 2700+100 3700+100")), 200, null);
        clock.advance(900);
        assertEquals(1, watch.run().opened());
        assertEquals(DEARER, view(founder).get("notice").get("rates").get("code").asString());
    }

    /** A small difference left without an answer does not hide a real rise: it gives way to it, and he is told again. */
    @Test void anOpenDifferenceGivesWayToALargerOne() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        int before = mailbox.size();
        watch.run();
        clock.advance(3_600);
        operation(person, false, "cm.orange", 10_000, 380L);
        watch.run();
        String small = seen(founder);
        clock.advance(3_600);
        operation(person, false, "cm.orange", 10_000, 380L);
        operation(person, true, "cm.mtn", 3_000, 400L);
        operation(person, true, "cm.orange", 1_000, 45L);
        assertEquals(1, watch.run().opened(), "the same one and a small one wait; 210 F lost on something else do not");
        assertEquals(List.of(true, 400), List.of(view(founder).get("notice").get("incoming").asBoolean(), view(founder).get("notice").get("takenXaf").asInt()));
        clock.advance(3_600);
        operation(person, false, "cm.orange", 10_000, 380L);
        operation(person, true, "cm.mtn", 3_000, 400L);
        assertEquals(0, watch.run().opened(), "one question at a time, and never back and forth");
        clock.advance(3_600);
        operation(person, false, "cm.orange", 10_000, 870L);
        assertEquals(1, watch.run().opened());
        assertEquals(870, view(founder).get("notice").get("takenXaf").asInt());
        assertEquals(3, mailbox.since(before).size());
        assertNotEquals(small, seen(founder));
        expect(change(founder, UUID.randomUUID(), asks(small, "3000+100>2000 3000+100>2000 2700+100 2800+100")), 409, "PRICES_CHANGED", "an answer to what is no longer on the screen");
        assertEquals(1, count("SELECT COUNT(*) FROM provider_rates_notice WHERE gate_hash=? AND state='open'"));
    }

    /** Its operations cannot be read any more, while its price list still can: nothing is compared, and that is said. */
    @Test void operationsThatCannotBeReadAreASilenceToo() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        int before = mailbox.size();
        saspay.closed = new PaymentProvider.ProviderUnavailable("CLOSED");
        for (int i = 0; i < 26; i++) { assertThrows(PaymentProvider.ProviderUnavailable.class, () -> watch.run()); clock.advance(3_600); }
        founder = again(founder);
        JsonNode seen = view(founder);
        assertTrue(seen.get("listSilentSince").isNull() && !seen.get("readAt").isNull() && !seen.get("feesSilentSince").isNull());
        assertEquals(1, mailbox.since(before).size());
        saspay.closed = null;
        watch.run();
        assertTrue(view(founder).get("feesSilentSince").isNull(), "read again, even without any operation of ours");
        // A failure nobody foresaw stops neither the reading of the list nor the e-mail about it.
        saspay.closed = new IllegalStateException("BROKEN");
        saspay.rates = ProviderRates.parse(DEARER);
        clock.advance(3_600);
        assertThrows(PaymentProvider.ProviderUnavailable.class, () -> watch.run());
        clock.advance(3_600);
        assertTrue(watch.run().told());
        assertEquals("SasPay a changé ses frais", mailbox.since(before).getLast().subject());
    }

    /** One operation without its fee, then a quiet day: an oddity, not a silence. */
    @Test void oneOperationWithoutItsFeeIsNoSilence() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        int before = mailbox.size();
        operation(person, true, "cm.mtn", 3_000, null);
        for (int i = 0; i < 30; i++) { watch.run(); clock.advance(3_600); }
        founder = again(founder);
        assertTrue(view(founder).get("feesSilentSince").isNull());
        assertEquals(before, mailbox.size());
    }

    /** Two withdrawals without their fee the same day, then none at all: no e-mail for that, and it is not on the page for ever. */
    @Test void aSilenceThatDidNotLastIsNeverToldAndEnds() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        int before = mailbox.size();
        for (int i = 0; i < 30; i++) {
            operation(person, true, "cm.mtn", 3_000, 190L);
            if (i == 0 || i == 4) operation(person, false, "cm.orange", 10_000, null);
            watch.run();
            clock.advance(3_600);
        }
        founder = again(founder);
        assertFalse(view(founder).get("feesSilentSince").isNull(), "the last ones said nothing");
        for (int i = 0; i < 7; i++) { clock.advance(86_400); operation(person, true, "cm.mtn", 3_000, 190L); watch.run(); }
        founder = again(founder);
        assertTrue(view(founder).get("feesSilentSince").isNull());
        assertEquals(before, mailbox.size());
    }

    /** A server started again in the middle: the payments that speak do not end the silence of the withdrawals. */
    @Test void aSilenceOutlivesARestart() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        int before = mailbox.size();
        for (int i = 0; i < 26; i++) {
            operation(person, true, "cm.mtn", 3_000, 190L);
            operation(person, true, "cm.orange", 3_000, 190L);
            if (i == 0 || i == 5 || i == 25) operation(person, false, "cm.orange", 10_000, null);
            if (i % 8 == 7) watch = new ProviderRateWatch(jdbc, gate, saspay, new FounderNotices(admin, emails, clock), clock);
            watch.run();
            clock.advance(3_600);
        }
        founder = again(founder);
        assertFalse(view(founder).get("feesSilentSince").isNull());
        assertEquals(1, mailbox.since(before).size());
    }

    /** One network wins, the other loses, and withdrawals lose more: what he loses comes first, whole, on a phone too. */
    @Test void aLossIsNeverHiddenByTheOtherNetworkNorCutOnAPhone() throws Exception {
        staff(signUp(FOUNDER));
        saspay.rates = ProviderRates.parse("2500+100>2000 3300+100>2000 2700+400 2700+400");
        for (int i = 0; i < 2; i++) { watch.run(); clock.advance(3_600); }
        String summary = jdbc.queryForObject("SELECT summary FROM provider_rates_notice WHERE gate_hash=? AND state='open'", String.class, gate).replace('\u00a0', ' ');
        String losses = "Sur un paiement de 3 000 F par Orange, SasPay prend 199 F au lieu de 190 F : 9 F de perdus pour toi. Sur un retrait de 10 000 F par MTN, SasPay prend 670 F au lieu de 370 F : 300 F de perdus pour toi.";
        assertTrue(summary.startsWith(losses + " Sur un paiement de 3 000 F par MTN, SasPay prend 175 F au lieu de 190 F : 15 F de gagnés pour toi."), summary);
        assertTrue(StaffNotices.fits(summary).startsWith(losses), StaffNotices.fits(summary));
    }

    /** Lower fees on every sum are one question, on the largest: not one after the other. */
    @Test void lowerFeesAreAskedOnce() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        saspay.exact = true;
        watch.run();
        for (int i = 0; i < 3; i++) {
            clock.advance(3_600);
            operation(person, true, "cm.mtn", 3_000, 187L);
            operation(person, true, "cm.mtn", 100_000, 3_000L);
            operation(person, true, "cm.mtn", 10_000, 390L);
            assertEquals(i == 0 ? 1 : 0, watch.run().opened(), "hour " + i);
            if (i == 0) {
                assertEquals(3_000, view(founder).get("notice").get("takenXaf").asInt());
                expect(as(founder, kept(UUID.randomUUID(), view(founder).get("notice").get("id").asString())), 200, null);
            }
        }
    }

    /** He writes the new rates himself before the list was read twice: they are the list's, a cheaper tier of it is no news. */
    @Test void theListsOwnRatesWrittenEarlyAreNotRatesByHand() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        for (int i = 0; i < 2; i++) { watch.run(); clock.advance(3_600); }
        saspay.rates = ProviderRates.parse(DEARER);
        watch.run();
        clock.advance(60);
        expect(change(founder, UUID.randomUUID(), asks(seen(founder), DEARER)), 200, null);
        clock.advance(3_600);
        operation(person, false, "cm.orange", 10_000, 300L);
        assertEquals(0, watch.run().opened());
        assertTrue(view(founder).get("notice").isNull());
    }

    /** A server started again, or a second one, a few seconds later: one reading, not two. And a change of provider leaves no question behind. */
    @Test void twoReadingsInARowAreOneAndAnotherProvidersQuestionEnds() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        watch.run();
        saspay.rates = ProviderRates.parse(DEARER);
        clock.advance(3_600);
        assertEquals(0, watch.run().opened());
        var second = new ProviderRateWatch(jdbc, gate, saspay, new FounderNotices(admin, emails, clock), clock);
        clock.advance(5);
        assertEquals(0, second.run().opened(), "five seconds later");
        clock.advance(900);
        assertEquals(1, watch.run().opened(), "a quarter of an hour later");
        String summary = jdbc.queryForObject("SELECT summary FROM provider_rates_notice WHERE gate_hash=? AND state='open'", String.class, gate).replace('\u00a0', ' ');
        assertTrue(summary.startsWith("Sur un paiement de 3 000 F par MTN, SasPay prend 205 F au lieu de 190 F : 15 F de perdus pour toi. Sur un retrait de 10 000 F par Orange, "
                + "SasPay prend 470 F au lieu de 370 F : 100 F de perdus pour toi."), summary);
        assertTrue(summary.length() > com.waka.notifications.PushSender.MAX_BODY, "longer than a phone can show: " + summary.length());
        String shown = StaffNotices.fits(summary);
        assertTrue(shown.length() <= com.waka.notifications.PushSender.MAX_BODY && summary.startsWith(shown) && shown.endsWith("pour toi."), shown);
        jdbc.update("UPDATE provider_rates_notice SET provider='fapshi' WHERE gate_hash=?", gate);
        clock.advance(3_600);
        watch.run();
        assertEquals(1, count("SELECT COUNT(*) FROM provider_rates_notice WHERE gate_hash=? AND provider='fapshi' AND state='gone'"));
        assertEquals("saspay", jdbc.queryForObject("SELECT provider FROM provider_rates_notice WHERE gate_hash=? AND state='open'", String.class, gate));
    }

    /** A fixed part that starts earlier costs nothing on the usual sums: the e-mail shows one where it does. */
    @Test void aThresholdThatMovesIsShownOnASumWhereItCosts() throws Exception {
        staff(signUp(FOUNDER));
        int before = mailbox.size();
        saspay.rates = ProviderRates.parse("3000+100>1000 3000+100>1000 2700+100 2700+100");
        for (int i = 0; i < 2; i++) { watch.run(); clock.advance(3_600); }
        String text = mailbox.since(before).getFirst().text().replace('\u00a0', ' ');
        assertTrue(text.contains("Sur un paiement de 1 500 F par MTN, SasPay prend 145 F au lieu de 45 F : 100 F de perdus pour toi."), text);
    }

    /** Rates nobody could sell a small withdrawal with: told all the same, but no button can apply them. */
    @Test void ratesTooHighAreToldAndCannotBeApplied() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        saspay.rates = ProviderRates.parse("3000+100>2000 3000+100>2000 40000+900 2700+100");
        for (int i = 0; i < 2; i++) { clock.advance(3_600); watch.run(); }
        JsonNode rates = view(founder).get("notice").get("rates");
        assertFalse(rates.get("usable").asBoolean());
        assertTrue(rates.get("earningsMtn").isNull() && rates.get("leastXaf").isNull());
        expect(change(founder, UUID.randomUUID(), asks(seen(founder), rates.get("code").asString())), 422, "SETTING_OUT_OF_RANGE");
    }

    /** « ou d'un autre agrégateur »: without a price list, what it takes on an operation says it all the same. */
    @Test void aFeeTakenOtherwiseIsToldWithItsFigures() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        saspay.rates = null;
        saspay.priced = false;
        UUID person = signUp(PAUL).account;
        int before = mailbox.size();
        operation(person, true, "cm.mtn", 1_500, 45L);
        operation(person, false, "cm.orange", 10_000, 371L); // 370, and a franc of rounding
        operation(person, true, "cm.mtn", 3_000, null);
        saspay.listed.add(new PaymentProvider.Operation(UUID.randomUUID().toString(), true, PaymentProvider.State.SUCCEEDED, 9_000L, clock.instant(), 5_000L)); // not ours
        assertEquals(new ProviderRateWatch.Round(false, 2, 0, false), watch.run());

        clock.advance(3_600);
        operation(person, false, "cm.orange", 10_000, 470L);
        operation(person, false, "cm.orange", 20_000, 890L);
        var round = watch.run();
        assertEquals(List.of(1, true), List.of(round.opened(), round.told()));
        JsonNode notice = view(founder).get("notice");
        assertEquals(List.of("payment", false, "cm.orange", 20_000, 640, 890), List.of(notice.get("source").asString(), notice.get("incoming").asBoolean(), notice.get("method").asString(),
                notice.get("amountXaf").asInt(), notice.get("expectedXaf").asInt(), notice.get("takenXaf").asInt()));
        assertTrue(notice.get("rates").isNull());
        String text = mailbox.since(before).getFirst().text().replace('\u00a0', ' ');
        assertTrue(text.contains("890 F sur un retrait de 20 000 F par Orange, au lieu de 640 F."), text);
        assertEquals(1, mailbox.since(before).size());

        // He writes the new rates: the question is answered, and the operations of before are not looked at again.
        clock.advance(60);
        expect(change(founder, UUID.randomUUID(), asks(seen(founder), "3000+100>2000 3000+100>2000 2700+100 3700+100")), 200, null);
        clock.advance(3_600);
        operation(person, false, "cm.orange", 10_000, 470L);
        assertEquals(new ProviderRateWatch.Round(false, 1, 0, false), watch.run());
        assertEquals(1, mailbox.since(before).size());
    }

    /** The list says new rates and the operations already follow them: one question, not two. */
    @Test void theNewListExplainsWhatWasTaken() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        watch.run();
        saspay.rates = ProviderRates.parse(DEARER);
        clock.advance(3_600);
        operation(person, true, "cm.mtn", 1_000, 35L);
        assertEquals(0, watch.run().opened());
        clock.advance(900);
        assertEquals(1, watch.run().opened());
        assertEquals("list", view(founder).get("notice").get("source").asString());
        assertEquals(1, count("SELECT COUNT(*) FROM provider_rates_notice WHERE gate_hash=?"));
    }

    @Test void aProviderThatDoesNotAnswerIsAskedAgainAndAnEmailThatCannotLeaveIsSentLater() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        saspay.silent = true;
        assertThrows(PaymentProvider.ProviderUnavailable.class, () -> watch.run());
        assertNull(watch.run());
        saspay.silent = false;
        clock.advance(900);
        assertNotNull(watch.run(), "a quarter of an hour later");
        saspay.rates = ProviderRates.parse(DEARER);
        clock.advance(3_600);
        watch.run();
        mailbox.failing = true;
        clock.advance(900);
        assertEquals(new ProviderRateWatch.Round(true, 0, 1, false), watch.run(), "shown in the administration even so");
        assertFalse(view(founder).get("notice").isNull());
        mailbox.failing = false;
        clock.advance(3_600);
        assertTrue(watch.run().told());
    }

    /** Two of them answer at the same moment: one line, never two. */
    @Test void twoAnswersAtOnceAreOne() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.SUPPLEANT, CHEF);
        Staff amina = staff(signUp(AMINA));
        var pool = java.util.concurrent.Executors.newFixedThreadPool(2);
        try {
            var start = new java.util.concurrent.CountDownLatch(1);
            var answers = new ArrayList<java.util.concurrent.Future<Integer>>();
            for (Staff one : List.of(founder, amina)) {
                String rates = one == founder ? DEARER : DEARER.replace("3500", "3400");
                answers.add(pool.submit(() -> {
                    start.await();
                    return mvc.perform(change(one, UUID.randomUUID(), "{\"from\":\"first\",\"rates\":\"" + rates + "\"}")).andReturn().getResponse().getStatus();
                }));
            }
            start.countDown();
            var codes = new ArrayList<Integer>();
            for (var answer : answers) codes.add(answer.get(30, java.util.concurrent.TimeUnit.SECONDS));
            assertEquals(1, codes.stream().filter(code -> code == 200).count(), codes.toString());
            assertTrue(codes.stream().allMatch(code -> code == 200 || code == 409 || code == 503), codes.toString());
        } finally { pool.shutdownNow(); }
        assertEquals(1, count("SELECT COUNT(*) FROM provider_rates WHERE gate_hash=?"));
    }

    // ---- Helpers ----

    /** The provider announces dearer rates, and it has been read twice; the question's own number. */
    private UUID waiting() throws Exception {
        saspay.rates = ProviderRates.parse(DEARER);
        for (int i = 0; i < 2; i++) { clock.advance(3_600); watch.run(); }
        return UUID.fromString(jdbc.queryForObject("SELECT id FROM provider_rates_notice WHERE gate_hash=? AND state='open'", String.class, gate));
    }
    private String seen(Staff who) throws Exception { return view(who).get("version").asString(); }
    private static String asks(String from, String rates) { return "{\"from\":\"" + from + "\",\"rates\":\"" + rates + "\"}"; }
    private JsonNode view(Staff who) throws Exception { return json(expect(as(who, get(ROUTE)), 200, null)); }
    private MockHttpServletRequestBuilder preview(String rates) {
        return post(ROUTE + "/preview").contentType(MediaType.APPLICATION_JSON).content("{\"rates\":\"" + rates + "\"}");
    }
    private MockHttpServletRequestBuilder kept(UUID key, String notice) {
        return put(ROUTE + "/kept").contentType(MediaType.APPLICATION_JSON).content("{\"notice\":\"" + notice + "\"}").header("Idempotency-Key", key.toString());
    }
    private void forged(String rates) {
        jdbc.update("INSERT INTO provider_rates (gate_hash,id,provider,rates,applied_at,applied_by) VALUES (?,?,'saspay',?,?,?)", gate, UUID.randomUUID().toString(), rates,
                sql(clock.instant()), UUID.randomUUID().toString());
    }
    /** One of ours, five minutes ago, with the fee the provider says it took. */
    private void operation(UUID person, boolean incoming, String method, long amount, Long fee) {
        String id = UUID.randomUUID().toString(), reference = UUID.randomUUID().toString(), mac = UUID.randomUUID().toString().replace("-", "").repeat(2);
        Instant at = clock.instant().minusSeconds(300);
        if (incoming) {
            jdbc.update("INSERT INTO payment (gate_hash,id,account_id,purpose,method,charged_xaf,credited_xaf,fee_xaf,expected_provider_cost_xaf,state,provider,provider_reference,"
                    + "phone_cipher,key_id,request_mac,created_at,settled_at) VALUES (?,?,?,'topup',?,?,?,0,0,'succeeded','saspay',?,?,'cle',?,?,?)", gate, id, person.toString(), method,
                    amount, amount, reference, new byte[40], mac, sql(at), sql(at));
        } else {
            jdbc.update("INSERT INTO withdrawal (gate_hash,id,account_id,method,amount_xaf,fee_xaf,state,provider,provider_reference,phone_cipher,key_id,request_mac,created_at) "
                    + "VALUES (?,?,?,?,?,100,'sent','saspay',?,?,'cle',?,?)", gate, id, person.toString(), method, amount, reference, new byte[40], mac, sql(at));
        }
        saspay.listed.add(new PaymentProvider.Operation(reference, incoming, PaymentProvider.State.SUCCEEDED, amount, at, fee));
    }

    private <B extends AbstractMockHttpServletRequestBuilder<B>> B as(Staff who, B builder) {
        return builder.header("Authorization", "Bearer " + new String(who.person.token)).header("X-Waka-Client-Instance", client)
                .header(ADMIN_HEADER, new String(who.adminToken));
    }
    private MockHttpServletRequestBuilder change(Staff who, UUID key, String body) {
        MockHttpServletRequestBuilder builder = put(ROUTE).contentType(MediaType.APPLICATION_JSON).content(body);
        if (key != null) builder.header("Idempotency-Key", key.toString());
        return as(who, builder);
    }
    private MvcResult expect(RequestBuilder request, int status, String code) throws Exception { return expect(request, status, code, null); }
    private MvcResult expect(RequestBuilder request, int status, String code, String why) throws Exception {
        MvcResult result = mvc.perform(request).andReturn();
        assertEquals(status, result.getResponse().getStatus(), () -> (why == null ? "" : why + ": ") + body(result));
        if (code != null) assertEquals(code, json(result).get("code").asString(), why);
        if (status >= 400) assertTrue(result.getResponse().getContentType().startsWith("application/problem+json"), why);
        return result;
    }
    private static String body(MvcResult result) {
        try { return result.getResponse().getContentAsString(StandardCharsets.UTF_8); }
        catch (IOException e) { throw new IllegalStateException(e); }
    }
    private static JsonNode json(MvcResult result) { return JSON.readTree(body(result)); }
    private long count(String query) {
        Long value = jdbc.queryForObject(query, Long.class, gate);
        return value == null ? 0 : value;
    }
    private Person signUp(String email) {
        UUID signup = emails.startSignup(email, PASSWORD, client);
        try (SessionGrant grant = emails.confirmSignup(signup, mailbox.code(), client)) { return new Person(grant.token().clone(), grant.accountId()); }
    }
    /** Enrolls the second factor, confirms it, then opens an administrative session, as the administration app does. */
    private final java.util.Map<UUID, byte[]> secrets = new java.util.HashMap<>();
    private Staff staff(Person person) {
        byte[] secret = decode(admin.enroll(person.token, client).secret());
        admin.confirmEnrollment(person.token, client, current(secret));
        secrets.put(person.account, secret);
        return again(new Staff(person, null));
    }
    /** The administration asks for the code again after a day. */
    private Staff again(Staff who) {
        clock.advance(31);
        try (var grant = admin.open(who.person.token, client, current(secrets.get(who.person.account)))) { return new Staff(who.person, grant.token()); }
    }
    private String current(byte[] secret) { return Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS); }
    private static byte[] decode(String base32) {
        String alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
        var out = new ByteArrayOutputStream();
        int buffer = 0, bits = 0;
        for (char c : base32.toCharArray()) {
            buffer = (buffer << 5) | alphabet.indexOf(c); bits += 5;
            if (bits >= 8) { out.write((buffer >> (bits - 8)) & 0xff); bits -= 8; }
        }
        return out.toByteArray();
    }
    private static LocalDateTime sql(Instant at) { return LocalDateTime.ofInstant(at, ZoneOffset.UTC); }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }
    /** The provider's side, in memory. */
    private static final class SasPay implements PaymentProvider {
        volatile ProviderRates rates = ProviderRates.DEFAULT;
        volatile boolean silent, broken, exact, priced = true;
        volatile Exception closed;
        final List<Operation> listed = new ArrayList<>();
        @Override public String name() { return "saspay"; }
        @Override public boolean givesRates() { return priced; }
        @Override public boolean givesFees() { return true; }
        @Override public boolean ratesExact() { return exact; }
        @Override public ProviderRates rates() throws ProviderUnavailable {
            if (silent) throw new ProviderUnavailable("SILENT");
            if (broken) throw new IllegalStateException("BROKEN");
            return rates;
        }
        @Override public Operations operations(Instant from, Instant to, String next) throws ProviderUnavailable {
            if (closed instanceof ProviderUnavailable known) throw known;
            if (closed != null) throw (RuntimeException) closed;
            return new Operations(listed.stream().filter(one -> !one.createdAt().isBefore(from) && !one.createdAt().isAfter(to)).toList(), null);
        }
        @Override public Started collect(String reference, long amountXaf, String channel, String phone, String description) { throw new AssertionError("MONEY"); }
        @Override public Started send(String reference, long amountXaf, String channel, String phone, String description) { throw new AssertionError("MONEY"); }
        @Override public Status payment(String reference) { throw new AssertionError("MONEY"); }
        @Override public Status transfer(String reference) { throw new AssertionError("MONEY"); }
        @Override public boolean authentic(byte[] body, java.util.function.UnaryOperator<String> header) { return false; }
        @Override public Set<String> references(byte[] body) { return Set.of(); }
    }
    private static final class Mailbox implements EmailSender {
        private final List<Message> sent = new ArrayList<>();
        /** The e-mail service refuses every message while this is set. */
        volatile boolean failing;
        @Override public synchronized void send(Message message) {
            if (failing) throw new IllegalStateException("EMAIL_SERVICE_UNAVAILABLE");
            sent.add(message);
        }
        synchronized int size() { return sent.size(); }
        /** The e-mails sent after the first {@code count}. */
        synchronized List<Message> since(int count) { return List.copyOf(sent.subList(count, sent.size())); }
        synchronized char[] code() {
            var matcher = CODE.matcher(sent.getLast().text());
            if (!matcher.find()) throw new AssertionError("NO_CODE_IN_LAST_EMAIL");
            return matcher.group(1).toCharArray();
        }
    }
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-04T09:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}

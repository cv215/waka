package com.waka.operations.infrastructure;

import com.waka.drivers.DriverAccessService;
import com.waka.drivers.SubscriptionService;
import com.waka.finance.CamPayProvider;
import com.waka.finance.FapshiProvider;
import com.waka.geo.GooglePlacesProvider;
import com.waka.geo.PlacesProvider;
import com.waka.geo.GoogleRoutesProvider;
import com.waka.geo.RoadProvider;
import com.waka.finance.FinanceAdminService;
import com.waka.finance.LedgerGuard;
import com.waka.finance.MoneyControls;
import com.waka.finance.ProviderReconciliation;
import com.waka.finance.PaymentProvider;
import com.waka.finance.PaymentService;
import com.waka.finance.PromotionService;
import com.waka.geo.GeoPoint;
import com.waka.geo.PickupTimeProvider;
import com.waka.geo.RouteDistanceProvider;
import com.waka.geo.RoutePathProvider;
import com.waka.identity.admin.AdminCrypto;
import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.AdminPolicy;
import com.waka.identity.admin.AdminStatistics;
import com.waka.identity.admin.EmailBudgetAdmin;
import com.waka.identity.admin.AdminTeam;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.AdmissionReviewService;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.application.LoginService;
import com.waka.identity.application.GoogleSignInService;
import com.waka.identity.google.GoogleIdTokenVerifier;
import com.waka.identity.files.DriverDocumentService;
import com.waka.identity.files.MediaLibrary;
import com.waka.identity.files.PrivateFileStore;
import com.waka.identity.files.VehiclePhotoService;
import com.waka.identity.application.MeService;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.OtpPolicy;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.otp.PersistentOtpService;
import com.waka.identity.otp.SmsGateway;
import com.waka.identity.sms.cooms.CoomsSmsGateway;
import com.waka.identity.sms.smspro.SmsProSmsGateway;
import com.waka.identity.privacy.PersistentPrivacyService;
import com.waka.identity.privacy.PrivacyAdminService;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.email.CloudflareEmailSender;
import com.waka.identity.email.EmailSender;
import com.waka.notifications.DriverAlerts;
import com.waka.notifications.FcmPushSender;
import com.waka.notifications.NotificationService;
import com.waka.notifications.PushSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionPolicy;
import com.waka.identity.session.SessionRecoveryCrypto;
import com.waka.identity.session.SessionRecoveryPolicy;
import com.waka.mobility.incident.PersistentIncidentService;
import com.waka.mobility.quote.PersistentQuoteService;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.mobility.voyage.PersistentVoyageService;
import com.waka.mobility.voyage.VoyageAssistanceService;
import com.waka.pricing.infrastructure.JdbcFareScheduleRepository;
import com.waka.referrals.PersistentReferralService;
import java.io.IOException;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.security.GeneralSecurityException;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Base64;
import java.util.EnumSet;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import javax.sql.DataSource;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Primary;
import org.springframework.context.annotation.Profile;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;

/**
 * The whole application, assembled for trying it on this computer only (profile dev, 127.0.0.1, opt-in with
 * WAKA_LOCAL_APP=on). Three stand-ins replace paid services until their keys are saved, and are refused
 * anywhere else: login codes are written to a private local file unless SmsPro keys are given; distances are estimated
 * from straight lines (x 1.3) instead of a map; payments are simulated unless Fapshi sandbox keys are given.
 * Every key is derived from one private master key held outside Git, so each purpose has its own key.
 * <p>The same assembly runs the WAKA server in production (profile prod, behind the HTTPS front of the same machine):
 * there, every stand-in is refused at startup. Real payments (SasPay with a live key and a signed notification secret)
 * and real maps (Google) are required, otherwise the server does not start at all. Since K41 (4 December 2026) codes go
 * by e-mail (Cloudflare Email Service), no longer by SMS.
 */
@Configuration(proxyBeanMethods = false)
@Profile({"dev", "prod"})
@ConditionalOnProperty(name = "waka.local-app", havingValue = "on")
public class LocalAppAssembly {
    private final byte[] master;
    private final Path dir;
    private final SecureRandom random = new SecureRandom();
    /** Profile prod: no stand-in is ever assembled. */
    private final boolean production;

    public LocalAppAssembly(org.springframework.core.env.Environment environment) {
        production = environment.matchesProfiles("prod");
        String encoded = System.getenv("WAKA_LOCAL_MASTER_KEY"), folder = System.getenv("WAKA_LOCAL_DIR");
        byte[] key;
        try { key = encoded == null ? null : Base64.getDecoder().decode(encoded); }
        catch (IllegalArgumentException invalid) { key = null; }
        if (key == null || key.length < 32 || folder == null || !Path.of(folder).isAbsolute() || !Files.isDirectory(Path.of(folder))) {
            throw new IllegalStateException("LOCAL_APP_CONFIGURATION_REQUIRED");
        }
        master = key;
        dir = Path.of(folder);
    }

    /** A distinct 32-byte key per purpose, always the same for the same master key. */
    private byte[] key(String purpose) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(master, "HmacSHA256"));
            return mac.doFinal(("waka-local-app-v1:" + purpose).getBytes(StandardCharsets.US_ASCII));
        } catch (GeneralSecurityException impossible) {
            throw new IllegalStateException("LOCAL_APP_KEY");
        }
    }
    private ProfileCrypto profileCrypto(String purpose) { return new ProfileCrypto(key(purpose + ":enc"), key(purpose + ":mac"), "local-1", random); }

    // ---- Foundations ----

    @Bean Clock wakaClock() { return Clock.systemUTC(); }
    @Bean DataSourceTransactionManager transactionManager(DataSource source) { return new DataSourceTransactionManager(source); }

    @Bean OtpCrypto otpCrypto() { return new OtpCrypto(key("otp:mac"), key("otp:enc"), random); }
    @Bean PersistentOtpService otpService(JdbcTemplate jdbc, DataSourceTransactionManager tx, OtpCrypto crypto, Clock clock) {
        return new PersistentOtpService(jdbc, tx, crypto, new OtpPolicy(100), smsGateway(), clock);
    }

    /**
     * Cooms when its key and gateway are saved on this computer (tools/save-cooms-key.ps1): real SMS, nothing in the
     * file. Otherwise SmsPro when its key and sender are saved (tools/save-smspro-key.ps1); a SmsPro test key sends
     * nothing, so the code is also written to the local file. Otherwise the local file only.
     */
    private SmsGateway smsGateway() {
        String cooms = System.getenv("WAKA_COOMS_KEY"), gateway = System.getenv("WAKA_COOMS_URL");
        if (cooms != null && !cooms.isBlank() && gateway != null && !gateway.isBlank()) {
            char[] chars = cooms.strip().toCharArray();
            try { return new CoomsSmsGateway(java.net.URI.create(gateway.strip()), chars); }
            finally { java.util.Arrays.fill(chars, '\0'); }
        }
        // Production never writes login codes to a file, and never uses a trial SMS service. Since K41 (4 December
        // 2026) nothing is sent by SMS: without Cooms, every SMS is simply refused.
        if (production) return message -> SmsGateway.Submission.REJECTED;
        SmsGateway file = new LocalFileCodes(dir.resolve("codes-connexion-local.txt"));
        String key = System.getenv("WAKA_SMSPRO_KEY"), sender = System.getenv("WAKA_SMSPRO_SENDER");
        if (key == null || key.isBlank() || sender == null || sender.isBlank()) return file;
        char[] chars = key.strip().toCharArray();
        SmsProSmsGateway smspro = new SmsProSmsGateway(chars, sender.strip());
        boolean test = SmsProSmsGateway.isTestKey(chars);
        java.util.Arrays.fill(chars, '\0');
        if (!test) return smspro;
        return message -> {
            file.send(message);
            return smspro.send(message);
        };
    }
    /** Opened with the sessions, on which everything that moves money depends: no line is ever written without its seal. */
    private LedgerGuard openedGuard;
    /**
     * Founder, 16 December 2026 (2 500 people at once): the count of Google calls and the sessions seen a moment ago are
     * written for everybody at most this often, instead of at each request.
     */
    private static final Duration SMALL_WRITES = Duration.ofMillis(500);
    @Bean LedgerGuard ledgerGuard(PersistentSessionService sessions) { return java.util.Objects.requireNonNull(openedGuard); }

    @Bean PersistentSessionService sessions(JdbcTemplate jdbc, DataSourceTransactionManager tx, OtpCrypto otp, Clock clock,
            @org.springframework.beans.factory.annotation.Value("${spring.datasource.hikari.maximum-pool-size}") int connections) {
        var sessions = new PersistentSessionService(jdbc, tx, new PersistedOtpProofVerifier(jdbc, otp, clock), new SessionCrypto(key("session"), random),
                SessionPolicy.mobile(), clock, new SessionRecoveryPolicy(Duration.ofMinutes(10)),
                new SessionRecoveryCrypto(key("session-recovery"), "local-1", random));
        sessions.readersAtOnce(Math.max(1, connections - 3));
        sessions.renewalsApart(SMALL_WRITES);
        openedGuard = LedgerGuard.open(jdbc, tx, sessions.identityGateHash(), key("ledger:seal"), clock,
                lookAsked() ? null : resealAsked());
        // The very first time, what the base already held and is taken for true from now on: to be read once.
        if (openedGuard.beginning() != null) {
            openedGuard.beginning().told().forEach(line -> com.waka.operations.infrastructure.OperationalEvents.withoutSeal("DEPART " + line));
        }
        if (openedGuard.resealRefused()) com.waka.operations.infrastructure.OperationalEvents.withoutSeal("CHANGE");
        if (lookAsked()) {
            try {
                var look = openedGuard.look();
                look.told().forEach(com.waka.operations.infrastructure.OperationalEvents::withoutSeal);
                com.waka.operations.infrastructure.OperationalEvents.withoutSeal("EMPREINTE " + look.mark());
            }
            catch (RuntimeException failed) { com.waka.operations.infrastructure.OperationalEvents.withoutSeal("ECHEC " + failed.getClass().getSimpleName()); }
            com.waka.operations.infrastructure.OperationalEvents.withoutSeal("FIN");
        }
        return sessions;
    }
    /**
     * WAKA_RESEAL=look, written by the person who holds the server (a backup was put back, an older version has worked for a
     * while): writes to the journal what has no seal, and one mark for all of it. WAKA_RESEAL=2026-12-20T14:30/that mark: the
     * same things, and only those, are sealed. Good once, within a day. tools/serveur/resceller-argent.sh does one, then the
     * other.
     */
    private static boolean lookAsked() { return "look".equals(System.getenv("WAKA_RESEAL")); }
    private static LedgerGuard.Reseal resealAsked() {
        String asked = System.getenv("WAKA_RESEAL");
        if (asked == null || asked.isBlank()) return null;
        try { return LedgerGuard.Reseal.parse(asked.strip()); }
        catch (IllegalArgumentException | java.time.DateTimeException wrong) { throw new IllegalStateException("WAKA_RESEAL_FORMAT"); }
    }
    private static java.time.LocalDateTime asked(String setting) {
        String asked = System.getenv(setting);
        if (asked == null || asked.isBlank()) return null;
        try { return java.time.LocalDateTime.parse(asked.strip()); }
        catch (java.time.format.DateTimeParseException wrong) { throw new IllegalStateException(setting + "_FORMAT"); }
    }
    /** K41: no sign-in by number any more, unless WAKA_PHONE_SIGN_IN=on on this computer (never in production). */
    @Bean LoginService loginService(PersistentOtpService otp, PersistentSessionService sessions) {
        return new LoginService(otp, sessions, !production && "on".equals(System.getenv("WAKA_PHONE_SIGN_IN")));
    }

    /**
     * K41 (founder, 4 December 2026): accounts by e-mail and password. Codes go through Cloudflare Email Service when
     * its token and account id are saved (tools/save-cloudflare-email-key.ps1); without them, on this computer the codes
     * are written to a private local file, and in production the e-mail routes answer 503 (Google still works).
     */
    @Bean EmailAccounts emailAccounts(PersistentSessionService sessions, com.waka.identity.session.EmailBudget emailBudget) {
        return new EmailAccounts(sessions, profileCrypto("email"), new PasswordHasher(PasswordHasher.PRODUCTION_ITERATIONS, random),
                emailSender(), EmailAccounts.Policy.standard(), random, emailBudget, System.getenv("WAKA_FOUNDER_EMAIL"));
    }
    /** The service's e-mail budget (200 an hour, 1 000 a day), on the server's clock; K48 raises it for a time. */
    @Bean com.waka.identity.session.EmailBudget emailBudget(Clock clock) {
        return com.waka.identity.session.EmailBudget.standard(clock::millis);
    }
    /**
     * K48 (founder, 6 December 2026): the e-mail budget raised from the administration (EMAIL_BUDGET), the raise in force
     * read back at start-up, and the founder's alerts on their own two threads (50 waiting at most, then dropped).
     */
    @Bean EmailBudgetAdmin emailBudgetAdmin(PersistentAdminService admin, AdminTeam team, com.waka.identity.session.EmailBudget emailBudget,
            EmailAccounts emailAccounts, Clock clock) {
        var service = new EmailBudgetAdmin(admin, team, emailBudget, emailAccounts, alertThreads("waka-email-budget-alerts", 50), clock);
        service.restore();
        return service;
    }
    /** Review 5 (M2): a raise that reaches its time is closed within the minute and the founder told, with or without traffic. */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService emailBudgetExpiry(EmailBudgetAdmin emailBudgetAdmin) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-email-budget-expiry");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try { emailBudgetAdmin.closeExpired(); } catch (RuntimeException failure) { /* the next minute tries again */ }
        }, 1, 1, TimeUnit.MINUTES);
        return executor;
    }

    private EmailSender emailSender() { return emailSender(System.getenv("WAKA_EMAIL_FROM")); }

    private EmailSender emailSender(String from) {
        String token = System.getenv("WAKA_CLOUDFLARE_EMAIL_TOKEN"), account = System.getenv("WAKA_CLOUDFLARE_ACCOUNT_ID");
        if (token != null && !token.isBlank() && account != null && !account.isBlank()) {
            char[] chars = token.strip().toCharArray();
            try { return new CloudflareEmailSender(account.strip(), chars, from); }
            finally { java.util.Arrays.fill(chars, '\0'); }
        }
        if (production) return null;
        return new LocalFileEmails(dir.resolve("codes-email-local.txt"));
    }

    /** This computer only: each e-mail's subject (which carries the code) is written to a private local file. */
    static final class LocalFileEmails implements EmailSender {
        private final Path file;
        LocalFileEmails(Path file) { this.file = file; }
        @Override public synchronized void send(Message message) throws IOException {
            Files.writeString(file, Instant.now() + "  " + message.subject() + System.lineSeparator(), StandardCharsets.UTF_8,
                    StandardOpenOption.CREATE, StandardOpenOption.APPEND);
        }
    }
    @Bean MeService meService(PersistentSessionService sessions, com.waka.controls.ExaminerAccounts examiners) {
        return new MeService(sessions, examiners::is);
    }
    /** Founder, 25 December 2026 (« Compte d'examen isolé »): Google Play's examiner, kept apart from every real ride and money. */
    @Bean com.waka.controls.ExaminerAccounts examinerAccounts(PersistentSessionService sessions, JdbcTemplate jdbc, Clock clock) {
        var examiners = new com.waka.controls.ExaminerAccounts(jdbc, sessions.identityGateHash(), clock);
        sessions.keptApart(new com.waka.identity.api.ExaminerWall(examiners));
        return examiners;
    }
    /**
     * Sign-in with Google (founder, 3 December 2026). WAKA_GOOGLE_OAUTH_CLIENT_IDS lists Ouimoon's OAuth client ids (web
     * and Android, comma-separated, not secret); without it Google sign-in answers 503 and phone sign-in works as before.
     */
    @Bean GoogleSignInService googleSignIn(PersistentSessionService sessions, PersistentOtpService otp, EmailAccounts emails) {
        var ids = GoogleIdTokenVerifier.clientIds(System.getenv("WAKA_GOOGLE_OAUTH_CLIENT_IDS"));
        return new GoogleSignInService(ids.isEmpty() ? null : new GoogleIdTokenVerifier(ids), sessions, otp, emails);
    }
    @Bean PersistentAdminService adminService(PersistentSessionService sessions, JdbcTemplate jdbc, DataSourceTransactionManager tx, Clock clock) {
        var admin = new PersistentAdminService(sessions, jdbc, tx, new AdminCrypto(key("admin:enc"), key("admin:mac"), "local-1", random),
                new AdminPolicy(Duration.ofMinutes(15), Duration.ofHours(1), 5, Duration.ofMinutes(2), Duration.ofMinutes(5)), clock,
                // K41: only the founder's verified address (private environment, never Git) may become the first admin.
                System.getenv("WAKA_FOUNDER_EMAIL"));
        // WAKA_NEW_AUTHENTICATOR=2026-12-20T14:30: the founder's authenticator is lost; nothing else changes.
        if (admin.forgetFounderFactor(asked("WAKA_NEW_AUTHENTICATOR"))) com.waka.operations.infrastructure.OperationalEvents.founderFactorForgotten();
        bootstrapLocalFounder(admin);
        return admin;
    }

    /** K42: the team page; invitations leave through the same e-mail service as the sign-up codes. */
    @Bean AdminTeam adminTeam(PersistentAdminService admin) { return new AdminTeam(admin, emailSender()); }
    /**
     * Founder, 13 December 2026: the assistance mailbox. Its answers leave from assistance@ouimoon.com with the same
     * Cloudflare key as the codes; its attachments have their own private folder and keys; the Worker's deliveries need the
     * shared secret WAKA_SUPPORT_MAIL_SECRET (without it they are refused, the rest works).
     */
    @Bean com.waka.identity.admin.SupportMailbox supportMailbox(PersistentAdminService admin, AdminTeam team, DataSourceTransactionManager tx,
            Clock clock) throws IOException {
        var files = new com.waka.identity.files.SupportMailFiles(new PrivateFileStore(Files.createDirectories(dir.resolve("fichiers-prives")
                .resolve("assistance")), key("support-mail-files:enc"), key("support-mail-files:mac"), "local-1", random));
        String secret = System.getenv("WAKA_SUPPORT_MAIL_SECRET");
        byte[] inbound = secret != null && secret.strip().matches("[A-Za-z0-9_-]{43,128}") ? secret.strip().getBytes(StandardCharsets.US_ASCII) : null;
        return new com.waka.identity.admin.SupportMailbox(admin, team, new org.springframework.transaction.support.TransactionTemplate(tx),
                profileCrypto("support-mail"), files, emailSender("Ouimoon Assistance <" + com.waka.identity.admin.SupportMailbox.MAILBOX + ">"),
                inbound, clock, random);
    }

    /**
     * Local maintenance (dev profile only): the first agent of this computer's database, named by its account id in
     * WAKA_LOCAL_FOUNDER_ACCOUNT, receives every function once. Later grants go through governance (K19); a second
     * bootstrap, or an unknown account, changes nothing.
     */
    private static void bootstrapLocalFounder(PersistentAdminService admin) {
        String account = System.getenv("WAKA_LOCAL_FOUNDER_ACCOUNT");
        if (account == null || account.isBlank()) return;
        try {
            admin.bootstrapFounder(UUID.fromString(account.strip()), EnumSet.allOf(AdminFunction.class));
        } catch (AdminException | IllegalArgumentException alreadyDoneOrUnknown) {
            // Nothing to do: the first agent exists already, or the id is not an account of this database.
        }
    }
    @Bean PersistentProfileService profileService(PersistentSessionService sessions, JdbcTemplate jdbc, DataSourceTransactionManager tx, Clock clock) {
        return new PersistentProfileService(sessions, jdbc, tx, profileCrypto("profile"), Duration.ofMinutes(10), clock);
    }

    // ---- Drivers ----

    @Bean AdmissionCrypto admissionCrypto() { return new AdmissionCrypto(key("admission:enc"), key("admission:mac"), "local-1", random); }
    @Bean PersistentDriverApplicationService applications(PersistentSessionService sessions, JdbcTemplate jdbc, DataSourceTransactionManager tx,
            AdmissionCrypto crypto, Clock clock) {
        return new PersistentDriverApplicationService(sessions, jdbc, tx, crypto, Duration.ofMinutes(10), clock);
    }
    /** K100 (founder, 26 December 2026): the number to call a person back on, WhatsApp for preference; its own key. */
    @Bean com.waka.identity.admission.ContactNumbers contactNumbers(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc,
            PersistentDriverApplicationService applications) {
        var numbers = new com.waka.identity.admission.ContactNumbers(sessions, admin, jdbc, profileCrypto("contact-number"));
        applications.useContactNumbers(numbers);
        return numbers;
    }
    /** K101 (founder, 26 December 2026): the documents sent, by lot, town and person. */
    @Bean com.waka.identity.admission.FiledDocuments filedDocuments(PersistentSessionService sessions, PersistentAdminService admin,
            PersistentDriverApplicationService applications, PersistentProfileService profiles, JdbcTemplate jdbc) {
        return new com.waka.identity.admission.FiledDocuments(sessions, admin, applications, profiles, jdbc);
    }
    /** K102 (founder, 26 December 2026): « une course vient d'être commandée à Douala », to every approved driver. */
    @Bean com.waka.notifications.OrderedRideNotices orderedRideNotices(PersistentSessionService sessions, JdbcTemplate jdbc, NotificationService notifications,
            com.waka.controls.ExaminerAccounts examiners) {
        return new com.waka.notifications.OrderedRideNotices(sessions, jdbc, notifications, examiners::is);
    }
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService orderedRideRounds(com.waka.notifications.OrderedRideNotices notices, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-ordered-rides");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                var round = notices.run(clock.instant());
                if (round.sent() + round.failed() > 0 || round.stopped()) OperationalEvents.orderNoticeRound(round.sent(), round.failed(), round.stopped());
            } catch (RuntimeException failure) {
                OperationalEvents.orderNoticeRoundFailed(failure.getClass().getSimpleName()); // the next round tries again
            }
        }, 2, 1, TimeUnit.MINUTES);
        return executor;
    }
    /** The drivers' documents and vehicle photos: this folder and these keys never change. */
    @Bean @Primary PrivateFileStore fileStore() throws IOException {
        return new PrivateFileStore(Files.createDirectories(dir.resolve("fichiers-prives")), key("files:enc"), key("files:mac"), "local-1", random);
    }
    /**
     * Second review of E6 (L2, 6 December 2026): the media library in its own subfolder, with keys of its own, so its
     * hourly sweep only ever sees media files (V53 never shipped: no file to move).
     */
    @Bean PrivateFileStore mediaFileStore() throws IOException {
        return new PrivateFileStore(Files.createDirectories(MediaLibrary.folder(dir.resolve("fichiers-prives"))), key("media-files:enc"),
                key("media-files:mac"), "local-1", random);
    }
    /**
     * The identity videos (founder, 6 December 2026): their own subfolder and keys, so that their hourly sweep only ever
     * sees identity videos.
     */
    @Bean PrivateFileStore identityVideoStore() throws IOException {
        return new PrivateFileStore(Files.createDirectories(dir.resolve("fichiers-prives").resolve("videos-identite")),
                key("identity-video:enc"), key("identity-video:mac"), "local-1", random);
    }
    @Bean com.waka.identity.files.IdentityVideoService identityVideos(PersistentSessionService sessions, JdbcTemplate jdbc,
            @Qualifier("identityVideoStore") PrivateFileStore store, PersistentAdminService admin) {
        return new com.waka.identity.files.IdentityVideoService(sessions, jdbc, store, admin);
    }
    @Bean VehiclePhotoService photos(PersistentSessionService sessions, JdbcTemplate jdbc, PrivateFileStore store, PersistentAdminService admin) {
        return new VehiclePhotoService(sessions, jdbc, store, admin);
    }
    @Bean DriverDocumentService documents(PersistentSessionService sessions, PersistentDriverApplicationService applications, JdbcTemplate jdbc,
            PrivateFileStore store, PersistentAdminService admin) {
        return new DriverDocumentService(sessions, applications, jdbc, store, admin);
    }
    @Bean AdmissionReviewService reviews(PersistentSessionService sessions, PersistentAdminService admin, PersistentDriverApplicationService applications,
            JdbcTemplate jdbc, AdmissionCrypto crypto) {
        return new AdmissionReviewService(sessions, admin, applications, jdbc, crypto);
    }
    /** Founder, 16 December 2026: the pieces an approved driver sends afterwards, examined one by one while he drives. */
    @Bean com.waka.identity.admission.DriverPieces driverPieces(PersistentSessionService sessions, PersistentAdminService admin,
            PersistentDriverApplicationService applications, JdbcTemplate jdbc, PersistentProfileService profiles) {
        return new com.waka.identity.admission.DriverPieces(sessions, admin, applications, jdbc, profiles);
    }
    /** K99 (founder, 26 December 2026: « Prévenir sans bloquer »): the papers of the cars, reminded when they expire. */
    @Bean com.waka.identity.admission.CarPapers carPapers(PersistentSessionService sessions, PersistentAdminService admin,
            PersistentDriverApplicationService applications, JdbcTemplate jdbc, DataSourceTransactionManager tx, PersistentProfileService profiles) {
        return new com.waka.identity.admission.CarPapers(sessions, admin, applications, jdbc, tx, profiles);
    }
    @Bean com.waka.notifications.CarPaperReminders carPaperReminders(PersistentSessionService sessions, JdbcTemplate jdbc,
            NotificationService notifications, EmailAccounts emailAccounts, com.waka.identity.admission.CarPapers papers) {
        return new com.waka.notifications.CarPaperReminders(sessions, jdbc, notifications, emailAccounts, "https://ouimoon.com", papers::of);
    }
    /** Founder, 13 December 2026: an approved driver is withdrawn on request, decided by the chief examiner or an admin. */
    @Bean com.waka.identity.admission.DriverWithdrawals driverWithdrawals(PersistentSessionService sessions, PersistentAdminService admin,
            JdbcTemplate jdbc, AdmissionCrypto crypto) {
        return new com.waka.identity.admission.DriverWithdrawals(admin, jdbc, crypto, sessions.identityGateHash());
    }
    @Bean DriverAccessService driverAccess(PersistentSessionService sessions, PersistentDriverApplicationService applications) {
        return new DriverAccessService(sessions, applications);
    }
    @Bean SubscriptionService subscriptions(PersistentSessionService sessions, JdbcTemplate jdbc, DataSourceTransactionManager tx,
            PersistentDriverApplicationService applications, Clock clock) {
        return new SubscriptionService(sessions, jdbc, tx, applications, profileCrypto("subscription"), clock);
    }

    // ---- Account, referral, privacy ----

    @Bean PersistentReferralService referrals(PersistentSessionService sessions, JdbcTemplate jdbc, Clock clock) {
        return new PersistentReferralService(sessions, jdbc, random, clock);
    }
    @Bean ProfileCrypto privacyCrypto() { return profileCrypto("privacy"); }
    @Bean PersistentPrivacyService privacy(PersistentSessionService sessions, JdbcTemplate jdbc, ProfileCrypto privacyCrypto, Clock clock) {
        return new PersistentPrivacyService(sessions, jdbc, privacyCrypto, clock);
    }
    @Bean PrivacyAdminService privacyAdmin(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc, ProfileCrypto privacyCrypto,
            EmailAccounts emailAccounts) {
        return new PrivacyAdminService(sessions, admin, jdbc, privacyCrypto, emailAccounts);
    }

    // ---- Mobility ----

    @Bean JdbcFareScheduleRepository fares(JdbcTemplate jdbc) { return new JdbcFareScheduleRepository(jdbc); }
    /** Cost audit (11 December 2026): every paid Google call counted per Douala day, read by STATISTICS. */
    @Bean com.waka.identity.admin.MapsCalls mapsCalls(PersistentSessionService sessions, JdbcTemplate jdbc, Clock clock) {
        return new com.waka.identity.admin.MapsCalls(jdbc, sessions.identityGateHash(), clock, SMALL_WRITES);
    }
    /** Founder, 20 December 2026 (« Bouton dans l'admin »): the passengers' and the drivers' map (V94), read every 30 seconds. */
    @Bean com.waka.geo.MapsChoice mapsChoice(PersistentSessionService sessions, JdbcTemplate jdbc, Clock clock) {
        return new com.waka.geo.MapsChoice(jdbc, sessions.identityGateHash(), clock);
    }
    /** Founder, 20 December 2026 (« permet moi de fermer cette possibilité moi meme »): all of France open or not (V95), read every 30 seconds. */
    @Bean com.waka.geo.FranceOpening franceOpening(PersistentSessionService sessions, JdbcTemplate jdbc, Clock clock) {
        return new com.waka.geo.FranceOpening(jdbc, sessions.identityGateHash(), clock);
    }
    /**
     * Founder, 21 December 2026 (« une main mise total sur l'app »): the services on hold, the builds asked for, his messages,
     * the prices on sale and the subscription (V99), read every ten seconds. The sign-ups follow it from here.
     */
    @Bean com.waka.controls.AppControls appControls(PersistentSessionService sessions, JdbcTemplate jdbc, Clock clock) {
        var controls = new com.waka.controls.AppControls(jdbc, sessions.identityGateHash(), clock);
        sessions.askingFirst(controls::require);
        return controls;
    }
    @Bean com.waka.identity.admin.FounderControls founderControls(PersistentAdminService admin, com.waka.controls.AppControls controls,
            NotificationService notifications) {
        return new com.waka.identity.admin.FounderControls(admin, controls, notifications::alertsConfigured);
    }
    @Bean com.waka.identity.admin.FounderPrices founderPrices(PersistentAdminService admin, com.waka.identity.admin.FounderControls controls,
            JdbcFareScheduleRepository fares, PaymentProvider paymentProvider) {
        return new com.waka.identity.admin.FounderPrices(admin, controls, fares, paymentProvider.name());
    }
    /** K108 (founder, 30 December 2026): the provider's rates, those that apply and those it announces. */
    @Bean com.waka.identity.admin.ProviderRatesAdmin providerRatesAdmin(PersistentAdminService admin, com.waka.identity.admin.FounderControls controls,
            com.waka.identity.admin.FounderPrices prices, PaymentProvider paymentProvider) {
        return new com.waka.identity.admin.ProviderRatesAdmin(admin, controls, prices, paymentProvider);
    }
    @Bean com.waka.notifications.Announcements announcements(PersistentSessionService sessions, JdbcTemplate jdbc, NotificationService notifications,
            Clock clock) {
        return new com.waka.notifications.Announcements(jdbc, sessions.identityGateHash(), notifications, clock);
    }
    /** His messages by notification: looked at every 20 seconds, each round a minute at most. */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService announcementRounds(com.waka.notifications.Announcements announcements,
            NotificationService notifications) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-announcements");
            thread.setDaemon(true);
            return thread;
        });
        if (!notifications.alertsConfigured()) return executor; // nothing leaves here: they wait, then are written off
        executor.scheduleWithFixedDelay(() -> {
            try {
                var round = announcements.run(Duration.ofMinutes(1));
                if (round.people() > 0) OperationalEvents.announcementRound(round.people(), round.sent(), round.failed(), round.left());
            } catch (RuntimeException failure) {
                OperationalEvents.announcementRoundFailed(failure.getClass().getSimpleName()); // the next round goes on
            }
        }, 40, 20, TimeUnit.SECONDS);
        return executor;
    }
    /** Cameroon, the Nord, and mainland France while the founder keeps it open. */
    @Bean com.waka.geo.ServedAreas servedAreas(com.waka.geo.FranceOpening franceOpening) {
        return new com.waka.geo.ServedAreas(franceOpening::open);
    }
    @Bean PersistentQuoteService quotes(PersistentSessionService sessions, JdbcTemplate jdbc, JdbcFareScheduleRepository fares, Clock clock,
            com.waka.identity.admin.MapsCalls mapsCalls, com.waka.geo.MapsChoice mapsChoice, com.waka.geo.ServedAreas servedAreas,
            com.waka.controls.AppControls appControls) {
        // The prices follow the passengers' map, chosen again at each new road.
        com.waka.geo.MapsRouter router = router(mapsChoice, mapsCalls);
        // The grid on sale and its history: com/waka/pricing/README.md.
        var quotes = new PersistentQuoteService(sessions, jdbc, profileCrypto("quote"), fares, com.waka.controls.AppControls.DEFAULT_FARES,
                router != null ? router.measuring(com.waka.geo.MapsChoice.Audience.PASSENGERS) : LocalAppAssembly::straightLineMetres,
                servedAreas, clock);
        // A line drawn by Google goes only to a screen showing Google's map; the others get ours.
        if (router != null) quotes.drawWith(router::drawingFor);
        // Founder, 21 December 2026: the prices he put on sale from the administration, and the rides or the VIP on hold.
        quotes.follow(appControls::fareVersion, appControls::require);
        return quotes;
    }
    @Bean PersistentRideService rides(PersistentSessionService sessions, JdbcTemplate jdbc, PersistentDriverApplicationService applications,
            PersistentQuoteService quotes, JdbcFareScheduleRepository fares, PersistentProfileService profiles, Clock clock,
            com.waka.identity.admin.MapsCalls mapsCalls, com.waka.geo.MapsChoice mapsChoice, com.waka.controls.AppControls appControls) {
        // The pickups, the proposals and the drivers' roads follow the drivers' map; without any maps service (local trials
        // only), about 25 km/h in town from the straight-line estimate.
        com.waka.geo.MapsRouter router = router(mapsChoice, mapsCalls);
        RoadProvider driven = router == null ? null : router.measuring(com.waka.geo.MapsChoice.Audience.DRIVERS);
        // Kept a few minutes: the screens poll, the matching weighs the same points again (no new maps call).
        PickupTimeProvider pickup = driven != null ? new com.waka.geo.CachedPickupTimes(driven, clock)
                : (from, to) -> straightLineMetres(from, to).divide(BigDecimal.valueOf(6.94), 0, RoundingMode.UP).intValueExact();
        // The lines are drawn for the map each screen shows (X-Ouimoon-Carte): Google's only on Google's map.
        PersistentRideService rides = new PersistentRideService(sessions, jdbc, applications, quotes, fares, pickup,
                router != null ? router.drawingForTheScreen() : RoutePathProvider.STRAIGHT, profiles, profileCrypto("ride"), clock);
        if (router != null) {
            rides.driverRoadsApart(router::driverRoadsApart);
            // His driver's way, drawn on the client's own map.
            rides.clientsSeeRoadsOf(router.drawingForTheScreen());
            rides.pickupWithin(router::maxPickupSeconds);
        } else {
            rides.clientsSeeRoadsOf(RoutePathProvider.STRAIGHT);
        }
        // Founder, 15 December 2026: hundreds of phones ask for the same two lists, read once for all of them.
        rides.shareReadings(Duration.ofSeconds(2), Duration.ofSeconds(1), Duration.ofSeconds(30));
        rides.askingFirst(appControls::require);
        return rides;
    }
    /**
     * Every 10 seconds: a ride nobody paid in three minutes ends even when both phones are off (the reads no longer do it),
     * and what was kept in memory to be shown is forgotten once too old.
     */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService unpaidRidesSweep(PersistentRideService rides) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-unpaid-rides-sweep");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                rides.forgetOldReadings();
                rides.endUnpaidRides();
            } catch (RuntimeException failure) {
                OperationalEvents.unpaidRidesSweepFailed(failure.getClass().getSimpleName()); // the next round tries again
            }
        }, 15, 10, TimeUnit.SECONDS);
        return executor;
    }

    /**
     * Address search (K35) around the launch city: Google when its server key is given, then our own list once its daily
     * allowance is spent; otherwise none (503). Since 20 December 2026 the Mapbox token no longer changes it: the map is
     * chosen in the administration.
     */
    @Bean PlacesProvider places(com.waka.identity.admin.MapsCalls mapsCalls, com.waka.geo.ServedAreas servedAreas) {
        GeoPoint centre = new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502"));
        String key = System.getenv("WAKA_GOOGLE_SERVER_KEY");
        GooglePlacesProvider google = null;
        if (key != null) {
            google = new GooglePlacesProvider(key, centre, 20_000, mapsLimit("WAKA_GOOGLE_PLACES_DAILY_LIMIT", GooglePlacesProvider.DAILY_LIMIT));
            google.countInto(mapsCalls);
        }
        // Founder, 19 December 2026 (« Puis nos lieux »): with Google's map, Google while today's allowance lasts, then our own
        // list; the Nord keeps the French State's addresses. Founder, 20 December 2026: every other screen, and every screen
        // without Google's key, searches our own list (Google's places may only be shown on Google's map).
        var own = new com.waka.geo.OwnPlacesProvider(centre);
        // Founder, 20 December 2026: the French State's addresses for all of France while he keeps it open, the Nord otherwise.
        var french = servedAreas.frenchSide();
        var nord = new com.waka.geo.IgnPlacesProvider(french);
        PlacesProvider withGoogle = google == null ? null : new com.waka.geo.RegionPlacesProvider(
                new com.waka.geo.FallbackPlacesProvider(google, own), nord, french);
        return new com.waka.geo.ScreenPlacesProvider(withGoogle, new com.waka.geo.RegionPlacesProvider(own, nord, french), own);
    }

    /**
     * Founder, 20 December 2026 (« Bouton dans l'admin », « Notre moteur »): Google Routes when the server key was saved by
     * tools/save-google-maps-keys.ps1, our own engine when WAKA_ROUTE_ENGINE gives its address on this machine, each public
     * following its map. One router for quotes, pickups and voyages, so Google's daily allowance is shared. Without any
     * service, null: straight lines, for local trials only. The Mapbox classes stay, no longer assembled.
     */
    private com.waka.geo.MapsRouter router;
    private boolean routerBuilt;
    private synchronized com.waka.geo.MapsRouter router(com.waka.geo.MapsChoice choice, com.waka.geo.MapsUsage usage) {
        if (routerBuilt) return router;
        RoadProvider google = googleRoutes(System.getenv("WAKA_GOOGLE_SERVER_KEY"), usage);
        String engine = System.getenv("WAKA_ROUTE_ENGINE");
        com.waka.geo.ValhallaRoads ours = engine == null || engine.isBlank() ? null : new com.waka.geo.ValhallaRoads(engine);
        // Real prices need real road distances: never straight lines in production.
        if (google == null && ours == null && production) throw new IllegalStateException("PRODUCTION_MAPS_REQUIRED");
        router = google == null && ours == null ? null : new com.waka.geo.MapsRouter(choice, google, ours);
        routerBuilt = true;
        return router;
    }

    private static RoadProvider googleRoutes(String key, com.waka.geo.MapsUsage usage) {
        if (key == null || key.isBlank()) return null;
        var roads = new GoogleRoutesProvider(key.strip(), mapsLimit("WAKA_GOOGLE_ROUTES_DAILY_LIMIT", GoogleRoutesProvider.DAILY_LIMIT));
        roads.countInto(usage);
        return roads;
    }

    /**
     * Founder, 19 December 2026 (« Les 4 corrections »): a maps allowance raised in the server's settings, without a new
     * version; from 100 to 100 000 calls a day. Anything else stops the start, so that a typing error never removes the limit.
     */
    static int mapsLimit(String name, int standard) { return mapsLimit(System.getenv(name), standard, name); }
    static int mapsLimit(String value, int standard, String name) {
        if (value == null || value.isBlank()) return standard;
        try {
            int limit = Integer.parseInt(value.strip());
            if (limit >= 100 && limit <= 100_000) return limit;
        } catch (NumberFormatException wrong) {
            // Refused below.
        }
        throw new IllegalStateException("MAPS_DAILY_LIMIT");
    }
    @Bean PersistentVoyageService voyages(PersistentSessionService sessions, JdbcTemplate jdbc, PersistentDriverApplicationService applications,
            PersistentProfileService profiles, Clock clock, com.waka.controls.AppControls appControls,
            com.waka.mobility.voyage.VoyageSchedule schedule) {
        var voyages = new PersistentVoyageService(sessions, jdbc, applications, profiles, profileCrypto("voyage"), clock);
        voyages.askingFirst(appControls::require);
        voyages.useSchedule(schedule);
        return voyages;
    }
    /** Founder, 15 December 2026: the road of a voyage (one maps call a day at most per pair of towns) and the voyage on the road. */
    @Bean com.waka.mobility.voyage.VoyageLiveService voyageLive(PersistentSessionService sessions, JdbcTemplate jdbc, Clock clock,
            com.waka.identity.admin.MapsCalls mapsCalls, com.waka.geo.MapsChoice mapsChoice, com.waka.mobility.voyage.VoyagePlaces places) {
        com.waka.geo.MapsRouter router = router(mapsChoice, mapsCalls);
        // The road of a voyage is shown: drawn for the map of the screen that asks.
        RoutePathProvider roads = router == null ? null : router.drawingForTheScreen();
        var live = new com.waka.mobility.voyage.VoyageLiveService(sessions, jdbc,
                new com.waka.mobility.voyage.VoyageRoads(roads != null ? roads : RoutePathProvider.STRAIGHT, clock), profileCrypto("voyage"), clock);
        live.usePlaces(places);
        return live;
    }
    /** Founder, 22 December 2026: where the passengers of a voyage join the car, together or at home. */
    @Bean com.waka.mobility.voyage.VoyageMeetingService voyageMeetings(PersistentSessionService sessions, JdbcTemplate jdbc) {
        return new com.waka.mobility.voyage.VoyageMeetingService(sessions, jdbc, profileCrypto("voyage"));
    }
    /** Founder, 22 December 2026 (« élargis juste la liste des villes »): the towns and villages a voyage may stop at. */
    @Bean com.waka.mobility.voyage.VoyagePlaces voyagePlaces() { return com.waka.mobility.voyage.VoyagePlaces.load(); }
    /**
     * Founder, 22 December 2026 (« l'heure d'arrivée devrait être calculée par l'app directement »): the times of a voyage,
     * always from our own engine whatever map the screen shows (they are kept with the voyage and its money deadlines), or
     * from the straight line on a machine without any engine.
     */
    @Bean com.waka.mobility.voyage.VoyageSchedule voyageSchedule(PersistentSessionService sessions,
            com.waka.mobility.voyage.VoyagePlaces places, Clock clock, com.waka.identity.admin.MapsCalls mapsCalls,
            com.waka.geo.MapsChoice mapsChoice) {
        com.waka.geo.MapsRouter router = router(mapsChoice, mapsCalls);
        RoutePathProvider ours = router == null ? RoutePathProvider.STRAIGHT : router.drawingFor(com.waka.geo.MapProvider.OUIMOON);
        return new com.waka.mobility.voyage.VoyageSchedule(sessions, places,
                new com.waka.mobility.voyage.VoyageRoads(ours, clock, 60, 2_000), clock);
    }
    /** Every 10 minutes: the car positions of voyages that are over, or silent for two hours, are erased. */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService voyagePositionSweep(com.waka.mobility.voyage.VoyageLiveService voyageLive,
            com.waka.mobility.voyage.VoyageMeetingService voyageMeetings, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-voyage-position-sweep");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                voyageLive.sweep();
                voyageMeetings.sweep(clock.instant());
            } catch (RuntimeException failure) {
                OperationalEvents.voyagePositionSweepFailed(failure.getClass().getSimpleName()); // the next round tries again
            }
        }, 3, 10, TimeUnit.MINUTES);
        return executor;
    }
    /** Every 10 minutes: the paid seats nobody settled a day after the arrival (founder, 15 December 2026). */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService voyageSettlements(PersistentVoyageService voyages, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-voyage-settlements");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                voyages.settleUnsettled(clock.instant());
            } catch (RuntimeException failure) {
                OperationalEvents.voyageSettlementFailed(failure.getClass().getSimpleName()); // the next round tries again
            }
        }, 4, 10, TimeUnit.MINUTES);
        return executor;
    }
    @Bean VoyageAssistanceService voyageAssistance(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc,
            PersistentVoyageService voyages) {
        return new VoyageAssistanceService(sessions, admin, jdbc, voyages);
    }
    /**
     * K118 (founder, 1 January 2027): who writes to a client who does not say whether they arrived. Ouimoon writes by itself only
     * once WAKA_WHATSAPP_TOKEN and WAKA_WHATSAPP_PHONE_ID are set (each message is paid); until then the team does, by hand.
     */
    @Bean com.waka.mobility.ride.SilentArrivals silentArrivals(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc,
            com.waka.identity.admission.ContactNumbers numbers) {
        return new com.waka.mobility.ride.SilentArrivals(sessions, admin, jdbc, numbers,
                whatsApp(System.getenv("WAKA_WHATSAPP_TOKEN"), System.getenv("WAKA_WHATSAPP_PHONE_ID"), System.getenv("WAKA_WHATSAPP_TEMPLATE")),
                perDay(System.getenv("WAKA_WHATSAPP_PER_DAY")));
    }
    static com.waka.notifications.WhatsAppSender whatsApp(String token, String phoneId, String template) {
        if (token == null || token.isBlank() || phoneId == null || phoneId.isBlank()) return com.waka.notifications.WhatsAppSender.NONE;
        char[] chars = token.strip().toCharArray();
        try {
            return new com.waka.notifications.WhatsAppCloudSender(phoneId, chars,
                    template == null || template.isBlank() ? com.waka.notifications.WhatsAppCloudSender.TEMPLATE : template.strip());
        } finally { java.util.Arrays.fill(chars, '\0'); }
    }
    static int perDay(String asked) {
        if (asked == null || asked.isBlank()) return com.waka.mobility.ride.SilentArrivals.WRITTEN_PER_DAY;
        if (!asked.strip().matches("[0-9]{1,5}")) throw new IllegalStateException("WAKA_WHATSAPP_PER_DAY");
        return Integer.parseInt(asked.strip());
    }
    @Bean PersistentIncidentService incidents(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc,
            PersistentRideService rides, Clock clock) {
        var incidents = new PersistentIncidentService(sessions, admin, jdbc, profileCrypto("incident"), clock);
        // « Es-tu bien arrivé ? » (16 December 2026): a « no » becomes a dispute, a refund shares out the waiting money first.
        rides.useArrivalReports(incidents::notArrivedLocked);
        incidents.useHeldRides(rides::settleHeldLocked);
        return incidents;
    }
    /** K116 (founder, 31 December 2026): the paid return of something forgotten, opened by the client's own report. */
    @Bean com.waka.mobility.incident.LostItemReturns lostItemReturns(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc,
            com.waka.mobility.quote.PersistentQuoteService quotes, PersistentRideService rides, PersistentIncidentService incidents) {
        return new com.waka.mobility.incident.LostItemReturns(sessions, admin, jdbc, quotes, rides, incidents, profileCrypto("lost-item-return"), random);
    }
    /** Every hour: where a driver said he was a day ago, and the returns nobody paid in thirty days. */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService lostItemReturnSweep(com.waka.mobility.incident.LostItemReturns lostItemReturns, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-lost-item-returns");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try { lostItemReturns.sweep(clock.instant()); } catch (RuntimeException failure) { /* the next hour tries again */ }
        }, 11, 60, TimeUnit.MINUTES);
        return executor;
    }
    /** K82 (21 December 2026): the « Urgence » button also tells the team; the positions received are erased after 30 days. */
    @Bean com.waka.mobility.incident.EmergencyAlerts emergencyAlerts(PersistentSessionService sessions, PersistentIncidentService incidents,
            JdbcTemplate jdbc, Clock clock) {
        return new com.waka.mobility.incident.EmergencyAlerts(sessions, incidents, jdbc, profileCrypto("incident"), clock);
    }
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService emergencyPositionSweep(com.waka.mobility.incident.EmergencyAlerts emergencyAlerts, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-emergency-position-sweep");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                emergencyAlerts.erasePositions(clock.instant());
            } catch (RuntimeException failure) {
                OperationalEvents.emergencyPositionSweepFailed(failure.getClass().getSimpleName()); // the next hour tries again
            }
        }, 7, 60, TimeUnit.MINUTES);
        return executor;
    }
    /** K49 (founder, 6 December 2026): the payment-dispute window of a city ride, 1 to 4 hours, HABILITATIONS only. */
    @Bean com.waka.identity.admin.PlatformSettingsAdmin platformSettings(PersistentAdminService admin, AdminTeam team,
            PaymentProvider paymentProvider) {
        return new com.waka.identity.admin.PlatformSettingsAdmin(admin, team, paymentProvider.name());
    }
    /**
     * Founder, 20 December 2026 (« Bouton dans l'admin »): the map of the passengers and the drivers' one, HABILITATIONS only,
     * with the same router as the prices and the rides, and the allowances the server was started with.
     */
    @Bean com.waka.identity.admin.MapsAdmin mapsAdmin(PersistentAdminService admin, com.waka.geo.MapsChoice mapsChoice,
            com.waka.geo.FranceOpening franceOpening, com.waka.identity.admin.MapsCalls mapsCalls, PlacesProvider places) {
        java.util.function.IntSupplier ours = places instanceof com.waka.geo.ScreenPlacesProvider screen ? screen.own()::size : () -> 0;
        return new com.waka.identity.admin.MapsAdmin(admin, mapsChoice, franceOpening, router(mapsChoice, mapsCalls), ours, mapsCalls,
                mapsLimit("WAKA_GOOGLE_ROUTES_DAILY_LIMIT", GoogleRoutesProvider.DAILY_LIMIT),
                mapsLimit("WAKA_GOOGLE_PLACES_DAILY_LIMIT", GooglePlacesProvider.DAILY_LIMIT));
    }
    /** Founder, 20 December 2026 (« Notre moteur »): whether our route engine answers, asked once a minute at most, for its health page. */
    @Bean com.waka.geo.RouteEngineWatch routeEngineWatch(com.waka.geo.MapsChoice mapsChoice, com.waka.identity.admin.MapsCalls mapsCalls,
            Clock clock) {
        com.waka.geo.MapsRouter router = router(mapsChoice, mapsCalls);
        return new com.waka.geo.RouteEngineWatch(router == null ? () -> false : router::oursAnswers, clock);
    }
    /** Founder, 19 December 2026 (« Les 4 corrections »): suspending an account and lifting it, ASSISTANCE. */
    @Bean com.waka.identity.admin.AccountSuspensions accountSuspensions(PersistentAdminService admin, AdminTeam team) {
        return new com.waka.identity.admin.AccountSuspensions(admin, team);
    }
    /** Founder, 25 December 2026: he alone turns an account into an examiner's, and back. */
    @Bean com.waka.identity.admin.ExaminerSwitch examinerSwitch(PersistentAdminService admin,
            com.waka.identity.admin.AccountSuspensions accountSuspensions, com.waka.controls.ExaminerAccounts examiners) {
        return new com.waka.identity.admin.ExaminerSwitch(admin, accountSuspensions, examiners);
    }
    /** Founder, 6 December 2026 (« Alertes, puis toi »): the payment disputes waiting more than 24 hours, told to him. */
    @Bean com.waka.identity.admin.PaymentDisputeWatch paymentDisputeWatch(PersistentAdminService admin, EmailAccounts emailAccounts, Clock clock) {
        return new com.waka.identity.admin.PaymentDisputeWatch(admin, emailAccounts, clock);
    }
    /** Founder, 15 December 2026: the withdrawals SasPay refuses, told to him with the reason (see paymentFollowUp). */
    @Bean com.waka.identity.admin.RefusedWithdrawalAlert refusedWithdrawalAlert(PersistentAdminService admin, EmailAccounts emailAccounts, Clock clock) {
        return new com.waka.identity.admin.RefusedWithdrawalAlert(admin, emailAccounts, clock);
    }
    /** Every 5 minutes: at most one summary an hour reaches the founder (claimed in the database). */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService paymentDisputeAlerts(com.waka.identity.admin.PaymentDisputeWatch paymentDisputeWatch) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-payment-dispute-alerts");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                var check = paymentDisputeWatch.check();
                if (check.overdue() > 0) OperationalEvents.paymentDisputesOverdue(check.overdue(), check.sent());
            } catch (RuntimeException failure) {
                OperationalEvents.paymentDisputesCheckFailed(failure.getClass().getSimpleName()); // the next round tries again
            }
        }, 2, 5, TimeUnit.MINUTES);
        return executor;
    }
    /** Founder, 6 December 2026 (« Tout le jour versé à 4 h »): a day's held referral bonuses, paid the next day at 04:00 in Douala. */
    @Bean com.waka.referrals.ReferralPayouts referralPayouts(PersistentSessionService sessions, JdbcTemplate jdbc, DataSourceTransactionManager tx,
            Clock clock) {
        return new com.waka.referrals.ReferralPayouts(jdbc, tx, sessions.identityGateHash(), clock);
    }
    /** At start-up (a 04:00 payout missed while stopped is caught up), then every minute; each bonus is paid once. */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService referralPayoutRuns(com.waka.referrals.ReferralPayouts referralPayouts) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-referral-payouts");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                var run = referralPayouts.payDue();
                if (run.paid() + run.cancelled() + run.failed() > 0) OperationalEvents.referralPayouts(run.paid(), run.cancelled(), run.failed());
            } catch (RuntimeException failure) {
                OperationalEvents.referralPayoutsFailed(failure.getClass().getSimpleName()); // the next minute tries again
            }
        }, 0, 1, TimeUnit.MINUTES);
        return executor;
    }

    // ---- Money ----

    /** One provider for payments and for the finance gauge, so the gauge always follows the provider in use. */
    @Bean PaymentProvider paymentProvider() { return provider(); }
    @Bean PaymentService payments(PersistentSessionService sessions, JdbcTemplate jdbc, DataSourceTransactionManager tx, Clock clock,
            PaymentProvider paymentProvider, LedgerGuard ledgerGuard, com.waka.controls.AppControls appControls) {
        var payments = new PaymentService(sessions, jdbc, tx, paymentProvider, profileCrypto("payment"), clock);
        payments.guardedBy(ledgerGuard);
        payments.askingFirst(appControls::require);
        return payments;
    }
    /** Founder, 16 December 2026: the history of the money and SasPay's list, checked every night and shown in « Finance ». */
    @Bean MoneyControls moneyControls(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc, LedgerGuard ledgerGuard,
            PaymentProvider paymentProvider, EmailAccounts emailAccounts, Clock clock) {
        return new MoneyControls(sessions, admin, jdbc, ledgerGuard, new ProviderReconciliation(jdbc, sessions.identityGateHash(), paymentProvider, clock),
                new com.waka.identity.admin.FounderNotices(admin, emailAccounts, clock), clock);
    }
    /**
     * Every 30 seconds; each control has its own hour (see MoneyControls) and its own thread: a provider that answers
     * slowly never delays the reading of the history, and one that fails never stops the other.
     */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService moneyControlRuns(MoneyControls moneyControls,
            com.waka.finance.ProviderRateWatch providerRateWatch) {
        ScheduledExecutorService executor = Executors.newScheduledThreadPool(3, r -> {
            Thread thread = new Thread(r, "waka-money-controls");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                var round = moneyControls.watchHistory();
                if (round.check() != null) OperationalEvents.ledgerChecked(round.check().lines(), round.check().suspicions(), round.check().checkpoint());
                if (round.told()) OperationalEvents.withdrawalsPausedTold();
            } catch (RuntimeException failure) {
                OperationalEvents.ledgerCheckFailed(failure.getClass().getSimpleName()); // the next round tries again
            }
        }, 20, 30, TimeUnit.SECONDS);
        executor.scheduleWithFixedDelay(() -> {
            try {
                var compared = moneyControls.compareWithProvider();
                if (compared != null) OperationalEvents.providerCompared(compared.operations(), compared.gaps());
            } catch (PaymentProvider.ProviderUnavailable silent) {
                OperationalEvents.providerComparisonFailed(silent.getMessage()); // tried again in 15 minutes
            } catch (RuntimeException failure) {
                OperationalEvents.providerComparisonFailed(failure.getClass().getSimpleName());
            }
        }, 35, 30, TimeUnit.SECONDS);
        executor.scheduleWithFixedDelay(() -> {
            try {
                var round = providerRateWatch.run();
                if (round != null) OperationalEvents.providerRates(round.listRead(), round.operations(), round.opened(), round.told());
            } catch (PaymentProvider.ProviderUnavailable silent) {
                OperationalEvents.providerRatesFailed(silent.getMessage()); // tried again in 15 minutes
            } catch (RuntimeException failure) {
                OperationalEvents.providerRatesFailed(failure.getClass().getSimpleName());
            }
        }, 55, 30, TimeUnit.SECONDS);
        return executor;
    }
    /** K108: every hour, whether the provider's fees are still those Ouimoon counts with. */
    @Bean com.waka.finance.ProviderRateWatch providerRateWatch(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc,
            PaymentProvider paymentProvider, EmailAccounts emailAccounts, Clock clock) {
        return new com.waka.finance.ProviderRateWatch(jdbc, sessions.identityGateHash(), paymentProvider,
                new com.waka.identity.admin.FounderNotices(admin, emailAccounts, clock), clock);
    }
    /**
     * K61. Founder, 16 December 2026 (« je veux etre notifié par mon compte admin et que les autres membre le soit aussi sur
     * ce qui concerne leur travail »): the bell of the administration and the phones of the team. Without a working key
     * for the notifications (see webPush), the bell works alone.
     */
    @Bean com.waka.identity.admin.StaffNotices staffNotices(PersistentAdminService admin, DataSourceTransactionManager tx, LedgerGuard ledgerGuard,
            ObjectProvider<com.waka.notifications.WebPushSender> webPushes, Clock clock) {
        return new com.waka.identity.admin.StaffNotices(admin, tx, profileCrypto("staff-push"), key("staff-notices:mac"), webPushes.getIfAvailable(),
                ledgerGuard::paused, clock);
    }
    /** Twice a minute, on its own thread: a slow push service delays nothing else. */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService staffNoticeRounds(com.waka.identity.admin.StaffNotices staffNotices, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-staff-notices");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                var round = staffNotices.run(clock.instant());
                if (round.created() + round.ended() + round.sent() > 0) OperationalEvents.staffNotices(round.created(), round.ended(), round.sent());
                if (round.failed() > 0) OperationalEvents.staffNoticesFailed(round.failed(), round.failure());
            } catch (RuntimeException failure) {
                OperationalEvents.staffNoticesFailed(1, failure.getClass().getSimpleName()); // the next round tries again
            }
        }, 45, 30, TimeUnit.SECONDS);
        return executor;
    }
    /**
     * K114. Founder, 31 December 2026: the messages of the team. The pictures have their own subfolder and keys, so that
     * their hourly sweep only ever sees pictures of the team.
     */
    @Bean com.waka.identity.admin.TeamChat teamChat(PersistentAdminService admin, com.waka.identity.admin.StaffNotices staffNotices,
            PersistentProfileService profiles, Clock clock) throws IOException {
        var pictures = new com.waka.identity.files.TeamChatFiles(new PrivateFileStore(Files.createDirectories(dir.resolve("fichiers-prives").resolve("messages-equipe")),
                key("team-chat-files:enc"), key("team-chat-files:mac"), "local-1", random));
        var chat = new com.waka.identity.admin.TeamChat(admin, staffNotices, pictures, profileCrypto("team-chat"), key("team-chat:id"), clock);
        chat.useNames(profiles::firstNameLocked);
        return chat;
    }
    /** Every ten seconds, the phones of those who have not read; once an hour, what is older than a year. On its own thread. */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService teamChatRounds(com.waka.identity.admin.TeamChat teamChat, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-team-chat");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                teamChat.tellPhones();
            } catch (RuntimeException failure) {
                OperationalEvents.teamChatFailed(failure.getClass().getSimpleName()); // the next round tries again
            }
        }, 40, 10, TimeUnit.SECONDS);
        executor.scheduleWithFixedDelay(() -> {
            try {
                teamChat.sweep(clock.instant(), 500);
            } catch (RuntimeException failure) {
                OperationalEvents.teamChatFailed(failure.getClass().getSimpleName()); // the next hour tries again
            }
        }, 41, 60, TimeUnit.MINUTES);
        return executor;
    }
    @Bean FinanceAdminService finance(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc,
            PaymentProvider paymentProvider) {
        return new FinanceAdminService(sessions, admin, jdbc, paymentProvider);
    }
    /** K43: launch offers, managed by PROMOTIONS and paid by Ouimoon. */
    @Bean PromotionService promotions(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc, AdminTeam team,
            EmailAccounts emailAccounts, Clock clock) {
        // Founder, 16 December 2026: an offer waits for a second person, told by e-mail on their own threads.
        return new PromotionService(sessions, admin, jdbc, team, new com.waka.identity.admin.PromotionNotices(admin, emailAccounts, clock,
                alertThreads("waka-promotion-notices", 50)));
    }
    /** K88 (founder, 22 December 2026): « Mes offres sur mesure », with the person's agreement and the founder's budget. */
    @Bean com.waka.finance.MonthlyOffers monthlyOffers(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc,
            DataSourceTransactionManager tx, PaymentProvider paymentProvider) {
        return new com.waka.finance.MonthlyOffers(sessions, admin, jdbc, tx, paymentProvider.name());
    }
    /**
     * Every hour: what is over goes, and on the first day of the month the offers are computed, once. Built after the guard of
     * the money: what is written before it opens would carry no seal.
     */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService monthlyOfferRounds(com.waka.finance.MonthlyOffers offers, LedgerGuard guard, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-monthly-offers");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                offers.sweep(clock.instant());
                var prepared = offers.prepare(clock.instant());
                if (prepared.done()) OperationalEvents.monthlyOffers(prepared.offers(), prepared.offeredXaf());
            } catch (RuntimeException failure) {
                OperationalEvents.monthlyOffersFailed(failure.getClass().getSimpleName()); // the next hour tries again
            }
        }, 7, 60, TimeUnit.MINUTES);
        return executor;
    }
    /** E6: the statistics of the marketing and advertising posts (STATISTICS), counts only. */
    @Bean AdminStatistics adminStatistics(PersistentAdminService admin) { return new AdminStatistics(admin); }
    /** K103 (founder, 26 December 2026): the figures at the top of the administration, by right. */
    @Bean com.waka.identity.admin.AdminOverview adminOverview(PersistentAdminService admin) { return new com.waka.identity.admin.AdminOverview(admin); }
    @Bean com.waka.identity.admin.AdminLiveRides adminLiveRides(PersistentAdminService admin, PersistentDriverApplicationService applications) {
        return new com.waka.identity.admin.AdminLiveRides(admin, applications, profileCrypto("ride"), profileCrypto("voyage"));
    }
    /** Founder, 13 December 2026: the reset of a category of statistics (STATISTICS_RESET); nothing is deleted. */
    @Bean com.waka.identity.admin.StatisticsBaselines statisticsBaselines(PersistentAdminService admin) {
        return new com.waka.identity.admin.StatisticsBaselines(admin);
    }
    @Bean com.waka.identity.admin.AdminActiveByCity adminActiveByCity(PersistentAdminService admin) {
        return new com.waka.identity.admin.AdminActiveByCity(admin);
    }
    /** Founder, 7 December 2026: in each town, the active drivers, the active passengers and the inactive people (CONNECTION_ZONES, counts only). */
    @Bean com.waka.identity.admin.ConnectionZones connectionZones(PersistentSessionService sessions, PersistentAdminService admin) {
        return new com.waka.identity.admin.ConnectionZones(sessions, admin);
    }
    /** Founder, 18 December 2026 (« Oui, le type seulement », « Totaux + recherche »): the kind of device each account opens on. */
    @Bean com.waka.identity.admin.AccountDevices accountDevices(PersistentSessionService sessions, PersistentAdminService admin) {
        return new com.waka.identity.admin.AccountDevices(sessions, admin);
    }
    /** Founder, 21 December 2026 (« il nous faut garder les infos des utilisateurs dans l'admin »): the list and the sheets of people. */
    @Bean com.waka.identity.admin.PeopleDirectory peopleDirectory(PersistentAdminService admin,
            com.waka.identity.admin.AccountSuspensions accountSuspensions, EmailAccounts emailAccounts, PersistentProfileService profiles,
            PersistentDriverApplicationService applications, PaymentService payments) {
        return new com.waka.identity.admin.PeopleDirectory(admin, accountSuspensions, emailAccounts, profiles, applications, payments,
                com.waka.identity.admin.PeopleDirectory.NAMES_READ);
    }
    /** K92 (founder, 24 December 2026): the commercials, the drivers each one signed up, and « Comment as-tu connu Ouimoon ? ». */
    @Bean com.waka.identity.admin.Commercials commercials(PersistentSessionService sessions, PersistentAdminService admin, PersistentProfileService profiles,
            PersistentDriverApplicationService applications) {
        return new com.waka.identity.admin.Commercials(sessions, admin, profiles, applications, random);
    }
    /** K82 (21 December 2026): the trip and the two accounts of a report, for the assistance; each reading is in the journal. */
    @Bean com.waka.identity.admin.IncidentContexts incidentContexts(PersistentAdminService admin, com.waka.identity.admin.AccountSuspensions accountSuspensions,
            PersistentProfileService profiles, com.waka.mobility.incident.EmergencyAlerts emergencyAlerts) {
        return new com.waka.identity.admin.IncidentContexts(admin, accountSuspensions, profiles, emergencyAlerts);
    }
    /**
     * E6: the media library (MEDIA), encrypted in its own private folder ({@link #mediaFileStore}). 50 uploads per agent
     * per Douala day and 2 GiB in all, unless waka.media.uploads-per-day or waka.media.total-bytes say otherwise.
     */
    @Bean MediaLibrary mediaLibrary(PersistentSessionService sessions, PersistentAdminService admin, AdminTeam team, JdbcTemplate jdbc,
            @Qualifier("mediaFileStore") PrivateFileStore store, org.springframework.core.env.Environment environment) {
        MediaLibrary.Limits standard = MediaLibrary.Limits.standard();
        return new MediaLibrary(sessions, admin, team, jdbc, store, new MediaLibrary.Limits(
                environment.getProperty("waka.media.uploads-per-day", Integer.class, standard.uploadsPerDay()),
                environment.getProperty("waka.media.total-bytes", Long.class, standard.totalBytes())));
    }
    /**
     * K45: reminders. Phone notifications when the Firebase service account is given (WAKA_FCM_SERVICE_ACCOUNT, its JSON
     * in Base64 sent by toolsenvoyer-cles-serveur.ps1, or WAKA_FCM_SERVICE_ACCOUNT_FILE; never in Git); e-mail reminders only when WAKA_REMINDER_EMAILS is "on" (the founder's
     * decision), 50 a day unless WAKA_REMINDER_EMAILS_PER_DAY says otherwise.
     */
    @Bean NotificationService notifications(PersistentSessionService sessions, JdbcTemplate jdbc, EmailAccounts emailAccounts,
            ObjectProvider<com.waka.notifications.WebPushSender> webPushes) {
        com.waka.notifications.WebPushSender webPush = webPushes.getIfAvailable(); // null: the website's notifications are off
        PushSender firebase = null;
        String inline = System.getenv("WAKA_FCM_SERVICE_ACCOUNT"), file = System.getenv("WAKA_FCM_SERVICE_ACCOUNT_FILE");
        try {
            if (inline != null && !inline.isBlank()) firebase = FcmPushSender.fromServiceAccountJson(Base64.getDecoder().decode(inline.strip()));
            else if (file != null && !file.isBlank()) firebase = FcmPushSender.fromServiceAccountFile(Path.of(file.strip()));
        } catch (Exception unreadable) {
            throw new IllegalStateException("INVALID_PUSH_CONFIGURATION");
        }
        // Founder, 13 December 2026: the Android app through Firebase, the website through standard Web Push.
        // Neither (no Firebase and the website's key unavailable): no notifications at all, and the server starts all the same.
        PushSender push = firebase == null && webPush == null ? null : new com.waka.notifications.PushRouter(firebase, webPush);
        int emailsPerDay = 50;
        String perDay = System.getenv("WAKA_REMINDER_EMAILS_PER_DAY");
        if (perDay != null && perDay.strip().matches("[0-9]{1,4}")) emailsPerDay = Integer.parseInt(perDay.strip());
        // The weekly reminder on phones gives way to the activity notifications (they would stack); the e-mails stay.
        var settings = NotificationService.Settings.withoutWeeklyPush("on".equals(System.getenv("WAKA_REMINDER_EMAILS")), emailsPerDay,
                "https://ouimoon.com");
        return new NotificationService(sessions, jdbc, profileCrypto("push"), key("notifications:mac"), push, emailAccounts, settings);
    }
    /**
     * Founder, 13 December 2026: standard Web Push for the website (Android Chrome, iPhone once added to the home screen).
     * The server makes its own key pair the first time; the private half stays encrypted in the database and never
     * leaves the server. No Firebase set-up for the website.
     */
    @Bean com.waka.notifications.WebPushSender webPush(PersistentSessionService sessions, JdbcTemplate jdbc, Clock clock) {
        return webPush(() -> com.waka.notifications.WebPushKeys.loadOrCreate(jdbc, sessions.identityGateHash(), profileCrypto("web-push"),
                random, clock.instant()), clock, random);
    }

    /**
     * Founder, 13 December 2026 (« l'app ne crash pas »): should the key not be prepared (the database refusing it), the
     * server starts all the same; only the website's notifications are off until the next start (no bean: the route of
     * the key answers 503, the app asks nothing, the Android phones and every other function go on).
     */
    static com.waka.notifications.WebPushSender webPush(java.util.function.Supplier<java.security.KeyPair> keys, Clock clock, SecureRandom random) {
        try {
            return new com.waka.notifications.WebPushSender(keys.get(), "https://ouimoon.com", clock, random);
        } catch (RuntimeException unavailable) {
            OperationalEvents.webPushOff(unavailable.getClass().getSimpleName());
            return null;
        }
    }
    /**
     * Founder, 13 December 2026 (« 5 notifications minimum par jour et des notifications qui donnent envie de faire une
     * course »): the activity notifications, on real data only. Rain from MET Norway (free, open to commercial use with
     * the credit in the legal page); WAKA_RAIN_FORECAST=off leaves the rain out.
     */
    @Bean com.waka.notifications.ActivityNotifications activityNotifications(PersistentSessionService sessions, JdbcTemplate jdbc,
            NotificationService notifications, PersistentRideService rides, PersistentQuoteService quotes, PersistentVoyageService voyages) {
        com.waka.notifications.RainForecast rain = "off".equals(System.getenv("WAKA_RAIN_FORECAST")) ? com.waka.notifications.RainForecast.NONE
                : new com.waka.notifications.MetNorwayRain("Ouimoon/1.0 https://ouimoon.com");
        return new com.waka.notifications.ActivityNotifications(sessions, jdbc, notifications,
                com.waka.notifications.ActivityNotifications.Sources.of(rides, quotes, voyages, rain));
    }
    /** One activity round every five minutes (the service keeps to the founder's hours, never at night). */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService activityRounds(com.waka.notifications.ActivityNotifications activity, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-activity");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                var round = activity.run(clock.instant(), 2000);
                // « none » too: a round where nothing reached anyone (subscriptions refused, no push service) shows up.
                if (round.failed() > 0 || round.stopped() || round.none() > round.sent())
                    OperationalEvents.activityRound(round.sent(), round.failed(), round.none(), round.stopped());
            } catch (RuntimeException failure) {
                OperationalEvents.activityRoundFailed(failure.getClass().getSimpleName()); // the next round tries again
            }
        }, 3, 5, TimeUnit.MINUTES);
        return executor;
    }
    @Bean com.waka.identity.admin.ActivityNotificationsAdmin activityNotificationsAdmin(PersistentAdminService admin, AdminTeam team) {
        return new com.waka.identity.admin.ActivityNotificationsAdmin(admin, team);
    }
    /**
     * Founder, 4 and 5 December 2026: phone alerts to the driver chosen for a ride, to the drivers around when nobody
     * online can take a client, and on intercity requests. The ride alerts have their own two threads (never behind the
     * others), the rest two more; 100 and 500 waiting at most (beyond that an alert is dropped rather than holding a
     * request); nothing leaves without Firebase.
     */
    @Bean DriverAlerts driverAlerts(PersistentSessionService sessions, JdbcTemplate jdbc, DataSourceTransactionManager tx,
            PersistentDriverApplicationService applications, NotificationService notifications, PersistentRideService rides,
            PersistentVoyageService voyages, PaymentService payments, com.waka.mobility.voyage.VoyageLiveService voyageLive,
            AdmissionReviewService reviews, com.waka.identity.admission.DriverPieces pieces, com.waka.identity.files.IdentityVideoService videos,
            PersistentIncidentService incidents, com.waka.mobility.voyage.VoyageMeetingService voyageMeetings,
            EmailAccounts emailAccounts, com.waka.identity.files.RideChatService chat, com.waka.identity.files.RideCallService calls,
            com.waka.mobility.incident.LostItemReturns lostItemReturns) {
        DriverAlerts alerts = new DriverAlerts(sessions, jdbc, tx, applications, notifications, key("driver-alerts:mac"),
                alertThreads("waka-driver-alerts", 500), alertThreads("waka-ride-alerts", 100));
        rides.useAlerts(alerts);
        voyages.useAlerts(alerts);
        // Founder, 30 December 2026: something was left in the car, the driver's phone rings; and what is written after the ride.
        chat.useAlerts(alerts);
        chat.useNames(rides.calledDuringTheRide());
        calls.useAlerts(alerts);
        calls.useNames(rides.calledDuringTheRide());
        // Founder, 22 December 2026: the passengers of a voyage told of a stopover and of a delay.
        voyageLive.useAlerts(alerts);
        voyageMeetings.useAlerts(alerts);
        // K82 (audit of 21 December 2026): the candidate learns the decision on his file, and what he must send again.
        reviews.useDecisionAlerts(alerts::fileDecided);
        pieces.useCorrectionAlerts(alerts::pieceToSendAgain);
        videos.useRefusalAlerts(alerts::videoToMakeAgain);
        // K86 (founder, 22 December 2026): the answer of the assistance, and the money it gave or took back.
        incidents.useAnswerAlerts(alerts.answers());
        // K81: the owner of an account learns on their phones that its address changed.
        emailAccounts.useAddressAlerts(alerts::addressChanged);
        // Founder, 15 December 2026: the driver learns that his client paid, for a ride as for a booking on his voyage.
        payments.useServicePaid((purpose, id) -> {
            if ("ride".equals(purpose)) rides.paid(id);
            else if ("voyage".equals(purpose)) voyages.paid(id);
            else if ("return".equals(purpose)) lostItemReturns.paid(id);
        });
        lostItemReturns.useAlerts(alerts);
        return alerts;
    }
    /** Every minute: the rides nobody ended, two hours later (founder, 15 December 2026). Built after the alerts, which it uses. */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService forgottenRides(PersistentRideService rides, DriverAlerts alerts,
            com.waka.mobility.ride.SilentArrivals silent, Clock clock) {
        // WhatsApp on its own thread: when it does not answer, the payments of every minute go on. What does not fit is left to the team.
        ThreadPoolExecutor writing = new ThreadPoolExecutor(1, 1, 30, TimeUnit.SECONDS, new ArrayBlockingQueue<>(5), r -> {
            Thread thread = new Thread(r, "waka-whatsapp");
            thread.setDaemon(true);
            return thread;
        }, new ThreadPoolExecutor.DiscardPolicy());
        writing.allowCoreThreadTimeOut(true);
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-forgotten-rides");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                var round = rides.closeForgotten(clock.instant());
                if (round.reminded() + round.finished() + round.refunded() + round.busy() > 0) {
                    OperationalEvents.forgottenRides(round.reminded(), round.finished(), round.refunded(), round.busy());
                }
                round.blocked().forEach(ride -> OperationalEvents.forgottenRideBlocked(ride.ride(), ride.reason()));
            } catch (RuntimeException failure) {
                OperationalEvents.forgottenRidesFailed(failure.getClass().getSimpleName()); // the next minute tries again
            }
            try {
                var round = rides.settleArrivals(clock.instant());
                if (round.paid() + round.busy() + round.referred() > 0) OperationalEvents.arrivals(round.paid(), round.busy(), round.referred());
                round.blocked().forEach(ride -> OperationalEvents.forgottenRideBlocked(ride.ride(), ride.reason()));
            } catch (RuntimeException failure) {
                OperationalEvents.forgottenRidesFailed(failure.getClass().getSimpleName());
            }
            // After what is settled, so nobody is asked about a ride already paid (founder, 1 January 2027).
            try {
                var round = rides.chaseArrivals(clock.instant());
                if (round.rung() + round.checked().size() > 0) OperationalEvents.silentArrivals(round.rung(), round.checked().size());
                if (!round.checked().isEmpty()) writing.execute(() -> {
                    try {
                        int written = silent.write(round.checked(), clock.instant());
                        if (written > 0) OperationalEvents.silentArrivalsWritten(written);
                    } catch (RuntimeException failure) {
                        OperationalEvents.forgottenRidesFailed(failure.getClass().getSimpleName()); // the team has them
                    }
                });
            } catch (RuntimeException failure) {
                OperationalEvents.forgottenRidesFailed(failure.getClass().getSimpleName());
            }
        }, 1, 1, TimeUnit.MINUTES);
        return executor;
    }
    /**
     * Every 3 seconds: the searches whose client's phone is locked go on to the next driver (audit of 21 December 2026). Built
     * after the alerts, which it uses. Four at a time, for each may wait for the maps; what does not fit waits for the next round.
     */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService searchesGoOn(PersistentRideService rides, DriverAlerts alerts) {
        ThreadPoolExecutor searching = new ThreadPoolExecutor(4, 4, 30, TimeUnit.SECONDS, new ArrayBlockingQueue<>(200), r -> {
            Thread thread = new Thread(r, "waka-search");
            thread.setDaemon(true);
            return thread;
        }, new ThreadPoolExecutor.AbortPolicy());
        searching.allowCoreThreadTimeOut(true);
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-searches-go-on");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                rides.goOnSearching(searching);
                int failed = rides.searchesFailed();
                if (failed > 0) OperationalEvents.searchesLeftForNextRound(failed);
            } catch (RuntimeException failure) {
                OperationalEvents.searchRoundFailed(failure.getClass().getSimpleName()); // the next round tries again
            }
        }, 20, 3, TimeUnit.SECONDS);
        return executor;
    }
    /** Two threads (kept only while there is work) and a bounded queue: a full queue drops the alert. */
    private static ThreadPoolExecutor alertThreads(String name, int waiting) {
        ThreadPoolExecutor threads = new ThreadPoolExecutor(2, 2, 30, TimeUnit.SECONDS, new ArrayBlockingQueue<>(waiting), r -> {
            Thread thread = new Thread(r, name);
            thread.setDaemon(true);
            return thread;
        }, new ThreadPoolExecutor.AbortPolicy());
        threads.allowCoreThreadTimeOut(true);
        return threads;
    }
    /** Old alert rows go every hour: areas after their 12 hours, requests a month after their day. */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService alertSweep(DriverAlerts alerts, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-alert-sweep");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try { alerts.sweep(clock.instant()); } catch (RuntimeException failure) { /* the next hour tries again */ }
        }, 7, 60, TimeUnit.MINUTES);
        return executor;
    }
    /** K90 (founder, 24 December 2026): the driver files begun or sent back, reminded every evening until they are sent. */
    @Bean com.waka.notifications.DriverFileReminders driverFileReminders(PersistentSessionService sessions, JdbcTemplate jdbc,
            NotificationService notifications, EmailAccounts emailAccounts, com.waka.identity.admission.KeyFilePieces keyPieces) {
        return new com.waka.notifications.DriverFileReminders(sessions, jdbc, notifications, emailAccounts, "https://ouimoon.com", keyPieces::toSend);
    }
    /** The pieces this reminder names first, chosen in the administration by the founder, the deputy or the chief examiner. */
    @Bean com.waka.identity.admission.KeyFilePieces keyFilePieces(PersistentAdminService admin, AdminTeam team, PersistentDriverApplicationService applications,
            JdbcTemplate jdbc, DataSourceTransactionManager tx, AdmissionCrypto crypto, PersistentSessionService sessions) {
        return new com.waka.identity.admission.KeyFilePieces(admin, team, applications, jdbc, tx, crypto, sessions.identityGateHash());
    }
    /** K94: what a driver gives before sending his file, chosen by the founder alone. */
    @Bean com.waka.identity.admission.DriverFileSteps driverFileSteps(PersistentSessionService sessions, PersistentAdminService admin, AdminTeam team,
            JdbcTemplate jdbc, AdmissionCrypto crypto) {
        return new com.waka.identity.admission.DriverFileSteps(sessions, admin, team, jdbc, crypto);
    }
    /** A round every ten minutes (the service itself keeps to 18:00 to 21:00 in Douala, once a day per person). */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService fileReminderRounds(com.waka.notifications.DriverFileReminders reminders,
            com.waka.notifications.CarPaperReminders papers, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-file-reminders");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                var round = reminders.run(clock.instant());
                if (round.pushed() + round.emailed() + round.failed() > 0 || round.stopped()) {
                    OperationalEvents.fileReminderRound(round.pushed(), round.emailed(), round.failed(), round.stopped());
                }
            } catch (RuntimeException failure) {
                OperationalEvents.fileReminderRoundFailed(failure.getClass().getSimpleName()); // the next round tries again
            }
            try {
                var round = papers.run(clock.instant());
                if (round.pushed() + round.emailed() + round.failed() > 0 || round.stopped()) {
                    OperationalEvents.paperReminderRound(round.pushed(), round.emailed(), round.failed(), round.stopped());
                }
            } catch (RuntimeException failure) {
                OperationalEvents.paperReminderRoundFailed(failure.getClass().getSimpleName());
            }
        }, 3, 10, TimeUnit.MINUTES);
        return executor;
    }

    /** One reminder round every hour (the service itself keeps to 9:00 to 19:00 in Douala). */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService reminderRounds(NotificationService notifications, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-reminders");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                NotificationService.Round round = notifications.remind(clock.instant(), 300);
                if (round.failed() > 0 || round.stopped()) OperationalEvents.reminderRound(round.accounts(), round.failed(), round.stopped());
            } catch (RuntimeException failure) {
                OperationalEvents.reminderRoundFailed(failure.getClass().getSimpleName()); // the next round tries again
            }
        }, 5, 60, TimeUnit.MINUTES);
        return executor;
    }

    /**
     * Simulation of 5 December 2026 (blocker B2): every hour, the accounts closed 30 days ago are erased. One that cannot
     * be erased yet (something under way, money not given up) is postponed and counted in the operations log.
     */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService accountErasure(EmailAccounts emailAccounts) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-account-erasure");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                var round = emailAccounts.deletions().eraseDue(100);
                if (round.erased() + round.postponed() + round.failed() > 0) {
                    OperationalEvents.accountErasureRound(round.erased(), round.postponed(), round.failed());
                }
                for (var waiting : round.waiting()) {
                    OperationalEvents.accountErasurePostponed(String.valueOf(waiting.deletionId()), waiting.reason());
                }
            } catch (RuntimeException failure) {
                OperationalEvents.accountErasureRoundFailed(failure.getClass().getSimpleName()); // the next hour tries again
            }
        }, 11, 60, TimeUnit.MINUTES);
        return executor;
    }

    /**
     * Second review of E6 (L2, 6 December 2026): every hour, as the account erasure, the media folder loses the files no
     * live row names and the temporary files (both after an hour), and the bytes of deleted rows. Counts only in the log.
     */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService mediaSweep(MediaLibrary media, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-media-sweep");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                var sweep = media.sweep(clock.instant());
                if (sweep.removed() + sweep.failed() > 0) {
                    OperationalEvents.mediaSweep(sweep.orphans(), sweep.temporary(), sweep.deleted(), sweep.failed());
                }
            } catch (RuntimeException failure) {
                OperationalEvents.mediaSweepFailed(failure.getClass().getSimpleName()); // the next hour tries again
            }
        }, 17, 60, TimeUnit.MINUTES);
        return executor;
    }

    /**
     * Identity videos (founder, 6 December 2026): every hour, the content whose 30 days after the decision are over (or
     * whose account was erased) is deleted, then the files no kept video needs. Counts only in the log.
     */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService identityVideoSweep(com.waka.identity.files.IdentityVideoService videos, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-identity-video-sweep");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                var sweep = videos.sweep(clock.instant(), 500);
                if (sweep.erased() + sweep.orphans() + sweep.failed() > 0) {
                    OperationalEvents.identityVideoSweep(sweep.erased(), sweep.orphans(), sweep.failed());
                }
            } catch (RuntimeException failure) {
                OperationalEvents.identityVideoSweepFailed(failure.getClass().getSimpleName()); // the next hour tries again
            }
        }, 23, 60, TimeUnit.MINUTES);
        return executor;
    }

    /**
     * Ride messages (founder, 9 December 2026): their photos in their own subfolder with keys of their own, the texts
     * encrypted with the ride-chat key; every hour, what is older than 90 days is erased.
     */
    @Bean com.waka.identity.files.RideChatService rideChat(PersistentSessionService sessions, JdbcTemplate jdbc) throws IOException {
        return new com.waka.identity.files.RideChatService(sessions, jdbc, rideChatFiles(), profileCrypto("ride-chat"));
    }
    private PrivateFileStore rideChatFiles() throws IOException {
        return new PrivateFileStore(Files.createDirectories(dir.resolve("fichiers-prives").resolve("messages-courses")),
                key("ride-chat-files:enc"), key("ride-chat-files:mac"), "local-1", random);
    }
    /**
     * K112 (founder, 31 December 2026, « Oui, construis-le »): the voice calls of a ride, through the relay installed on this
     * server. Without WAKA_CALL_RELAY_URLS, WAKA_CALL_RELAY_ADDRESS and WAKA_CALL_RELAY_SECRET, nobody can call and the apps
     * show no button.
     */
    @Bean com.waka.identity.files.RideCallService rideCalls(PersistentSessionService sessions, JdbcTemplate jdbc, Clock clock) throws IOException {
        return new com.waka.identity.files.RideCallService(sessions, jdbc, rideChatFiles(), com.waka.identity.files.CallRelay.configured(
                System.getenv("WAKA_CALL_RELAY_URLS"), System.getenv("WAKA_CALL_RELAY_ADDRESS"), System.getenv("WAKA_CALL_RELAY_SECRET")), clock);
    }
    /** Every three seconds, a call nobody holds any more is closed: the other phone stops ringing. */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService rideCallRounds(com.waka.identity.files.RideCallService calls) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-ride-calls");
            thread.setDaemon(true);
            return thread;
        });
        try { calls.restarted(); } catch (RuntimeException failure) { /* the sweep closes them later */ }
        executor.scheduleWithFixedDelay(() -> {
            try { calls.settle(); calls.watch(); } catch (RuntimeException failure) { /* the next round tries again */ }
        }, 3, 3, TimeUnit.SECONDS);
        return executor;
    }
    /** Founder, 15 December 2026: the open screens are told that something changed, instead of asking every few seconds. */
    @Bean com.waka.notifications.ScreenSignals screenSignals(PersistentRideService rides, PaymentService payments,
            com.waka.identity.files.RideChatService chat, com.waka.identity.files.RideCallService calls,
            com.waka.mobility.incident.LostItemReturns lostItemReturns) {
        var signals = new com.waka.notifications.ScreenSignals();
        lostItemReturns.useSignals(signals);
        rides.useSignals(signals);
        payments.useSignals(signals);
        chat.useSignals(signals);
        calls.useSignals(signals);
        return signals;
    }
    /** The support team reads a ride's messages only through a report about it, each reading in the audit journal. */
    @Bean com.waka.identity.files.RideChatReview rideChatReview(PersistentAdminService admin, JdbcTemplate jdbc,
            com.waka.identity.files.RideChatService chat, com.waka.identity.files.RideCallService calls) {
        return new com.waka.identity.files.RideChatReview(admin, jdbc, chat, calls);
    }
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService rideChatSweep(com.waka.identity.files.RideChatService chat, com.waka.identity.files.RideCallService calls, Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-ride-chat-sweep");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try { chat.sweep(clock.instant(), 500); } catch (RuntimeException failure) { /* the next hour tries again */ }
            try { calls.sweep(clock.instant(), 500); } catch (RuntimeException failure) { /* the next hour tries again */ }
        }, 37, 60, TimeUnit.MINUTES);
        return executor;
    }

    /**
     * Road events reported by drivers, seen by drivers only (founder, 10 December 2026); every hour, reports ended or
     * expired for more than an hour are erased with their votes.
     */
    @Bean com.waka.mobility.road.PersistentRoadReportService roadReports(PersistentSessionService sessions, JdbcTemplate jdbc,
            PersistentDriverApplicationService applications, PersistentRideService rides) {
        var roads = new com.waka.mobility.road.PersistentRoadReportService(sessions, jdbc, applications, rides::freshDriverPositionLocked);
        roads.useRights(rides::mayDriveForReading);
        return roads;
    }
    /**
     * The condition of the driver's car (founder, 11 December 2026): declared by the driver, validated or refused by the
     * examiners (ADMISSION), the validated level shown to the client of a ride only.
     */
    @Bean com.waka.drivers.VehicleConditionService vehicleConditions(PersistentSessionService sessions, JdbcTemplate jdbc,
            PersistentDriverApplicationService applications, PersistentAdminService admin, PersistentProfileService profiles) {
        return new com.waka.drivers.VehicleConditionService(sessions, jdbc, applications, admin, profiles);
    }
    /** Voyage seats of a car (founder, 11 December 2026): set by the examiners (ADMISSION), up to 30, voyages only. */
    @Bean com.waka.drivers.VoyageSeatsService voyageSeats(PersistentSessionService sessions, JdbcTemplate jdbc,
            PersistentDriverApplicationService applications, PersistentAdminService admin, PersistentProfileService profiles) {
        return new com.waka.drivers.VoyageSeatsService(sessions, jdbc, applications, admin, profiles);
    }
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService roadReportSweep(com.waka.mobility.road.PersistentRoadReportService roadReports,
            Clock clock) {
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-road-report-sweep");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try { roadReports.sweep(clock.instant(), 1000); } catch (RuntimeException failure) { /* the next hour tries again */ }
        }, 17, 60, TimeUnit.MINUTES);
        return executor;
    }

    /** Fapshi never repeats a lost notification, and this computer cannot receive any: pending items are looked up every 30 s. */
    @Bean(destroyMethod = "shutdownNow") ScheduledExecutorService paymentFollowUp(PaymentService payments,
            com.waka.identity.admin.RefusedWithdrawalAlert refusedWithdrawalAlert) {
        payments.onRefusedWithdrawal(refusedWithdrawalAlert::refused);
        ScheduledExecutorService executor = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "waka-payment-follow-up");
            thread.setDaemon(true);
            return thread;
        });
        executor.scheduleWithFixedDelay(() -> {
            try {
                var round = payments.refreshPending(50);
                if (round.failed() > 0) OperationalEvents.paymentFollowUpFailed(round.failed(), round.failure());
            } catch (RuntimeException ignored) { /* retried at the next round */ }
            // K75: what was counted to limit the requests, and the notes of this follow-up, are erased after two days.
            try { payments.sweep(1_000); } catch (RuntimeException ignored) { /* the next round erases it */ }
            try {
                var told = refusedWithdrawalAlert.tell();
                if (told.refused() > 0) OperationalEvents.refusedWithdrawals(told.refused(), told.sent());
            } catch (RuntimeException failure) {
                OperationalEvents.refusedWithdrawalsFailed(failure.getClass().getSimpleName()); // tried again 5 minutes later
            }
        }, 30, 30, TimeUnit.SECONDS);
        return executor;
    }

    /**
     * MoneyFusion (REAL money, no sandbox) when its payment address is given (tools/save-moneyfusion-keys.ps1); otherwise
     * the CamPay demo when its token and webhook key are given (tools/save-campay-keys.ps1); otherwise the Fapshi sandbox
     * when its keys are given; otherwise every payment succeeds at once, for trying the screens.
     */
    private PaymentProvider provider() {
        if (production) {
            // Production: SasPay with a live key, and the notification secret so its signed notices are checked.
            String key = System.getenv("WAKA_SASPAY_KEY"), secret = System.getenv("WAKA_SASPAY_WEBHOOK_SECRET"), email = System.getenv("WAKA_SASPAY_EMAIL");
            if (key == null || !key.strip().startsWith("sk_live_") || secret == null || secret.isBlank() || email == null) {
                throw new IllegalStateException("PRODUCTION_PAYMENTS_REQUIRED");
            }
            return new com.waka.finance.SasPayProvider(key.strip(), secret.strip(), email.strip());
        }
        // SasPay first (tools/save-saspay-keys.ps1): sandbox with an sk_test_ key, REAL money with an sk_live_ key.
        String saspay = System.getenv("WAKA_SASPAY_KEY");
        if (saspay != null && !saspay.isBlank()) {
            String secret = System.getenv("WAKA_SASPAY_WEBHOOK_SECRET");
            return new com.waka.finance.SasPayProvider(saspay.strip(), secret == null || secret.isBlank() ? null : secret.strip(),
                    System.getenv("WAKA_SASPAY_EMAIL") == null ? null : System.getenv("WAKA_SASPAY_EMAIL").strip());
        }
        String fusion = System.getenv("WAKA_MONEYFUSION_PAY_URL");
        if (fusion != null && !fusion.isBlank()) {
            String key = System.getenv("WAKA_MONEYFUSION_PRIVATE_KEY");
            // This computer cannot be reached from outside: no notification address, pending items are looked up every 30 s.
            return new com.waka.finance.MoneyFusionProvider(fusion.strip(), key == null || key.isBlank() ? null : key.strip(), null);
        }
        String token = System.getenv("WAKA_CAMPAY_TOKEN");
        if (token != null && !token.isBlank()) {
            return new CamPayProvider(false, token.strip(), System.getenv("WAKA_CAMPAY_WEBHOOK_KEY"));
        }
        String user = System.getenv("WAKA_FAPSHI_COLLECT_USER");
        if (user == null) return new SimulatedProvider();
        return new FapshiProvider(false, new FapshiProvider.Credentials(user, System.getenv("WAKA_FAPSHI_COLLECT_KEY")),
                new FapshiProvider.Credentials(System.getenv("WAKA_FAPSHI_PAYOUT_USER"), System.getenv("WAKA_FAPSHI_PAYOUT_KEY")),
                System.getenv("WAKA_FAPSHI_WEBHOOK_SECRET"));
    }

    // ---- Local stand-ins (never for real users) ----

    /** Straight-line distance x 1.3, whole metres. A real map provider replaces it before launch. */
    static BigDecimal straightLineMetres(GeoPoint a, GeoPoint b) {
        double lat1 = Math.toRadians(a.latitude().doubleValue()), lat2 = Math.toRadians(b.latitude().doubleValue());
        double dLat = lat2 - lat1, dLon = Math.toRadians(b.longitude().doubleValue() - a.longitude().doubleValue());
        double h = Math.sin(dLat / 2) * Math.sin(dLat / 2) + Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLon / 2) * Math.sin(dLon / 2);
        return BigDecimal.valueOf(Math.round(6_371_000 * 2 * Math.asin(Math.sqrt(h)) * 1.3));
    }

    /** Writes each login code to a private file of this computer instead of sending an SMS. */
    static final class LocalFileCodes implements SmsGateway {
        private final Path file;
        LocalFileCodes(Path file) { this.file = file; }
        @Override public synchronized Submission send(com.waka.identity.otp.SmsMessage message) throws IOException {
            String phone = new String(message.destination());
            String line = Instant.now() + "  ******" + phone.substring(Math.max(0, phone.length() - 3)) + "  code " + new String(message.code())
                    + System.lineSeparator();
            Files.writeString(file, line, StandardCharsets.UTF_8, StandardOpenOption.CREATE, StandardOpenOption.APPEND);
            return Submission.ACCEPTED;
        }
    }

    /** Accepts every payment and withdrawal at once, with the exact amount. Only for trying the screens. */
    static final class SimulatedProvider implements PaymentProvider {
        private final Map<String, Long> amounts = new ConcurrentHashMap<>();
        @Override public String name() { return "simulated"; }
        @Override public Started collect(String reference, long amountXaf, String channel, String phone, String description) {
            amounts.put("sim-" + reference, amountXaf);
            return new Started("sim-" + reference);
        }
        @Override public Status payment(String reference) {
            Long amount = amounts.get(reference);
            return amount == null ? new Status(State.PENDING, null, null) : new Status(State.SUCCEEDED, amount, "XAF");
        }
        @Override public Started send(String reference, long amountXaf, String channel, String phone, String description) {
            return collect(reference, amountXaf, channel, phone, description);
        }
        @Override public Status transfer(String reference) { return payment(reference); }
        /** As SasPay's real ones when this was written: the page that shows them can be tried too. */
        @Override public boolean givesRates() { return true; }
        @Override public com.waka.finance.ProviderRates rates() { return com.waka.finance.ProviderRates.DEFAULT; }
        @Override public boolean authentic(byte[] body, java.util.function.UnaryOperator<String> header) { return false; }
        @Override public Set<String> references(byte[] body) { return Set.of(); }
    }
}

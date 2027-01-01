package com.waka.identity.admin;

import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import java.io.ByteArrayOutputStream;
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
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Supplier;
import java.util.regex.Pattern;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static com.waka.identity.admin.StaffPost.Level.CHEF;
import static com.waka.identity.admin.StaffPost.Level.MEMBRE;
import static org.junit.jupiter.api.Assertions.*;

/**
 * K42 on real MySQL (opt-in): posts, invitations by address, the limits of each post, removal and expiry.
 * Random keys give each run its own namespace; e-mails are captured in memory, never sent; synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class AdminTeamMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, byte[] secret, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final String BRUNO = "bruno.mbarga@gmail.com", CARINE = "carine.fouda@gmail.com", DENIS = "denis.ngono@gmail.com";
    private static final String BLAISE = "blaise.mvondo@gmail.com", ESTELLE = "estelle.abena@gmail.com", YANNICK = "yannick.essomba@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentAdminService admin;
    private AdminTeam team;
    private byte[] adminEnc, adminMac;
    private String gate;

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
            var sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(otpMac, otpEnc, random), clock),
                    new SessionCrypto(lookup, random), new SessionPolicy(Duration.ofHours(24), Duration.ofHours(2)), clock);
            gate = sessions.identityGateHash();
            emails = new EmailAccounts(sessions, new ProfileCrypto(vaultEnc, vaultMac, "email-local", random),
                    new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random);
            admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), POLICY, clock,
                    FOUNDER);
            team = new AdminTeam(admin, mailbox);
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
                for (String table : List.of("money_seal", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal", "admin_staff_post", "admin_invitation", "admin_trusted_device", "admin_session", "admin_totp", "admin_grant",
                        "identity_email_code", "identity_password_failure", "identity_session_recovery", "identity_session",
                        "identity_account", "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            for (byte[] key : new byte[][] { adminEnc, adminMac }) if (key != null) Arrays.fill(key, (byte) 0);
        }
    }

    @Test void aChiefRecruitsInTheirServiceOnlyAndTheSuperAdministratorStaysOutOfReach() {
        Staff founder = staff(signUp(FOUNDER));
        assertEquals(AdminFunction.OFFICE.size(), admin.authenticate(founder.person.token, client, founder.adminToken).functions().size(),
                "the super administrator holds every function, the new ones too");

        var invitation = team.invite(founder.person.token, client, founder.adminToken, " Paul.Etoa@Gmail.com ", StaffPost.SERVICE_CLIENT, CHEF);
        assertEquals(PAUL, invitation.email());
        assertEquals(PAUL, mailbox.last().to());
        assertEquals("Invitation dans l'équipe Ouimoon", mailbox.last().subject());
        assertFalse(mailbox.last().text().contains("http"), "no link in the invitation");
        assertTrue(mailbox.last().text().contains("admin.ouimoon.com"));
        assertFalse(CODE.matcher(mailbox.last().text()).find(), "no code in the invitation");
        assertAdmin(AdminException.Code.ALREADY_INVITED, () -> team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.MARKETING, MEMBRE));
        assertAdmin(AdminException.Code.ALREADY_IN_TEAM, () -> team.invite(founder.person.token, client, founder.adminToken, FOUNDER, StaffPost.RH, CHEF));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> team.invite(founder.person.token, client, founder.adminToken, BRUNO, StaffPost.SUPPLEANT, MEMBRE));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> team.invite(founder.person.token, client, founder.adminToken, "bruno@", StaffPost.RH, MEMBRE));
        byte[] cipher = jdbc.queryForObject("SELECT email_cipher FROM admin_invitation WHERE gate_hash=? AND id=?", byte[].class, gate,
                invitation.invitationId().toString());
        assertFalse(new String(cipher, java.nio.charset.StandardCharsets.ISO_8859_1).contains("paul"), "the address is kept encrypted");

        // Paul opens his account with the invited address: the post is his, but nothing works before the second factor.
        Person paulAccount = signUp(PAUL);
        assertAdmin(AdminException.Code.ENROLLMENT_REQUIRED, () -> admin.open(paulAccount.token, client, "123456"));
        assertEquals(Map.of("ASSISTANCE", "POST_SERVICE_CLIENT", "TEAM", "POST_SERVICE_CLIENT"), grants(paulAccount.account));
        assertEquals(2, jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND account_id=? AND granted_by=? AND revoked_at IS NULL",
                Integer.class, gate, paulAccount.account.toString(), founder.person.account.toString()), "granted in the name of the inviter");
        assertEquals("accepted", jdbc.queryForObject("SELECT state FROM admin_invitation WHERE gate_hash=? AND id=?", String.class, gate,
                invitation.invitationId().toString()));
        Staff paul = staff(paulAccount);

        // The chief of customer service gives the member level of customer service, nothing else.
        team.invite(paul.person.token, client, paul.adminToken, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE);
        for (var refused : List.of(new Object[] { StaffPost.FINANCES, MEMBRE }, new Object[] { StaffPost.EXAMINATEUR, MEMBRE },
                new Object[] { StaffPost.SERVICE_CLIENT, CHEF }, new Object[] { StaffPost.SUPPLEANT, CHEF }, new Object[] { StaffPost.RH, MEMBRE })) {
            assertAdmin(AdminException.Code.POST_NOT_ALLOWED, () -> team.invite(paul.person.token, client, paul.adminToken, BRUNO,
                    (StaffPost) refused[0], (StaffPost.Level) refused[1]), refused[0] + " " + refused[1]);
        }
        var paulView = team.team(paul.person.token, client, paul.adminToken);
        assertTrue(paulView.members().stream().noneMatch(member -> AdminTeam.SUPER_ADMIN.equals(member.post())), "a chief does not list the super administrator");
        assertTrue(paulView.members().stream().allMatch(member -> "SERVICE_CLIENT".equals(member.post())));
        assertEquals(List.of(new AdminTeam.Assignable("SERVICE_CLIENT", "MEMBRE", StaffPost.SERVICE_CLIENT.label())), paulView.assignable());
        assertEquals(PAUL, paulView.members().getFirst().email());
        assertTrue(paulView.members().getFirst().you());
        assertAdmin(AdminException.Code.NOT_FOUND, () -> team.remove(paul.person.token, client, paul.adminToken, founder.person.account),
                "a chief who does not list the super administrator learns nothing from an identifier");
        assertAdmin(AdminException.Code.SELF_GRANT_FORBIDDEN, () -> team.remove(paul.person.token, client, paul.adminToken, paul.person.account));
        assertAdmin(AdminException.Code.SELF_GRANT_FORBIDDEN, () -> team.changePost(paul.person.token, client, paul.adminToken, paul.person.account,
                StaffPost.SERVICE_CLIENT, MEMBRE));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.grants(paul.person.token, client, paul.adminToken), "no direct grants for a chief");

        // An invitation of another service is unknown to the chief.
        var finance = team.invite(founder.person.token, client, founder.adminToken, BRUNO, StaffPost.FINANCES, MEMBRE);
        assertAdmin(AdminException.Code.NOT_FOUND, () -> team.cancel(paul.person.token, client, paul.adminToken, finance.invitationId()));
        assertTrue(team.team(paul.person.token, client, paul.adminToken).invitations().stream()
                .noneMatch(view -> view.invitationId().equals(finance.invitationId())), "nor listed");
        assertEquals("cancelled", team.cancel(founder.person.token, client, founder.adminToken, finance.invitationId()).state());
        assertEquals("cancelled", team.cancel(founder.person.token, client, founder.adminToken, finance.invitationId()).state(), "repeating changes nothing");

        // Amina accepts: customer service only, granted in Paul's name; a member manages nobody.
        Person aminaAccount = signUp(AMINA);
        assertAdmin(AdminException.Code.ENROLLMENT_REQUIRED, () -> admin.open(aminaAccount.token, client, "123456"));
        assertEquals(Map.of("ASSISTANCE", "POST_SERVICE_CLIENT"), grants(aminaAccount.account));
        assertEquals(paul.person.account.toString(), jdbc.queryForObject("SELECT granted_by FROM admin_grant WHERE gate_hash=? AND account_id=?",
                String.class, gate, aminaAccount.account.toString()));
        Staff amina = staff(aminaAccount);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> team.team(amina.person.token, client, amina.adminToken));
        assertTrue(team.team(paul.person.token, client, paul.adminToken).members().stream()
                .anyMatch(member -> member.accountId().equals(amina.person.account) && member.manageable() && member.secondFactorActive()));

        // The founder moves Amina to admissions: the customer-service right ends, and Paul no longer sees her.
        var moved = team.changePost(founder.person.token, client, founder.adminToken, amina.person.account, StaffPost.EXAMINATEUR, MEMBRE);
        assertEquals("EXAMINATEUR", moved.post());
        assertEquals(Map.of("ADMISSION", "POST_EXAMINATEUR"), grants(amina.person.account));
        assertEquals("TEAM_POST_CHANGE", jdbc.queryForObject("SELECT revoke_reason FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='ASSISTANCE'",
                String.class, gate, amina.person.account.toString()));
        assertAdmin(AdminException.Code.NOT_FOUND, () -> team.remove(paul.person.token, client, paul.adminToken, amina.person.account));
        assertEquals(List.of(AdminFunction.ADMISSION), admin.authenticate(amina.person.token, client, amina.adminToken).functions(),
                "the change applies to the session already open");

        // Post grants are never typed by hand on the grants page.
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> admin.grant(founder.person.token, client, founder.adminToken, amina.person.account,
                AdminFunction.AUDIT, "POST_AUDITEUR"));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> admin.grant(founder.person.token, client, founder.adminToken, amina.person.account,
                AdminFunction.AUDIT, "SUPER_ADMIN_ALL"));

        // Paul invites two people, then loses TEAM on the grants page: his invitations no longer give anything.
        var carine = team.invite(paul.person.token, client, paul.adminToken, CARINE, StaffPost.SERVICE_CLIENT, MEMBRE);
        var denis = team.invite(paul.person.token, client, paul.adminToken, DENIS, StaffPost.SERVICE_CLIENT, MEMBRE);
        String paulTeam = jdbc.queryForObject("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='TEAM' AND revoked_at IS NULL",
                String.class, gate, paul.person.account.toString());
        admin.revoke(founder.person.token, client, founder.adminToken, UUID.fromString(paulTeam), "FIN_DE_MISSION");
        Person denisAccount = signUp(DENIS);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.enroll(denisAccount.token, client), "the inviter's rights are checked again");
        assertEquals("INVITER_RIGHTS", jdbc.queryForObject("SELECT closed_by FROM admin_invitation WHERE gate_hash=? AND id=?", String.class, gate,
                denis.invitationId().toString()));
        assertEquals(Map.of(), grants(denisAccount.account));

        // The founder removes Paul: rights, sessions, authenticator and the invitations he sent end together.
        team.remove(founder.person.token, client, founder.adminToken, paul.person.account);
        assertEquals(Map.of(), grants(paul.person.account));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM admin_session WHERE gate_hash=? AND account_id=? AND ended_at IS NULL",
                Integer.class, gate, paul.person.account.toString()));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM admin_totp WHERE gate_hash=? AND account_id=?",
                Integer.class, gate, paul.person.account.toString()), "an old phone never opens a later post");
        assertAdmin(AdminException.Code.INVALID_ADMIN_SESSION, () -> team.team(paul.person.token, client, paul.adminToken));
        clock.advance(31);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.open(paul.person.token, client, current(paul.secret)), "no way back in");
        assertEquals("cancelled", jdbc.queryForObject("SELECT state FROM admin_invitation WHERE gate_hash=? AND id=?", String.class, gate,
                carine.invitationId().toString()));
        assertAdmin(AdminException.Code.NOT_FOUND, () -> team.remove(founder.person.token, client, founder.adminToken, paul.person.account), "already gone");

        for (String event : List.of("ADMIN_INVITATION_CREATED", "ADMIN_INVITATION_ACCEPTED", "ADMIN_INVITATION_CANCELLED", "ADMIN_POST_CHANGED",
                "ADMIN_TEAM_REMOVAL")) {
            assertTrue(jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type=? AND actor_ref IN (?,?)", Integer.class, event,
                    founder.person.account.toString(), paul.person.account.toString()) > 0, event);
        }
    }

    /**
     * Founder, 12 December 2026 (« je viens de donner un role à quelqu'un mais il a des difficulté à se connecter »): the
     * app opens an account at once, without a code, so its address is not verified yet. The invitation is still not
     * given to an unverified address (anyone may type someone else's address), but its owner is now told to confirm it
     * instead of « no right »; the code of « Mot de passe oublié » confirms it, and the post follows.
     */
    @Test void anInviteeWhoOpenedTheAccountWithoutACodeConfirmsTheAddressThenReceivesThePost() {
        Staff founder = staff(signUp(FOUNDER));
        var invitation = team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.SERVICE_CLIENT, MEMBRE);

        // As the app does: address and password, no code.
        Person paul;
        try (SessionGrant grant = emails.register(PAUL, PASSWORD, client)) { paul = new Person(grant.token().clone(), grant.accountId()); }
        assertAdmin(AdminException.Code.EMAIL_NOT_VERIFIED, () -> admin.open(paul.token, client, "123456"),
                "the administration asks to confirm the address, not « no right »");
        assertAdmin(AdminException.Code.EMAIL_NOT_VERIFIED, () -> admin.enroll(paul.token, client), "the QR code too");
        assertEquals(Map.of(), grants(paul.account), "nothing is given to an unverified address");
        assertEquals("pending", jdbc.queryForObject("SELECT state FROM admin_invitation WHERE gate_hash=? AND id=?", String.class, gate,
                invitation.invitationId().toString()), "the invitation waits for the confirmation");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM admin_totp WHERE gate_hash=? AND account_id=?", Integer.class, gate,
                paul.account.toString()), "no authenticator before the right");

        // An account with a verified address and no invitation keeps the plain refusal (no hint of any invitation).
        Person amina = signUp(AMINA);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.open(amina.token, client, "123456"));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.enroll(amina.token, client));
        // An unverified address without invitation is told to confirm it too, then gets the plain refusal: the answer
        // never says whether an invitation exists.
        Person bruno;
        try (SessionGrant grant = emails.register(BRUNO, PASSWORD, client)) { bruno = new Person(grant.token().clone(), grant.accountId()); }
        assertAdmin(AdminException.Code.EMAIL_NOT_VERIFIED, () -> admin.open(bruno.token, client, "123456"));

        // « Confirmer mon adresse » in the administration: the code of « Mot de passe oublié », the same password kept.
        UUID reset = emails.startReset(PAUL, client);
        Person confirmed;
        try (SessionGrant grant = emails.confirmReset(reset, mailbox.code(), PASSWORD, client)) {
            confirmed = new Person(grant.token().clone(), grant.accountId());
        }
        assertEquals(paul.account, confirmed.account);
        assertAdmin(AdminException.Code.ENROLLMENT_REQUIRED, () -> admin.open(confirmed.token, client, "123456"),
                "the post is given once the address is confirmed; the second factor stays mandatory");
        assertEquals(Map.of("ASSISTANCE", "POST_SERVICE_CLIENT"), grants(paul.account));
        assertEquals("accepted", jdbc.queryForObject("SELECT state FROM admin_invitation WHERE gate_hash=? AND id=?", String.class, gate,
                invitation.invitationId().toString()));
        Staff member = staff(confirmed);
        assertEquals(Set.of(AdminFunction.ASSISTANCE), Set.copyOf(admin.authenticate(member.person.token, client, member.adminToken).functions()));
    }

    /** Founder, 5 December 2026 (« Vous, puis le chef examinateur »): examiners read identity papers and licences. */
    @Test void examinersAreAppointedByTheSuperAdministratorThenByTheChiefExaminerOnly() {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.RH, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.RH, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, BRUNO, StaffPost.SUPPLEANT, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, BLAISE, StaffPost.SERVICE_CLIENT, MEMBRE);
        Staff paul = staff(signUp(PAUL)), amina = staff(signUp(AMINA)), bruno = staff(signUp(BRUNO)), blaise = staff(signUp(BLAISE));

        // Neither human resources (chief or member) nor the deputy give the post, at any level, nor offer it.
        for (Staff refused : List.of(paul, amina, bruno)) {
            for (StaffPost.Level level : StaffPost.Level.values()) {
                assertAdmin(AdminException.Code.POST_NOT_ALLOWED, () -> team.invite(refused.person.token, client, refused.adminToken, CARINE,
                        StaffPost.EXAMINATEUR, level), "invite an examiner " + level);
            }
            assertAdmin(AdminException.Code.POST_NOT_ALLOWED, () -> team.changePost(refused.person.token, client, refused.adminToken,
                    blaise.person.account, StaffPost.EXAMINATEUR, MEMBRE), "move someone to examiner");
            assertTrue(team.team(refused.person.token, client, refused.adminToken).assignable().stream()
                    .noneMatch(post -> "EXAMINATEUR".equals(post.post())), "the post is not offered");
        }
        assertEquals(Map.of("ASSISTANCE", "POST_SERVICE_CLIENT"), grants(blaise.person.account), "nothing changed");

        // The super administrator appoints the chief examiner, who recruits examiners at the member level only.
        team.invite(founder.person.token, client, founder.adminToken, CARINE, StaffPost.EXAMINATEUR, CHEF);
        Staff carine = staff(signUp(CARINE));
        assertEquals(Map.of("ADMISSION", "POST_EXAMINATEUR", "TEAM", "POST_EXAMINATEUR"), grants(carine.person.account));
        assertEquals(List.of(new AdminTeam.Assignable("EXAMINATEUR", "MEMBRE", StaffPost.EXAMINATEUR.label())),
                team.team(carine.person.token, client, carine.adminToken).assignable());
        assertAdmin(AdminException.Code.POST_NOT_ALLOWED, () -> team.invite(carine.person.token, client, carine.adminToken, ESTELLE,
                StaffPost.EXAMINATEUR, CHEF), "never another chief examiner");
        assertAdmin(AdminException.Code.POST_NOT_ALLOWED, () -> team.invite(carine.person.token, client, carine.adminToken, ESTELLE,
                StaffPost.SERVICE_CLIENT, MEMBRE), "only his own service");
        team.invite(carine.person.token, client, carine.adminToken, DENIS, StaffPost.EXAMINATEUR, MEMBRE);
        Staff denis = staff(signUp(DENIS));
        assertEquals(Map.of("ADMISSION", "POST_EXAMINATEUR"), grants(denis.person.account));
        assertEquals(carine.person.account.toString(), jdbc.queryForObject("SELECT granted_by FROM admin_grant WHERE gate_hash=? AND account_id=?",
                String.class, gate, denis.person.account.toString()), "granted in the chief examiner's name");
        assertAdmin(AdminException.Code.POST_NOT_ALLOWED, () -> team.changePost(carine.person.token, client, carine.adminToken,
                denis.person.account, StaffPost.EXAMINATEUR, CHEF), "a chief examiner promotes nobody to chief");

        // Human resources and the deputy see the examiners, but can neither move nor remove them, nor cancel their invitations.
        var pending = team.invite(carine.person.token, client, carine.adminToken, ESTELLE, StaffPost.EXAMINATEUR, MEMBRE);
        for (Staff refused : List.of(paul, amina, bruno)) {
            assertAdmin(AdminException.Code.POST_NOT_ALLOWED, () -> team.changePost(refused.person.token, client, refused.adminToken,
                    denis.person.account, StaffPost.SERVICE_CLIENT, MEMBRE), "move an examiner away");
            assertAdmin(AdminException.Code.POST_NOT_ALLOWED, () -> team.remove(refused.person.token, client, refused.adminToken,
                    denis.person.account), "remove an examiner");
            assertAdmin(AdminException.Code.NOT_FOUND, () -> team.cancel(refused.person.token, client, refused.adminToken,
                    pending.invitationId()), "cancel an examiner's invitation");
        }
        var hrView = team.team(paul.person.token, client, paul.adminToken);
        assertTrue(hrView.members().stream().anyMatch(member -> member.accountId().equals(denis.person.account) && !member.manageable()));
        assertTrue(hrView.invitations().stream().anyMatch(view -> view.invitationId().equals(pending.invitationId()) && !view.cancellable()));
        assertEquals(Map.of("ADMISSION", "POST_EXAMINATEUR"), grants(denis.person.account), "examiners appointed stay as they are");

        // An examiner invitation sent by human resources before the decision gives nothing when it is accepted.
        var old = team.invite(paul.person.token, client, paul.adminToken, YANNICK, StaffPost.SERVICE_CLIENT, MEMBRE);
        jdbc.update("UPDATE admin_invitation SET post='EXAMINATEUR' WHERE gate_hash=? AND id=?", gate, old.invitationId().toString());
        Person yannick = signUp(YANNICK);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.enroll(yannick.token, client));
        assertEquals("INVITER_RIGHTS", jdbc.queryForObject("SELECT closed_by FROM admin_invitation WHERE gate_hash=? AND id=?", String.class, gate,
                old.invitationId().toString()));
        assertEquals(Map.of(), grants(yannick.account));

        // The chief examiner removes his member; the super administrator may do everything with the post.
        team.remove(carine.person.token, client, carine.adminToken, denis.person.account);
        assertEquals(Map.of(), grants(denis.person.account));
        team.changePost(founder.person.token, client, founder.adminToken, carine.person.account, StaffPost.EXAMINATEUR, MEMBRE);
        assertEquals(Map.of("ADMISSION", "POST_EXAMINATEUR"), grants(carine.person.account));
        team.changePost(founder.person.token, client, founder.adminToken, blaise.person.account, StaffPost.EXAMINATEUR, CHEF);
        assertEquals(Map.of("ADMISSION", "POST_EXAMINATEUR", "TEAM", "POST_EXAMINATEUR"), grants(blaise.person.account));
        team.remove(founder.person.token, client, founder.adminToken, blaise.person.account);
        assertEquals(Map.of(), grants(blaise.person.account));
    }

    @Test void expiryFailedEmailsLimitsAndTheSuperAdministratorFunctions() {
        Person founderAccount = signUp(FOUNDER);
        Staff founder = staff(founderAccount);

        var broken = new AdminTeam(admin, message -> { throw new IllegalStateException("EMAIL_NOT_SENT"); });
        assertAdmin(AdminException.Code.SERVICE_UNAVAILABLE, () -> broken.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.RH, MEMBRE));
        assertEquals("EMAIL_FAILED", jdbc.queryForObject("SELECT closed_by FROM admin_invitation WHERE gate_hash=? AND state='cancelled'", String.class, gate),
                "an invitation nobody received does not stay open");
        assertAdmin(AdminException.Code.SERVICE_UNAVAILABLE, () -> new AdminTeam(admin, null).invite(founder.person.token, client, founder.adminToken,
                AMINA, StaffPost.RH, MEMBRE));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM admin_invitation WHERE gate_hash=?", Integer.class, gate));
        assertNotNull(team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.RH, MEMBRE), "the address can be invited again");

        // Inviting, cancelling and inviting again does not flood one address: two invitations a day at most.
        var first = team.invite(founder.person.token, client, founder.adminToken, BRUNO, StaffPost.DESIGNER, MEMBRE);
        team.cancel(founder.person.token, client, founder.adminToken, first.invitationId());
        var second = team.invite(founder.person.token, client, founder.adminToken, BRUNO, StaffPost.DESIGNER, MEMBRE);
        team.cancel(founder.person.token, client, founder.adminToken, second.invitationId());
        assertAdmin(AdminException.Code.TOO_MANY_INVITATIONS, () -> team.invite(founder.person.token, client, founder.adminToken, BRUNO,
                StaffPost.DESIGNER, MEMBRE));

        // Seven days, then the invitation is worth nothing.
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.MARKETING, MEMBRE);
        clock.advance(Duration.ofDays(8).toSeconds());
        Person paul = signUp(PAUL);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.enroll(paul.token, client));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND account_id=?", Integer.class, gate, paul.account.toString()));
        assertEquals("expired", jdbc.queryForObject("SELECT state FROM admin_invitation WHERE gate_hash=? AND email_mac=(SELECT email_lookup_mac FROM identity_account WHERE gate_hash=? AND id=?)",
                String.class, gate, gate, paul.account.toString()));

        // Twenty invitations per person and per day.
        Person again = signIn(FOUNDER);
        char[] adminToken = reopen(again, founder.secret);
        for (int i = 0; i < AdminTeam.DAILY_INVITATIONS; i++) {
            team.invite(again.token, client, adminToken, "equipe.douala" + i + "@gmail.com", StaffPost.DESIGNER, MEMBRE);
        }
        assertAdmin(AdminException.Code.TOO_MANY_INVITATIONS, () -> team.invite(again.token, client, adminToken, BRUNO, StaffPost.DESIGNER, MEMBRE));
        int sent = mailbox.sent.size();
        assertAdmin(AdminException.Code.TOO_MANY_INVITATIONS, () -> team.invite(again.token, client, adminToken, BRUNO, StaffPost.DESIGNER, MEMBRE));
        assertEquals(sent, mailbox.sent.size(), "a refused invitation sends nothing");

        // A function taken from the super administrator by hand comes back at the next sign-in.
        jdbc.update("UPDATE admin_grant SET revoked_at=?,revoked_by=?,revoke_reason='MAINTENANCE' WHERE gate_hash=? AND account_id=? AND admin_function='MEDIA' AND revoked_at IS NULL",
                LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), founderAccount.account.toString(), gate, founderAccount.account.toString());
        assertFalse(admin.authenticate(again.token, client, adminToken).functions().contains(AdminFunction.MEDIA));
        char[] next = reopen(again, founder.secret);
        assertTrue(admin.authenticate(again.token, client, next).functions().containsAll(AdminFunction.OFFICE));
        assertEquals("SUPER_ADMIN_ALL", jdbc.queryForObject("SELECT reason_code FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='MEDIA' AND revoked_at IS NULL",
                String.class, gate, founderAccount.account.toString()));
    }

    /**
     * Founder, 30 December 2026, about his deputy: « il peut donner des acces à d'autres et en retirer aussi juste qu'il
     * peut pas me toucher ».
     */
    @Test void theDeputyGivesAndTakesBackAccessesButNeverTouchesTheFounder() {
        byte[] seal = new byte[32]; new SecureRandom().nextBytes(seal);
        // The posts and the accesses are sealed, as on the real server.
        com.waka.finance.LedgerGuard.open(jdbc, new DataSourceTransactionManager(jdbc.getDataSource()), gate, seal, clock);
        Staff founder = staff(signUp(FOUNDER));
        Staff carine = member(founder, CARINE, StaffPost.SUPPLEANT, CHEF), blaise = member(founder, BLAISE, StaffPost.SUPPLEANT, CHEF);
        Staff paul = member(founder, PAUL, StaffPost.SERVICE_CLIENT, CHEF), amina = member(founder, AMINA, StaffPost.EXAMINATEUR, MEMBRE);
        UUID founderId = founder.person.account, carineId = carine.person.account, paulId = paul.person.account;

        // What each one may give: the deputy, the accesses he holds; « Équipe » comes with a post; the others, nothing.
        take(founder, grantOf(carineId, "FINANCE"));
        assertEquals(java.util.EnumSet.complementOf(java.util.EnumSet.of(AdminFunction.HABILITATIONS, AdminFunction.TEAM, AdminFunction.FINANCE, AdminFunction.PROSPECTION)), giveable(carine));
        assertEquals(AdminFunction.OFFICE.size() - 1, giveable(founder).size());
        assertFalse(giveable(founder).contains(AdminFunction.HABILITATIONS));
        assertEquals(Set.of(), giveable(paul));
        assertEquals(Set.of(), giveable(amina));

        // The list: everyone but the founder, whose accesses are nobody's business.
        var seen = admin.grants(carine.person.token, client, carine.adminToken);
        assertTrue(seen.stream().anyMatch(one -> one.accountId().equals(paulId)));
        assertTrue(seen.stream().noneMatch(one -> one.accountId().equals(founderId)), "nothing of the founder is listed");
        assertTrue(admin.grants(founder.person.token, client, founder.adminToken).stream().anyMatch(one -> one.accountId().equals(founderId)));

        // Gives: it opens at once, in the deputy's name, and the journal says by which right.
        var given = give(carine, paulId, AdminFunction.PRIVACY);
        assertEquals(carineId.toString(), given.grantedBy());
        assertTrue(admin.authenticate(paul.person.token, client, paul.adminToken).functions().contains(AdminFunction.PRIVACY));
        assertTrue(give(carine, paulId, AdminFunction.PRIVACY).idempotentReplay(), "the same access again changes nothing");
        assertEquals("TEAM", jdbc.queryForObject("SELECT actor_scope FROM audit_event WHERE event_type='ADMIN_GRANT' AND object_ref=? AND actor_ref=?",
                String.class, given.grantId().toString(), carineId.toString()));

        // Never an access he does not hold, nor « Équipe », nor the super administrator's.
        assertAdmin(AdminException.Code.POST_NOT_ALLOWED, () -> give(carine, paulId, AdminFunction.FINANCE));
        assertAdmin(AdminException.Code.POST_NOT_ALLOWED, () -> give(carine, amina.person.account, AdminFunction.TEAM));
        assertAdmin(AdminException.Code.SUPER_ADMIN_ONLY, () -> give(carine, paulId, AdminFunction.HABILITATIONS));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> admin.grant(carine.person.token, client, carine.adminToken, paulId,
                AdminFunction.PRIVACY, "SUPER_ADMIN_ALL"));
        assertAdmin(AdminException.Code.NOT_FOUND, () -> give(carine, UUID.randomUUID(), AdminFunction.PRIVACY));
        give(founder, carineId, AdminFunction.FINANCE);
        assertTrue(giveable(carine).contains(AdminFunction.FINANCE));
        var finance = give(carine, paulId, AdminFunction.FINANCE);

        // Never oneself, never the other deputy.
        assertAdmin(AdminException.Code.SELF_GRANT_FORBIDDEN, () -> give(carine, carineId, AdminFunction.PRIVACY));
        for (UUID own : active(carineId)) assertAdmin(AdminException.Code.SELF_GRANT_FORBIDDEN, () -> take(carine, own));
        assertAdmin(AdminException.Code.POST_NOT_ALLOWED, () -> give(carine, blaise.person.account, AdminFunction.FINANCE));
        for (UUID other : active(blaise.person.account)) assertAdmin(AdminException.Code.POST_NOT_ALLOWED, () -> take(carine, other));

        // Never the founder: every one of his accesses is refused, and stays.
        assertAdmin(AdminException.Code.SUPER_ADMIN_ONLY, () -> give(carine, founderId, AdminFunction.PRIVACY));
        List<UUID> his = active(founderId);
        assertEquals(AdminFunction.OFFICE.size(), his.size());
        for (UUID one : his) assertAdmin(AdminException.Code.SUPER_ADMIN_ONLY, () -> take(carine, one));
        assertAdmin(AdminException.Code.SUPER_ADMIN_ONLY, () -> team.remove(carine.person.token, client, carine.adminToken, founderId));
        assertAdmin(AdminException.Code.SUPER_ADMIN_ONLY, () -> team.changePost(carine.person.token, client, carine.adminToken, founderId, StaffPost.DESIGNER, MEMBRE));
        assertEquals(his, active(founderId));
        assertEquals(AdminFunction.OFFICE.size(), admin.authenticate(founder.person.token, client, founder.adminToken).functions().size());

        // Takes back: what he gave, and what came with a post.
        assertEquals(carineId.toString(), take(carine, given.grantId()).revokedBy());
        for (UUID post : active(amina.person.account)) take(carine, post);
        assertEquals(Map.of(), grants(amina.person.account));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.authenticate(amina.person.token, client, amina.adminToken));

        // A chief who holds almost everything still gives nothing, even with a post written by hand in the database.
        for (AdminFunction function : AdminFunction.OFFICE) {
            if (function != AdminFunction.HABILITATIONS) give(founder, paulId, function);
        }
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> give(paul, carineId, AdminFunction.PRIVACY));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> take(paul, active(carineId).getFirst()));
        jdbc.update("UPDATE admin_staff_post SET post='SUPPLEANT',post_level='CHEF' WHERE gate_hash=? AND account_id=?", gate, paulId.toString());
        assertEquals(Set.of(), giveable(paul), "a post without the server's seal opens nothing");
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.grants(paul.person.token, client, paul.adminToken));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> give(paul, blaise.person.account, AdminFunction.FINANCE));

        // The founder keeps the last word: he takes back what the deputy gave, then « Équipe », and the deputy gives no more.
        assertNotNull(take(founder, finance.grantId()).revokedAt());
        UUID team = UUID.fromString(jdbc.queryForObject("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='TEAM' AND revoked_at IS NULL",
                String.class, gate, carineId.toString()));
        take(founder, team);
        assertEquals(Set.of(), giveable(carine));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> give(carine, paulId, AdminFunction.PRIVACY));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.grants(carine.person.token, client, carine.adminToken));
    }

    /**
     * Founder, 30 December 2026: « il n'a toujours pas tout les acces […] donnes lui les acces deja ». A deputy named before the
     * new accesses existed receives them at his next opening, once; what the founder took back stays taken back.
     */
    @Test void aDeputyNamedEarlierReceivesTheNewAccessesOnceAndWhatWasTakenBackStaysSo() {
        byte[] seal = new byte[32]; new SecureRandom().nextBytes(seal);
        com.waka.finance.LedgerGuard.open(jdbc, new DataSourceTransactionManager(jdbc.getDataSource()), gate, seal, clock);
        Set<AdminFunction> all = java.util.EnumSet.complementOf(java.util.EnumSet.of(AdminFunction.HABILITATIONS, AdminFunction.PROSPECTION));
        Staff founder = staff(signUp(FOUNDER));
        Staff carine = member(founder, CARINE, StaffPost.SUPPLEANT, CHEF), paul = member(founder, PAUL, StaffPost.SERVICE_CLIENT, CHEF);
        UUID carineId = carine.person.account, paulId = paul.person.account;
        assertEquals(all, functions(carine), "named today: everything at once");

        // Named before: the rows of the six new accesses do not exist, and the founder had taken « Médiathèque » back.
        String added = "'CONTROLS','LIVE_RIDES','SETTINGS','MAPS','FOUNDER_NOTES','DIRECTION'";
        take(founder, grantOf(carineId, "MEDIA"));
        jdbc.update("DELETE FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function IN (" + added + ")", gate, carineId.toString());
        Set<AdminFunction> now = java.util.EnumSet.copyOf(all);
        now.remove(AdminFunction.MEDIA);
        carine = again(carine);
        assertEquals(now, functions(carine), "the new ones arrive, the one taken back does not return");
        assertEquals(6, jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND account_id=? AND reason_code='POST_SUPPLEANT' AND granted_by=? "
                + "AND revoked_at IS NULL AND admin_function IN (" + added + ")", Integer.class, gate, carineId.toString(), founder.person.account.toString()),
                "with the post, in the name of the one who named the deputy");
        String written = "SELECT COUNT(*) FROM audit_event WHERE event_type='ADMIN_POST_COMPLETED' AND object_ref=?";
        assertEquals(1, jdbc.queryForObject(written, Integer.class, carineId.toString()));

        // One taken back later stays taken back, at the sign-in and on a trusted device; nothing is written again.
        take(founder, grantOf(carineId, "CONTROLS"));
        now.remove(AdminFunction.CONTROLS);
        carine = again(carine);
        assertEquals(now, functions(carine));
        char[] device = admin.trustDevice(carine.person.token, client, carine.adminToken, "Chrome/140");
        jdbc.update("DELETE FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='MAPS'", gate, carineId.toString());
        clock.advance(3600);
        try (var resumed = admin.resume(device, UUID.randomUUID().toString())) {
            assertEquals(now, Set.copyOf(resumed.admin().context().functions()), "a trusted device too");
        }
        assertEquals(2, jdbc.queryForObject(written, Integer.class, carineId.toString()));

        Staff boss = again(founder);
        // Never the founder's own right, which nobody gives.
        assertAdmin(AdminException.Code.SUPER_ADMIN_ONLY, () -> give(boss, carineId, AdminFunction.HABILITATIONS));

        // A post written by hand in the database completes nothing.
        jdbc.update("UPDATE admin_staff_post SET post='SUPPLEANT',post_level='CHEF' WHERE gate_hash=? AND account_id=?", gate, paulId.toString());
        paul = again(paul);
        assertEquals(Set.of(AdminFunction.ASSISTANCE, AdminFunction.TEAM), functions(paul));

        // « Équipe » taken back: the founder is closing the post, nothing more arrives.
        take(boss, grantOf(carineId, "TEAM"));
        jdbc.update("DELETE FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='MAPS'", gate, carineId.toString());
        carine = again(carine);
        assertFalse(functions(carine).contains(AdminFunction.MAPS));

        // Another post: what came with this one goes with it.
        team.changePost(boss.person.token, client, boss.adminToken, carineId, StaffPost.DESIGNER, MEMBRE);
        assertEquals(Set.of(AdminFunction.MEDIA), functions(again(carine)));
    }

    /** Independent review of K106, 30 December 2026: what a change of post took away is not what the founder took back. */
    @Test void aDeputyWhoCameFromAnotherPostMissesNothingAndALineReopenedByHandGivesNothing() {
        byte[] seal = new byte[32]; new SecureRandom().nextBytes(seal);
        com.waka.finance.LedgerGuard.open(jdbc, new DataSourceTransactionManager(jdbc.getDataSource()), gate, seal, clock);
        Staff founder = staff(signUp(FOUNDER));
        Staff carine = member(founder, CARINE, StaffPost.MARKETING, CHEF), paul = member(founder, PAUL, StaffPost.SERVICE_CLIENT, CHEF);
        Staff blaise = member(founder, BLAISE, StaffPost.SERVICE_CLIENT, MEMBRE);
        UUID carineId = carine.person.account, blaiseId = blaise.person.account;
        Set<AdminFunction> all = java.util.EnumSet.complementOf(java.util.EnumSet.of(AdminFunction.HABILITATIONS, AdminFunction.PROSPECTION));

        // As the former version did: the right of the old post ended at the very instant of the new one.
        team.changePost(founder.person.token, client, founder.adminToken, carineId, StaffPost.SUPPLEANT, CHEF);
        assertEquals(1, jdbc.update("UPDATE admin_grant g JOIN admin_staff_post p ON p.gate_hash=g.gate_hash AND p.account_id=g.account_id "
                + "SET g.revoked_at=p.assigned_at,g.revoked_by=p.assigned_by,g.revoke_reason='TEAM_POST_CHANGE' WHERE g.gate_hash=? AND g.account_id=? "
                + "AND g.admin_function='PROMOTIONS' AND g.revoked_at IS NULL", gate, carineId.toString()));
        carine = again(carine);
        assertEquals(all, functions(carine), "nothing is missing to somebody who came from another post");

        // Taken back by the founder, then reopened by hand in the database: worth nothing, and never made good again.
        UUID maps = grantOf(carineId, "MAPS");
        take(founder, maps);
        jdbc.update("UPDATE admin_grant SET revoked_at=NULL,revoked_by=NULL,revoke_reason=NULL WHERE gate_hash=? AND id=?", gate, maps.toString());
        assertFalse(functions(again(carine)).contains(AdminFunction.MAPS));
        assertEquals(List.of(maps), jdbc.query("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='MAPS'",
                (rs, n) -> UUID.fromString(rs.getString(1)), gate, carineId.toString()), "no new line replaces it");

        // The mailbox lent by a chief ends with the old post, the one of the deputy's post begins at once.
        Instant lent = clock.instant();
        new org.springframework.transaction.support.TransactionTemplate(new DataSourceTransactionManager(jdbc.getDataSource())).executeWithoutResult(tx ->
                admin.insertGrant(UUID.randomUUID().toString(), blaiseId.toString(), AdminFunction.SUPPORT_MAIL, paul.person.account.toString(),
                        SupportMailbox.CHIEF_REASON, lent));
        clock.advance(5);
        Staff boss = again(founder);
        team.changePost(boss.person.token, client, boss.adminToken, blaiseId, StaffPost.SUPPLEANT, CHEF);
        assertEquals("POST_SUPPLEANT", jdbc.queryForObject("SELECT reason_code FROM admin_grant WHERE gate_hash=? AND id=?", String.class, gate,
                grantOf(blaiseId, "SUPPORT_MAIL").toString()));
        assertEquals(all, functions(again(blaise)));
    }

    /** K106: a private notebook opened by somebody else leaves a line; the founder's own readings do not. */
    @Test void theFoundersNotebookOpenedBySomebodyElseIsInTheJournal() {
        Staff founder = staff(signUp(FOUNDER));
        Staff carine = member(founder, CARINE, StaffPost.SUPPLEANT, CHEF);
        for (Staff reader : List.of(founder, carine)) {
            admin.withAdmin(reader.person.token, client, reader.adminToken, AdminFunction.FOUNDER_NOTES, (session, context) -> {
                admin.founderNotesRead(context);
                return Boolean.TRUE;
            }, code -> Boolean.FALSE);
        }
        assertEquals(List.of(carine.person.account + "|FOUNDER_NOTES"), jdbc.queryForList("SELECT CONCAT(actor_ref,'|',actor_scope) FROM audit_event "
                + "WHERE event_type='FOUNDER_NOTES_READ' AND actor_ref IN (?,?)", String.class, founder.person.account.toString(), carine.person.account.toString()));
    }

    /** Independent review, 30 December 2026: an access still open never leaves the founder's page, however many came and went after it. */
    @Test void anOpenAccessNeverLeavesTheListAndThePowerFollowsThePost() {
        Staff founder = staff(signUp(FOUNDER));
        Staff carine = member(founder, CARINE, StaffPost.SUPPLEANT, CHEF), paul = member(founder, PAUL, StaffPost.SERVICE_CLIENT, CHEF);
        Staff blaise = member(founder, BLAISE, StaffPost.RH, CHEF);
        UUID paulId = paul.person.account;
        UUID kept = give(carine, paulId, AdminFunction.PRIVACY).grantId();
        for (int i = 1; i <= 230; i++) {
            LocalDateTime at = LocalDateTime.ofInstant(clock.instant().plusSeconds(i), java.time.ZoneOffset.UTC);
            jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code,revoked_at,revoked_by,revoke_reason) "
                    + "VALUES (?,?,?,'MEDIA',?,?,'NOUVELLE_MISSION',?,?,'FIN_DE_MISSION')", gate, UUID.randomUUID().toString(), paulId.toString(), at,
                    carine.person.account.toString(), at, carine.person.account.toString());
        }
        for (Staff reader : List.of(founder, carine)) {
            var seen = admin.grants(reader.person.token, client, reader.adminToken);
            assertTrue(seen.stream().anyMatch(one -> one.grantId().equals(kept) && one.revokedAt() == null), "still open: always listed");
            assertEquals(200, seen.size(), "the closed ones give way");
        }

        // The reasons the server writes itself (a post, a departure) are not typed by hand: the founder would not be told.
        for (String reserved : List.of("TEAM_REMOVAL", "TEAM_X", "POST_RH", "SUPER_ADMIN_ALL")) {
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> admin.revoke(carine.person.token, client, carine.adminToken, kept, reserved));
        }
        assertTrue(admin.grants(founder.person.token, client, founder.adminToken).stream().anyMatch(one -> one.grantId().equals(kept) && one.revokedAt() == null));

        // Human resources see the whole team and give nothing.
        assertEquals(Set.of(), giveable(blaise));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> give(blaise, paulId, AdminFunction.PRIVACY));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> take(blaise, kept));
        // A super administrator's row without the server's seal opens nothing, but protects the account: a doubt is never decided against him.
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,'HABILITATIONS',?,'main','A_LA_MAIN')",
                gate, UUID.randomUUID().toString(), paulId.toString(), LocalDateTime.ofInstant(clock.instant(), java.time.ZoneOffset.UTC));
        assertAdmin(AdminException.Code.SUPER_ADMIN_ONLY, () -> give(carine, paulId, AdminFunction.AUDIT));
        assertAdmin(AdminException.Code.SUPER_ADMIN_ONLY, () -> take(carine, kept));

        // Another post, and the power is gone at once.
        team.changePost(founder.person.token, client, founder.adminToken, carine.person.account, StaffPost.SERVICE_CLIENT, CHEF);
        Staff after = new Staff(carine.person, carine.secret, reopen(carine.person, carine.secret));
        assertEquals(Set.of(), giveable(after));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> give(after, blaise.person.account, AdminFunction.ASSISTANCE));
    }

    // ---- Helpers ----

    private Staff member(Staff founder, String email, StaffPost post, StaffPost.Level level) {
        team.invite(founder.person.token, client, founder.adminToken, email, post, level);
        return staff(signUp(email));
    }
    private Set<AdminFunction> giveable(Staff who) { return Set.copyOf(admin.giveable(who.person.token, client, who.adminToken)); }
    private PersistentAdminService.GrantView give(Staff who, UUID to, AdminFunction function) {
        return admin.grant(who.person.token, client, who.adminToken, to, function, "NOUVELLE_MISSION");
    }
    private PersistentAdminService.GrantView take(Staff who, UUID grant) {
        return admin.revoke(who.person.token, client, who.adminToken, grant, "FIN_DE_MISSION");
    }
    private Set<AdminFunction> functions(Staff who) { return Set.copyOf(admin.authenticate(who.person.token, client, who.adminToken).functions()); }
    private Staff again(Staff who) { return new Staff(who.person, who.secret, reopen(who.person, who.secret)); }
    private UUID grantOf(UUID account, String function) {
        return UUID.fromString(jdbc.queryForObject("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function=? AND revoked_at IS NULL",
                String.class, gate, account.toString(), function));
    }
    private List<UUID> active(UUID account) {
        return jdbc.query("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL ORDER BY id",
                (rs, n) -> UUID.fromString(rs.getString(1)), gate, account.toString());
    }

    private Person signUp(String email) {
        UUID signup = emails.startSignup(email, PASSWORD, client);
        try (SessionGrant grant = emails.confirmSignup(signup, mailbox.code(), client)) { return new Person(grant.token().clone(), grant.accountId()); }
    }
    private Person signIn(String email) {
        try (SessionGrant grant = emails.signIn(email, PASSWORD, client)) { return new Person(grant.token().clone(), grant.accountId()); }
    }
    /** Enrolls the second factor, confirms it, then opens an administrative session, as the administration app does. */
    private Staff staff(Person person) {
        byte[] secret = decode(admin.enroll(person.token, client).secret());
        admin.confirmEnrollment(person.token, client, current(secret));
        return new Staff(person, secret, reopen(person, secret));
    }
    private char[] reopen(Person person, byte[] secret) {
        clock.advance(31);
        try (var grant = admin.open(person.token, client, current(secret))) { return grant.token(); }
    }
    /** Active grants of an account: function to reason. */
    private Map<String, String> grants(UUID account) {
        Map<String, String> grants = new TreeMap<>();
        jdbc.query("SELECT admin_function,reason_code FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL",
                rs -> { grants.put(rs.getString(1), rs.getString(2)); }, gate, account.toString());
        return grants;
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
    private static void assertAdmin(AdminException.Code code, Supplier<?> operation) { assertAdmin(code, operation, null); }
    private static void assertAdmin(AdminException.Code code, Supplier<?> operation, String why) {
        assertEquals(code, assertThrows(AdminException.class, operation::get, why).code(), why);
    }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }
    private static final class Mailbox implements EmailSender {
        final List<Message> sent = new ArrayList<>();
        @Override public synchronized void send(Message message) { sent.add(message); }
        synchronized Message last() { return sent.getLast(); }
        synchronized char[] code() {
            var matcher = CODE.matcher(last().text());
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

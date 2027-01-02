package com.waka.identity.admin;

import com.waka.finance.MoneySeals;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.referrals.PersistentReferralService;
import com.waka.referrals.ReferralBonuses;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K119 (founder, 1 January 2027: « les personnes en question n'auront pas de parrains si ils ont rejoins via le code de
 * prospection sauf avis contraire de ma part », « Personne par personne »): a sponsor given to somebody who has none, by the
 * founder and nobody else, with the sponsor's code. Never changed afterwards, like the one a person gives. The sponsor is paid
 * on the rides that come next, never on the ones before, and as long as for anybody: twelve months after the first one.
 */
public final class GivenSponsors {
    /** Who would become the sponsor, read before saying yes. */
    public record Sponsor(UUID accountId, String name) {
        @Override public String toString() { return "Sponsor[REDACTED]"; }
    }
    /**
     * Where somebody comes from, for the founder. {@code sponsor}: null without one; {@code given}: by him, not by the person.
     * {@code prospector}: the prospector whose code they gave, the whole name, null once that account is closed. {@code mayGive}: a
     * sponsor may still be given.
     */
    public record Origin(Sponsor sponsor, Instant sponsoredAt, boolean given, String prospector, Instant prospectedAt, boolean mayGive) {
        @Override public String toString() { return "Origin[REDACTED]"; }
    }
    private record Outcome<T>(T value, AdminException.Code refusal) { }
    private static final java.util.regex.Pattern ACCOUNT = java.util.regex.Pattern.compile("[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}");

    private final PersistentAdminService admin;
    private final PersistentProfileService profiles;
    private final JdbcTemplate jdbc;
    private final String gate;

    public GivenSponsors(PersistentAdminService admin, PersistentProfileService profiles) {
        this.admin = Objects.requireNonNull(admin);
        this.profiles = Objects.requireNonNull(profiles);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    /**
     * {@code chosen}: the sponsor's code, or the identifier of their account, found by name in « Personnes ». Who it is, and whether
     * they may sponsor this person: exactly what {@link #give} would answer. Changes nothing.
     */
    public Sponsor look(char[] token, String client, char[] adminToken, UUID account, String chosen) { return either(token, client, adminToken, account, chosen, false); }

    /** Gives the sponsor, for good. The same one again changes nothing and answers the same. */
    public Sponsor give(char[] token, String client, char[] adminToken, UUID account, String chosen) { return either(token, client, adminToken, account, chosen, true); }

    private Sponsor either(char[] token, String client, char[] adminToken, UUID account, String chosen, boolean give) {
        boolean byCode = chosen != null && PersistentReferralService.CODE.matcher(chosen).matches();
        if (account == null || !byCode && (chosen == null || !ACCOUNT.matcher(chosen).matches())) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        var outcome = admin.withAdmin(token, client, adminToken, AdminFunction.HABILITATIONS, (session, context) -> {
            String referee = account.toString();
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            // The order of ReferralBonuses: the referee's account first, the sponsor's at the end.
            var status = jdbc.queryForList("SELECT status FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, referee);
            if (status.isEmpty() || !List.of("ACTIVE", "DISABLED").contains(status.getFirst())) return refused(AdminException.Code.NOT_FOUND);
            var owners = byCode ? jdbc.queryForList("SELECT c.account_id FROM referral_code c JOIN identity_account a ON a.gate_hash=c.gate_hash AND a.id=c.account_id "
                    + "WHERE c.gate_hash=? AND c.code=? AND a.status='ACTIVE'", String.class, gate, chosen)
                    : jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE'", String.class, gate, chosen);
            if (owners.isEmpty()) return refused(AdminException.Code.SPONSOR_NOT_FOUND);
            String sponsor = owners.getFirst();
            var already = jdbc.queryForList("SELECT referrer_account_id FROM referral_link WHERE gate_hash=? AND account_id=? FOR UPDATE", String.class, gate, referee);
            if (!already.isEmpty() && (!give || !already.getFirst().equals(sponsor))) return refused(AdminException.Code.SPONSOR_ALREADY_SET);
            if (already.isEmpty()) {
                // Nobody sponsors themselves, nor the one who sponsors them.
                if (sponsor.equals(referee) || sponsors(referee, sponsor)) return refused(AdminException.Code.SPONSOR_NOT_POSSIBLE);
                Instant first = ReferralBonuses.firstService(jdbc, gate, referee);
                if (first != null && !now.isBefore(ReferralBonuses.windowEnd(first))) return refused(AdminException.Code.SPONSOR_TOO_LATE);
                // A ride already paid would bring a bonus that nobody earned.
                if (PersistentReferralService.serviceUnderway(jdbc, gate, referee)) return refused(AdminException.Code.SPONSOR_RIDE_UNDERWAY);
                if (give) {
                    var still = jdbc.queryForList("SELECT status FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, sponsor);
                    if (still.isEmpty() || !"ACTIVE".equals(still.getFirst())) return refused(AdminException.Code.SPONSOR_NOT_FOUND);
                    jdbc.update("INSERT INTO referral_link (gate_hash,account_id,referrer_account_id,linked_at,source) VALUES (?,?,?,?,'founder')",
                            gate, referee, sponsor, sql(now));
                    MoneySeals.seal(jdbc, gate, MoneySeals.Kind.REFERRER, referee);
                    admin.auditEvent(now, "SPONSOR_GIVEN", context.accountId().toString(), AdminFunction.HABILITATIONS.name(), "identity_account", referee,
                            "FOUNDER_CHOICE", context.adminSessionId().toString());
                }
            }
            return new Outcome<>(sponsor(sponsor), null);
        }, GivenSponsors::refused);
        if (outcome.refusal != null) throw new AdminException(outcome.refusal);
        return outcome.value;
    }
    private static Outcome<Sponsor> refused(AdminException.Code code) { return new Outcome<>(null, code); }

    /** For the founder's sheet of somebody; inside the caller's transaction. */
    Origin of(UUID account, Instant now) {
        String referee = account.toString();
        record Link(String sponsor, Instant at, boolean given) { }
        var links = jdbc.query("SELECT referrer_account_id,linked_at,source='founder' FROM referral_link WHERE gate_hash=? AND account_id=?",
                (rs, n) -> new Link(rs.getString(1), rs.getObject(2, LocalDateTime.class).toInstant(ZoneOffset.UTC), rs.getBoolean(3)), gate, referee);
        record Came(String id, String keyId, byte[] name, Instant at) { }
        var came = jdbc.query("SELECT c.id,c.key_id,c.name_cipher,l.linked_at FROM commercial_link l JOIN commercial c ON c.gate_hash=l.gate_hash AND c.id=l.commercial_id "
                + "WHERE l.gate_hash=? AND l.account_id=?", (rs, n) -> new Came(rs.getString(1), rs.getString(2), rs.getBytes(3),
                rs.getObject(4, LocalDateTime.class).toInstant(ZoneOffset.UTC)), gate, referee);
        Link link = links.isEmpty() ? null : links.getFirst();
        Came by = came.isEmpty() ? null : came.getFirst();
        Instant first = link == null ? ReferralBonuses.firstService(jdbc, gate, referee) : null;
        Integer open = jdbc.queryForObject("SELECT COUNT(*) FROM identity_account WHERE gate_hash=? AND id=? AND status IN ('ACTIVE','DISABLED')", Integer.class, gate, referee);
        return new Origin(link == null ? null : sponsor(link.sponsor), link == null ? null : link.at, link != null && link.given,
                by == null ? null : prospector(by.id, by.keyId, by.name), by == null ? null : by.at,
                link == null && open != null && open > 0 && (first == null || now.isBefore(ReferralBonuses.windowEnd(first))));
    }

    /** The whole name, as for the sponsor: the founder alone reads this. */
    private String prospector(String id, String keyId, byte[] name) {
        if (name.length == 0 || !admin.crypto().keyId().equals(keyId)) return null;
        return new String(admin.crypto().decrypt(name, Prospectors.aad(gate, id)), java.nio.charset.StandardCharsets.UTF_8);
    }
    private Sponsor sponsor(String account) {
        UUID id = UUID.fromString(account);
        return new Sponsor(id, profiles.namesForReading(List.of(id)).get(id));
    }
    private boolean sponsors(String sponsor, String referee) {
        Integer links = jdbc.queryForObject("SELECT COUNT(*) FROM referral_link WHERE gate_hash=? AND account_id=? AND referrer_account_id=?", Integer.class, gate, referee, sponsor);
        return links != null && links > 0;
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "GivenSponsors[REDACTED]"; }
}

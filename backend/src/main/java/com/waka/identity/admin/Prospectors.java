package com.waka.identity.admin;

import com.waka.finance.MoneySeals;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.referrals.PersistentReferralService;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.Collection;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K119 (founder, 1 January 2027: « le role de prospect qui doivent deja avoir un compte ouimoon »): whose prospecting code it is.
 * A code is a row of « commercial », as since K92; a prospector's carries his account, sealed by the server. Who may use it is
 * read from his post, never from that row: out of the team or on a break, his code counts nobody, and back in his post it
 * counts again, with the people he already had.
 */
public final class Prospectors {
    private static final int NAME_LENGTH = 80, WORD_LENGTH = 40;
    private final PersistentAdminService admin;
    private final PersistentProfileService profiles;
    private final JdbcTemplate jdbc;
    private final SecureRandom random;
    private final String gate;

    Prospectors(PersistentAdminService admin, PersistentProfileService profiles, SecureRandom random) {
        this.admin = Objects.requireNonNull(admin);
        this.profiles = Objects.requireNonNull(profiles);
        this.random = Objects.requireNonNull(random);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    // ---- Who is a prospector ----

    /** In the post, on a break or not: his own sponsor's code takes nobody (« Il ne prend plus personne »). */
    public static boolean inPost(JdbcTemplate jdbc, String gate, String account) { return post(jdbc, gate, account, false); }
    /**
     * In the post, at work, and his account open: his prospecting code counts people. His access says so, which a break and a
     * removal end with a seal: a break erased by hand in the database does not put his code back to work.
     */
    static boolean atWork(JdbcTemplate jdbc, String gate, String account) {
        return post(jdbc, gate, account, true) && !MoneySeals.standing(jdbc, gate, MoneySeals.Kind.GRANT, MoneySeals.Kind.GRANT_ENDED,
                jdbc.queryForList("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='PROSPECTION' AND revoked_at IS NULL",
                        String.class, gate, account)).isEmpty();
    }
    private static boolean post(JdbcTemplate jdbc, String gate, String account, boolean atWork) {
        Integer found = jdbc.queryForObject("SELECT COUNT(*) FROM admin_staff_post p JOIN identity_account a ON a.gate_hash=p.gate_hash AND a.id=p.account_id "
                + "WHERE p.gate_hash=? AND p.account_id=? AND p.post='PROSPECTEUR'" + (atWork ? " AND p.paused_at IS NULL AND a.status='ACTIVE'" : ""),
                Integer.class, gate, account);
        return found != null && found > 0 && MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.POST, account);
    }

    /**
     * « Serge N. »: enough to recognise somebody met in the street, not enough to look them up. A single word stays alone. Many
     * write their family name first, in capitals: « NGONO Denis » is « Denis N. ». Without capitals nothing tells which word is
     * which: « Ngono Denis » is « Ngono D. ». So the app promises a short name, never « the first name ». An address or a phone
     * number written in the name is left out; null when nothing else was written.
     */
    static String shortName(String full) {
        String[] words = java.util.Arrays.stream(full.split("[\\s\\p{Z}]+")).filter(word -> !word.isEmpty() && !contact(word)).toArray(String[]::new);
        if (words.length == 0) return null;
        int given = 0, family = words.length - 1;
        if (words.length > 1 && capitals(words[0])) {
            for (int i = 1; i < words.length && given == 0; i++) if (!capitals(words[i])) given = i;
            if (given > 0) family = 0;
        }
        String first = words[given].codePointCount(0, words[given].length()) <= WORD_LENGTH ? words[given]
                : words[given].substring(0, words[given].offsetByCodePoints(0, WORD_LENGTH)) + "…";
        return words.length == 1 ? first : first + " " + words[family].substring(0, words[family].offsetByCodePoints(0, 1)) + ".";
    }
    private static boolean contact(String word) {
        long digits = word.codePoints().filter(Character::isDigit).count();
        return word.indexOf('@') >= 0 || digits > 3 || digits > 0 && word.codePoints().noneMatch(Character::isLetter);
    }
    /** Written in capitals: at least two letters, so never the initial of somebody who wrote « S. Ndongo ». */
    private static boolean capitals(String word) { return word.codePoints().filter(Character::isLetter).count() > 1 && word.codePoints().noneMatch(Character::isLowerCase); }

    /** The names people wrote in their account; inside the caller's transaction. */
    Map<UUID, String> names(Collection<UUID> accounts) { return profiles.namesForReading(accounts); }
    private String name(String account) {
        String name = names(List.of(UUID.fromString(account))).get(UUID.fromString(account));
        if (name == null || name.isBlank()) return null;
        String clean = name.strip().replaceAll("\\s+", " ");
        return clean.codePointCount(0, clean.length()) <= NAME_LENGTH ? clean : clean.substring(0, clean.offsetByCodePoints(0, NAME_LENGTH)).strip();
    }

    // ---- His code ----

    /**
     * Whether this account may become a prospector, with a new code ({@code commercial} null) or with the one a commercial
     * already had; null when it may. Somebody who comes back finds his own code again.
     */
    AdminException.Code refusal(String account, UUID commercial, Instant now) {
        if (name(account) == null) return AdminException.Code.ACCOUNT_NAME_MISSING;
        if (commercial == null) return null;
        var owners = jdbc.query("SELECT account_id FROM commercial WHERE gate_hash=? AND id=?", (rs, n) -> new String[] { rs.getString(1) }, gate, commercial.toString());
        if (owners.isEmpty()) return AdminException.Code.NOT_FOUND;
        String owner = owners.getFirst()[0], own = codeOf(account);
        Integer promised = jdbc.queryForObject("SELECT COUNT(*) FROM admin_invitation WHERE gate_hash=? AND commercial_id=? AND state='pending' AND expires_at>?",
                Integer.class, gate, commercial.toString(), sql(now));
        return owner != null && !owner.equals(account) || own != null && !own.equals(commercial.toString()) || promised != null && promised > 0
                ? AdminException.Code.PROSPECTOR_CODE_TAKEN : null;
    }

    /** The row of this account's code, or null; only the one the server linked. */
    String codeOf(String account) {
        var rows = jdbc.queryForList("SELECT id FROM commercial WHERE gate_hash=? AND account_id=?", String.class, gate, account);
        return rows.isEmpty() || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PROSPECTOR, rows.getFirst()) ? null : rows.getFirst();
    }

    /**
     * He has just received the post: his former code works again, the commercial's becomes his, or a new one is drawn. False
     * when no code could be given: then the post is not given either.
     */
    boolean arrive(String account, String city, String commercial, String by, Instant now) {
        String own = codeOf(account);
        if (own != null) {
            String name = name(account);
            if (name == null) return false;
            // With the name of his account as it is today (a closing may have erased the former one), in the town asked for now.
            jdbc.update("UPDATE commercial SET active=1,updated_at=?,key_id=?,name_cipher=?,city=COALESCE(?,city) WHERE gate_hash=? AND id=?", sql(now),
                    admin.crypto().keyId(), admin.crypto().encrypt(name.getBytes(StandardCharsets.UTF_8), aad(gate, own)), city, gate, own);
            return true;
        }
        if (commercial != null) {
            if (jdbc.update("UPDATE commercial SET account_id=?,active=1,updated_at=? WHERE gate_hash=? AND id=? AND account_id IS NULL",
                    account, sql(now), gate, commercial) != 1) return false;
            MoneySeals.seal(jdbc, gate, MoneySeals.Kind.PROSPECTOR, commercial);
            admin.auditEvent(now, "COMMERCIAL_LINKED", by, "TEAM", "commercial", commercial, "PROSPECTOR_ACCOUNT", null);
            return true;
        }
        String name = name(account), code = name == null || city == null || !Commercials.CITIES.contains(city) ? null : freeCode();
        if (code == null) return false;
        String id = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO commercial (gate_hash,id,key_id,name_cipher,city,code,active,created_by,created_at,updated_at,account_id) VALUES (?,?,?,?,?,?,1,?,?,?,?)",
                gate, id, admin.crypto().keyId(), admin.crypto().encrypt(name.getBytes(StandardCharsets.UTF_8), aad(gate, id)), city, code, by, sql(now), sql(now), account);
        MoneySeals.seal(jdbc, gate, MoneySeals.Kind.PROSPECTOR, id);
        admin.auditEvent(now, "COMMERCIAL_CREATED", by, "TEAM", "commercial", id, "CITY_" + city, null);
        return true;
    }

    private String freeCode() {
        for (int attempt = 0; attempt < 5; attempt++) {
            var code = new StringBuilder(6);
            for (int i = 0; i < 6; i++) code.append(PersistentReferralService.ALPHABET.charAt(random.nextInt(PersistentReferralService.ALPHABET.length())));
            Integer taken = jdbc.queryForObject("SELECT COUNT(*) FROM commercial WHERE gate_hash=? AND code=?", Integer.class, gate, code.toString());
            if (taken != null && taken == 0) return code.toString();
        }
        return null;
    }
    static byte[] aad(String gate, String id) { return AdminCrypto.aad("waka-commercial-name-v1", gate, id); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "Prospectors[REDACTED]"; }
}

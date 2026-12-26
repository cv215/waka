package com.waka.identity.admission;

import com.waka.finance.MoneySeals;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.admin.StaffPost;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 16 December 2026: how far an examiner may approve an incomplete file. Always read from the server's own
 * tables, on every call; nothing the screen sends can raise it.
 * <ul>
 *   <li>{@code FOUNDER} (the super administrator alone): approves any file without a reason, even without identity or
 *   licence, and may read and decide his own;</li>
 *   <li>{@code CHIEF} (the deputy and the chief examiner): approve without a reason, but never without an accepted
 *   identity document and driving licence;</li>
 *   <li>{@code EXAMINER}: needs what is asked before the sending, as the founder set it ({@link DriverFileSteps}, K97,
 *   26 December 2026); the rest may come later, without a reason.</li>
 * </ul>
 */
enum ExaminerLevel {
    EXAMINER, CHIEF, FOUNDER;

    /** Written in admission_waiver for a vehicle document missing when a chief or the founder approved. */
    static final String WAIVER_REASON = "RESPONSIBLE_DECISION";
    private static final Set<String> IDENTITY = Set.of("IDENTITY"), LICENCE = Set.of("DRIVING_LICENCE"),
            BOTH = Set.of("IDENTITY", "DRIVING_LICENCE");
    /**
     * admission_waiver refuses identity and licence (V15), on purpose. An approval without them is the founder's own act:
     * it is carried by the decision itself, under one of these reasons, written by the server and refused in a request.
     */
    private static final Map<String, Set<String>> WITHOUT = Map.of("APPROVED_WITHOUT_IDENTITY", IDENTITY,
            "APPROVED_WITHOUT_LICENCE", LICENCE, "APPROVED_WITHOUT_ID_AND_LICENCE", BOTH);

    static boolean reserved(String reasonCode) { return WITHOUT.containsKey(reasonCode); }
    /** The person documents this decision did without; empty for every other reason. */
    static Set<String> personWaived(String reasonCode) { return reasonCode == null ? Set.of() : WITHOUT.getOrDefault(reasonCode, Set.of()); }
    static String reasonWithout(Set<String> personCodes) {
        return WITHOUT.entrySet().stream().filter(e -> e.getValue().equals(personCodes)).map(Map.Entry::getKey).findFirst().orElseThrow();
    }

    static ExaminerLevel of(JdbcTemplate jdbc, String gate, PersistentAdminService.AdminContext context) {
        if (context.allows(AdminFunction.HABILITATIONS)) return FOUNDER;
        var posts = jdbc.query("SELECT post,post_level FROM admin_staff_post WHERE gate_hash=? AND account_id=?",
                (rs, n) -> new Object[] { StaffPost.parse(rs.getString(1)), StaffPost.parseLevel(rs.getString(2)) },
                gate, context.accountId().toString());
        // A post raised by hand in the database raises nothing.
        if (posts.isEmpty() || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.POST, context.accountId().toString())) return EXAMINER;
        Object post = posts.getFirst()[0];
        return post == StaffPost.SUPPLEANT || (post == StaffPost.EXAMINATEUR && posts.getFirst()[1] == StaffPost.Level.CHEF) ? CHIEF : EXAMINER;
    }

    String wire() { return name().toLowerCase(Locale.ROOT); }
}

package com.waka.mobility.ride;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.admission.ContactNumbers;
import com.waka.identity.session.PersistentSessionService;
import com.waka.notifications.WhatsAppSender;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K118 (founder, 1 January 2027): the clients who do not say whether they arrived, a quarter of an hour after their ride. By
 * form, « À la main, puis automatique »: the assistance sees them and writes to each on WhatsApp; once Ouimoon has an account
 * there, the server writes first and the assistance only sees what it could not reach. Nothing here moves any money: the
 * ride is settled by {@link PersistentRideService#settleArrivals}, whoever writes or not.
 */
public final class SilentArrivals {
    /** What one day may cost, however many clients stay silent; raised in the server's environment only. */
    public static final int WRITTEN_PER_DAY = 100;
    private static final int LISTED = 100;
    /** Waiting, looked into, and its client not written to yet; {@code r} is the ride. */
    public static final String TO_WRITE_TO = PersistentRideService.SILENT + " AND r.arrival_checked_at IS NOT NULL AND r.arrival_contacted_at IS NULL";

    /**
     * {@code elsewhere}: the client's phone was {@code clientMetres} from the arrival, so the assistance will decide at {@code
     * answerBefore}; otherwise its place is unknown and the driver is paid then. {@code driverMetres}: where the driver ended
     * it, null when unknown. {@code contact}: whatsapp, phone or none, never the number itself. {@code contactedBy}: auto
     * (Ouimoon) or team. No name, no amount.
     */
    public record SilentRide(UUID rideId, Instant endedAt, Instant answerBefore, boolean elsewhere, Integer clientMetres, Integer driverMetres,
            boolean closedBySystem, String contact, Instant contactedAt, String contactedBy) { }
    private record Out<T>(T value, AdminException.Code refusal) { }

    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final ContactNumbers numbers;
    private final WhatsAppSender whatsapp;
    private final int perDay;
    private final String gate;

    public SilentArrivals(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc, ContactNumbers numbers,
            WhatsAppSender whatsapp, int perDay) {
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.numbers = Objects.requireNonNull(numbers);
        this.whatsapp = Objects.requireNonNull(whatsapp);
        if (perDay < 0 || perDay > 10_000) throw new IllegalArgumentException("INVALID_WHATSAPP_CONFIGURATION");
        this.perDay = perDay;
        if (!Objects.requireNonNull(sessions).usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("SILENT_ARRIVALS_MISMATCH");
        gate = sessions.identityGateHash();
    }

    /** That many messages in a row not accepted: WhatsApp does not answer, the rest of this round is left to the team. */
    static final int GIVE_UP_AFTER = 2;

    /**
     * ASSISTANCE: the rides that wait, the first to be settled first; never the agent's own, as client or as driver, and a
     * colleague's for the founder alone, who alone may open their number.
     */
    public List<SilentRide> waiting(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            String agent = context.accountId().toString();
            return new Out<>(jdbc.query("SELECT r.id,r.ended_at," + PersistentRideService.ANSWER_UNTIL + ",r.arrival_client_near IS NOT NULL,r.arrival_client_distance_m,"
                    + "r.arrival_distance_m,r.closed_by_system,(SELECT n.whatsapp FROM contact_number n WHERE n.gate_hash=r.gate_hash AND n.account_id=r.client_account_id),"
                    + "r.arrival_contacted_at,r.arrival_contacted_by FROM ride_reservation r WHERE r.gate_hash=? AND " + PersistentRideService.SILENT
                    + " AND r.arrival_checked_at IS NOT NULL AND r.client_account_id<>? AND r.driver_account_id<>?"
                    + (context.allows(AdminFunction.HABILITATIONS) ? "" : " AND NOT " + ContactNumbers.CLIENT_OF_THE_TEAM) + " ORDER BY 3,r.id LIMIT " + LISTED, (rs, n) -> {
                        Object reached = rs.getObject(8);
                        LocalDateTime written = rs.getObject(9, LocalDateTime.class);
                        return new SilentRide(UUID.fromString(rs.getString(1)), instant(rs.getObject(2, LocalDateTime.class)),
                                instant(rs.getObject(3, LocalDateTime.class)), rs.getBoolean(4), rs.getObject(5, Integer.class), rs.getObject(6, Integer.class),
                                rs.getBoolean(7), reached == null ? "none" : rs.getBoolean(8) ? "whatsapp" : "phone",
                                written == null ? null : instant(written), rs.getString(10));
                    }, gate, agent, agent), null);
        }, code -> new Out<List<SilentRide>>(null, code)));
    }

    /**
     * ASSISTANCE: the number of this ride's client, to write to or to call, only as long as the ride waits for them. Each
     * reading is counted and in the journal; the first one says to the rest of the team that somebody takes care of it.
     */
    public ContactNumbers.Shown contact(char[] token, String client, char[] adminToken, UUID rideId) {
        if (rideId == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            String agent = context.accountId().toString();
            var clients = jdbc.queryForList("SELECT r.client_account_id FROM ride_reservation r JOIN identity_account a ON a.gate_hash=r.gate_hash AND a.id=r.client_account_id "
                    + "AND a.status IN ('ACTIVE','DISABLED') WHERE r.gate_hash=? AND r.id=? AND " + PersistentRideService.SILENT
                    + " AND r.arrival_checked_at IS NOT NULL AND r.client_account_id<>? AND r.driver_account_id<>?", String.class, gate, rideId.toString(), agent, agent);
            if (clients.isEmpty()) return new Out<ContactNumbers.Shown>(null, AdminException.Code.NOT_FOUND);
            ContactNumbers.Shown shown;
            try { shown = numbers.ofSilentClientLocked(context, UUID.fromString(clients.getFirst()), session.serverTime()); }
            catch (AdminException refused) { return new Out<ContactNumbers.Shown>(null, refused.code()); }
            if (shown.number() != null) written(rideId, "team", session.serverTime());
            return new Out<>(shown, null);
        }, code -> new Out<ContactNumbers.Shown>(null, code)));
    }

    /**
     * The server writes to the clients just looked into, outside any transaction; how many messages WhatsApp accepted. Marked
     * before it leaves, so that none is paid twice; a message that could not leave is unmarked, and the team is told. Never on
     * the thread that pays the drivers: WhatsApp may take its time.
     */
    public int write(List<PersistentRideService.Checked> rides, Instant at) {
        if (whatsapp == WhatsAppSender.NONE || rides.isEmpty()) return 0;
        int accepted = 0, lost = 0;
        for (var ride : rides) {
            if (lost >= GIVE_UP_AFTER) break;
            Integer today = jdbc.queryForObject("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=? AND arrival_contacted_by='auto' AND arrival_contacted_at>?",
                    Integer.class, gate, sql(at.minus(Duration.ofDays(1))));
            if (today == null || today >= perDay) break;
            String number = numbers.whatsappOf(ride.client());
            if (number == null || !written(ride.ride(), "auto", at)) continue;
            if (whatsapp.askArrival(number)) {
                accepted++;
                lost = 0;
                continue;
            }
            lost++;
            jdbc.update("UPDATE ride_reservation SET arrival_contacted_at=NULL,arrival_contacted_by=NULL WHERE gate_hash=? AND id=? AND arrival_contacted_by='auto'",
                    gate, ride.ride().toString());
        }
        return accepted;
    }

    private boolean written(UUID ride, String by, Instant at) {
        return jdbc.update("UPDATE ride_reservation r SET r.arrival_contacted_at=?,r.arrival_contacted_by=? WHERE r.gate_hash=? AND r.id=? AND " + TO_WRITE_TO,
                sql(at), by, gate, ride.toString()) == 1;
    }

    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value.truncatedTo(ChronoUnit.MICROS), ZoneOffset.UTC); }
    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new AdminException(out.refusal);
        return out.value;
    }
    @Override public String toString() { return "SilentArrivals[REDACTED]"; }
}

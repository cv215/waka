package com.waka.notifications;

import com.waka.drivers.DriverAccessService;
import com.waka.geo.GeoPoint;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.session.PersistentSessionService;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.nio.charset.StandardCharsets;
import java.sql.Date;
import java.sql.Timestamp;
import java.text.Normalizer;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.time.format.TextStyle;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.Executor;
import java.util.concurrent.TimeUnit;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * Founder, 4 and 5 December 2026: « que l'app envoie les messages aux chauffeurs aux alentours lorsque le client fait
 * une annonce, pareil pour le mode covoiturage pour les voyages inter ville ».
 * <ul>
 *   <li><b>The driver chosen for a ride</b> is alerted at once, even with his phone locked; the alert is dropped after
 *   the 30 seconds he has to answer.</li>
 *   <li><b>Nobody online can take the client</b>: drivers who went offline within 3 km in the last 12 hours are invited to
 *   come online. Only their area to about 1 km is kept for that (their position is erased when they go offline), and
 *   each driver can turn it off. One call per search, 20 drivers at most, a driver at most once every 10 minutes and six
 *   times a day, a client at most three calls an hour. Nothing about the client is in the alert.</li>
 *   <li><b>An intercity request</b> (towns, day, seats) reaches the drivers who published that trip in the last 120 days,
 *   30 at most, a driver at most five such alerts a day; a voyage published later that answers it tells the client.
 *   The prices stay the driver's.</li>
 * </ul>
 * Alerts leave on separate threads (the ride alerts on their own, never behind the others), never inside a transaction
 * and never in the client's or driver's request time; one that waited past its life is not sent. Every alert shows its
 * reader only words he typed himself (his own stops, his own request) or words of Ouimoon, never another person's text
 * (security review of 5 December 2026: a town typed by a stranger must never reach a lock screen). Ceilings for the
 * whole service too, so that many new accounts cannot flood the drivers.
 */
public final class DriverAlerts implements ClientAlerts, com.waka.identity.files.RideChatService.AfterRideAlerts,
        com.waka.identity.files.RideCallService.CallAlerts, com.waka.mobility.incident.LostItemReturns.ReturnAlerts {
    public static final ZoneId DOUALA = ZoneId.of("Africa/Douala");
    public static final Duration AREA_KEPT = Duration.ofHours(12), DRIVER_SPACING = Duration.ofMinutes(10);
    public static final double NEARBY_KM = 3.0;
    public static final int NEARBY_DRIVERS = 20, DRIVER_NEARBY_PER_DAY = 6, CLIENT_ROUNDS_PER_HOUR = 3;
    public static final int VOYAGE_DRIVERS = 30, DRIVER_VOYAGE_PER_DAY = 5, OPEN_REQUESTS = 5, REQUESTS_PER_DAY = 10, MAX_SEATS = 5;
    public static final int MAX_DAYS_AHEAD = 60, PAST_VOYAGES_DAYS = 120;
    /** For the whole service, per hour: calls to the drivers around, and intercity requests. */
    public static final int SERVICE_ROUNDS_PER_HOUR = 300, SERVICE_REQUESTS_PER_HOUR = 200;
    /** A client told of a voyage that answers his request five times a day at most. */
    public static final int CLIENT_MATCHES_PER_DAY = 5;
    /** Drivers examined per call (each one costs a few reads): the nearest ones. */
    static final int CANDIDATES = 60;
    /** Alerts worth a few seconds only: on their own threads, never behind the calls to the drivers around. */
    private static final Set<String> URGENT = Set.of("ride_proposal", "driver_near", "driver_arrived", "driver_found", "ride_paid", "ride_cancelled",
            "client_ring", "ride_call", PushSender.CALL_AGAIN, "missed_call", "arrival_question", "ride_end", "return_paid", "return_coming");
    private static final String RETURN_KIND = "lost_item_return";
    /** A cell is 0.01 degree: about 1.1 km in Cameroon. */
    static final int CELLS_PER_DEGREE = 100;

    public record RequestView(UUID requestId, String fromPlace, String toPlace, LocalDate travelDay, int seats, String state,
            int driversAlerted, Instant createdAt, boolean idempotentReplay) {
        @Override public String toString() { return "RequestView[REDACTED]"; }
    }

    public static final class AlertException extends RuntimeException {
        public enum Code { INVALID_REQUEST, NOT_FOUND, TOO_MANY_REQUESTS, IDEMPOTENCY_KEY_REUSED }
        private final Code code;
        public AlertException(Code code) { super(code.name(), null, false, false); this.code = code; }
        public Code code() { return code; }
    }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final TransactionTemplate tx;
    private final PersistentDriverApplicationService applications;
    private final NotificationService notifications;
    private final Executor sender, urgent;
    private final byte[] macKey;
    private final String gate;

    public DriverAlerts(PersistentSessionService sessions, JdbcTemplate jdbc, PlatformTransactionManager transactions,
            PersistentDriverApplicationService applications, NotificationService notifications, byte[] macKey, Executor sender,
            Executor urgent) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("ALERTS_MISMATCH");
        this.tx = new TransactionTemplate(Objects.requireNonNull(transactions));
        this.applications = Objects.requireNonNull(applications);
        this.notifications = Objects.requireNonNull(notifications);
        this.sender = Objects.requireNonNull(sender);
        this.urgent = Objects.requireNonNull(urgent);
        if (macKey == null || macKey.length < 32) throw new IllegalArgumentException("ALERTS_KEY");
        this.macKey = macKey.clone();
        this.gate = sessions.identityGateHash();
    }

    // ---- The driver's switch ----

    public boolean nearbyAlerts(char[] token, String client) {
        return sessions.withAuthenticatedSession(token, client, session -> nearbyOn(session.accountId().toString()));
    }

    /** Off also forgets his area at once. */
    public boolean changeNearbyAlerts(char[] token, String client, boolean on) {
        return sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            jdbc.update("INSERT INTO driver_alert_setting (gate_hash,account_id,nearby_alerts,updated_at) VALUES (?,?,?,?) "
                    + "ON DUPLICATE KEY UPDATE nearby_alerts=VALUES(nearby_alerts),updated_at=VALUES(updated_at)", gate, actor, on ? 1 : 0, sql(now));
            if (!on) jdbc.update("DELETE FROM driver_alert_area WHERE gate_hash=? AND account_id=?", gate, actor);
            return on;
        });
    }

    // ---- City rides (called by the ride service, outside its transactions) ----

    /** The driver chosen for a ride: alerted at once, the alert dropped when his 30 seconds are over. */
    public void proposalSent(UUID driver, int pickupSeconds, long driverXaf, int answerSeconds) {
        int minutes = Math.max(1, (pickupSeconds + 59) / 60);
        var alert = new PushSender.Alert("Nouvelle course à " + minutes + " min",
                "Tu gagnes " + money(driverXaf) + ". Ouvre Ouimoon pour accepter.", "ride_proposal", Math.max(10, Math.min(answerSeconds, 120)));
        send(driver, alert);
    }

    /** No longer worth showing once the time to pay is over. */
    @Override public void driverFound(UUID client, int minutes) {
        send(client, new PushSender.Alert("Chauffeur trouvé", "Paie dans les " + minutes + " minutes pour garder ta course.", "driver_found", minutes * 60));
    }
    @Override public void noDriverFound(UUID client) {
        send(client, new PushSender.Alert("Aucun chauffeur pour l’instant", "Personne n’est libre près de toi. Ouvre Ouimoon pour chercher encore.", "no_driver", 900));
    }

    /** The client's driver is about two minutes away (founder, 15 December 2026): once per ride, the screen may be locked. */
    @Override public void driverNear(UUID client, int minutes) {
        int shown = Math.max(1, Math.min(minutes, 2));
        send(client, new PushSender.Alert("Ton chauffeur arrive dans " + shown + " min", "Prépare-toi à le rejoindre au point de rendez-vous.",
                "driver_near", 180));
    }

    /**
     * Founder, 22 December 2026: the car is at the stopover where the passenger boards. Only a name of Ouimoon's list reaches
     * the lock screen, never a place the driver typed.
     */
    @Override public void voyageAtStop(UUID client, String place, java.time.Instant leavesAt) { send(client, stopoverAlert(place, leavesAt)); }

    /** Founder, 22 December 2026: the car left a stopover late; the passenger's own arrival, about when. */
    @Override public void voyageLate(UUID client, String place, int minutes, java.time.Instant expectedAt) {
        send(client, lateAlert(place, minutes, expectedAt));
    }

    // Founder, 22 December 2026: the money of a voyage waits for the arrival, and where the passengers join the car. Never a
    // place in these words: a home or a stranger's text never reaches a lock screen.
    @Override public void voyageArrived(UUID client, java.time.Instant dueAt) { send(client, voyageArrivedAlert(dueAt)); }
    static PushSender.Alert voyageArrivedAlert(java.time.Instant dueAt) {
        // Four hours later is often another day. Without a time, nothing is promised.
        return new PushSender.Alert("Es-tu bien arrivé ?", "Confirme ton arrivée dans Voyages, ou signale un problème." + (dueAt == null ? ""
                : " Sans réponse, ton chauffeur est payé " + dueAt.atZone(DOUALA).format(DateTimeFormatter.ofPattern("EEEE", Locale.FRENCH)) + " à "
                        + hour(dueAt) + "."), "voyage_arrival", 14_400);
    }
    /** The voyage was cancelled with this passenger on board: nobody is paid before a person has looked. */
    public void voyageCancelledOnBoard(UUID client) {
        send(client, new PushSender.Alert("Ton chauffeur a annulé le voyage", "Ton argent est gardé. Dans Voyages, confirme ton arrivée si tu es arrivé, "
                + "ou signale un problème : l’assistance décide.", "voyage_cancelled", 86_400));
    }
    /** His passenger was refunded: what he received at boarding goes back. */
    public void voyageAdvanceBack(UUID driver, long xaf) {
        send(driver, new PushSender.Alert("Un passager a été remboursé", "Les " + money(xaf) + " reçus à sa montée sont repris sur tes gains.",
                "voyage_settled", 86_400));
    }
    /** The passenger said that he has arrived: the driver has the rest. */
    public void voyageSeatPaid(UUID driver, long restXaf) {
        send(driver, new PushSender.Alert("Ton passager est bien arrivé", "Tes " + money(restXaf) + " sont dans tes gains.", "voyage_settled", 86_400));
    }
    public void voyageMeetingSet(UUID client) {
        send(client, new PushSender.Alert("Ton point de rendez-vous est précisé", "Ouvre Voyages pour voir où ton chauffeur t’attend.", "voyage_meeting", 43_200));
    }
    public void voyagePickupAsked(UUID driver) {
        send(driver, new PushSender.Alert("Un passager demande que tu passes le chercher", "Ouvre ton voyage pour accepter ou refuser.", "voyage_meeting", 43_200));
    }
    public void voyagePickupWithdrawn(UUID driver) {
        send(driver, new PushSender.Alert("Un passager vient au rendez-vous", "Il ne demande plus que tu passes le chercher.", "voyage_meeting", 43_200));
    }
    /** {@code at}: when he passes, null when he refused. */
    public void voyagePickupAnswered(UUID client, java.time.Instant at) {
        send(client, at == null
                ? new PushSender.Alert("Ton chauffeur ne peut pas passer te chercher", "Rejoins-le au point de rendez-vous, dans Voyages.", "voyage_meeting", 43_200)
                : new PushSender.Alert("Ton chauffeur passe te chercher", "Sois prêt à " + hour(at) + ", avec ton code.", "voyage_meeting", 43_200));
    }

    static PushSender.Alert stopoverAlert(String place, java.time.Instant leavesAt) {
        String where = place == null ? "ton point de montée" : place;
        return new PushSender.Alert("Ton chauffeur est à l’escale", "Ton chauffeur est arrivé à " + where + ", reprise de la route vers "
                + hour(leavesAt) + ".", "voyage_at_stop", 7_200);
    }

    static PushSender.Alert lateAlert(String place, int minutes, java.time.Instant expectedAt) {
        String arrival = place == null ? "arrivée vers " : "arrivée à " + place + " vers ";
        return new PushSender.Alert("Ton voyage a du retard", "Retard d’environ " + minutes + " min : " + arrival + hour(expectedAt) + ".",
                "voyage_late", 21_600);
    }

    /** « 9 h 05 », in Cameroon. */
    static String hour(java.time.Instant at) { return at.atZone(DOUALA).format(DateTimeFormatter.ofPattern("H' h 'mm", Locale.FRENCH)); }

    /** The client's driver is there. Nothing about the driver, the place or the price in the alert. */
    @Override public void driverArrived(UUID client) {
        send(client, new PushSender.Alert("Ton chauffeur est là", "Il t’attend au point de rendez-vous.", "driver_arrived", 600));
    }

    // Founder, 30 December 2026: something was left in the car. Never the words of a message: a lock screen shows Ouimoon's only.
    /** The client makes the driver's phone ring, without a call; worth hearing for ten minutes. */
    @Override public void clientRings(UUID driver) {
        send(driver, clientRingAlert());
    }
    static PushSender.Alert clientRingAlert() {
        return new PushSender.Alert("Ton client a oublié quelque chose", "Regarde dans ta voiture, puis réponds dans Ouimoon.", "client_ring", 600);
    }
    /** A message written once the ride is over, when the other party has often closed Ouimoon; without a sound. */
    @Override public void messageAfterRide(UUID to, boolean toDriver) {
        send(to, afterRideMessageAlert(toDriver));
    }
    static PushSender.Alert afterRideMessageAlert(boolean toDriver) {
        return new PushSender.Alert(toDriver ? "Message de ton client" : "Message de ton chauffeur", "Ouvre Ouimoon pour lire et répondre.", "ride_message", 1800);
    }

    // K116 (founder, 31 December 2026): the paid return of something forgotten. No sound of its own, no place, no name; never that a
    // danger was reported. What is read in « Activité » lasts a day, what happens now half an hour.
    @Override public void returnAsked(UUID driver, boolean again) { send(driver, returnAskedAlert(again)); }
    static PushSender.Alert returnAskedAlert(boolean again) {
        return again ? new PushSender.Alert("As-tu toujours l’objet de ton client ?", "Réponds dans Ouimoon : il veut payer ton retour.", RETURN_KIND, 86_400)
                : new PushSender.Alert("Un objet oublié dans ta voiture ?", "Regarde bien, puis réponds dans Ouimoon : si tu l’as, le client paie ton retour.", RETURN_KIND, 86_400);
    }
    @Override public void returnAnswered(UUID client, boolean found) { send(client, returnAnsweredAlert(found)); }
    static PushSender.Alert returnAnsweredAlert(boolean found) {
        return found ? new PushSender.Alert("Ton chauffeur a ton objet", "Choisis où le récupérer et vois le prix du retour dans Ouimoon.", RETURN_KIND, 86_400)
                : new PushSender.Alert("Ton chauffeur n’a pas trouvé ton objet", "Il a regardé dans sa voiture. L’assistance peut encore t’aider : ouvre Ouimoon.", RETURN_KIND, 86_400);
    }
    @Override public void returnPlacesAgain(UUID client) {
        send(client, new PushSender.Alert("Tu peux choisir un autre lieu", "L’assistance a débloqué le retour de ton objet : ouvre Ouimoon pour voir le prix.", RETURN_KIND, 86_400));
    }
    @Override public void returnPaid(UUID driver, long driverXaf, boolean afterCurrentRide) { send(driver, returnPaidAlert(driverXaf, afterCurrentRide)); }
    static PushSender.Alert returnPaidAlert(long driverXaf, boolean afterCurrentRide) {
        return new PushSender.Alert("Ton client a payé ton retour", "Tu gagnes " + money(driverXaf) + " dès qu’il te donne son code. "
                + (afterCurrentRide ? "Pars juste après ta course en cours." : "Tu peux partir maintenant."), "return_paid", 1800);
    }
    @Override public void returnOnWay(UUID client) { send(client, returnOnWayAlert()); }
    static PushSender.Alert returnOnWayAlert() {
        return new PushSender.Alert("Ton chauffeur revient avec ton objet", "Suis sa voiture dans Ouimoon. Donne ton code seulement quand tu as ton objet en main.", "return_coming", 1800);
    }
    @Override public void returnArrived(UUID client) { send(client, returnArrivedAlert()); }
    static PushSender.Alert returnArrivedAlert() {
        return new PushSender.Alert("Ton chauffeur est là avec ton objet", "Il t’attend 10 minutes. Donne ton code seulement quand tu as ton objet en main.", "return_coming", 600);
    }
    @Override public void returnHandedOver(UUID client, UUID driver, long driverXaf) {
        send(client, returnReceivedAlert());
        send(driver, returnEarnedAlert(driverXaf));
    }
    static PushSender.Alert returnReceivedAlert() {
        return new PushSender.Alert("Tu as récupéré ton objet", "Ton code a été donné, ton chauffeur est payé. Un problème ? Écris à l’assistance dans Ouimoon.", RETURN_KIND, 86_400);
    }
    static PushSender.Alert returnEarnedAlert(long driverXaf) {
        return new PushSender.Alert("Objet remis, merci", "Tes " + money(driverXaf) + " sont dans tes gains.", RETURN_KIND, 86_400);
    }
    @Override public void returnRefunded(UUID client, long refundXaf) { send(client, returnRefundedAlert(refundXaf)); }
    static PushSender.Alert returnRefundedAlert(long refundXaf) {
        return new PushSender.Alert("Ton chauffeur ne peut pas revenir", "Tes " + money(refundXaf) + " sont revenus sur ton crédit Ouimoon. L’assistance peut t’aider.", RETURN_KIND, 86_400);
    }
    @Override public void returnGivenUp(UUID driver) { send(driver, returnGivenUpAlert()); }
    static PushSender.Alert returnGivenUpAlert() {
        return new PushSender.Alert("Ton client a annulé ton retour", "Tu peux reprendre des courses. Garde son objet : l’assistance peut t’appeler.", "return_paid", 1800);
    }
    @Override public void returnStopped(UUID driver) { send(driver, returnStoppedAlert()); }
    static PushSender.Alert returnStoppedAlert() {
        return new PushSender.Alert("Ton client a arrêté sa demande", "Il n’y a pas de retour à faire. Garde son objet : l’assistance peut t’appeler.", RETURN_KIND, 86_400);
    }
    @Override public void returnWithAssistance(UUID to, boolean toDriver) { send(to, returnWithAssistanceAlert(toDriver)); }
    static PushSender.Alert returnWithAssistanceAlert(boolean toDriver) {
        return toDriver ? new PushSender.Alert("L’assistance s’occupe de ton retour", "L’argent reste gardé jusqu’à sa décision. Tu peux reprendre des courses.", RETURN_KIND, 86_400)
                : new PushSender.Alert("L’assistance s’occupe de ton objet", "Ton argent reste gardé par Ouimoon jusqu’à sa décision.", RETURN_KIND, 86_400);
    }
    @Override public void returnDecidedForDriver(UUID client, UUID driver, long driverXaf) {
        send(client, new PushSender.Alert("Le retour de ton objet", "L’assistance a décidé : ton chauffeur est payé. Ouvre Ouimoon pour en parler avec elle.", RETURN_KIND, 86_400));
        send(driver, new PushSender.Alert("Ton retour est payé", "L’assistance a décidé : tes " + money(driverXaf) + " sont dans tes gains.", RETURN_KIND, 86_400));
    }
    @Override public void returnDecidedForClient(UUID client, UUID driver, long refundXaf) {
        send(client, new PushSender.Alert("Tu es remboursé", "L’assistance a décidé : " + money(refundXaf) + " sont revenus sur ton crédit Ouimoon.", RETURN_KIND, 86_400));
        send(driver, new PushSender.Alert("Le retour de l’objet", "L’assistance a décidé : ton client est remboursé. Ouvre Ouimoon pour en parler avec elle.", RETURN_KIND, 86_400));
    }

    /** Founder, 31 December 2026: a voice call inside Ouimoon. Worth showing for as long as it rings, then never. */
    @Override public void calls(UUID to, boolean toDriver) {
        send(to, callAlert(toDriver));
    }
    static PushSender.Alert callAlert(boolean toDriver) {
        return new PushSender.Alert(toDriver ? "Ton client t’appelle" : "Ton chauffeur t’appelle", "Touche pour répondre dans Ouimoon.", "ride_call",
                (int) com.waka.identity.files.RideCallService.RINGS_FOR.toSeconds());
    }
    /** Android plays a notification's sound once: sent again while it still rings. The website's worker rings by itself. */
    @Override public void again(UUID to, boolean toDriver, java.time.Duration left) {
        var first = callAlert(toDriver);
        send(to, new PushSender.Alert(first.title(), first.body(), PushSender.CALL_AGAIN, (int) Math.max(10, left.toSeconds())));
    }
    @Override public void missed(UUID to, boolean toDriver) {
        send(to, missedCallAlert(toDriver));
    }
    static PushSender.Alert missedCallAlert(boolean toDriver) {
        return new PushSender.Alert("Appel manqué", toDriver ? "Ton client a essayé de t’appeler." : "Ton chauffeur a essayé de t’appeler.", "missed_call", 1800);
    }

    @Override public void driverCancelled(UUID client, long refundXaf) {
        send(client, new PushSender.Alert("Ton chauffeur a annulé", returned(refundXaf) + " Tu peux commander une autre course.",
                "ride_cancelled", 3600));
    }
    @Override public void declaredAbsent(UUID client, long refundXaf) {
        send(client, new PushSender.Alert("Ton chauffeur ne t’a pas trouvé", "La course est annulée. " + returned(refundXaf), "ride_cancelled", 3600));
    }
    @Override public void ridePaid(UUID driver, long driverXaf) {
        send(driver, new PushSender.Alert("Ton client a payé", "Va le chercher. Tes " + money(driverXaf) + " te seront versés quand il confirme son arrivée.",
                "ride_paid", 600));
    }
    @Override public void clientCancelled(UUID driver) {
        send(driver, new PushSender.Alert("Ton client a annulé", "Cette course est terminée. Tu peux en recevoir d’autres.", "ride_cancelled", 3600));
    }
    @Override public void codeReminder(UUID driver, long driverXaf) {
        send(driver, new PushSender.Alert("N’oublie pas le code du client", "Entre-le dès qu’il monte : sans lui, tu ne reçois pas tes "
                + money(driverXaf) + ".", "ride_reminder", 1800));
    }
    @Override public void finishReminder(UUID driver, long driverXaf) {
        send(driver, new PushSender.Alert("Course terminée ?", "Touche « Terminer la course » : tes " + money(driverXaf) + " sont versés dès que ton client confirme son arrivée.",
                "ride_end", 3600));
    }
    @Override public void rideEnding(UUID driver, UUID client) {
        send(driver, new PushSender.Alert("Termine la course dès que ton client descend",
                "Touche « Terminer la course » et rappelle-lui de valider son arrivée : tu es payé aussitôt.", "ride_end", 300));
        send(client, new PushSender.Alert("Valide ton arrivée en descendant",
                "Dès que ton chauffeur termine la course, dis dans Ouimoon si tu es bien arrivé.", "arrival_soon", 300));
    }
    @Override public void rideLeftOpen(UUID driver) {
        send(driver, new PushSender.Alert("As-tu oublié de terminer la course ?",
                "Tu t’éloignes de l’arrivée. Si ton client est descendu, touche « Terminer la course » : sans cela, ton argent attend.", "ride_end", 900));
    }
    @Override public void rideClosed(UUID client, UUID driver, long driverXaf, Instant now, Instant until) {
        send(client, new PushSender.Alert("Es-tu bien arrivé ?", "Ton chauffeur n’avait pas fermé la course, Ouimoon l’a fait. Réponds oui ou non dans Ouimoon : sans réponse, il est payé à "
                + hour(until) + ".", "arrival_question", worth(now, until)));
        send(driver, new PushSender.Alert("Ta course est terminée", "Tu ne l’avais pas fermée, Ouimoon l’a fait. Tes " + money(driverXaf)
                + " sont versés dès que ton client confirme son arrivée, à " + hour(until) + " au plus tard, sauf s’il répond non.", "ride_closed", 86_400));
    }
    /** As long as an answer is still worth giving, in the limits of an alert. */
    private static int worth(Instant now, Instant until) { return (int) Math.clamp(Duration.between(now, until).toSeconds(), 10, 86_400); }
    @Override public void rideNeverStarted(UUID client, UUID driver, long refundXaf) {
        send(client, new PushSender.Alert("Course annulée", "Ta montée n’a pas été confirmée. " + returned(refundXaf), "ride_closed", 86_400));
        send(driver, new PushSender.Alert("Course annulée", "Le code du client n’a pas été entré : il récupère son argent.", "ride_closed", 86_400));
    }
    @Override public void arrivalAsked(UUID client, Integer metres, java.time.Instant now, java.time.Instant until) {
        // Near the arrival the driver's distance says nothing. With the client's phone there, silence pays for sure; otherwise
        // their phone may still say that they are elsewhere, so nothing is promised.
        boolean near = metres != null && metres <= com.waka.mobility.ride.PersistentRideService.ARRIVAL_METRES;
        boolean soon = !until.isAfter(now.plus(com.waka.mobility.ride.PersistentRideService.NEAR_ANSWER));
        send(client, new PushSender.Alert("Es-tu bien arrivé ?", "Ton chauffeur a terminé la course" + (metres == null || near ? "" : " à " + far(metres)
                + " de ton arrivée") + ". " + answer(until, soon), "arrival_question", worth(now, until)));
    }
    private static String answer(Instant until, boolean paid) {
        return "Réponds oui ou non dans Ouimoon" + (paid ? " : sans réponse, il est payé à " : " avant ") + hour(until) + ".";
    }
    /**
     * Dropped after four minutes: a phone switched off meanwhile still receives the first one, and the next one comes by itself.
     * Not on the threads of the ride alerts: after a stop, hundreds may leave at once, and no new ride is ever lost behind them.
     */
    @Override public void arrivalAskedAgain(UUID client, Instant now, Instant until, boolean near) {
        send(client, new PushSender.Alert("Es-tu bien arrivé ?", "Ton chauffeur attend ta réponse. " + answer(until, near), "arrival_question", 240), sender);
    }
    @Override public void arrivalChecked(UUID driver, long driverXaf, Instant now, Instant until, boolean elsewhere) {
        send(driver, new PushSender.Alert("Ton client n’a pas répondu", elsewhere
                ? "On vérifie ta course : rien ne montre encore qu’il est arrivé. Sans réponse à " + hour(until) + ", l’assistance décide pour tes " + money(driverXaf) + "."
                : "On vérifie ta course. Tes " + money(driverXaf) + " arrivent dans 1 h au plus, à " + hour(until) + " au plus tard, sauf s’il répond non.",
                "ride_waiting", worth(now, until)));
    }
    @Override public void arrivalConfirmed(UUID driver, long driverXaf) {
        send(driver, new PushSender.Alert("Ton client est bien arrivé", "Tes " + money(driverXaf) + " sont dans tes gains.", "ride_settled", 86_400));
    }
    @Override public void arrivalDenied(UUID driver, long driverXaf) {
        send(driver, new PushSender.Alert("Ton client dit qu’il n’est pas arrivé", "L’assistance regarde. Tes " + money(driverXaf)
                + " attendent sa décision.", "ride_waiting", 86_400));
    }
    @Override public void arrivalUnanswered(UUID client, UUID driver, long driverXaf) {
        send(client, new PushSender.Alert("L’assistance regarde ta course", "Tu n’as pas dit si tu es bien arrivé. Ton argent reste bloqué jusqu’à sa décision.",
                "ride_waiting", 86_400));
        send(driver, new PushSender.Alert("Ton client n’a pas répondu", "Rien ne montre qu’il est bien arrivé : l’assistance regarde. Tes " + money(driverXaf)
                + " attendent sa décision.", "ride_waiting", 86_400));
    }
    @Override public void arrivalPaid(UUID driver, long driverXaf) {
        send(driver, new PushSender.Alert("Ta course est validée", "Tes " + money(driverXaf) + " sont dans tes gains.", "ride_settled", 86_400));
    }
    /** « 510 m », « 3,2 km »: to the nearest ten metres, then to the nearest hundred. */
    public static String far(int metres) {
        long tens = Math.round(metres / 10.0) * 10;
        if (tens < 1000) return tens + " m";
        return java.math.BigDecimal.valueOf(metres).divide(java.math.BigDecimal.valueOf(1000), 1, java.math.RoundingMode.HALF_UP).toPlainString().replace('.', ',') + " km";
    }
    /** 0: nothing paid that the server knows; a mobile payment still on its way then goes to the credit. */
    private static String returned(long xaf) {
        return xaf > 0 ? "Tu récupères " + money(xaf) + " dans ton crédit Ouimoon." : "Si tu viens de payer, l’argent ira dans ton crédit Ouimoon.";
    }

    // ---- Voyages (called by the voyage service, outside its transactions) ----

    /** A booking of his voyage was just paid. */
    public void voyagePaid(UUID driver, int seats) {
        send(driver, new PushSender.Alert(seats == 1 ? "Une place payée sur ton voyage" : seats + " places payées sur ton voyage",
                "Vois tes passagers dans Voyages.", "voyage_paid", 86_400));
    }
    /** The driver cancelled the whole voyage; {@code refundXaf} is back in the passenger's credit, 0 when he had not paid. */
    public void voyageCancelled(UUID client, long refundXaf) {
        send(client, new PushSender.Alert("Ton voyage est annulé", "Le chauffeur l’a annulé. " + returned(refundXaf), "voyage_cancelled", 86_400));
    }

    /** A paid seat nobody settled was counted as travelled (founder, 15 December 2026): its passenger may contest it, from now. */
    public void voyageCounted(UUID client) {
        send(client, new PushSender.Alert("Ton voyage est compté comme fait", "Le chauffeur est payé. Un problème ? Tu as 48 h pour "
                + "contester le paiement, dans Activité.", "voyage_counted", 86_400));
    }

    /** The assistance gave everything back to the passenger of a seat nobody settled (founder, 15 December 2026, « L'assistance décide »); an absence: {@link #voyageAbsent}. */
    public void voyageRefunded(UUID client, int xaf) {
        send(client, new PushSender.Alert("Ta place est réglée", xaf + " F sont revenus sur ton crédit Ouimoon.", "voyage_refunded", 86_400));
    }

    /** K82 (audit of 21 December 2026): the candidate learns the decision on his file; {@code action} as the examiner sent it. */
    public void fileDecided(UUID candidate, String action) { send(candidate, fileAlert(action)); }

    /** A piece sent after the approval is to send again (K82). */
    public void pieceToSendAgain(UUID driver) {
        send(driver, new PushSender.Alert("Une pièce est à renvoyer", "Ouvre « Mes pièces » dans ton profil chauffeur pour voir laquelle et pourquoi.", FILE_KIND, 86_400));
    }

    /** The identity video was refused (K82). */
    public void videoToMakeAgain(UUID person) {
        send(person, new PushSender.Alert("Ta vidéo d’identité est à refaire", "Ouvre Ouimoon pour voir pourquoi et la refaire.", FILE_KIND, 86_400));
    }

    // ---- The assistance (K86, 22 December 2026): fixed words, never what the report was about: a locked phone is read by anybody. ----

    private static final String ANSWER_KIND = "report_answer";
    static PushSender.Alert answeredAlert() {
        return new PushSender.Alert("L’assistance t’a répondu", "Ouvre Ouimoon, dans « Activité », pour lire sa réponse.", ANSWER_KIND, 86_400);
    }
    static PushSender.Alert decidedAlert() {
        return new PushSender.Alert("Une décision de l’assistance", "Elle concerne un de tes trajets. Ouvre Ouimoon, dans « Activité ».", ANSWER_KIND, 86_400);
    }
    /** Founder, 31 December 2026: the assistance alone reaches the other one, « le service client va contacter le chauffeur ». */
    static PushSender.Alert lostItemAlert(boolean toDriver) {
        return toDriver ? new PushSender.Alert("Un objet oublié dans ta voiture ?", "Regarde bien, puis dis si tu l’as trouvé : ouvre Ouimoon, dans « Activité ».", ANSWER_KIND, 86_400)
                : new PushSender.Alert("Ton chauffeur a trouvé un objet", "C’est à toi ? Réponds à l’assistance : ouvre Ouimoon, dans « Activité ».", ANSWER_KIND, 86_400);
    }
    static PushSender.Alert refundGrantedAlert(long xaf) {
        return new PushSender.Alert("Tu es remboursé", money(xaf) + " sont revenus sur ton crédit Ouimoon.", ANSWER_KIND, 86_400);
    }
    static PushSender.Alert refundRefusedAlert() {
        return new PushSender.Alert("Ta demande de remboursement", "La réponse est arrivée. Ouvre Ouimoon, dans « Activité », pour la lire.", ANSWER_KIND, 86_400);
    }
    static PushSender.Alert shareTakenAlert(long xaf) {
        return new PushSender.Alert("Un remboursement a été accordé", money(xaf) + " sont repris sur tes gains. Ouvre Ouimoon, dans « Activité », pour lire pourquoi.",
                ANSWER_KIND, 86_400);
    }
    /** What {@code PersistentIncidentService} tells once a decision is kept. */
    public com.waka.mobility.incident.PersistentIncidentService.AnswerAlerts answers() {
        return new com.waka.mobility.incident.PersistentIncidentService.AnswerAlerts() {
            @Override public void reportAnswered(UUID reporter) { send(reporter, answeredAlert()); }
            @Override public void reportDecided(UUID otherParty) { send(otherParty, decidedAlert()); }
            @Override public void lostItem(UUID otherParty, boolean toDriver) { send(otherParty, lostItemAlert(toDriver)); }
            @Override public void refundGranted(UUID client, long refundXaf) { send(client, refundGrantedAlert(refundXaf)); }
            @Override public void refundRefused(UUID client) { send(client, refundRefusedAlert()); }
            @Override public void shareTakenBack(UUID driver, long takenXaf) { send(driver, shareTakenAlert(takenXaf)); }
        };
    }

    static PushSender.Alert addressChangedAlert() {
        return new PushSender.Alert("L’adresse e-mail de ton compte a changé",
                "C’est toi ? Tout va bien. Sinon, écris vite à assistance@ouimoon.com.", "account_address", 86_400);
    }
    /** The address of this account has just changed (K81): its phones are told, whoever did it. */
    public void addressChanged(UUID account) { send(account, addressChangedAlert()); }

    private static final String FILE_KIND = "driver_file";
    /** Fixed words, and never the reason: anybody can read a locked phone. The reason is read in the app. */
    static PushSender.Alert fileAlert(String action) {
        return switch (action) {
            case "approve" -> new PushSender.Alert("Ton dossier chauffeur est accepté", "Bienvenue ! Ouvre Ouimoon pour voir la suite.", FILE_KIND, 86_400);
            case "refuse" -> new PushSender.Alert("Ton dossier chauffeur n’est pas accepté", "Ouvre Ouimoon pour lire le motif et voir quoi faire.", FILE_KIND, 86_400);
            case "request_correction" -> new PushSender.Alert("Ton dossier chauffeur est à corriger", "Ouvre Ouimoon pour voir quoi reprendre, puis renvoie-le.", FILE_KIND, 86_400);
            default -> throw new IllegalArgumentException("UNKNOWN_ADMISSION_ACTION");
        };
    }

    /**
     * Audit of 21 December 2026: the driver, or the assistance, declared the passenger absent. He is told at once what comes
     * back to him and that he may contest it, never which place nor why (nobody's text on a locked screen).
     */
    public void voyageAbsent(UUID client, long refundXaf) { send(client, absentAlert(refundXaf)); }
    static PushSender.Alert absentAlert(long refundXaf) {
        return new PushSender.Alert("Tu es déclaré absent à ton voyage", "Tu récupères " + money(refundXaf) + " dans ton crédit Ouimoon. "
                + "Tu étais au rendez-vous ? Tu as 48 h pour contester, dans Voyages.", "voyage_absent", 86_400);
    }

    /** Going offline: his area to about 1 km is kept 12 hours, unless he turned alerts off. */
    public void wentOffline(UUID driver, GeoPoint last, Instant now) {
        if (driver == null || last == null || now == null) return;
        String actor = driver.toString();
        if (!nearbyOn(actor)) return;
        jdbc.update("INSERT INTO driver_alert_area (gate_hash,account_id,cell_lat,cell_lng,kept_until) VALUES (?,?,?,?,?) "
                + "ON DUPLICATE KEY UPDATE cell_lat=VALUES(cell_lat),cell_lng=VALUES(cell_lng),kept_until=VALUES(kept_until)",
                gate, actor, cell(last.latitude()), cell(last.longitude()), sql(micros(now).plus(AREA_KEPT)));
    }

    /** Online again: his live position is used, the kept area is no longer needed. */
    public void wentOnline(UUID driver) {
        if (driver != null) jdbc.update("DELETE FROM driver_alert_area WHERE gate_hash=? AND account_id=?", gate, driver.toString());
    }

    /**
     * Nobody online can take the client: the drivers who went offline nearby are invited to come online. Once per
     * search; returns how many drivers were called (0 when already done, over a ceiling, or nobody around).
     */
    public int noDriverAvailable(UUID search, UUID client, GeoPoint pickup, Instant at) {
        if (search == null || client == null || pickup == null || at == null || !notifications.alertsConfigured()) return 0;
        Instant now = micros(at);
        List<UUID> called = tx.execute(status -> {
            String clientId = client.toString();
            Integer recent = jdbc.queryForObject("SELECT COUNT(*) FROM ride_alert_round WHERE gate_hash=? AND client_account_id=? AND created_at>? AND drivers>0",
                    Integer.class, gate, clientId, sql(now.minus(Duration.ofHours(1))));
            Integer everyone = jdbc.queryForObject("SELECT COUNT(*) FROM ride_alert_round WHERE gate_hash=? AND created_at>? AND drivers>0",
                    Integer.class, gate, sql(now.minus(Duration.ofHours(1))));
            int inserted = jdbc.update("INSERT IGNORE INTO ride_alert_round (gate_hash,search_id,client_account_id,drivers,created_at) VALUES (?,?,?,0,?)",
                    gate, search.toString(), clientId, sql(now));
            if (inserted == 0 || recent == null || recent >= CLIENT_ROUNDS_PER_HOUR || everyone == null || everyone >= SERVICE_ROUNDS_PER_HOUR) {
                return List.<UUID>of();
            }
            int lat = cell(pickup.latitude()), lng = cell(pickup.longitude()), reach = (int) Math.ceil(NEARBY_KM * CELLS_PER_DEGREE / 110.0) + 1;
            record Near(String driver, double km) { }
            List<Near> near = new ArrayList<>();
            jdbc.query("SELECT a.account_id,a.cell_lat,a.cell_lng FROM driver_alert_area a "
                    + "LEFT JOIN driver_alert_setting s ON s.gate_hash=a.gate_hash AND s.account_id=a.account_id "
                    + "LEFT JOIN driver_presence p ON p.gate_hash=a.gate_hash AND p.account_id=a.account_id AND p.online=1 AND p.position_at>=? "
                    + "WHERE a.gate_hash=? AND a.cell_lat BETWEEN ? AND ? AND a.cell_lng BETWEEN ? AND ? AND a.kept_until>? "
                    + "AND a.account_id<>? AND (s.nearby_alerts IS NULL OR s.nearby_alerts=1) AND p.account_id IS NULL LIMIT 500",
                    rs -> {
                        double km = kilometres(lat, lng, rs.getInt(2), rs.getInt(3));
                        if (km <= NEARBY_KM) near.add(new Near(rs.getString(1), km));
                    },
                    sql(now.minusSeconds(60)), gate, lat - reach, lat + reach, lng - reach, lng + reach, sql(now), clientId);
            near.sort(Comparator.comparingDouble(Near::km).thenComparing(Near::driver));
            List<UUID> chosen = new ArrayList<>();
            for (Near n : near.subList(0, Math.min(near.size(), CANDIDATES))) {
                if (chosen.size() >= NEARBY_DRIVERS) break;
                if (!spaced(n.driver, "nearby", now, DRIVER_SPACING, DRIVER_NEARBY_PER_DAY) || !allowed(n.driver, now, Set.of("active", "provisional"))) continue;
                if (logOnce(n.driver, "nearby", search.toString(), now)) chosen.add(UUID.fromString(n.driver));
            }
            jdbc.update("UPDATE ride_alert_round SET drivers=? WHERE gate_hash=? AND search_id=?", chosen.size(), gate, search.toString());
            return chosen;
        });
        var alert = new PushSender.Alert("Un client cherche une course près de toi",
                "Mets-toi en ligne dans Ouimoon pour la recevoir.", "nearby_client", 120);
        for (UUID driver : called) send(driver, alert);
        return called.size();
    }

    // ---- Intercity requests ----

    /** Same key, same request: the same answer; same key with another request: refused. */
    public RequestView request(char[] token, String client, UUID key, String from, String to, LocalDate day, int seats) {
        if (key == null || day == null || seats < 1 || seats > MAX_SEATS) throw invalid();
        String fromPlace = place(from), toPlace = place(to), fromKey = townKey(fromPlace), toKey = townKey(toPlace);
        if (fromKey.isEmpty() || toKey.isEmpty() || fromKey.equals(toKey)) throw invalid();
        // Nothing is thrown inside the session: it would come out as « service unavailable ».
        Made made = sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            LocalDate today = now.atZone(DOUALA).toLocalDate();
            if (day.isBefore(today) || day.isAfter(today.plusDays(MAX_DAYS_AHEAD))) return Made.refused(AlertException.Code.INVALID_REQUEST);
            String requestMac = mac("voyage-request-v1|" + actor + "|" + key);
            String canonical = fromKey + "|" + toKey + "|" + day + "|" + seats;
            var previous = jdbc.query("SELECT id,from_key,to_key,travel_day,seats FROM voyage_request WHERE gate_hash=? AND request_mac=?",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) + "|" + rs.getString(3) + "|" + rs.getDate(4).toLocalDate() + "|" + rs.getInt(5) },
                    gate, requestMac);
            if (!previous.isEmpty()) {
                if (!previous.getFirst()[1].equals(canonical)) return Made.refused(AlertException.Code.IDEMPOTENCY_KEY_REUSED);
                return new Made(view(previous.getFirst()[0], actor, true), false, actor, null);
            }
            Integer open = jdbc.queryForObject("SELECT COUNT(*) FROM voyage_request WHERE gate_hash=? AND client_account_id=? AND state='open' AND travel_day>=?",
                    Integer.class, gate, actor, Date.valueOf(today));
            Integer daily = jdbc.queryForObject("SELECT COUNT(*) FROM voyage_request WHERE gate_hash=? AND client_account_id=? AND created_at>?",
                    Integer.class, gate, actor, sql(now.minus(Duration.ofDays(1))));
            Integer everyone = jdbc.queryForObject("SELECT COUNT(*) FROM voyage_request WHERE gate_hash=? AND created_at>?",
                    Integer.class, gate, sql(now.minus(Duration.ofHours(1))));
            if ((open != null && open >= OPEN_REQUESTS) || (daily != null && daily >= REQUESTS_PER_DAY)
                    || (everyone != null && everyone >= SERVICE_REQUESTS_PER_HOUR)) {
                return Made.refused(AlertException.Code.TOO_MANY_REQUESTS);
            }
            String id = UUID.randomUUID().toString();
            jdbc.update("INSERT INTO voyage_request (gate_hash,id,client_account_id,from_place,to_place,from_key,to_key,travel_day,seats,state,request_mac,created_at,updated_at)"
                    + " VALUES (?,?,?,?,?,?,?,?,?,'open',?,?,?)", gate, id, actor, fromPlace, toPlace, fromKey, toKey, Date.valueOf(day), seats, requestMac, sql(now), sql(now));
            return new Made(view(id, actor, false), true, actor, null);
        });
        if (made.refusal() != null) throw new AlertException(made.refusal());
        if (!made.fresh()) return made.view();
        int alerted = alertDriversFor(made.view(), UUID.fromString(made.actor()));
        return new RequestView(made.view().requestId(), made.view().fromPlace(), made.view().toPlace(), made.view().travelDay(),
                made.view().seats(), made.view().state(), alerted, made.view().createdAt(), false);
    }

    /** The client's own requests, the coming ones first. */
    public List<RequestView> myRequests(char[] token, String client) {
        return sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            LocalDate today = session.serverTime().atZone(DOUALA).toLocalDate();
            return jdbc.query("SELECT id FROM voyage_request WHERE gate_hash=? AND client_account_id=? AND travel_day>=? ORDER BY travel_day,created_at LIMIT 20",
                    (rs, n) -> rs.getString(1), gate, actor, Date.valueOf(today)).stream().map(id -> view(id, actor, false)).toList();
        });
    }

    /** Only the client's own request; naturally idempotent. */
    public RequestView cancelRequest(char[] token, String client, UUID requestId) {
        if (requestId == null) throw invalid();
        Made made = sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            // Another client's request is « not found », exactly as one that does not exist.
            int found = jdbc.queryForObject("SELECT COUNT(*) FROM voyage_request WHERE gate_hash=? AND id=? AND client_account_id=?",
                    Integer.class, gate, requestId.toString(), actor);
            if (found == 0) return Made.refused(AlertException.Code.NOT_FOUND);
            jdbc.update("UPDATE voyage_request SET state='cancelled',updated_at=? WHERE gate_hash=? AND id=? AND client_account_id=? AND state='open'",
                    sql(micros(session.serverTime())), gate, requestId.toString(), actor);
            return new Made(view(requestId.toString(), actor, false), false, actor, null);
        });
        if (made.refusal() != null) throw new AlertException(made.refusal());
        return made.view();
    }

    /**
     * A voyage was published (called by the voyage service, outside its transaction): the open requests it answers
     * (towns in this order, the day of the departure town, enough seats) tell their client, once per voyage.
     */
    public int voyagePublished(UUID voyage, Instant at) {
        if (voyage == null || at == null) return 0;
        Instant now = micros(at);
        record Told(UUID client, String text) { }
        List<Told> told = tx.execute(status -> {
            var head = jdbc.query("SELECT driver_account_id,seats FROM voyage WHERE gate_hash=? AND id=? AND state='published'",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getInt(2) }, gate, voyage.toString());
            if (head.isEmpty()) return List.<Told>of();
            record Stop(String key, String place, LocalDate day) { }
            List<Stop> stops = jdbc.query("SELECT place,planned_at FROM voyage_stop WHERE gate_hash=? AND voyage_id=? ORDER BY stop_index",
                    (rs, n) -> new Stop(townKey(rs.getString(1)), rs.getString(1),
                            rs.getObject(2, LocalDateTime.class).atZone(ZoneId.of("UTC")).withZoneSameInstant(DOUALA).toLocalDate()),
                    gate, voyage.toString());
            List<Told> out = new ArrayList<>();
            Set<String> toldClients = new LinkedHashSet<>();
            for (int i = 0; i < stops.size() - 1; i++) {
                Stop start = stops.get(i);
                if (start.key.isEmpty()) continue;
                List<String> after = stops.subList(i + 1, stops.size()).stream().map(Stop::key).filter(k -> !k.isEmpty()).distinct().toList();
                if (after.isEmpty()) continue;
                List<Object> arguments = new ArrayList<>(List.of(gate, start.key, Date.valueOf(start.day), head.getFirst()[1], head.getFirst()[0]));
                arguments.addAll(after);
                record Asked(String id, String client, String from, String to) { }
                List<Asked> asked = jdbc.query("SELECT id,client_account_id,from_place,to_place FROM voyage_request WHERE gate_hash=? AND state='open' "
                        + "AND from_key=? AND travel_day=? AND seats<=? AND client_account_id<>? AND to_key IN ("
                        + String.join(",", java.util.Collections.nCopies(after.size(), "?")) + ") ORDER BY created_at,id LIMIT 200",
                        (rs, n) -> new Asked(rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4)), arguments.toArray());
                for (Asked a : asked) {
                    if (jdbc.update("INSERT IGNORE INTO voyage_request_match (gate_hash,request_id,voyage_id,created_at) VALUES (?,?,?,?)",
                            gate, a.id, voyage.toString(), sql(now)) != 1 || !toldClients.add(a.client)) continue;
                    // A client is told at most five times a day, and once per voyage; in his own words.
                    if (!spaced(a.client, "voyage_match", now, Duration.ZERO, CLIENT_MATCHES_PER_DAY)
                            || !logOnce(a.client, "voyage_match", voyage.toString(), now)) continue;
                    out.add(new Told(UUID.fromString(a.client), town(a.from) + " → " + town(a.to) + ", " + dayText(start.day)));
                }
            }
            return out;
        });
        for (Told t : told) {
            send(t.client, new PushSender.Alert("Un voyage pour ta demande", t.text + " : ouvre Ouimoon pour réserver ta place.",
                    "voyage_match", 86_400));
        }
        return told.size();
    }

    /** Old rows: areas past their 12 hours, alerts and rounds after two days, requests a month after their day. */
    public void sweep(Instant at) {
        Instant now = micros(at);
        jdbc.update("DELETE FROM driver_alert_area WHERE gate_hash=? AND kept_until<=?", gate, sql(now));
        jdbc.update("DELETE FROM driver_alert_sent WHERE gate_hash=? AND sent_at<?", gate, sql(now.minus(Duration.ofDays(2))));
        jdbc.update("DELETE FROM ride_alert_round WHERE gate_hash=? AND created_at<?", gate, sql(now.minus(Duration.ofDays(2))));
        LocalDate old = now.atZone(DOUALA).toLocalDate().minusDays(30);
        jdbc.update("DELETE m FROM voyage_request_match m JOIN voyage_request r ON r.gate_hash=m.gate_hash AND r.id=m.request_id "
                + "WHERE m.gate_hash=? AND r.travel_day<?", gate, Date.valueOf(old));
        jdbc.update("DELETE FROM voyage_request WHERE gate_hash=? AND travel_day<?", gate, Date.valueOf(old));
    }

    // ---- Helpers ----

    private int alertDriversFor(RequestView request, UUID client) {
        if (!notifications.alertsConfigured()) return 0;
        Instant now = micros(request.createdAt());
        String fromKey = townKey(request.fromPlace()), toKey = townKey(request.toPlace());
        record Called(UUID driver, String trip) { }
        List<Called> called = tx.execute(status -> {
            record Stop(String key, String place) { }
            Map<String, List<Stop>> stopsByVoyage = new LinkedHashMap<>();
            Map<String, String> driverOf = new LinkedHashMap<>();
            jdbc.query("SELECT v.id,v.driver_account_id,s.place FROM voyage v JOIN voyage_stop s ON s.gate_hash=v.gate_hash AND s.voyage_id=v.id "
                    + "WHERE v.gate_hash=? AND v.created_at>? AND v.driver_account_id<>? ORDER BY v.created_at DESC,v.id,s.stop_index LIMIT 5000", rs -> {
                        stopsByVoyage.computeIfAbsent(rs.getString(1), k -> new ArrayList<>()).add(new Stop(townKey(rs.getString(3)), rs.getString(3)));
                        driverOf.put(rs.getString(1), rs.getString(2));
                    }, gate, sql(now.minus(Duration.ofDays(PAST_VOYAGES_DAYS))), client.toString());
            // Each driver, with the trip in his own words (his latest voyage that makes it), never the client's text.
            Map<String, String> tripOf = new LinkedHashMap<>();
            stopsByVoyage.forEach((voyage, stops) -> {
                List<String> keys = stops.stream().map(Stop::key).toList();
                int i = keys.indexOf(fromKey);
                int j = i < 0 ? -1 : keys.subList(i + 1, keys.size()).indexOf(toKey);
                if (j >= 0) tripOf.putIfAbsent(driverOf.get(voyage), town(stops.get(i).place) + " → " + town(stops.get(i + 1 + j).place));
            });
            List<Called> chosen = new ArrayList<>();
            int tried = 0;
            for (var entry : tripOf.entrySet()) {
                if (chosen.size() >= VOYAGE_DRIVERS || tried++ >= CANDIDATES) break;
                String driver = entry.getKey();
                if (!spaced(driver, "voyage_request", now, Duration.ZERO, DRIVER_VOYAGE_PER_DAY)
                        || !allowed(driver, now, Set.of("active", "provisional", "subscription_required"))) continue;
                if (logOnce(driver, "voyage_request", request.requestId().toString(), now)) chosen.add(new Called(UUID.fromString(driver), entry.getValue()));
            }
            jdbc.update("UPDATE voyage_request SET drivers_alerted=? WHERE gate_hash=? AND id=?", chosen.size(), gate, request.requestId().toString());
            return chosen;
        });
        String when = dayText(request.travelDay()) + ", " + request.seats() + (request.seats() > 1 ? " places" : " place");
        for (Called c : called) {
            send(c.driver, new PushSender.Alert("Des passagers cherchent un voyage",
                    c.trip + ", " + when + ". Publie ton voyage dans Ouimoon.", "voyage_request", 21_600));
        }
        return called.size();
    }

    private record Made(RequestView view, boolean fresh, String actor, AlertException.Code refusal) {
        static Made refused(AlertException.Code code) { return new Made(null, false, null, code); }
    }

    private RequestView view(String id, String owner, boolean replay) {
        return jdbc.queryForObject("SELECT id,from_place,to_place,travel_day,seats,state,drivers_alerted,created_at FROM voyage_request "
                + "WHERE gate_hash=? AND id=? AND client_account_id=?", (rs, n) -> new RequestView(UUID.fromString(rs.getString(1)),
                rs.getString(2), rs.getString(3), rs.getDate(4).toLocalDate(), rs.getInt(5), rs.getString(6), rs.getInt(7),
                rs.getObject(8, LocalDateTime.class).atZone(ZoneId.of("UTC")).toInstant(), replay), gate, id, owner);
    }

    private boolean nearbyOn(String account) {
        var rows = jdbc.queryForList("SELECT nearby_alerts FROM driver_alert_setting WHERE gate_hash=? AND account_id=?", Integer.class, gate, account);
        return rows.isEmpty() || rows.getFirst() == 1;
    }

    /** Not alerted for this kind within {@code spacing}, and fewer than {@code perDay} times in the last day. */
    private boolean spaced(String driver, String kind, Instant now, Duration spacing, int perDay) {
        Integer day = jdbc.queryForObject("SELECT COUNT(*) FROM driver_alert_sent WHERE gate_hash=? AND driver_account_id=? AND kind=? AND sent_at>?",
                Integer.class, gate, driver, kind, sql(now.minus(Duration.ofDays(1))));
        if (day == null || day >= perDay) return false;
        if (spacing.isZero()) return true;
        Integer recent = jdbc.queryForObject("SELECT COUNT(*) FROM driver_alert_sent WHERE gate_hash=? AND driver_account_id=? AND kind=? AND sent_at>?",
                Integer.class, gate, driver, kind, sql(now.minus(spacing)));
        return recent != null && recent == 0;
    }

    private boolean logOnce(String driver, String kind, String ref, Instant now) {
        return jdbc.update("INSERT IGNORE INTO driver_alert_sent (gate_hash,id,driver_account_id,kind,ref_id,sent_at) VALUES (?,?,?,?,?,?)",
                gate, UUID.randomUUID().toString(), driver, kind, ref, sql(now)) == 1;
    }

    /** An approved driver whose access lets him take this kind of trip (inside the caller's transaction). */
    private boolean allowed(String driver, Instant now, Set<String> accesses) {
        try {
            var access = DriverAccessService.evaluate(applications.accessBasisLocked(UUID.fromString(driver), now), now);
            return accesses.contains(access.access());
        } catch (RuntimeException unreadable) {
            return false;
        }
    }

    private void send(UUID account, PushSender.Alert alert) { send(account, alert, URGENT.contains(alert.kind()) ? urgent : sender); }
    private void send(UUID account, PushSender.Alert alert, java.util.concurrent.Executor threads) {
        if (!notifications.alertsConfigured()) return;
        long queued = System.nanoTime();
        try {
            threads.execute(() -> {
                // Waited past its life (Firebase slow): no longer worth showing.
                if (System.nanoTime() - queued >= TimeUnit.SECONDS.toNanos(alert.ttlSeconds())) return;
                try { notifications.alert(account, alert); } catch (RuntimeException ignored) { /* one phone never stops the others */ }
            });
        } catch (RuntimeException full) {
            // The queue is full (Firebase slow): this alert is dropped rather than holding a request.
        }
    }

    static int cell(BigDecimal degrees) {
        return degrees.multiply(BigDecimal.valueOf(CELLS_PER_DEGREE)).setScale(0, RoundingMode.FLOOR).intValueExact();
    }

    /** Between the centres of two cells, on the sphere. */
    static double kilometres(int lat1, int lng1, int lat2, int lng2) {
        double a1 = Math.toRadians((lat1 + 0.5) / CELLS_PER_DEGREE), a2 = Math.toRadians((lat2 + 0.5) / CELLS_PER_DEGREE);
        double dLat = a2 - a1, dLng = Math.toRadians((double) (lng2 - lng1) / CELLS_PER_DEGREE);
        double h = Math.sin(dLat / 2) * Math.sin(dLat / 2) + Math.cos(a1) * Math.cos(a2) * Math.sin(dLng / 2) * Math.sin(dLng / 2);
        return 2 * 6371.0 * Math.asin(Math.min(1, Math.sqrt(h)));
    }

    /** A town as typed: 2 to 60 visible characters, no control characters (as for the voyages). */
    static String place(String input) {
        if (input == null) throw invalid();
        String text = Normalizer.normalize(input, Normalizer.Form.NFC).strip();
        int count = text.codePointCount(0, text.length());
        if (count < 2 || count > 60) throw invalid();
        boolean letter = false;
        for (int i = 0; i < text.length();) {
            int point = text.codePointAt(i);
            int type = Character.getType(point);
            // Blank « letters » (Hangul fillers, Braille blank) would make an empty-looking town.
            if (type == Character.CONTROL || type == Character.FORMAT || type == Character.SURROGATE || type == Character.PRIVATE_USE
                    || type == Character.LINE_SEPARATOR || type == Character.PARAGRAPH_SEPARATOR || point == '<' || point == '>'
                    || point == 0x115F || point == 0x1160 || point == 0x3164 || point == 0xFFA0 || point == 0x2800) throw invalid();
            letter |= Character.isLetter(point);
            i += Character.charCount(point);
        }
        if (!letter) throw invalid();
        return text.replaceAll(" {2,}", " ");
    }

    /**
     * The town of a place, as a key: « Yaoundé, gare de Mvan », « YAOUNDE - Mvan » and « yaoundé » are all « yaounde »
     * (what comes after a comma, a dash between spaces or a bracket is the spot in town, not the town).
     */
    static String townKey(String place) {
        String key = placeKey(town(place));
        return key.isEmpty() ? placeKey(place) : key;
    }

    /** The town part of a place as it was typed: « Yaoundé, gare de Mvan » is « Yaoundé ». */
    static String town(String place) {
        String text = place == null ? "" : place;
        String town = text.split(",|\\s[-\u2013]\\s|\\(", 2)[0].strip();
        return town.isEmpty() ? text.strip() : town;
    }

    /** « Yaoundé », « YAOUNDE » and « yaoundé » are the same town: no case, no accents, letters and digits only. */
    static String placeKey(String place) {
        String plain = Normalizer.normalize(place == null ? "" : place, Normalizer.Form.NFD).replaceAll("\\p{M}+", "").toLowerCase(Locale.ROOT);
        String key = plain.replaceAll("[^a-z0-9]+", " ").strip();
        return key.length() > 60 ? key.substring(0, 60) : key;
    }

    static String dayText(LocalDate day) {
        return day.getDayOfWeek().getDisplayName(TextStyle.FULL, Locale.FRENCH) + " " + day.format(DateTimeFormatter.ofPattern("d MMMM", Locale.FRENCH));
    }

    static String money(long xaf) {
        String digits = Long.toString(Math.max(0, xaf));
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < digits.length(); i++) {
            if (i > 0 && (digits.length() - i) % 3 == 0) out.append((char) 0x202F);
            out.append(digits.charAt(i));
        }
        return out + " F";
    }

    private String mac(String text) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(macKey, "HmacSHA256"));
            return HexFormat.of().formatHex(mac.doFinal((gate + "|" + text).getBytes(StandardCharsets.UTF_8)));
        } catch (java.security.GeneralSecurityException impossible) {
            throw new IllegalStateException("ALERTS_KEY");
        }
    }

    private static AlertException invalid() { return new AlertException(AlertException.Code.INVALID_REQUEST); }
    private static Instant micros(Instant value) { return value.truncatedTo(ChronoUnit.MICROS); }
    private static Timestamp sql(Instant value) { return Timestamp.from(value); }

    @Override public String toString() { return "DriverAlerts[REDACTED]"; }
}

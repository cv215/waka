package com.waka.notifications;

import java.time.Instant;
import java.util.UUID;

/**
 * Founder, 15 December 2026 (« le client est juste simplement alerté à son arrivé 2min avant »): the client of a ride, told
 * when his driver is about two minutes away, then when he is there. Called outside the transactions.
 */
public interface ClientAlerts {
    void driverNear(UUID client, int minutes);
    void driverArrived(UUID client);

    /**
     * A driver accepted: the client has {@code minutes} to pay. Audit of 21 December 2026: nothing said it, and with the phone
     * locked the ride was lost while the driver waited. It rings, for the time to pay is short.
     */
    default void driverFound(UUID client, int minutes) { }
    /** The search ended with nobody, while the phone was not showing it. */
    default void noDriverFound(UUID client) { }

    // Founder, 15 December 2026 (« Oui, corrige »): what one of the two does, the other is told. All without a sound (the list
    // of what rings is PushSender.RINGING); each amount is the person's own, a refund or the driver's share.

    /** The driver cancelled before boarding; {@code refundXaf} is back in the client's credit, 0 when he had not paid. */
    default void driverCancelled(UUID client, long refundXaf) { }
    /** The driver waited, then declared him absent; {@code refundXaf} is back in his credit. */
    default void declaredAbsent(UUID client, long refundXaf) { }
    /** The client paid: the driver may go and fetch him. */
    default void ridePaid(UUID driver, long driverXaf) { }
    /** The client cancelled before boarding. */
    default void clientCancelled(UUID driver) { }
    /** Paid a few minutes ago, the client's code still not entered: without it the driver is not paid. */
    default void codeReminder(UUID driver, long driverXaf) { }
    /** The trip should be over and the ride is still open. */
    default void finishReminder(UUID driver, long driverXaf) { }
    // Founder, 1 January 2027 (« toujours avertir au chauffeur de terminer la course au moment T où il dépose le client et au
    // client de valider la fin de la course car un oubli pourrait entraîner des désagréments »).

    /** The car is at the drop-off, the client on board: the driver ends the ride there, the client then says they arrived. */
    default void rideEnding(UUID driver, UUID client) { }
    /** The car left the drop-off again and the ride is still open. */
    default void rideLeftOpen(UUID driver) { }
    /** Nobody ended the ride two hours after its expected end: it counts as carried out, and its client is asked {@code until} then. */
    default void rideClosed(UUID client, UUID driver, long driverXaf, Instant now, Instant until) { }
    /**
     * Founder, 16 and 29 December 2026: the driver ended the ride, {@code metres} from the arrival (null when unknown). The
     * client may answer {@code until} then: a phone switched off meanwhile still receives the question.
     */
    default void arrivalAsked(UUID client, Integer metres, java.time.Instant now, java.time.Instant until) { }
    /** Still no answer: the same question again, {@code until} then. {@code near}: the client's phone is at the arrival. */
    default void arrivalAskedAgain(UUID client, Instant now, Instant until, boolean near) { }
    /**
     * Still no answer after a quarter of an hour: the driver learns what happens and when his share arrives ({@code until} at
     * the latest), or, the client's phone being {@code elsewhere}, when the assistance will decide. Never where the client is.
     */
    default void arrivalChecked(UUID driver, long driverXaf, Instant now, Instant until, boolean elsewhere) { }
    /** Nobody answered in time and the client's phone was elsewhere: the assistance decides, the share waits. */
    default void arrivalUnanswered(UUID client, UUID driver, long driverXaf) { }
    /** The client said they arrived: the driver is paid. */
    default void arrivalConfirmed(UUID driver, long driverXaf) { }
    /** The client said they did not: the assistance decides, the share waits. */
    default void arrivalDenied(UUID driver, long driverXaf) { }
    /** No answer in time, or the assistance decided without a refund: the driver is paid. */
    default void arrivalPaid(UUID driver, long driverXaf) { }
    /** Nobody boarded two hours after the payment: cancelled, the client refunded. */
    default void rideNeverStarted(UUID client, UUID driver, long refundXaf) { }

    // Founder, 22 December 2026 (« un système qui fait dire au chauffeur quand il quitte et quand il arrive effectivement à une
    // escale »). {@code place} is a name of Ouimoon's list of places, null for a place the driver typed (never shown).

    /** The driver of his voyage declared the arrival (22 December 2026); without an answer, he is paid at {@code dueAt}. */
    default void voyageArrived(UUID client, Instant dueAt) { }
    /** The car is at the stopover where this paid passenger boards; it should leave again about {@code leavesAt}. */
    default void voyageAtStop(UUID client, String place, Instant leavesAt) { }
    /** The car left a stopover {@code minutes} late: this passenger's arrival, at {@code place}, is expected about {@code expectedAt}. */
    default void voyageLate(UUID client, String place, int minutes, Instant expectedAt) { }
}

package com.waka.notifications;

import java.util.UUID;

/**
 * Founder, 15 December 2026 (« le client est juste simplement alerté à son arrivé 2min avant »): the client of a ride, told
 * when his driver is about two minutes away, then when he is there. Called outside the transactions.
 */
public interface ClientAlerts {
    void driverNear(UUID client, int minutes);
    void driverArrived(UUID client);
}

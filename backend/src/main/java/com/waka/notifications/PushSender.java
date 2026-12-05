package com.waka.notifications;

/** K45: one notification to one phone. Never throws: the answer says what to do with the phone's token. */
public interface PushSender {
    enum Result {
        /** Accepted by the push service. */
        SENT,
        /** The token is no longer valid (app removed, data cleared): the phone is forgotten. */
        GONE,
        /** Not sent this time (service down, quota, configuration): tried again at a later reminder. */
        FAILED
    }

    Result send(String deviceToken, String title, String body);

    /**
     * An alert that must arrive at once or not at all (founder, 4 December 2026: drivers around a client who orders):
     * {@code kind} tells the app what it is about, {@code ttlSeconds} how long it is still worth showing.
     */
    record Alert(String title, String body, String kind, int ttlSeconds) {
        public Alert {
            if (title == null || body == null || kind == null || !kind.matches("[a-z_]{3,24}") || ttlSeconds < 10 || ttlSeconds > 86_400) {
                throw new IllegalArgumentException("INVALID_ALERT");
            }
        }
        @Override public String toString() { return "Alert[" + kind + "]"; }
    }

    /** Senders without urgent delivery send it as an ordinary notification. */
    default Result alert(String deviceToken, Alert alert) {
        return alert == null ? Result.FAILED : send(deviceToken, alert.title(), alert.body());
    }
}

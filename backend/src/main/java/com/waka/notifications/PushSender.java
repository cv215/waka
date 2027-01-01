package com.waka.notifications;

/** K45: one notification to one phone. Never throws: the answer says what to do with the phone's token. */
public interface PushSender {
    enum Result {
        /** Accepted by the push service. */
        SENT,
        /** The token is no longer valid (app removed, data cleared): the phone is forgotten. */
        GONE,
        /** Not sent this time (service down, quota, configuration): tried again at a later reminder. */
        FAILED,
        /**
         * Refused for this phone or browser only (security review of 13 December 2026: its push service turned down this
         * one subscription): neither a service outage, which would hold back everyone else's notifications, nor a reason to
         * forget the device, since a fault of ours would then wipe every subscription at once.
         */
        REFUSED
    }

    /**
     * Founder, 15 December 2026: « les notifications sonores et les rappels sonores c'est que pour une course ». The only kinds
     * that ring, on the phone's own ride channel ({@link #RIDE_CHANNEL}) and in the website's worker (web/push-sw.js, same
     * list); all the others arrive without a sound. {@code client_ring} (founder, 30 December 2026): « faire sonner le téléphone
     * du chauffeur » for what was left in his car. {@code ride_call} (31 December 2026): a voice call inside Ouimoon.
     * {@code arrival_question} and {@code ride_end} (1 January 2027: « une alerte insistante est envoyé au client », « toujours
     * avertir au chauffeur de terminer la course »): the end of a ride, for the client who answers and the driver who ends it.
     */
    java.util.Set<String> RINGING = java.util.Set.of("ride_proposal", "nearby_client", "driver_near", "driver_arrived", "driver_found", "client_ring", "ride_call",
            "arrival_question", "ride_end");
    /** One notification of these at a time on an Android phone: the next one takes the place of the one before, and rings. */
    java.util.Set<String> REPLACED = java.util.Set.of("arrival_question", "ride_end");
    /** The Android channels, made by the app (MainActivity): the rides ring, the rest is silent. */
    String RIDE_CHANNEL = "ouimoon_course", SILENT_CHANNEL = "ouimoon_activite";

    /** {@code ride_call} once more, for Android only: a browser that rings by itself would start again from the beginning. */
    String CALL_AGAIN = "ride_call_again";

    static String channelOf(String kind) { return RINGING.contains(kind) ? RIDE_CHANNEL : SILENT_CHANNEL; }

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

    int MAX_BODY = 240;

    /**
     * Founder, 13 December 2026: a notification that makes a client open Ouimoon. {@code data}: short codes and the
     * notification's own random id only (never a name, a place typed by someone, a position); {@code channel}: the
     * Android channel it belongs to, so that the person can silence these without silencing the ride alerts.
     */
    record Message(String title, String body, String kind, java.util.Map<String, String> data, String channel, int ttlSeconds, boolean urgent) {
        public Message {
            if (title == null || body == null || title.length() > 80 || body.length() > MAX_BODY || kind == null || !kind.matches("[a-z_]{3,24}")
                    || data == null || data.size() > 6 || (channel != null && !channel.matches("[a-z_]{3,32}")) || ttlSeconds < 0 || ttlSeconds > 86_400) {
                throw new IllegalArgumentException("INVALID_MESSAGE");
            }
            for (var entry : data.entrySet()) {
                if (!entry.getKey().matches("[a-z_]{1,16}") || entry.getKey().equals("kind") || entry.getKey().equals("title")
                        || entry.getKey().equals("body") || !entry.getValue().matches("[A-Za-z0-9_-]{1,40}")) throw new IllegalArgumentException("INVALID_MESSAGE");
            }
            data = java.util.Map.copyOf(data);
        }
        @Override public String toString() { return "Message[" + kind + "]"; }
    }

    /** Senders that know no more send it as an ordinary notification. */
    default Result deliver(String deviceToken, Message message) {
        return message == null ? Result.FAILED : send(deviceToken, message.title(), message.body());
    }

    /** Whether this sender can reach that device at all (a router without Firebase cannot reach an Android phone). */
    default boolean serves(String deviceToken) { return true; }

    /**
     * Founder, 14 December 2026: whether the push service of that device accepted a notification of that kind for anyone
     * since that moment, as seen by this server since it started. A subscription it keeps refusing is forgotten only then:
     * when nothing of that kind goes through that service, the fault is ours (a key, a signature, a message it rejects) and
     * no subscription is wiped. False when unknown.
     */
    default boolean deliveredSince(String deviceToken, String kind, java.time.Instant since) { return false; }
}

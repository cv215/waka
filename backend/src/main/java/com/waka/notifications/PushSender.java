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
}

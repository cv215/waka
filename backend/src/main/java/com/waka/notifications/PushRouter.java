package com.waka.notifications;

/**
 * Founder, 13 December 2026 (« Site + Android »): one sender for both kinds of devices. A website subscription (its token
 * starts with {@value WebPushSender#PREFIX}) goes through standard Web Push, an Android phone's token through Firebase.
 * Either may be missing (Firebase not configured): its devices are then left aside, neither tried nor forgotten.
 */
public final class PushRouter implements PushSender {
    private final PushSender firebase, web;

    /** @param firebase null when Firebase is not configured; @param web null when Web Push is not available */
    public PushRouter(PushSender firebase, PushSender web) {
        if (firebase == null && web == null) throw new IllegalArgumentException("NO_PUSH_SENDER");
        this.firebase = firebase;
        this.web = web;
    }

    private PushSender of(String token) {
        return token != null && token.startsWith(WebPushSender.PREFIX) ? web : firebase;
    }

    @Override public Result send(String token, String title, String body) {
        PushSender sender = of(token);
        return sender == null ? Result.FAILED : sender.send(token, title, body);
    }

    @Override public Result alert(String token, Alert alert) {
        PushSender sender = of(token);
        return sender == null ? Result.FAILED : sender.alert(token, alert);
    }

    @Override public Result deliver(String token, Message message) {
        PushSender sender = of(token);
        return sender == null ? Result.FAILED : sender.deliver(token, message);
    }

    @Override public boolean serves(String token) { return of(token) != null; }

    @Override public boolean servesPhones() { return firebase != null; }

    @Override public boolean deliveredSince(String token, String kind, java.time.Instant since) {
        PushSender sender = of(token);
        return sender != null && sender.deliveredSince(token, kind, since);
    }

    @Override public String toString() { return "PushRouter[REDACTED]"; }
}

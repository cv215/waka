package com.waka.operations.infrastructure;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

/** Seul journal applicatif console autorise ; aucun Throwable ni objet metier. */
public final class OperationalEvents {
    private static final Logger LOG = LoggerFactory.getLogger("com.waka.operational");

    private OperationalEvents() { }

    public static void httpCompleted(String requestId, String method, int status, long durationMs) {
        LOG.info("HTTP_COMPLETED requestId={} method={} status={} durationMs={}",
                requestId, method, status, durationMs);
    }

    public static void responseIncomplete(String requestId) {
        LOG.info("HTTP_RESPONSE_INCOMPLETE requestId={}", requestId);
    }

    /** A reminder round that met failures (counts only, never an account or an address). */
    public static void reminderRound(int reached, int failed, boolean stopped) {
        LOG.info("REMINDER_ROUND reached={} failed={} stopped={}", reached, failed, stopped);
    }

    /** The hourly removal of connection squares older than 30 days failed (its class only); the next hour tries again. */
    public static void connectionZoneSweepFailed(String failureClass) {
        LOG.info("CONNECTION_ZONE_SWEEP_FAILED failure={}", failureClass);
    }

    public static void reminderRoundFailed(String failureClass) {
        LOG.info("REMINDER_ROUND_FAILED failure={}", failureClass);
    }

    /** Accounts erased after their 30 days; postponed ones wait for an agent (something under way or money left). */
    public static void accountErasureRound(int erased, int postponed, int failed) {
        LOG.info("ACCOUNT_ERASURE_ROUND erased={} postponed={} failed={}", erased, postponed, failed);
    }

    /** One account whose erasure waits, by its register id (never a name or an address) and the reason. */
    public static void accountErasurePostponed(String deletionId, String reason) {
        LOG.warn("ACCOUNT_ERASURE_POSTPONED deletion={} reason={}", deletionId, reason);
    }

    public static void accountErasureRoundFailed(String failureClass) {
        LOG.info("ACCOUNT_ERASURE_ROUND_FAILED failure={}", failureClass);
    }

    /** The hourly sweep of the media folder: what it removed and what it could not (counts only, never a file name). */
    public static void mediaSweep(int orphans, int temporary, int deleted, int failed) {
        LOG.info("MEDIA_SWEEP orphans={} temporary={} deleted={} failed={}", orphans, temporary, deleted, failed);
    }

    /** Identity videos (founder, 6 December 2026): content erased after its 30 days, files no kept video needs; counts only. */
    public static void identityVideoSweep(int erased, int orphans, int failed) {
        LOG.info("IDENTITY_VIDEO_SWEEP erased={} orphans={} failed={}", erased, orphans, failed);
    }

    public static void identityVideoSweepFailed(String failureClass) {
        LOG.info("IDENTITY_VIDEO_SWEEP_FAILED failure={}", failureClass);
    }

    public static void mediaSweepFailed(String failureClass) {
        LOG.info("MEDIA_SWEEP_FAILED failure={}", failureClass);
    }

    /** Founder, 6 December 2026: a payout run of the held referral bonuses; counts only. */
    public static void referralPayouts(int paid, int cancelled, int failed) {
        LOG.info("REFERRAL_PAYOUTS paid={} cancelled={} failed={}", paid, cancelled, failed);
    }

    public static void referralPayoutsFailed(String failureClass) {
        LOG.info("REFERRAL_PAYOUTS_FAILED failure={}", failureClass);
    }

    /** Founder, 6 December 2026: payment disputes waiting more than 24 hours, and whether the founder's summary left now. */
    public static void paymentDisputesOverdue(int overdue, boolean sent) {
        LOG.info("PAYMENT_DISPUTES_OVERDUE overdue={} sent={}", overdue, sent);
    }

    public static void paymentDisputesCheckFailed(String failureClass) {
        LOG.info("PAYMENT_DISPUTES_CHECK_FAILED failure={}", failureClass);
    }

    public static void ready() {
        LOG.info("APPLICATION_READY");
    }

    public static void startupFailed(Throwable failure) {
        LOG.info("APPLICATION_STARTUP_REJECTED code={}", LocalEnvironmentInitializer.safeFailureCode(failure));
    }
}

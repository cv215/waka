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

    public static void reminderRoundFailed(String failureClass) {
        LOG.info("REMINDER_ROUND_FAILED failure={}", failureClass);
    }

    /** K90: the daily reminders of the driver files not finished. Counts only. */
    public static void fileReminderRound(int pushed, int emailed, int failed, boolean stopped) {
        LOG.info("FILE_REMINDER_ROUND pushed={} emailed={} failed={} stopped={}", pushed, emailed, failed, stopped);
    }

    public static void fileReminderRoundFailed(String failureClass) {
        LOG.info("FILE_REMINDER_ROUND_FAILED failure={}", failureClass);
    }

    /** K99: the evening reminders of the car papers that expire. Counts only. */
    public static void paperReminderRound(int pushed, int emailed, int failed, boolean stopped) {
        LOG.info("PAPER_REMINDER_ROUND pushed={} emailed={} failed={} stopped={}", pushed, emailed, failed, stopped);
    }

    public static void paperReminderRoundFailed(String failureClass) {
        LOG.info("PAPER_REMINDER_ROUND_FAILED failure={}", failureClass);
    }

    /** K102 (founder, 26 December 2026): a round of « une course vient d'être commandée ». Counts only. */
    public static void orderNoticeRound(int sent, int failed, boolean stopped) {
        LOG.info("ORDER_NOTICE_ROUND sent={} failed={} stopped={}", sent, failed, stopped);
    }

    public static void orderNoticeRoundFailed(String failureClass) {
        LOG.info("ORDER_NOTICE_ROUND_FAILED failure={}", failureClass);
    }

    /** Founder, 13 December 2026: a round of the activity notifications that met failures or stopped early. Counts only. */
    public static void activityRound(int sent, int failed, int none, boolean stopped) {
        LOG.info("ACTIVITY_ROUND sent={} failed={} none={} stopped={}", sent, failed, none, stopped);
    }

    /** Founder, 21 December 2026: his messages by notification. Counts only, never the text nor a person. */
    public static void announcementRound(int people, int sent, int failed, boolean left) {
        LOG.info("ANNOUNCEMENT_ROUND people={} sent={} failed={} left={}", people, sent, failed, left);
    }

    public static void announcementRoundFailed(String failureClass) {
        LOG.info("ANNOUNCEMENT_ROUND_FAILED failure={}", failureClass);
    }

    public static void activityRoundFailed(String failureClass) {
        LOG.info("ACTIVITY_ROUND_FAILED failure={}", failureClass);
    }

    /** Asked by the person who holds the server: what carries no seal. Counts, rights and amounts, never a name nor an address. */
    public static void withoutSeal(String line) {
        LOG.warn("SCEAUX {}", line);
    }

    public static void founderFactorForgotten() {
        LOG.warn("FOUNDER_AUTHENTICATOR_FORGOTTEN");
    }

    /** The website's notifications are off for this run (their key could not be prepared); the server works on. */
    public static void webPushOff(String failureClass) {
        LOG.warn("WEB_PUSH_OFF failure={}", failureClass);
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

    public static void emergencyPositionSweepFailed(String failureClass) {
        LOG.info("EMERGENCY_POSITION_SWEEP_FAILED failure={}", failureClass);
    }

    public static void voyagePositionSweepFailed(String failureClass) {
        LOG.info("VOYAGE_POSITION_SWEEP_FAILED failure={}", failureClass);
    }

    /** Rides the server ended by itself, and the drivers reminded (founder, 15 December 2026); counts only. */
    public static void forgottenRides(int reminded, int finished, int refunded, int busy) {
        LOG.info("FORGOTTEN_RIDES reminded={} finished={} refunded={} busy={}", reminded, finished, refunded, busy);
    }

    /** K88: the month's offers were computed and wait for the founder; counts only. */
    public static void monthlyOffers(int offers, long offeredXaf) {
        LOG.info("MONTHLY_OFFERS_PREPARED offers={} offered_xaf={}", offers, offeredXaf);
    }
    public static void monthlyOffersFailed(String reason) {
        LOG.warn("MONTHLY_OFFERS_FAILED reason={}", reason);
    }

    /** The rides ended far from their arrival whose driver was paid, or given to the assistance, in this round (16 and 31 December 2026). Counts only. */
    public static void arrivals(int paid, int busy, int referred) {
        LOG.info("ARRIVALS_SETTLED paid={} busy={} referred={}", paid, busy, referred);
    }

    /** Clients asked again and rides looked into, in this round (1 January 2027). Counts only. */
    public static void silentArrivals(int rung, int checked) {
        LOG.info("ARRIVALS_CHASED rung={} checked={}", rung, checked);
    }
    /** Messages WhatsApp accepted, each one paid. A count only. */
    public static void silentArrivalsWritten(int written) {
        LOG.info("ARRIVALS_WRITTEN written={}", written);
    }

    /** A ride whose money the server cannot settle: its number and a code, once an hour until somebody repairs it. */
    public static void forgottenRideBlocked(java.util.UUID ride, String reason) {
        LOG.error("FORGOTTEN_RIDE_BLOCKED ride={} reason={}", ride, reason);
    }

    public static void forgottenRidesFailed(String failureClass) {
        LOG.info("FORGOTTEN_RIDES_FAILED failure={}", failureClass);
    }

    /** K61: what the team was told in one round. Counts only, never a person or what it is about. */
    public static void staffNotices(int created, int ended, int sent) {
        LOG.info("STAFF_NOTICES created={} ended={} sent={}", created, ended, sent);
    }

    /** {@code failure}: the first kind of work that failed and the class of the failure. The next round tries again. */
    public static void staffNoticesFailed(int failed, String failure) {
        LOG.info("STAFF_NOTICES_FAILED failed={} failure={}", failed, failure);
    }

    /** K114: telling the phones of the team, or the hourly erasing. The class of the failure only. */
    public static void teamChatFailed(String failureClass) {
        LOG.info("TEAM_CHAT_FAILED failure={}", failureClass);
    }

    public static void voyageSettlementFailed(String failureClass) {
        LOG.info("VOYAGE_SETTLEMENT_FAILED failure={}", failureClass);
    }

    public static void searchesLeftForNextRound(int searches) {
        LOG.info("SEARCHES_LEFT_FOR_NEXT_ROUND searches={}", searches);
    }

    /** The searches whose client's phone is locked, offered on by the server: the round itself failed. */
    public static void searchRoundFailed(String failureClass) {
        LOG.info("SEARCH_ROUND_FAILED failure={}", failureClass);
    }

    public static void unpaidRidesSweepFailed(String failureClass) {
        LOG.info("UNPAID_RIDES_SWEEP_FAILED failure={}", failureClass);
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

    /** 15 December 2026: payments or withdrawals the 30-second follow-up could not read or settle this time. */
    public static void paymentFollowUpFailed(int failed, String failureClass) {
        LOG.info("PAYMENT_FOLLOW_UP_FAILED failed={} failure={}", failed, failureClass);
    }

    /** 15 December 2026: the provider gave a payment page that is not its own or is too long; the payer could not confirm. */
    public static void paymentPageRefused(String host, int length) {
        LOG.warn("PAYMENT_PAGE_REFUSED host={} length={}", host, length);
    }

    /**
     * 15 December 2026: the Mobile Money provider refused a payment or a withdrawal at once. Its short code, and its
     * sentence without any figure, address or key ({@code ProviderHttp.cleaned}); never who, how much or which number.
     */
    public static void providerRefused(String operation, int status, String code, String detail) {
        LOG.warn("PROVIDER_REFUSED operation={} status={} code={} detail=\"{}\"", operation, status, code, detail);
    }

    /** Withdrawals the provider did not send, and whether the founder's e-mail left now. */
    public static void refusedWithdrawals(int refused, boolean told) {
        LOG.info("REFUSED_WITHDRAWALS refused={} told={}", refused, told);
    }

    /** Founder, 16 December 2026: the history of the money was read again. Counts only; suspicions stop the withdrawals. */
    public static void ledgerChecked(long lines, int suspicions, Integer checkpoint) {
        if (suspicions > 0) LOG.error("LEDGER_SUSPICIOUS lines={} suspicions={}", lines, suspicions);
        else LOG.info("LEDGER_CHECKED lines={} checkpoint={}", lines, checkpoint);
    }

    /** The withdrawals are stopped, and the founder's e-mail left now. */
    public static void withdrawalsPausedTold() {
        LOG.error("WITHDRAWALS_PAUSED told=true");
    }

    public static void ledgerCheckFailed(String failureClass) {
        LOG.warn("LEDGER_CHECK_FAILED failure={}", failureClass);
    }

    /** The nightly comparison with the Mobile Money provider: counts only. */
    public static void providerCompared(int operations, int gaps) {
        LOG.info("PROVIDER_COMPARED operations={} gaps={}", operations, gaps);
    }

    /** K108, once an hour: whether the provider's price list was read, whose fee was compared, how many differences opened. */
    public static void providerRates(boolean listRead, int operations, int opened, boolean told) {
        LOG.info("PROVIDER_RATES list_read={} operations={} opened={} told={}", listRead, operations, opened, told);
    }

    public static void providerRatesFailed(String failure) {
        LOG.warn("PROVIDER_RATES_FAILED failure={}", failure);
    }

    public static void providerComparisonFailed(String failure) {
        LOG.warn("PROVIDER_COMPARISON_FAILED failure={}", failure);
    }

    public static void refusedWithdrawalsFailed(String failureClass) {
        LOG.info("REFUSED_WITHDRAWALS_FAILED failure={}", failureClass);
    }

    public static void ready() {
        LOG.info("APPLICATION_READY");
    }

    public static void startupFailed(Throwable failure) {
        LOG.info("APPLICATION_STARTUP_REJECTED code={}", LocalEnvironmentInitializer.safeFailureCode(failure));
    }
}

package com.waka.finance;

import java.time.Instant;
import java.util.List;

/**
 * A Mobile Money provider (R14). WAKA never trusts a notification body: a notification only says "look
 * again", and the status is read back from the provider with {@link #payment} or {@link #transfer}.
 */
public interface PaymentProvider {
    enum State { PENDING, SUCCEEDED, FAILED }
    /** What the provider says now; amount and currency are null when it did not say. */
    record Status(State state, Long amountXaf, String currency) { }
    /**
     * The provider's reference, or null when the call failed before anything was created. {@code checkoutUrl} is the
     * provider's own payment page when the payer confirms there instead of on a push to the phone (MoneyFusion).
     * {@code refusal} is the provider's own short code when it refused at once (« ip_not_whitelisted »), never a
     * sentence, a number or a name; null when it gave none.
     */
    record Started(String reference, String checkoutUrl, String refusal) {
        public Started(String reference) { this(reference, null, null); }
        public Started(String reference, String checkoutUrl) { this(reference, checkoutUrl, null); }
        static Started refused(String code) { return new Started(null, null, code); }
    }

    /** The code of SasPay while it has not activated the withdrawals of this merchant (read in our journal on 16 December 2026). */
    String PAYOUTS_NOT_OPEN = "payout_not_enabled";

    String name();

    /** Asks the payer to confirm {@code amountXaf} on their phone. {@code reference} is WAKA's payment id. */
    Started collect(String reference, long amountXaf, String channel, String phone, String description) throws ProviderUnavailable;
    Status payment(String providerReference) throws ProviderUnavailable;

    /** The provider's payment page, when its first answer was lost and {@link #payment} found it since; otherwise null. */
    default String foundPage(String providerReference) { return null; }

    /** The provider's own reference, when {@link #payment} or {@link #transfer} found it since under ours; otherwise null. */
    default String foundReference(String reference) { return null; }

    /** Sends {@code amountXaf} to a Mobile Money number. {@code reference} is WAKA's withdrawal id. */
    Started send(String reference, long amountXaf, String channel, String phone, String description) throws ProviderUnavailable;
    Status transfer(String reference) throws ProviderUnavailable;

    /** Whether a notification really comes from the provider; {@code header} reads a request header by name. */
    boolean authentic(byte[] body, java.util.function.UnaryOperator<String> header);

    /** The references a notification mentions; each is only a hint to look the status up again. */
    java.util.Set<String> references(byte[] body);

    /**
     * WAKA's money at the provider for Cameroon, in whole francs (fractions dropped): what can leave now, what is still
     * arriving, what the provider holds back, and whether it blocks every outflow.
     */
    record Balance(long availableXaf, long pendingXaf, long frozenXaf, boolean frozen) {
        public Balance {
            if (availableXaf < 0 || pendingXaf < 0 || frozenXaf < 0) throw new IllegalArgumentException("BALANCE_NEGATIVE");
        }
    }

    /** The balance, or null when this provider does not give it through its API (read-only, never moves money). */
    default Balance balance() throws ProviderUnavailable { return null; }

    /**
     * One money movement as the provider lists it. {@code incoming}: from a person to Ouimoon. {@code amountXaf} is what the
     * payer was charged or what the recipient received; null when it is not whole francs. {@code feeXaf}: what the provider
     * says it took for it, rounded up; null when it does not say.
     */
    record Operation(String reference, boolean incoming, State state, Long amountXaf, Instant createdAt, Long feeXaf) {
        public Operation(String reference, boolean incoming, State state, Long amountXaf, Instant createdAt) {
            this(reference, incoming, state, amountXaf, createdAt, null);
        }
    }
    /** A page of them; {@code next} is given back to read the following one, null on the last. */
    record Operations(List<Operation> operations, String next) { }

    /** What the provider recorded during a period, or null when it does not list it through its API (read-only). */
    default Operations operations(Instant from, Instant to, String next) throws ProviderUnavailable { return null; }

    /** Whether {@link #operations} also says what the provider took on each one. */
    default boolean givesFees() { return false; }
    /** Whether the provider gives its own rates through its API; otherwise they are written by hand in the administration. */
    default boolean givesRates() { return false; }
    /** Whether the last rates it gave say the price of every sum exactly; otherwise some sums cost less than they say. */
    default boolean ratesExact() { return false; }
    /** What it takes today on a payment and on a withdrawal (K108; read-only), or null when it does not say it. */
    default ProviderRates rates() throws ProviderUnavailable { return null; }

    /** The provider could not be reached or answered something unusable: the outcome is unknown. */
    final class ProviderUnavailable extends Exception {
        public ProviderUnavailable(String message) { super(message, null, false, false); }
    }
}

package com.waka.finance;

import java.util.Comparator;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * K108 (founder, 30 December 2026: « il faut aussi faire une alerte sur les frais saspay ou d'un autre agrégateur … et le
 * mettre dans l'app pour recalculer au cas où »): what the payment provider takes, by network, and the withdrawal prices that
 * follow: its price plus 1 % ({@link PaymentService#WITHDRAW_MARGIN_PER_MILLE}). {@code rate} is in thousandths of a percent
 * (2 700 = 2.7 %); every cost is rounded up to the franc, as the provider's account shows it.
 */
public record ProviderRates(In mtnIn, In orangeIn, Out mtnOut, Out orangeOut) {
    /** A payment: {@code rate} on the whole sum, and {@code fixedXaf} only above {@code aboveXaf}. */
    public record In(int rate, int fixedXaf, int aboveXaf) { }
    /** A withdrawal: {@code rate} on the sum received, and {@code fixedXaf} each time. */
    public record Out(int rate, int fixedXaf) { }
    /** One line of the provider's own price list; {@code leastXaf}: never less than this; {@code capped}: never more than some sum. */
    public record Tier(long minXaf, long maxXaf, int rate, int fixedXaf, int leastXaf, boolean capped) {
        public Tier(long minXaf, long maxXaf, int rate, int fixedXaf, int leastXaf) { this(minXaf, maxXaf, rate, fixedXaf, leastXaf, false); }
    }
    /** What a person pays to withdraw, on the sum received: thousandths, and francs. */
    public record Price(int perMille, int fixedXaf) { }

    /** SasPay, read in its account on 30 December 2026: 3 %, plus 100 F above 2 000 F; withdrawals 2.7 % + 100 F. */
    public static final ProviderRates DEFAULT = new ProviderRates(new In(3_000, 100, 2_000), new In(3_000, 100, 2_000), new Out(2_700, 100), new Out(2_700, 100));
    public static final int MAX_RATE = 15_000, MAX_FIXED_XAF = 1_000, MAX_ABOVE_XAF = 200_000;
    /** What must still arrive when somebody withdraws the smallest sum allowed at the moment ({@link WithdrawalMinimum}). */
    static final int LEAST_RECEIVED_XAF = 100;
    private static final int WHOLE = 100_000, MARGIN = PaymentService.WITHDRAW_MARGIN_PER_MILLE * 100;

    /** Within the bounds known here, whatever the smallest withdrawal. */
    public boolean bounded() {
        for (In in : new In[] { mtnIn, orangeIn }) {
            if (in.rate < 0 || in.rate > MAX_RATE || in.fixedXaf < 0 || in.fixedXaf > MAX_FIXED_XAF || in.aboveXaf < 0 || in.aboveXaf > MAX_ABOVE_XAF) return false;
        }
        for (Out out : new Out[] { mtnOut, orangeOut }) {
            if (out.rate < 0 || out.rate > MAX_RATE || out.fixedXaf < 0 || out.fixedXaf > MAX_FIXED_XAF) return false;
        }
        return true;
    }
    /** The smallest withdrawal, by the steps of {@link WithdrawalMinimum}, that still brings something with these rates, from any pocket. */
    public int leastWithdrawalXaf() {
        int least = WithdrawalMinimum.LOWEST_XAF;
        for (String method : new String[] { "cm.mtn", "cm.orange" }) for (String pocket : new String[] { "credit", "earnings" }) {
            while (received(pocket, method, least) < LEAST_RECEIVED_XAF) least += WithdrawalMinimum.STEP_XAF;
        }
        return least;
    }
    /** What the app can put on sale while the smallest withdrawal is {@code minimumXaf}. */
    public boolean usable(int minimumXaf) { return bounded() && leastWithdrawalXaf() <= minimumXaf; }

    public int collectCost(String method, long amount) {
        In in = in(method);
        return up(amount, in.rate) + (amount > in.aboveXaf ? in.fixedXaf : 0);
    }
    /** By the dearer network: what a price must cover whoever pays it. */
    public int collectCost(long amount) { return Math.max(collectCost("cm.mtn", amount), collectCost("cm.orange", amount)); }
    public int payoutCost(String method, long amount) {
        Out out = out(method);
        return up(amount, out.rate) + out.fixedXaf;
    }

    /**
     * From the earnings, the withdrawal's own price plus 1 %. From the credit, what the deposit already cost as well, by the
     * dearer network: with F the fee and X the sum sent, X + F came in, so F must cover payout(X) + collection(X + F) and leave
     * 1 % of X. Rounded up to a tenth of a percent and to ten francs, so that it stays short to say.
     */
    public Price price(String pocket, String method) {
        Out out = out(method);
        return switch (pocket) {
            case "earnings" -> new Price(Math.ceilDiv(out.rate + MARGIN, 100), out.fixedXaf);
            case "credit" -> {
                int in = Math.max(mtnIn.rate, orangeIn.rate), fixed = Math.max(mtnIn.fixedXaf, orangeIn.fixedXaf);
                long left = WHOLE - in;
                // Two francs more: both costs are rounded up to the franc.
                yield new Price((int) Math.ceilDiv((long) (out.rate + MARGIN + in) * 1_000, left), (int) Math.ceilDiv((long) (out.fixedXaf + fixed + 2) * WHOLE, left * 10) * 10);
            }
            default -> throw new IllegalArgumentException("POCKET");
        };
    }

    /** What is charged to send {@code amount}. */
    public int fee(String pocket, String method, long amount) {
        Price price = price(pocket, method);
        return PaymentService.perMilleUp(amount, price.perMille) + price.fixedXaf;
    }
    /** What the person receives when {@code total} leaves the pocket: the largest sum whose own fee fits in what is left. */
    public int received(String pocket, String method, long total) {
        Price price = price(pocket, method);
        return (int) ((total - price.fixedXaf) * 1_000 / (1_000 + price.perMille));
    }

    // ---- Written in one short line, and in words ----

    private static final String FIGURE = "(0|[1-9][0-9]{0,5})";
    private static final Pattern CODE = Pattern.compile((FIGURE + "\\+" + FIGURE + ">" + FIGURE + " ").repeat(2) + FIGURE + "\\+" + FIGURE + " " + FIGURE + "\\+" + FIGURE);

    /** « 3000+100>2000 3000+100>2000 2700+100 2700+100 »: payments by MTN and by Orange, then withdrawals by MTN and by Orange. */
    public String code() { return code(mtnIn) + " " + code(orangeIn) + " " + code(mtnOut) + " " + code(orangeOut); }
    private static String code(In in) { return in.rate + "+" + in.fixedXaf + ">" + in.aboveXaf; }
    private static String code(Out out) { return out.rate + "+" + out.fixedXaf; }
    /** Null when it is not exactly that. */
    public static ProviderRates parse(String code) {
        Matcher m = CODE.matcher(code == null || code.length() > 96 ? "" : code);
        if (!m.matches()) return null;
        int[] v = new int[m.groupCount()];
        for (int i = 0; i < v.length; i++) v[i] = Integer.parseInt(m.group(i + 1));
        return new ProviderRates(new In(v[0], v[1], v[2]), new In(v[3], v[4], v[5]), new Out(v[6], v[7]), new Out(v[8], v[9]));
    }

    /** « 3 %, plus 100 F au-dessus de 2 000 F », « 2,7 % + 100 F ». */
    static String words(In in) {
        return percent(in.rate) + (in.fixedXaf == 0 ? "" : in.aboveXaf == 0 ? " + " + francs(in.fixedXaf) : ", plus " + francs(in.fixedXaf) + " au-dessus de " + francs(in.aboveXaf));
    }
    static String words(Out out) { return percent(out.rate) + (out.fixedXaf == 0 ? "" : " + " + francs(out.fixedXaf)); }
    static String percent(int rate) { return java.math.BigDecimal.valueOf(rate, 3).stripTrailingZeros().toPlainString().replace('.', ',') + "\u00a0%"; }
    static String francs(long xaf) { return String.format(java.util.Locale.FRANCE, "%,d", xaf).replace('\u202f', '\u00a0') + "\u00a0F"; }

    // ---- The provider's own price list, in one line by network ----

    /**
     * Never under what the provider takes on a sum somebody can pay here: the dearest percentage, the dearest fixed part, and no
     * fixed part up to where the first tiers have none. Null when the list has a hole, or does not reach our sums.
     */
    public static In in(List<Tier> tiers) {
        List<Tier> ours = ours(tiers);
        if (ours == null) return null;
        // Where the fixed part begins, even when a tier without any goes on beside it; « up to 2 000 » then « from 2 000 »: above 2 000.
        long above = part(ours.getFirst()) > 0 ? 0 : ours.stream().filter(tier -> part(tier) > 0).mapToLong(tier -> Math.max(0, tier.minXaf - 1)).min().orElse(0);
        long next = above + 1;
        if (above > 0 && ours.stream().anyMatch(tier -> part(tier) == 0 && tier.maxXaf == next)) above = next;
        int fixed = ours.stream().mapToInt(ProviderRates::part).max().orElse(0);
        return new In(ours.stream().mapToInt(Tier::rate).max().orElse(0), fixed, fixed == 0 ? 0 : (int) Math.min(above, MAX_ABOVE_XAF));
    }
    public static Out out(List<Tier> tiers) {
        List<Tier> ours = ours(tiers);
        return ours == null ? null : new Out(ours.stream().mapToInt(Tier::rate).max().orElse(0), ours.stream().mapToInt(ProviderRates::part).max().orElse(0));
    }
    /** Whether {@link #in} says what each sum costs, and not only the dearest of several prices. */
    public static boolean exactIn(List<Tier> tiers) {
        List<Tier> ours = ours(tiers);
        if (ours == null || !plain(ours)) return false;
        var paid = ours.stream().filter(tier -> part(tier) > 0).toList();
        return paid.isEmpty() || paid.stream().allMatch(tier -> part(tier) == part(paid.getFirst())) && ours.subList(ours.size() - paid.size(), ours.size()).equals(paid);
    }
    public static boolean exactOut(List<Tier> tiers) {
        List<Tier> ours = ours(tiers);
        return ours != null && plain(ours) && ours.stream().allMatch(tier -> part(tier) == part(ours.getFirst()));
    }
    private static boolean plain(List<Tier> ours) {
        long reached = -1;
        for (Tier tier : ours) {
            if (tier.capped || tier.leastXaf > 0 || tier.rate != ours.getFirst().rate || reached >= 0 && tier.minXaf < reached) return false;
            reached = tier.maxXaf;
        }
        return true;
    }
    private static int part(Tier tier) { return Math.max(tier.fixedXaf, tier.leastXaf); }

    private static List<Tier> ours(List<Tier> tiers) {
        var sorted = tiers.stream().filter(t -> t.minXaf <= MAX_ABOVE_XAF && t.maxXaf >= 1).sorted(Comparator.comparingLong(Tier::minXaf)).toList();
        long reached = 0;
        for (Tier tier : sorted) {
            // The first one may begin at the provider's own smallest payment.
            if (reached > 0 && tier.minXaf > reached + 1 || reached == 0 && tier.minXaf > WithdrawalMinimum.LOWEST_XAF) return null;
            reached = Math.max(reached, tier.maxXaf);
        }
        return sorted.isEmpty() || reached < MAX_ABOVE_XAF ? null : sorted;
    }

    private In in(String method) {
        return switch (method) { case "cm.mtn" -> mtnIn; case "cm.orange" -> orangeIn; default -> throw new IllegalArgumentException("METHOD"); };
    }
    private Out out(String method) {
        return switch (method) { case "cm.mtn" -> mtnOut; case "cm.orange" -> orangeOut; default -> throw new IllegalArgumentException("METHOD"); };
    }
    private static int up(long amount, int rate) { return (int) Math.ceilDiv(amount * rate, (long) WHOLE); }
}

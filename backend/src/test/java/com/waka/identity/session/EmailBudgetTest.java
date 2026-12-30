package com.waka.identity.session;

import java.util.concurrent.atomic.AtomicLong;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Security review M1 (6 December 2026): one network address could use up the whole e-mail budget of the service
 * (200 an hour, 1 000 a day, unchanged) and so stop everybody, including a person deleting their account.
 */
class EmailBudgetTest {
    private final AtomicLong now = new AtomicLong(1_800_000_000_000L);
    private final EmailBudget budget = EmailBudget.standard(now::get);

    @Test void oneNetworkAddressGetsAtMostTenPercentOfTheHourlyBudget() {
        for (int i = 0; i < 19; i++) assertEquals(0, budget.acquire("v4:cb007107", EmailBudget.Use.ORDINARY));
        EmailBudget.Ticket last = budget.take("v4:cb007107", EmailBudget.Use.ORDINARY);
        assertTrue(last.counted());
        now.addAndGet(60_000);
        assertEquals(3_540, budget.acquire("v4:cb007107", EmailBudget.Use.ORDINARY), "the 21st waits until the first is an hour old");
        assertEquals(3_540, budget.acquire("v4:cb007107", EmailBudget.Use.ORDINARY), "a refusal counts nothing");
        assertEquals(0, budget.acquire("v4:c6336404", EmailBudget.Use.ORDINARY), "another address is not held back");
        assertEquals(0, budget.acquire("v4:cb007107", EmailBudget.Use.DELETION), "a deletion code has its own share per address");
        assertEquals(0, budget.acquire(null, EmailBudget.Use.ORDINARY), "nor an e-mail no visitor asked for");
        budget.release(last);
        assertEquals(0, budget.acquire("v4:cb007107", EmailBudget.Use.ORDINARY), "an e-mail that never left is given back");
        budget.release(last);
        assertEquals(3_540, budget.acquire("v4:cb007107", EmailBudget.Use.ORDINARY), "given back once only");
        assertEquals("EmailBudget.Ticket[REDACTED]", last.toString());
    }

    /** Second review M-1 (6 December 2026): one network address could take the whole reserve of the deletion codes. */
    @Test void oneNetworkAddressGetsAtMostFiveDeletionCodesAnHour() {
        for (int i = 0; i < EmailBudget.DELETIONS_PER_NETWORK_HOUR; i++) {
            assertEquals(0, budget.acquire("v4:cb007107", EmailBudget.Use.DELETION), "deletion code " + (i + 1));
            now.addAndGet(1_000);
        }
        EmailBudget.Ticket sixth = budget.take("v4:cb007107", EmailBudget.Use.DELETION);
        assertFalse(sixth.counted());
        assertEquals(3_595, sixth.waitSeconds(), "the sixth waits until the first is an hour old");
        assertEquals(0, budget.acquire("v6:20010db8000a0001", EmailBudget.Use.DELETION), "another network address is not held back");
        assertEquals(0, budget.acquire("v4:cb007107", EmailBudget.Use.ORDINARY), "the ordinary share is apart");
        now.addAndGet(3_600_000);
        assertEquals(0, budget.acquire("v4:cb007107", EmailBudget.Use.DELETION), "free again an hour later");
    }

    @Test void aFloodLeavesTheReserveToTheDeletionCodes() {
        // 180 ordinary e-mails from nine addresses: the other e-mails stop at 90 % of the hour.
        for (int network = 0; network < 9; network++) {
            for (int i = 0; i < 20; i++) assertEquals(0, budget.acquire("v4:0a00000" + network, EmailBudget.Use.ORDINARY));
        }
        assertEquals(3_600, budget.acquire("v4:0a0000ff", EmailBudget.Use.ORDINARY));
        assertEquals(3_600, budget.acquire(null, EmailBudget.Use.ORDINARY));
        // The last 20 of the hour are for deletion codes only; then nothing leaves at all.
        for (int i = 0; i < 20; i++) assertEquals(0, budget.acquire(null, EmailBudget.Use.DELETION), "deletion code " + (i + 1));
        assertEquals(3_600, budget.acquire(null, EmailBudget.Use.DELETION));
        now.addAndGet(3_600_000);
        assertEquals(0, budget.acquire("v4:0a0000ff", EmailBudget.Use.ORDINARY), "free again an hour later");
    }

    @Test void theDayKeepsItsOwnReserveToo() {
        // 900 ordinary e-mails over five hours (180 an hour), from addresses that change.
        for (int hour = 0; hour < 5; hour++) {
            for (int i = 0; i < 180; i++) assertEquals(0, budget.acquire("v4:" + hour + "-" + (i / 20), EmailBudget.Use.ORDINARY));
            now.addAndGet(3_600_000);
        }
        assertEquals(86_400 - 5 * 3_600, budget.acquire("v4:fresh", EmailBudget.Use.ORDINARY), "90 % of the day is used up");
        for (int i = 0; i < 100; i++) assertEquals(0, budget.acquire(null, EmailBudget.Use.DELETION), "deletion code " + (i + 1));
        assertTrue(budget.acquire(null, EmailBudget.Use.DELETION) > 0, "1 000 a day in all, never more");
    }

    /** Founder, 6 December 2026: a raise is the limit in force, the reserve and the shares in the same proportions. */
    @Test void aRaiseScalesTheReserveAndTheSharesThenEndsByItself() {
        budget.raise(1_000, 5_000, now.get() + 86_400_000);
        assertUsage(1_000, 5_000, 0, 0);
        for (int i = 0; i < 100; i++) assertEquals(0, budget.acquire("v4:cb007107", EmailBudget.Use.ORDINARY), "address e-mail " + (i + 1));
        assertTrue(budget.acquire("v4:cb007107", EmailBudget.Use.ORDINARY) > 0, "10 % of the hour for one address");
        for (int i = 0; i < 25; i++) assertEquals(0, budget.acquire("v4:cb007107", EmailBudget.Use.DELETION), "deletion code " + (i + 1));
        assertTrue(budget.acquire("v4:cb007107", EmailBudget.Use.DELETION) > 0, "the deletion codes of one address grow with the hour");
        while (budget.acquire(null, EmailBudget.Use.ORDINARY) == 0) { /* up to the ordinary limit */ }
        assertEquals(925, budget.usage().usedHour(), "the ordinary e-mails stop at 900, 90 % of the raised hour, deletion codes apart");
        for (int i = 0; i < 75; i++) assertEquals(0, budget.acquire(null, EmailBudget.Use.DELETION));
        assertTrue(budget.acquire(null, EmailBudget.Use.DELETION) > 0, "1 000 an hour in all");
        assertUsage(1_000, 5_000, 1_000, 1_000);
        // At its end, the default comes back by itself.
        now.addAndGet(86_400_001);
        assertEquals(200, budget.usage().perHour());
        assertEquals(1_000, budget.usage().perDay());
        assertEquals(0, budget.acquire("v4:cb007107", EmailBudget.Use.ORDINARY));
    }

    /**
     * Review 5 (M2): 300 e-mails in the last half hour of a raise, more than the default hour. At its end the default
     * starts afresh: without it, every code (deletion codes included) would wait until those leave the hour. Review 7
     * (M3): an address that used its share of the raised hour still waits until those e-mails are an hour old, for its
     * ordinary e-mails as for its deletion codes; the other addresses are not held back.
     */
    @Test void theEndOfARaiseStartsTheDefaultAfresh() {
        budget.raise(1_000, 5_000, now.get() + 86_400_000);
        now.addAndGet(86_400_000 - 1_800_000);
        for (int i = 0; i < 300; i++) assertEquals(0, budget.acquire("v4:" + (i / 50), EmailBudget.Use.ORDINARY));
        for (int i = 0; i < 25; i++) assertEquals(0, budget.acquire("v4:cb007107", EmailBudget.Use.DELETION));
        now.addAndGet(1_800_000);
        assertUsage(200, 1_000, 0, 0);
        assertEquals(0, budget.acquire("v4:c6336404", EmailBudget.Use.ORDINARY), "a sign-in code, from another address");
        assertEquals(0, budget.acquire("v6:20010db8000a0001", EmailBudget.Use.DELETION), "a deletion code, from another address");
        assertEquals(1_800, budget.acquire("v4:0", EmailBudget.Use.ORDINARY), "the address that used 50 of its raised share waits for them");
        assertEquals(1_800, budget.acquire("v4:cb007107", EmailBudget.Use.DELETION), "its deletion codes too");
        now.addAndGet(1_800_000);
        assertEquals(0, budget.acquire("v4:0", EmailBudget.Use.ORDINARY), "free again once they are an hour old");
        assertEquals(0, budget.acquire("v4:cb007107", EmailBudget.Use.DELETION));
    }

    /**
     * Review 7 (M3): raising, using and ending again and again never sends more. Five raises to 10 000 e-mails an hour,
     * each used up then ended at once: the ordinary e-mails of those 24 hours stop at 10 000 (five times 9 000 without
     * the 24-hour count), and an address that used its share of the first raised hour stays held back by it, in the
     * default budget and in the next raises alike. The deletion codes keep their reserve.
     */
    @Test void fiveRaisesUsedUpAndEndedNeverSendMoreThanTenThousandOrdinaryEmailsInADay() {
        int sent = 0;
        for (int raise = 1; raise <= 5; raise++) {
            budget.raise(10_000, 10_000, now.get() + 3_600_000);
            if (raise == 1) {
                while (budget.acquire("v4:cb007107", EmailBudget.Use.ORDINARY) == 0) sent++;
                assertEquals(1_000, sent, "10 % of the raised hour for one address");
            }
            assertTrue(budget.acquire("v4:cb007107", EmailBudget.Use.ORDINARY) > 0, "its share stays spent, raise " + raise);
            while (budget.acquire(null, EmailBudget.Use.ORDINARY) == 0) sent++;
            budget.reset();
            assertTrue(budget.acquire("v4:cb007107", EmailBudget.Use.ORDINARY) > 0, "and in the default budget, after raise " + raise);
            now.addAndGet(60_000);
        }
        assertEquals(EmailBudget.MAX_PER_DAY, sent);
        assertTrue(budget.usage().ceilingReached());
        assertTrue(budget.usage().reachedDay());
        assertEquals(0, budget.usage().ordinaryLeft24h());
        assertEquals(0, budget.acquire(null, EmailBudget.Use.DELETION), "the deletion codes keep their reserve");
        assertTrue(budget.acquire("v4:c6336404", EmailBudget.Use.ORDINARY) > 0, "a fresh address waits too");
        now.addAndGet(86_400_000);
        assertEquals(0, budget.acquire("v4:c6336404", EmailBudget.Use.ORDINARY), "free again 24 hours later");
        assertEquals(EmailBudget.MAX_PER_DAY - 1, budget.usage().ordinaryLeft24h());
    }

    /** A higher raise keeps the counts; a lower one (or a reset of the raise) starts afresh; a reset without a raise changes nothing. */
    @Test void onlyALowerBudgetStartsAfresh() {
        budget.raise(1_000, 5_000, now.get() + 86_400_000);
        for (int i = 0; i < 300; i++) assertEquals(0, budget.acquire(null, EmailBudget.Use.ORDINARY));
        budget.raise(2_000, 10_000, now.get() + 86_400_000);
        assertUsage(2_000, 10_000, 300, 300);
        budget.raise(2_000, 10_000, now.get() + 3_600_000);
        assertUsage(2_000, 10_000, 300, 300);
        budget.raise(400, 2_000, now.get() + 86_400_000);
        assertUsage(400, 2_000, 0, 0);
        for (int i = 0; i < 10; i++) assertEquals(0, budget.acquire(null, EmailBudget.Use.ORDINARY));
        budget.reset();
        assertUsage(200, 1_000, 0, 0);
        for (int i = 0; i < 10; i++) assertEquals(0, budget.acquire(null, EmailBudget.Use.ORDINARY));
        budget.reset();
        assertUsage(200, 1_000, 10, 10);
    }

    /**
     * Review 5 (M2): a deletion code takes its own reserve first, whatever the ordinary e-mails counted, then the room they
     * leave; in all never more than the whole budget.
     */
    @Test void aDeletionCodeTakesItsOwnReserveFirstThenTheRoomLeft() {
        for (int i = 0; i < 20; i++) assertEquals(0, budget.acquire(null, EmailBudget.Use.DELETION), "deletion code " + (i + 1));
        for (int i = 0; i < 180; i++) assertEquals(0, budget.acquire(null, EmailBudget.Use.ORDINARY), "ordinary e-mail " + (i + 1));
        assertTrue(budget.acquire(null, EmailBudget.Use.ORDINARY) > 0);
        assertTrue(budget.acquire(null, EmailBudget.Use.DELETION) > 0, "200 in all");
        EmailBudget fresh = EmailBudget.standard(now::get);
        for (int i = 0; i < 30; i++) assertEquals(0, fresh.acquire(null, EmailBudget.Use.DELETION), "deletion code " + (i + 1));
        for (int i = 0; i < 170; i++) assertEquals(0, fresh.acquire(null, EmailBudget.Use.ORDINARY), "ordinary e-mail " + (i + 1));
        assertTrue(fresh.acquire(null, EmailBudget.Use.ORDINARY) > 0, "the ten deletion codes past their reserve used the ordinary room");
        assertTrue(fresh.usage().reached());
        assertEquals(200, fresh.usage().usedHour());
    }

    @Test void aRaiseIsNeverBelowTheDefaultNorInThePastAndResetEndsIt() {
        assertThrows(IllegalArgumentException.class, () -> budget.raise(199, 5_000, now.get() + 1_000));
        assertThrows(IllegalArgumentException.class, () -> budget.raise(200, 999, now.get() + 1_000));
        assertThrows(IllegalArgumentException.class, () -> budget.raise(1_001, 1_000, now.get() + 1_000));
        assertThrows(IllegalArgumentException.class, () -> budget.raise(1_000, 5_000, now.get()));
        assertUsage(200, 1_000, 0, 0);
        budget.raise(2_000, 10_000, now.get() + 1_000);
        for (int i = 0; i < 300; i++) assertEquals(0, budget.acquire(null, EmailBudget.Use.ORDINARY));
        budget.reset();
        // Review 5 (M2): the default starts afresh, so the codes leave at once.
        assertUsage(200, 1_000, 0, 0);
        assertEquals(0, budget.acquire(null, EmailBudget.Use.ORDINARY));
        assertEquals(0, budget.acquire(null, EmailBudget.Use.DELETION));
    }

    /** The founder's alerts hear of each counted e-mail from 80 %; a failing listener never stops an e-mail. */
    @Test void theWatcherHearsFromEightyPercentAndNeverStopsAnEmail() {
        var heard = new java.util.ArrayList<EmailBudget.Usage>();
        budget.watch(usage -> { heard.add(usage); throw new IllegalStateException("ALERT_FAILED"); });
        for (int i = 0; i < 159; i++) assertEquals(0, budget.acquire(null, EmailBudget.Use.ORDINARY));
        assertTrue(heard.isEmpty());
        assertEquals(0, budget.acquire(null, EmailBudget.Use.ORDINARY));
        assertEquals(1, heard.size());
        assertEquals(java.util.List.of(200, 1_000, 160, 160, 180, 900, 160, 160), java.util.List.of(heard.getFirst().perHour(), heard.getFirst().perDay(),
                heard.getFirst().usedHour(), heard.getFirst().usedDay(), heard.getFirst().ordinaryPerHour(), heard.getFirst().ordinaryPerDay(),
                heard.getFirst().ordinaryHour(), heard.getFirst().ordinaryDay()));
        assertTrue(heard.getFirst().nearHour());
        assertFalse(heard.getFirst().nearDay());
        while (budget.acquire(null, EmailBudget.Use.ORDINARY) == 0) { /* up to 180 */ }
        assertEquals(21, heard.size(), "each counted e-mail from 160 to 180, none for a refusal");
        assertFalse(heard.get(19).reached(), "179: the ordinary e-mails still leave");
        // Review 5 (M3): the 180th fills the ordinary share: from now on, sign-up and new-password codes are refused.
        assertTrue(heard.getLast().near());
        assertTrue(heard.getLast().reachedHour());
        assertFalse(heard.getLast().reachedDay());
        assertTrue(heard.getLast().reached());
    }

    private void assertUsage(int perHour, int perDay, int usedHour, int usedDay) {
        EmailBudget.Usage usage = budget.usage();
        assertEquals(java.util.List.of(perHour, perDay, usedHour, usedDay), java.util.List.of(usage.perHour(), usage.perDay(), usage.usedHour(), usage.usedDay()));
    }

    @Test void theReserveMustLeaveRoomForTheOtherEmails() {
        assertThrows(IllegalArgumentException.class, () -> new EmailBudget(now::get, 10, 20, 2, 10, 2));
        assertThrows(IllegalArgumentException.class, () -> new EmailBudget(now::get, 10, 20, 2, 1, 0));
        assertThrows(IllegalArgumentException.class, () -> new EmailBudget(now::get, 10, 20, 0, 1, 1));
        assertEquals("EmailBudget[REDACTED]", budget.toString());
    }
}

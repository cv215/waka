package com.waka.notifications;

import com.waka.notifications.ScreenSignals.News;
import com.waka.notifications.ScreenSignals.Part;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 15 December 2026 (« Oui, après l'installation »): a phone keeps one question open, the server answers « something
 * changed » and nothing else, and the screen reads again through its usual routes.
 */
class ScreenSignalsTest {
    private final AtomicLong now = new AtomicLong(1_000_000);
    private final ScreenSignals signals = new ScreenSignals(3, 5, now::get);
    private final UUID aline = UUID.randomUUID(), paul = UUID.randomUUID();
    private final List<News> heard = new ArrayList<>();

    /** The mark a phone holds once it has asked for the first time. */
    private String mark(UUID account) {
        List<News> first = new ArrayList<>();
        assertNull(signals.listen(account, null, first::add));
        return first.getFirst().next();
    }

    @Test void theFirstQuestionIsAnsweredAtOnceWithAMarkAndAsksToReadEverything() {
        assertNull(signals.listen(aline, null, heard::add));
        assertEquals(1, heard.size());
        assertEquals(Set.of(Part.values()), heard.getFirst().parts());
        assertTrue(ScreenSignals.isMark(heard.getFirst().next()));
        assertEquals(0, signals.lines());
    }

    @Test void aPhoneWaitsUntilSomethingOfItsOwnChanges() {
        String mark = mark(aline);
        assertNotNull(signals.listen(aline, mark, heard::add));
        assertTrue(heard.isEmpty());
        assertEquals(1, signals.lines());
        signals.changed(paul, Part.RIDES);
        assertTrue(heard.isEmpty(), "somebody else's change wakes nobody");
        signals.changed(aline, Part.RIDES);
        assertEquals(Set.of(Part.RIDES), heard.getFirst().parts());
        assertNotEquals(mark, heard.getFirst().next());
        assertEquals(0, signals.lines());
    }

    @Test void aChangeBetweenTwoQuestionsIsNotLost() {
        String mark = mark(aline);
        signals.changed(aline, Part.PROPOSALS);
        signals.changed(aline, Part.PROPOSALS);
        assertNull(signals.listen(aline, mark, heard::add));
        assertEquals(Set.of(Part.PROPOSALS), heard.getFirst().parts());
        // Heard: the next question waits again.
        assertNotNull(signals.listen(aline, heard.getFirst().next(), heard::add));
        assertEquals(1, heard.size());
    }

    @Test void aMarkTheServerDoesNotKnowAsksToReadEverything() {
        String old = mark(aline);
        ScreenSignals restarted = new ScreenSignals(3, 5, now::get);
        assertNull(restarted.listen(aline, old, heard::add));
        assertEquals(Set.of(Part.values()), heard.getFirst().parts());
        // Another account's mark says nothing either.
        heard.clear();
        mark(paul);
        assertNull(signals.listen(paul, old, heard::add));
        assertEquals(Set.of(Part.values()), heard.getFirst().parts());
    }

    @Test void aMarkTellsNothingAboutTheOthers() {
        // A shared counter would let anyone measure how many rides the whole service makes.
        String before = mark(aline);
        signals.listen(paul, mark(paul), news -> { });
        for (int i = 0; i < 50; i++) signals.changed(paul, Part.RIDES);
        assertEquals(before, mark(aline));
    }

    @Test void thePhoneThatLeavesGivesItsPlaceBackAndHearsNothingMore() {
        var line = signals.listen(aline, mark(aline), heard::add);
        assertTrue(line.leave());
        assertEquals(0, signals.lines());
        assertFalse(line.leave(), "left once only");
        signals.changed(aline, Part.RIDES);
        assertTrue(heard.isEmpty());
        assertEquals(0, signals.lines());
    }

    @Test void anAccountKeepsThreeQuestionsOpenAtMost() {
        String mark = mark(aline);
        for (int i = 0; i < 3; i++) assertNotNull(signals.listen(aline, mark, heard::add));
        assertThrows(ScreenSignals.Full.class, () -> signals.listen(aline, mark, heard::add));
        assertEquals(3, signals.lines());
        assertNotNull(signals.listen(paul, mark(paul), news -> { }), "another account still has its place");
        signals.changed(aline, Part.RIDES);
        assertEquals(3, heard.size());
        assertNotNull(signals.listen(aline, heard.getFirst().next(), heard::add));
    }

    @Test void theServerKeepsALimitedNumberOfQuestionsOpenInAll() {
        for (int i = 0; i < 5; i++) { UUID someone = UUID.randomUUID(); assertNotNull(signals.listen(someone, mark(someone), heard::add)); }
        UUID last = UUID.randomUUID();
        String mark = mark(last);
        assertThrows(ScreenSignals.Full.class, () -> signals.listen(last, mark, heard::add));
        assertEquals(5, signals.lines());
    }

    @Test void anAccountNobodyListensForTakesNoPlace() {
        for (int i = 0; i < 100; i++) signals.changed(UUID.randomUUID(), Part.RIDES);
        assertEquals(0, signals.accounts());
        String mark = mark(aline);
        var line = signals.listen(aline, mark, heard::add);
        now.addAndGet(ScreenSignals.KEEP.plusSeconds(1).toMillis());
        signals.forgetQuietAccounts();
        assertEquals(1, signals.accounts(), "still listening: kept");
        line.leave();
        now.addAndGet(ScreenSignals.KEEP.plusSeconds(1).toMillis());
        signals.forgetQuietAccounts();
        assertEquals(0, signals.accounts());
        // Changes alone never keep an account nobody listens for.
        mark(paul);
        now.addAndGet(ScreenSignals.KEEP.plusSeconds(1).toMillis());
        signals.changed(paul, Part.RIDES);
        signals.forgetQuietAccounts();
        assertEquals(0, signals.accounts());
        // Back after that: everything is read again, nothing is missed.
        assertNull(signals.listen(aline, mark, heard::add));
        assertEquals(Set.of(Part.values()), heard.getFirst().parts());
    }

    @Test void aListenerThatFailsStopsNeitherTheOthersNorTheWriteThatTellsIt() {
        String mark = mark(aline);
        signals.listen(aline, mark, news -> { throw new IllegalStateException("gone"); });
        signals.listen(aline, mark, heard::add);
        assertDoesNotThrow(() -> signals.changed(aline, Part.RIDES));
        assertEquals(1, heard.size());
        assertEquals(0, signals.lines());
    }

    @Test void aMalformedMarkIsRefused() {
        for (String wrong : new String[] { "", "0", "x.1", "0123456789abcdef", "0123456789abcdef.", "0123456789abcdef.-1", "0123456789ABCDEF.1",
                "0123456789abcdef.12345678901234567890", "0123456789abcdef.1 " }) {
            assertFalse(ScreenSignals.isMark(wrong), wrong);
            assertThrows(IllegalArgumentException.class, () -> signals.listen(aline, wrong, heard::add), wrong);
        }
        assertEquals(0, signals.lines());
    }

    @Test void manyWritesAndManyPhonesAtOnceLoseNoChange() throws Exception {
        ScreenSignals shared = new ScreenSignals(3, 1000, System::currentTimeMillis);
        int phones = 40, changes = 400;
        List<UUID> people = new ArrayList<>();
        for (int i = 0; i < phones; i++) people.add(UUID.randomUUID());
        CountDownLatch ready = new CountDownLatch(phones), done = new CountDownLatch(phones);
        AtomicInteger[] told = new AtomicInteger[phones];
        java.util.concurrent.atomic.AtomicBoolean over = new java.util.concurrent.atomic.AtomicBoolean();
        java.util.concurrent.ConcurrentHashMap<UUID, String> marks = new java.util.concurrent.ConcurrentHashMap<>();
        List<Thread> listeners = new ArrayList<>();
        for (int i = 0; i < phones; i++) {
            int me = i;
            told[i] = new AtomicInteger();
            listeners.add(Thread.ofPlatform().start(() -> {
                String mark = null;
                while (true) {
                    var answer = new java.util.concurrent.ArrayBlockingQueue<News>(1);
                    var line = shared.listen(people.get(me), mark, answer::add);
                    News news = null;
                    try { while (news == null) { news = answer.poll(20, TimeUnit.MILLISECONDS); if (news == null && over.get() && line != null && line.leave()) { marks.put(people.get(me), mark); done.countDown(); return; } } }
                    catch (InterruptedException stop) { return; }
                    if (mark == null) ready.countDown(); else told[me].incrementAndGet();
                    mark = news.next();
                }
            }));
        }
        assertTrue(ready.await(10, TimeUnit.SECONDS));
        List<Thread> writers = new ArrayList<>();
        for (int w = 0; w < 4; w++) writers.add(Thread.ofPlatform().start(() -> { for (int n = 0; n < changes / 4; n++) people.forEach(p -> shared.changed(p, Part.RIDES)); }));
        for (Thread w : writers) w.join();
        over.set(true);
        assertTrue(done.await(20, TimeUnit.SECONDS));
        for (int i = 0; i < phones; i++) {
            assertTrue(told[i].get() > 0);
            // The last mark heard covers the very last change: nothing is left to tell.
            List<News> left = new ArrayList<>();
            assertNotNull(shared.listen(people.get(i), marks.get(people.get(i)), left::add));
            assertTrue(left.isEmpty());
        }
        assertEquals(phones, shared.lines());
    }

    @Test void theTimesThePhoneAndTheServerAgreeOn() {
        assertEquals(Duration.ofSeconds(25), ScreenSignals.HOLD);
        assertTrue(ScreenSignals.KEEP.compareTo(ScreenSignals.HOLD.multipliedBy(2)) > 0);
    }
}

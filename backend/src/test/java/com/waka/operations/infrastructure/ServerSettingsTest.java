package com.waka.operations.infrastructure;

import com.waka.identity.session.PersistentSessionService;
import java.io.IOException;
import java.util.Properties;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

/** Founder, 15 December 2026: many people at once. Settings that hold only together, so none is changed alone. */
class ServerSettingsTest {
    private static final String DRIVER = "spring.datasource.hikari.data-source-properties.";

    private static Properties settings() throws IOException {
        var all = new Properties();
        try (var file = ServerSettingsTest.class.getResourceAsStream("/application.properties")) { all.load(file); }
        return all;
    }

    /** When too many people write at once, those who only look still find somebody to serve them. */
    @Test void thoseWhoWaitToWriteNeverTakeAllTheThreads() throws IOException {
        int threads = Integer.parseInt(settings().getProperty("server.tomcat.threads.max"));
        assertTrue(threads - PersistentSessionService.MOST_WAITING >= 40, "threads kept for reading");
        // And the other way round: when every screen waits for a slow database, somebody still books and pays.
        assertTrue(threads - PersistentSessionService.MOST_WAITING - PersistentSessionService.MOST_LOOKING - PersistentSessionService.MOST_SENDING >= 20, "threads kept whoever waits");
    }

    /** « One state » and « held until it is kept » are only true at this level: never left to the database's own settings. */
    @Test void theDatabaseLevelIsTheOneTheServerCountsOn() throws IOException {
        assertEquals("TRANSACTION_REPEATABLE_READ", settings().getProperty("spring.datasource.hikari.transaction-isolation"));
    }

    /** One third of the exchanges with the database carried nothing: the same questions are prepared once. */
    @Test void theDatabaseIsNotAskedAgainWhatTheConnectionKnows() throws IOException {
        var all = settings();
        for (String kept : new String[] { "useLocalSessionState", "cachePrepStmts", "useServerPrepStmts" }) {
            assertEquals("true", all.getProperty(DRIVER + kept), kept);
        }
        assertEquals("250", all.getProperty(DRIVER + "prepStmtCacheSize"));
        assertEquals("4096", all.getProperty(DRIVER + "prepStmtCacheSqlLimit"));
    }

    /** Ten seconds without an answer (measured on 16 December 2026): those who knock meanwhile wait at the door, they are not sent away. */
    @Test void thoseWhoKnockDuringASlowMomentWait() throws IOException {
        assertTrue(Integer.parseInt(settings().getProperty("server.tomcat.accept-count", "100")) >= 1_000);
    }
}

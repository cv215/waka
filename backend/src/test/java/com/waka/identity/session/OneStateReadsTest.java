package com.waka.identity.session;

import java.lang.reflect.Proxy;
import java.sql.Connection;
import java.sql.SQLException;
import java.sql.Statement;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.datasource.AbstractDataSource;
import org.springframework.jdbc.datasource.DataSourceUtils;
import org.springframework.transaction.TransactionException;
import org.springframework.transaction.support.TransactionSynchronizationManager;
import org.springframework.transaction.support.TransactionTemplate;

import static org.junit.jupiter.api.Assertions.*;

/** Founder, 15 December 2026: hundreds of screens are read each second; each read opens and closes in two exchanges. */
class OneStateReadsTest {
    private final List<String> done = new ArrayList<>();
    private String failing = "nothing";
    private final AbstractDataSource source = new AbstractDataSource() {
        @Override public Connection getConnection() { return connection(); }
        @Override public Connection getConnection(String user, String password) { throw new UnsupportedOperationException(); }
    };
    private final TransactionTemplate reading = new TransactionTemplate(new OneStateReads(source));
    { reading.setReadOnly(true); }

    private Connection connection() {
        return (Connection) Proxy.newProxyInstance(getClass().getClassLoader(), new Class<?>[] { Connection.class }, (proxy, method, args) -> {
            if (method.getName().equals("createStatement")) return statement();
            if (method.getName().equals("equals")) return proxy == args[0];
            if (method.getName().equals("hashCode")) return System.identityHashCode(proxy);
            done.add(method.getName());
            return null;
        });
    }
    private Statement statement() {
        return (Statement) Proxy.newProxyInstance(getClass().getClassLoader(), new Class<?>[] { Statement.class }, (proxy, method, args) -> {
            if (!method.getName().equals("execute")) return null;
            done.add((String) args[0]);
            if (failing.equals(args[0])) throw new SQLException("link lost", "08S01");
            return false;
        });
    }

    @AfterEach void nothingIsLeftOnTheThread() {
        assertFalse(TransactionSynchronizationManager.isActualTransactionActive());
        assertFalse(TransactionSynchronizationManager.isCurrentTransactionReadOnly());
        assertFalse(TransactionSynchronizationManager.hasResource(source));
    }

    @Test void aReadOpensAndClosesInTwoExchanges() {
        assertEquals("seen", reading.execute(status -> {
            assertTrue(TransactionSynchronizationManager.isActualTransactionActive());
            assertTrue(TransactionSynchronizationManager.isCurrentTransactionReadOnly());
            assertSame(DataSourceUtils.getConnection(source), DataSourceUtils.getConnection(source), "everything read on the same connection");
            return "seen";
        }));
        assertEquals(List.of("START TRANSACTION READ ONLY", "COMMIT", "close"), done);
    }

    @Test void aReadThatFailsIsClosedToo() {
        assertThrows(IllegalStateException.class, () -> reading.execute(status -> { throw new IllegalStateException("refused"); }));
        assertEquals(List.of("START TRANSACTION READ ONLY", "ROLLBACK", "close"), done);
    }

    /** Given to somebody else, it would still show him the old state, and refuse what he writes. */
    @Test void aConnectionThatMayStillBeReadingIsNeverUsedAgain() {
        failing = "COMMIT";
        assertThrows(TransactionException.class, () -> reading.execute(status -> "seen"));
        assertEquals(List.of("START TRANSACTION READ ONLY", "COMMIT", "abort", "ROLLBACK", "close"), done);
        done.clear();
        failing = "ROLLBACK";
        assertThrows(RuntimeException.class, () -> reading.execute(status -> { throw new IllegalStateException("refused"); }));
        assertEquals(List.of("START TRANSACTION READ ONLY", "ROLLBACK", "abort", "ROLLBACK", "close"), done);
    }

    @Test void aReadThatCannotStartGivesItsConnectionBack() {
        failing = "START TRANSACTION READ ONLY";
        assertThrows(TransactionException.class, () -> reading.execute(status -> fail("never asked")));
        assertEquals(List.of("START TRANSACTION READ ONLY", "abort", "ROLLBACK", "close"), done);
    }
}

package com.waka.identity.session;

import java.sql.Connection;
import java.sql.SQLException;
import java.util.Objects;
import javax.sql.DataSource;
import org.springframework.jdbc.datasource.ConnectionHolder;
import org.springframework.jdbc.support.JdbcUtils;
import org.springframework.transaction.CannotCreateTransactionException;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.TransactionSystemException;
import org.springframework.transaction.support.AbstractPlatformTransactionManager;
import org.springframework.transaction.support.DefaultTransactionStatus;
import org.springframework.transaction.support.TransactionSynchronizationManager;

/**
 * Reads in one committed state of the database, in which MySQL refuses any write (founder, 15 December 2026: many people at
 * once). The same as the usual read-only transaction, opened and closed in two exchanges with the database instead of five:
 * hundreds of screens are read each second, and a connection was busy a third of the time for that alone. The state is the
 * one of the first question asked, as MySQL keeps by default (REPEATABLE READ).
 */
final class OneStateReads extends AbstractPlatformTransactionManager {
    private final transient DataSource source;
    private static final class Read { private ConnectionHolder holder; }

    OneStateReads(DataSource source) { this.source = Objects.requireNonNull(source); }

    @Override protected Object doGetTransaction() {
        Read read = new Read();
        read.holder = (ConnectionHolder) TransactionSynchronizationManager.getResource(source);
        return read;
    }
    /** Never inside another one: the caller checks it, and suspending is not supported here. */
    @Override protected boolean isExistingTransaction(Object transaction) { return ((Read) transaction).holder != null; }

    @Override protected void doBegin(Object transaction, TransactionDefinition definition) {
        Connection connection = null;
        try {
            connection = source.getConnection();
            say(connection, "START TRANSACTION READ ONLY");
        } catch (SQLException | RuntimeException refused) {
            if (connection != null) {
                forget(connection);
                JdbcUtils.closeConnection(connection);
            }
            throw new CannotCreateTransactionException("READ_NOT_OPENED", refused);
        }
        ConnectionHolder holder = new ConnectionHolder(connection);
        holder.setSynchronizedWithTransaction(true);
        ((Read) transaction).holder = holder;
        TransactionSynchronizationManager.bindResource(source, holder);
    }
    @Override protected void doCommit(DefaultTransactionStatus status) { end(status, "COMMIT"); }
    @Override protected void doRollback(DefaultTransactionStatus status) { end(status, "ROLLBACK"); }

    @Override protected void doCleanupAfterCompletion(Object transaction) {
        ConnectionHolder holder = ((Read) transaction).holder;
        TransactionSynchronizationManager.unbindResource(source);
        Connection connection = holder.getConnection();
        holder.clear();
        JdbcUtils.closeConnection(connection);
    }

    private static void end(DefaultTransactionStatus status, String how) {
        Connection connection = ((Read) status.getTransaction()).holder.getConnection();
        try { say(connection, how); }
        catch (SQLException | RuntimeException unknown) {
            forget(connection);
            throw new TransactionSystemException("READ_NOT_CLOSED", unknown);
        }
    }
    /**
     * Perhaps still in its old state: given to somebody else, it would show him that state and refuse what he writes. Cut,
     * then used once more, so that the pool learns it is dead.
     */
    private static void forget(Connection connection) {
        try { connection.abort(Runnable::run); } catch (SQLException | RuntimeException already) { /* cut already */ }
        try { say(connection, "ROLLBACK"); } catch (SQLException | RuntimeException dead) { /* as wanted */ }
    }
    private static void say(Connection connection, String what) throws SQLException {
        try (var statement = connection.createStatement()) { statement.execute(what); }
    }
}

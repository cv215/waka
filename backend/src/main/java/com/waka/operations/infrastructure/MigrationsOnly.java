package com.waka.operations.infrastructure;

import java.util.Map;
import java.util.regex.Pattern;
import org.flywaydb.core.Flyway;
import org.flywaydb.core.api.FlywayException;

/**
 * Founder, 16 December 2026: the account with which the service reads and writes may no longer change the tables, nor touch
 * a line of the money history once written. Before the service starts, {@code tools/serveur/preparer-base.sh} runs this
 * same program once with an account created for that minute only: it applies the migrations and stops. The service then
 * finds nothing left to apply.
 */
public final class MigrationsOnly {
    /** The database of production alone, on this machine, encrypted: the same rule as the service itself. */
    private static final Pattern DATABASE = Pattern.compile("jdbc:mysql://127\\.0\\.0\\.1:\\d{1,5}/waka_prod\\?sslMode=VERIFY_CA&.+");

    private MigrationsOnly() { }

    public static boolean asked(Map<String, String> environment) { return "on".equals(environment.get("WAKA_MIGRATIONS_ONLY")); }

    /** Zero when every migration is applied. Nothing secret is ever written: the failure's class and the migration only. */
    public static int run(Map<String, String> environment) {
        String url = environment.getOrDefault("WAKA_DB_URL", "");
        if (!DATABASE.matcher(url).matches()) {
            System.err.println("MIGRATIONS_REFUSED DATABASE_NOT_ALLOWED");
            return 2;
        }
        // Flyway's own lines would write the database's address; ours say what is needed.
        ((ch.qos.logback.classic.Logger) org.slf4j.LoggerFactory.getLogger(org.slf4j.Logger.ROOT_LOGGER_NAME)).setLevel(ch.qos.logback.classic.Level.WARN);
        try {
            var result = Flyway.configure(MigrationsOnly.class.getClassLoader())
                    // A migration may take longer than a request of the service.
                    .dataSource(url.replaceFirst("([?&])socketTimeout=\\d+", "$1socketTimeout=600000"), environment.get("WAKA_DB_USER"),
                            environment.get("WAKA_DB_PASSWORD"))
                    .locations("classpath:db/migration").createSchemas(false).baselineOnMigrate(false).cleanDisabled(true).validateOnMigrate(true)
                    .load().migrate();
            System.out.println("MIGRATIONS_APPLIED count=" + result.migrationsExecuted + " version=" + result.targetSchemaVersion);
            return 0;
        } catch (FlywayException failure) {
            // The first line names the migration; the next ones may quote what the tables hold.
            String first = String.valueOf(failure.getMessage()).strip().lines().findFirst().orElse("");
            System.err.println("MIGRATIONS_FAILED " + failure.getClass().getSimpleName() + " code=" + failure.getErrorCode() + " "
                    + (first.startsWith("Failed to execute script ") ? first : ""));
            return 1;
        }
    }
}

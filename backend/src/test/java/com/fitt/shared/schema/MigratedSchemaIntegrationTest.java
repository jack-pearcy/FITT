package com.fitt.shared.schema;

import org.junit.jupiter.api.Tag;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;
import org.testcontainers.containers.MySQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

import static org.assertj.core.api.Assertions.assertThat;

// Starts the application the way production does: Flyway builds the schema from
// the migration files on a real MySQL, and Hibernate only validates it.
//
// Every other test lets Hibernate create the tables from the entities, so a
// migration that disagrees with its entity (a missing column, a wrong type)
// passes all of them and then stops the server on its next deploy. Here that
// disagreement fails the build instead: the context does not start.
@SpringBootTest(properties = {
        "spring.jpa.hibernate.ddl-auto=validate",
        "spring.flyway.enabled=true"
})
@ActiveProfiles("integration")
@Testcontainers
@Tag("integration")
class MigratedSchemaIntegrationTest {

    @Container
    @ServiceConnection
    static MySQLContainer<?> mysql = new MySQLContainer<>("mysql:8.4");

    @Autowired
    private JdbcTemplate jdbc;

    @Test
    void theMigrations_buildASchemaTheEntitiesAccept() {
        // Reaching this line is the test: validation ran while the context started.
        Integer applied = jdbc.queryForObject(
                "select count(*) from flyway_schema_history where success = 1", Integer.class);
        assertThat(applied).isGreaterThanOrEqualTo(13);

        Integer mfaTables = jdbc.queryForObject("select count(*) from information_schema.tables"
                + " where table_schema = database()"
                + " and table_name in ('user_totp', 'mfa_recovery_codes', 'mfa_challenges')", Integer.class);
        assertThat(mfaTables).isEqualTo(3);

        Integer linkTables = jdbc.queryForObject("select count(*) from information_schema.tables"
                + " where table_schema = database() and table_name = 'device_link_codes'", Integer.class);
        assertThat(linkTables).isEqualTo(1);

        // V12's guard: open_owner_id is not mapped in the entity, and validate
        // accepts a column the entity does not name.
        Integer openOwnerKey = jdbc.queryForObject("select count(*) from information_schema.statistics"
                + " where table_schema = database() and table_name = 'workout_sessions'"
                + " and index_name = 'uk_workout_sessions_open_owner' and column_name = 'open_owner_id'"
                + " and non_unique = 0", Integer.class);
        assertThat(openOwnerKey).isEqualTo(1);

        // V13's keys: a client id is unique inside its owner, session or entry.
        // Two columns in each key, so three keys make six rows here.
        Integer clientIdKeyColumns = jdbc.queryForObject("select count(*) from information_schema.statistics"
                + " where table_schema = database() and non_unique = 0"
                + " and index_name in ('uk_workout_sessions_owner_client',"
                + " 'uk_exercise_entries_session_client', 'uk_set_entries_entry_client')", Integer.class);
        assertThat(clientIdKeyColumns).isEqualTo(6);

        // V15's sign-in lock: a count that starts at zero and an optional time.
        Integer lockColumns = jdbc.queryForObject("select count(*) from information_schema.columns"
                + " where table_schema = database() and table_name = 'users'"
                + " and ((column_name = 'failed_logins' and data_type = 'int' and is_nullable = 'NO'"
                + " and column_default = '0')"
                + " or (column_name = 'login_locked_until' and data_type = 'datetime'"
                + " and datetime_precision = 6 and is_nullable = 'YES'))", Integer.class);
        assertThat(lockColumns).isEqualTo(2);

        // V16's key: one agreement to the coach per user.
        Integer consentKey = jdbc.queryForObject("select count(*) from information_schema.statistics"
                + " where table_schema = database() and table_name = 'coach_consents'"
                + " and index_name = 'uk_coach_consents_owner' and column_name = 'owner_user_id'"
                + " and non_unique = 0", Integer.class);
        assertThat(consentKey).isEqualTo(1);

        // V17's keys on the shared foods, and the two indexes the search reads.
        // No entity names those, so nothing else would notice one was gone.
        Integer foodKeys = jdbc.queryForObject("select count(distinct index_name) from information_schema.statistics"
                + " where table_schema = database() and table_name = 'food_items'"
                + " and ((non_unique = 0 and index_name in ('uk_food_items_key', 'uk_food_items_gtin'))"
                + " or index_name = 'idx_food_items_kind_name'"
                + " or (index_type = 'FULLTEXT' and index_name = 'ft_food_items_name'))", Integer.class);
        assertThat(foodKeys).isEqualTo(4);
    }
}

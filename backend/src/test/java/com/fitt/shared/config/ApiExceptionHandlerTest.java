package com.fitt.shared.config;

import com.fitt.nutrition.units.FoodNotFoundException;
import com.fitt.nutrition.units.InvalidAmountException;
import org.hibernate.exception.ConstraintViolationException;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.springframework.boot.test.system.CapturedOutput;
import org.springframework.boot.test.system.OutputCaptureExtension;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.dao.OptimisticLockingFailureException;
import org.springframework.http.HttpStatus;
import org.springframework.http.HttpStatus;
import org.springframework.http.ProblemDetail;
import org.springframework.http.ResponseEntity;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.SQLIntegrityConstraintViolationException;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TreeSet;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Stream;

import static org.assertj.core.api.Assertions.assertThat;
import static org.junit.jupiter.api.Assertions.assertTimeoutPreemptively;

// What the handler writes to the server log when a unique key is hit. The driver
// message quotes the duplicate value, so none of it may reach the log.
@ExtendWith(OutputCaptureExtension.class)
class ApiExceptionHandlerTest {

    private static final String EMAIL = "a@b.example";
    private static final String DRIVER_MESSAGE =
            "Duplicate entry '" + EMAIL + "' for key 'users.uk_users_email'";

    private final ApiExceptionHandler handler = new ApiExceptionHandler();

    private static DataIntegrityViolationException duplicate(String driverMessage, String constraintName) {
        SQLIntegrityConstraintViolationException driver =
                new SQLIntegrityConstraintViolationException(driverMessage, "23000", 1062);
        ConstraintViolationException hibernate = new ConstraintViolationException(
                "could not execute statement [" + driverMessage + "]", driver, constraintName);
        return new DataIntegrityViolationException(hibernate.getMessage(), hibernate);
    }

    @Test
    void unknownFood_answers404() {
        ResponseEntity<ProblemDetail> answer = handler.handleFoodNotFound(new FoodNotFoundException());

        assertThat(answer.getStatusCode()).isEqualTo(HttpStatus.NOT_FOUND);
        assertThat(answer.getBody().getTitle()).isEqualTo("Food Not Found");
        assertThat(answer.getBody().getDetail()).isEqualTo("Food not found");
    }

    @Test
    void amountThatDoesNotFit_answers400UnderItsField() {
        ResponseEntity<ProblemDetail> answer =
                handler.handleInvalidAmount(new InvalidAmountException("unit", "This food cannot be entered in CUP"));

        assertThat(answer.getStatusCode()).isEqualTo(HttpStatus.BAD_REQUEST);
        assertThat(answer.getBody().getProperties())
                .containsEntry("errors", Map.of("unit", "This food cannot be entered in CUP"));
    }

    @Test
    void duplicateEmail_logsConstraintNameOnly_notTheEmail(CapturedOutput output) {
        handler.handleDataIntegrity(duplicate(DRIVER_MESSAGE, "users.uk_users_email"));

        assertThat(output.getAll())
                .contains("Data integrity violation on constraint uk_users_email")
                .doesNotContain(EMAIL)
                .doesNotContain("Duplicate entry");
    }

    @Test
    void constraintViolationDeeperInTheCauseChain_isStillFound(CapturedOutput output) {
        DataIntegrityViolationException wrapped = new DataIntegrityViolationException(
                "outer", new RuntimeException("middle", duplicate(DRIVER_MESSAGE, "users.uk_users_email")));

        handler.handleDataIntegrity(wrapped);

        assertThat(output.getAll())
                .contains("Data integrity violation on constraint uk_users_email")
                .doesNotContain(EMAIL);
    }

    @Test
    void noHibernateCause_logsUnknown_notTheDriverMessage(CapturedOutput output) {
        handler.handleDataIntegrity(new DataIntegrityViolationException(
                "could not execute statement",
                new SQLIntegrityConstraintViolationException(DRIVER_MESSAGE, "23000", 1062)));

        assertThat(output.getAll())
                .contains("Data integrity violation on constraint unknown")
                .doesNotContain(EMAIL);
    }

    @Test
    void missingConstraintName_logsUnknown(CapturedOutput output) {
        handler.handleDataIntegrity(duplicate(DRIVER_MESSAGE, null));

        assertThat(output.getAll())
                .contains("Data integrity violation on constraint unknown")
                .doesNotContain(EMAIL);
    }

    // Hibernate cuts the name out of the driver message by looking for the text
    // around it. On MySQL the duplicate value comes first in that message, so a
    // value holding the same text moves the cut, and the "name" is then part of
    // the value. A name the schema does not have is dropped.
    @Test
    void constraintNameThatCarriesAValue_logsUnknown(CapturedOutput output) {
        handler.handleDataIntegrity(duplicate(DRIVER_MESSAGE, "b\"@x.example"));
        handler.handleDataIntegrity(duplicate(DRIVER_MESSAGE,
                "PUBLIC.UK_USERS_EMAIL ON PUBLIC.USERS(EMAIL) VALUES ('" + EMAIL + "')"));

        assertThat(output.getAll())
                .contains("Data integrity violation on constraint unknown")
                .doesNotContain("x.example")
                .doesNotContain(EMAIL);
    }

    // A quoted local part may hold spaces and quotes, so an email can carry the
    // marker text and a made-up name between its own quotes. Hibernate takes the
    // first match, which is the made-up one. It is shaped like a name, and still
    // must not be logged, because the schema has no such constraint.
    @Test
    void constraintNameCutFromACraftedEmail_logsUnknown(CapturedOutput output) {
        String crafted = "\"x for key 'abc.def' y\"@example.com";
        String message = "Duplicate entry '" + crafted + "' for key 'users.uk_users_email'";

        handler.handleDataIntegrity(duplicate(message, "abc.def"));
        handler.handleDataIntegrity(duplicate(message, "uk_made_up"));

        assertThat(output.getAll())
                .contains("Data integrity violation on constraint unknown")
                .doesNotContain("abc.def")
                .doesNotContain("constraint def")
                .doesNotContain("uk_made_up");
    }

    // The table in front of the dot is cut from the same message, so it is dropped
    // and only the key is logged.
    @Test
    void tableInFrontOfAKnownConstraint_isNotLogged(CapturedOutput output) {
        handler.handleDataIntegrity(duplicate(DRIVER_MESSAGE, "abc.uk_users_email"));

        assertThat(output.getAll())
                .contains("Data integrity violation on constraint uk_users_email")
                .doesNotContain("abc.");
    }

    // H2 reports names in upper case. The log spells them as the schema does.
    @Test
    void upperCaseConstraintName_isLoggedInLowerCase(CapturedOutput output) {
        handler.handleDataIntegrity(duplicate(DRIVER_MESSAGE, "PUBLIC.UK_USERS_EMAIL"));

        assertThat(output.getAll()).contains("Data integrity violation on constraint uk_users_email");
    }

    // Two deletes of one row at the same moment: an answer to act on, not a 500.
    @Test
    void aLostRace_is409() {
        assertThat(handler.handleLostRace(new OptimisticLockingFailureException("row was gone")).getStatusCode())
                .isEqualTo(HttpStatus.CONFLICT);
    }

    // Two exceptions that are each the cause of the other. Without the depth bound
    // the walk never ends, so the timeout is the assertion that matters here.
    @Test
    void causeChainThatLoops_endsAndLogsUnknown(CapturedOutput output) {
        RuntimeException first = new RuntimeException("first");
        RuntimeException second = new RuntimeException("second");
        first.initCause(second);
        second.initCause(first);

        assertTimeoutPreemptively(Duration.ofSeconds(5), () ->
                handler.handleDataIntegrity(new DataIntegrityViolationException("outer", first)));

        assertThat(output.getAll()).contains("Data integrity violation on constraint unknown");
    }

    // The handler logs a constraint only when it knows the name. This reads the
    // migrations, the SQL files and the Java ones, so a new constraint that is not
    // added to the handler fails here instead of being logged as "unknown" in
    // production, and a name the migrations no longer have fails here too.
    @Test
    void everyConstraintInTheMigrations_isLoggedByName(CapturedOutput output) throws IOException {
        // Every way a migration can name a key: "constraint <name>", "create
        // unique index <name>" and "unique key|index <name>", with any name.
        Pattern named = Pattern.compile(
                "(?i)\\b(?:constraint|unique\\s+(?:index|key))\\s+`?([a-z][a-z0-9_]*[0-9_][a-z0-9_]*)`?");
        List<Path> migrations = new ArrayList<>();
        for (String folder : List.of("src/main/resources/db/migration", "src/main/java/db/migration")) {
            try (Stream<Path> files = Files.list(Path.of(folder))) {
                files.filter(file -> file.toString().endsWith(".sql") || file.toString().endsWith(".java"))
                        .forEach(migrations::add);
            }
        }
        assertThat(migrations).anyMatch(file -> file.toString().endsWith(".sql"));
        assertThat(migrations).anyMatch(file -> file.toString().endsWith(".java"));

        Set<String> inMigrations = new TreeSet<>();
        for (Path migration : migrations) {
            Matcher matcher = named.matcher(Files.readString(migration, StandardCharsets.UTF_8));
            while (matcher.find()) {
                inMigrations.add(matcher.group(1).toLowerCase(Locale.ROOT));
            }
        }
        assertThat(inMigrations).containsExactlyInAnyOrderElementsOf(ApiExceptionHandler.KNOWN_CONSTRAINTS);

        for (String name : inMigrations) {
            // Only what this one call wrote, so an earlier, longer name cannot pass for it.
            int before = output.getAll().length();
            handler.handleDataIntegrity(duplicate(DRIVER_MESSAGE, "some_table." + name));
            assertThat(output.getAll().substring(before).strip())
                    .as("constraint %s", name)
                    .endsWith("Data integrity violation on constraint " + name);
        }
    }
}

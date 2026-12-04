package com.fitt.shared.config;

import org.hibernate.exception.ConstraintViolationException;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.springframework.boot.test.system.CapturedOutput;
import org.springframework.boot.test.system.OutputCaptureExtension;
import org.springframework.dao.DataIntegrityViolationException;

import java.sql.SQLIntegrityConstraintViolationException;

import static org.assertj.core.api.Assertions.assertThat;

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
    void duplicateEmail_logsConstraintNameOnly_notTheEmail(CapturedOutput output) {
        handler.handleDataIntegrity(duplicate(DRIVER_MESSAGE, "users.uk_users_email"));

        assertThat(output.getAll())
                .contains("Data integrity violation on constraint users.uk_users_email")
                .doesNotContain(EMAIL)
                .doesNotContain("Duplicate entry");
    }

    @Test
    void constraintViolationDeeperInTheCauseChain_isStillFound(CapturedOutput output) {
        DataIntegrityViolationException wrapped = new DataIntegrityViolationException(
                "outer", new RuntimeException("middle", duplicate(DRIVER_MESSAGE, "users.uk_users_email")));

        handler.handleDataIntegrity(wrapped);

        assertThat(output.getAll())
                .contains("Data integrity violation on constraint users.uk_users_email")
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
    // the value. Anything that is not shaped like a constraint name is dropped.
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
}

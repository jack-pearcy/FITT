package com.fitt.shared.config;

import com.fitt.identity.domain.ActivityLevel;
import com.fitt.identity.domain.BiologicalSex;
import com.fitt.identity.domain.CalorieGoalMode;
import com.fitt.identity.domain.GoalDirection;
import com.fitt.identity.domain.UnitsPreference;
import com.fitt.identity.dto.SaveBiometricsRequest;
import com.fitt.identity.dto.SaveGoalsRequest;
import com.fitt.identity.dto.validation.MinimumAgeValidator;
import com.fitt.measurements.dto.LogBodyWeightRequest;
import com.fitt.workouts.dto.LogSetRequest;
import jakarta.validation.ConstraintValidator;
import jakarta.validation.ConstraintValidatorFactory;
import jakarta.validation.ConstraintViolation;
import jakarta.validation.Validation;
import jakarta.validation.Validator;
import org.junit.jupiter.api.Test;

import java.math.BigDecimal;
import java.time.Clock;
import java.time.LocalDate;
import java.time.ZoneOffset;
import java.util.Set;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.tuple;

// The bounds on these DTOs mirror the database column sizes, so an oversized value
// is rejected as a 400 at the door instead of surfacing as a database error.
class RequestDtoValidationTest {

    private static final Validator VALIDATOR =
            Validation.buildDefaultValidatorFactory().getValidator();

    private static SaveBiometricsRequest biometrics(String height, String weight, LocalDate dob) {
        return new SaveBiometricsRequest(new BigDecimal(height), new BigDecimal(weight), dob,
                BiologicalSex.MALE, ActivityLevel.ACTIVE, UnitsPreference.METRIC);
    }

    @Test
    void logSet_realisticValues_pass() {
        assertThat(VALIDATOR.validate(new LogSetRequest(8, new BigDecimal("102.5"), new BigDecimal("8.5"))))
                .isEmpty();
        assertThat(VALIDATOR.validate(new LogSetRequest(12, null, null))).isEmpty();
    }

    @Test
    void logSet_valuesThatWouldOverflowColumns_fail() {
        assertThat(VALIDATOR.validate(new LogSetRequest(8, new BigDecimal("10000"), null))).hasSize(1);
        assertThat(VALIDATOR.validate(new LogSetRequest(8, new BigDecimal("-1"), null))).hasSize(1);
        assertThat(VALIDATOR.validate(new LogSetRequest(8, null, new BigDecimal("11")))).hasSize(1);
        assertThat(VALIDATOR.validate(new LogSetRequest(100000, null, null))).hasSize(1);
    }

    @Test
    void biometrics_validAndOutOfRange() {
        assertThat(VALIDATOR.validate(biometrics("180", "80", LocalDate.of(1990, 5, 1)))).isEmpty();
        assertThat(VALIDATOR.validate(biometrics("-5", "80", LocalDate.of(1990, 5, 1)))).isNotEmpty();
        assertThat(VALIDATOR.validate(biometrics("180", "5000", LocalDate.of(1990, 5, 1)))).isNotEmpty();
        assertThat(VALIDATOR.validate(biometrics("180", "80", LocalDate.now().plusDays(1)))).isNotEmpty();
    }

    // A validator whose @Past and @MinimumAge checks both read a fixed day, the way
    // Spring hands the validator the app Clock bean. Today is 2026-11-30 for these tests.
    private static Validator validatorOn(LocalDate today) {
        Clock fixed = Clock.fixed(today.atStartOfDay(ZoneOffset.UTC).toInstant(), ZoneOffset.UTC);
        ConstraintValidatorFactory defaults =
                Validation.byDefaultProvider().configure().getDefaultConstraintValidatorFactory();
        ConstraintValidatorFactory withClock = new ConstraintValidatorFactory() {
            @Override
            public <T extends ConstraintValidator<?, ?>> T getInstance(Class<T> key) {
                if (key == MinimumAgeValidator.class) {
                    return key.cast(new MinimumAgeValidator(fixed));
                }
                return defaults.getInstance(key);
            }

            @Override
            public void releaseInstance(ConstraintValidator<?, ?> instance) {
                defaults.releaseInstance(instance);
            }
        };
        return Validation.byDefaultProvider().configure()
                .constraintValidatorFactory(withClock)
                .clockProvider(() -> fixed)
                .buildValidatorFactory()
                .getValidator();
    }

    @Test
    void dateOfBirth_youngerThanFloor_isRejected() {
        Validator onFixedDay = validatorOn(LocalDate.of(2026, 11, 30));

        Set<ConstraintViolation<SaveBiometricsRequest>> violations =
                onFixedDay.validate(biometrics("180", "80", LocalDate.of(2010, 12, 1)));

        assertThat(violations).extracting(v -> v.getPropertyPath().toString(), ConstraintViolation::getMessage)
                .containsExactly(tuple("dateOfBirth", "You must be at least 16 to use FITT"));
    }

    // Today or later gets only @Past's message. A second @MinimumAge message on the
    // same field would make the client's error text depend on which one came first.
    @Test
    void dateOfBirth_todayOrFuture_getsOnlyThePastMessage() {
        Validator onFixedDay = validatorOn(LocalDate.of(2026, 11, 30));

        for (LocalDate dob : new LocalDate[] {LocalDate.of(2026, 11, 30), LocalDate.of(2026, 12, 1)}) {
            assertThat(onFixedDay.validate(biometrics("180", "80", dob)))
                    .extracting(v -> v.getPropertyPath().toString(), ConstraintViolation::getMessage)
                    .containsExactly(tuple("dateOfBirth", "Date of birth must be in the past"));
        }
    }

    @Test
    void dateOfBirth_exactlyFloor_isAccepted() {
        Validator onFixedDay = validatorOn(LocalDate.of(2026, 11, 30));

        assertThat(onFixedDay.validate(biometrics("180", "80", LocalDate.of(2010, 11, 30)))).isEmpty();
    }

    @Test
    void goals_maintenanceAndAdjustmentAreBounded() {
        assertThat(VALIDATOR.validate(goalsWith(1000, -1500))).isEmpty();
        assertThat(VALIDATOR.validate(goalsWith(8000, 1500))).isEmpty();
        assertThat(VALIDATOR.validate(goalsWith(null, null))).isEmpty();
        assertThat(VALIDATOR.validate(goalsWith(999, null))).isNotEmpty();
        assertThat(VALIDATOR.validate(goalsWith(8001, null))).isNotEmpty();
        assertThat(VALIDATOR.validate(goalsWith(null, -1501))).isNotEmpty();
        assertThat(VALIDATOR.validate(goalsWith(null, 1501))).isNotEmpty();
    }

    private static SaveGoalsRequest goalsWith(Integer maintenanceOverrideKcal, Integer adjustmentKcal) {
        return new SaveGoalsRequest(
                GoalDirection.CUT, null, null, CalorieGoalMode.AUTO, null,
                maintenanceOverrideKcal, adjustmentKcal);
    }

    @Test
    void goals_manualCalorieGoalMustBeSane() {
        assertThat(VALIDATOR.validate(new SaveGoalsRequest(
                GoalDirection.CUT, new BigDecimal("75"), 12, CalorieGoalMode.MANUAL, 2200, null, null))).isEmpty();
        assertThat(VALIDATOR.validate(new SaveGoalsRequest(
                GoalDirection.CUT, null, null, CalorieGoalMode.MANUAL, -300, null, null))).isNotEmpty();
        assertThat(VALIDATOR.validate(new SaveGoalsRequest(
                GoalDirection.CUT, null, 0, CalorieGoalMode.AUTO, null, null, null))).isNotEmpty();
    }

    @Test
    void bodyWeight_upperBoundKeepsValueInsideColumn() {
        assertThat(VALIDATOR.validate(new LogBodyWeightRequest(LocalDate.now(), new BigDecimal("80.5"))))
                .isEmpty();
        assertThat(VALIDATOR.validate(new LogBodyWeightRequest(LocalDate.now(), new BigDecimal("99999"))))
                .isNotEmpty();
    }
}

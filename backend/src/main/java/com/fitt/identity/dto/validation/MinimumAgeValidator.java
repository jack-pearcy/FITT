package com.fitt.identity.dto.validation;

import jakarta.validation.ConstraintValidator;
import jakarta.validation.ConstraintValidatorContext;
import org.springframework.beans.factory.annotation.Autowired;

import java.time.Clock;
import java.time.LocalDate;

// Checks @MinimumAge against today's date from the app Clock bean, so a test can fix
// the day. Spring builds this validator through its constraint validator factory and
// injects the bean. Someone born exactly the floor's years ago today is old enough.
public class MinimumAgeValidator implements ConstraintValidator<MinimumAge, LocalDate> {

    private final Clock clock;
    private int years;

    @Autowired
    public MinimumAgeValidator(Clock clock) {
        this.clock = clock;
    }

    // Used only by a plain Bean Validation factory outside Spring, such as the DTO
    // unit tests, which has no bean to inject. It reads the same UTC clock the bean
    // in ClockConfig gives.
    public MinimumAgeValidator() {
        this(Clock.systemUTC());
    }

    @Override
    public void initialize(MinimumAge constraint) {
        this.years = constraint.years();
    }

    @Override
    public boolean isValid(LocalDate dateOfBirth, ConstraintValidatorContext context) {
        LocalDate today = LocalDate.now(clock);
        // Today or later is @Past's error to give. Answering here too would put two
        // messages on the field, and the error map would keep whichever came first.
        // ClockConfig gives @Past this same clock, so the two agree on the day.
        if (dateOfBirth == null || !dateOfBirth.isBefore(today)) {
            return true;
        }
        return !dateOfBirth.isAfter(today.minusYears(years));
    }
}

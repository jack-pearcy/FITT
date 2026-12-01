package com.fitt.identity.dto.validation;

import jakarta.validation.Constraint;
import jakarta.validation.Payload;

import java.lang.annotation.Documented;
import java.lang.annotation.ElementType;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.annotation.Target;

// A date of birth must be at least this many years before today. FITT is not for
// children, so the server refuses to store body details for anyone under the floor.
// A null value passes here; @NotNull on the field decides whether one is allowed.
@Documented
@Constraint(validatedBy = MinimumAgeValidator.class)
@Target({ElementType.FIELD, ElementType.PARAMETER, ElementType.RECORD_COMPONENT})
@Retention(RetentionPolicy.RUNTIME)
public @interface MinimumAge {

    int years();

    String message() default "You must be at least {years} to use FITT";

    Class<?>[] groups() default {};

    Class<? extends Payload>[] payload() default {};
}

package com.fitt.coach.service.exception;

// The user has not agreed to the current wording, so nothing may be sent.
public class CoachConsentRequiredException extends RuntimeException {
    public CoachConsentRequiredException(String message) {
        super(message);
    }
}

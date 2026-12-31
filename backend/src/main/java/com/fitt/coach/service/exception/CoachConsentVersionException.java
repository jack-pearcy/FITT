package com.fitt.coach.service.exception;

// The app named a version of the wording that is not the current one.
public class CoachConsentVersionException extends RuntimeException {
    public CoachConsentVersionException(String message) {
        super(message);
    }
}

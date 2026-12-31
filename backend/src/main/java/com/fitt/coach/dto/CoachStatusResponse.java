package com.fitt.coach.dto;

// What an app needs to draw the coach screen without asking for a review.
// available is false when this server has no key for the model. consentGranted
// is false when the user never agreed, took it back, or agreed to an older
// wording; consentVersion is the wording the server asks for, and an app whose
// own text has another version needs an update. reviewsLeft is the user's own
// allowance: the server's daily budget can still refuse a review.
// retryAfterSeconds is 0 while reviews are left, otherwise the time until one is.
public record CoachStatusResponse(
        boolean available,
        boolean consentGranted,
        int consentVersion,
        int reviewsLeft,
        int dailyLimit,
        long retryAfterSeconds
) {}

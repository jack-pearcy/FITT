package com.fitt.coach.service;

import com.fitt.coach.repository.CoachConsentRepository;
import com.fitt.shared.account.UserDataEraser;
import org.springframework.stereotype.Component;

// Removes everything the coach context holds for one user: the stored agreement
// and the review times kept in memory for the daily limit.
@Component
public class CoachDataEraser implements UserDataEraser {

    private final CoachConsentRepository consentRepository;
    private final CoachRateLimiter rateLimiter;

    public CoachDataEraser(CoachConsentRepository consentRepository, CoachRateLimiter rateLimiter) {
        this.consentRepository = consentRepository;
        this.rateLimiter = rateLimiter;
    }

    @Override
    public void eraseUserData(Long userId) {
        consentRepository.deleteAllForUser(userId);
        rateLimiter.forget(userId);
    }
}

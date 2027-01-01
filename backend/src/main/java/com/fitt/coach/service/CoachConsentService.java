package com.fitt.coach.service;

import com.fitt.coach.persistence.entity.CoachConsentEntity;
import com.fitt.coach.repository.CoachConsentRepository;
import com.fitt.coach.service.exception.CoachConsentRequiredException;
import com.fitt.coach.service.exception.CoachConsentVersionException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Clock;

// The user's stored agreement to send training data to the coach's model. The
// server keeps it and checks it, so no review runs without one, whatever the app does.
@Service
public class CoachConsentService {

    private static final Logger log = LoggerFactory.getLogger(CoachConsentService.class);

    // Raise this when the wording the apps show changes in meaning. Everyone who
    // agreed to an older wording is then asked again before the next review.
    static final int CURRENT_VERSION = 1;

    private final CoachConsentRepository repository;
    private final Clock clock;

    public CoachConsentService(CoachConsentRepository repository, Clock clock) {
        this.repository = repository;
        this.clock = clock;
    }

    public int currentVersion() {
        return CURRENT_VERSION;
    }

    @Transactional(readOnly = true)
    public boolean isGranted(Long userId) {
        return repository.existsByOwnerUserIdAndConsentVersion(userId, CURRENT_VERSION);
    }

    // Agreeing twice to the same wording changes nothing, so the stored time
    // stays the moment the user first agreed to it.
    //
    // versionShown is the version of the text the app really showed: the one built
    // into it beside that text, never one it read from the status answer. The
    // server sees only the number.
    //
    // No transaction around the three steps on purpose: each has its own, so an
    // insert that loses to a copy of the same request fails alone.
    public void grant(Long userId, int versionShown) {
        if (versionShown != CURRENT_VERSION) {
            throw new CoachConsentVersionException(
                    "The coach's consent text has changed. Update the app and read it again");
        }
        if (isGranted(userId) || repository.moveToVersion(userId, CURRENT_VERSION, clock.instant()) > 0) {
            return;
        }
        try {
            repository.save(new CoachConsentEntity(userId, CURRENT_VERSION, clock.instant()));
        } catch (DataIntegrityViolationException ex) {
            // A double tap or a retry: the other copy stored the same agreement first.
            log.debug("Coach consent was already stored by a request at the same moment");
        }
    }

    @Transactional
    public void withdraw(Long userId) {
        repository.deleteAllForUser(userId);
    }

    @Transactional(readOnly = true)
    public void requireConsent(Long userId) {
        if (!isGranted(userId)) {
            throw new CoachConsentRequiredException("Agree to share your training with the coach first");
        }
    }
}

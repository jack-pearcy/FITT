package com.fitt.coach.service;

import com.fitt.coach.persistence.entity.CoachConsentEntity;
import com.fitt.coach.repository.CoachConsentRepository;
import com.fitt.coach.service.exception.CoachConsentVersionException;
import org.junit.jupiter.api.Test;
import org.springframework.dao.DataIntegrityViolationException;

import java.time.Clock;

import static org.assertj.core.api.Assertions.assertThatCode;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

// The parts of agreeing that need no database. CoachConsentTest has the rest.
class CoachConsentServiceTest {

    private final CoachConsentRepository repository = mock(CoachConsentRepository.class);
    private final CoachConsentService service = new CoachConsentService(repository, Clock.systemUTC());

    // A double tap: neither copy sees a row, and the slower insert hits the key.
    @Test
    void losingTheInsertToACopyOfTheSameRequest_isStillAnAgreement() {
        when(repository.save(any(CoachConsentEntity.class)))
                .thenThrow(new DataIntegrityViolationException("uk_coach_consents_owner"));

        assertThatCode(() -> service.grant(1L, CoachConsentService.CURRENT_VERSION)).doesNotThrowAnyException();
    }

    @Test
    void agreeingToAnotherWording_isRefusedBeforeAnythingIsStored() {
        assertThatThrownBy(() -> service.grant(1L, CoachConsentService.CURRENT_VERSION - 1))
                .isInstanceOf(CoachConsentVersionException.class);
        assertThatThrownBy(() -> service.grant(1L, CoachConsentService.CURRENT_VERSION + 1))
                .isInstanceOf(CoachConsentVersionException.class);

        verifyNoInteractions(repository);
    }
}

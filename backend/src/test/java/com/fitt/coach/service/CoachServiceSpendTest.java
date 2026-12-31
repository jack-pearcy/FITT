package com.fitt.coach.service;

import com.fitt.coach.service.exception.CoachConsentRequiredException;
import com.fitt.coach.service.exception.CoachFailedException;
import com.fitt.coach.service.exception.CoachLimitException;
import com.fitt.identity.service.GoalService;
import com.fitt.workouts.dto.WorkoutSessionResponse;
import com.fitt.workouts.service.WorkoutSessionService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.time.Clock;
import java.time.Instant;
import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.doNothing;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

// The server-wide budget around a real model call: what is counted while a
// call is in flight, and what a failed call costs. The model is a mock, so
// nothing here reaches Anthropic.
class CoachServiceSpendTest {

    private final WorkoutSessionService sessionService = mock(WorkoutSessionService.class);
    private final GoalService goalService = mock(GoalService.class);
    private final CoachConsentService consentService = mock(CoachConsentService.class);
    private final CoachModel model = mock(CoachModel.class);
    private final CoachProperties properties = new CoachProperties();

    @BeforeEach
    void oneFinishedSessionForEveryone() {
        Instant finished = Instant.now().minusSeconds(600);
        when(sessionService.listSessions(anyLong())).thenReturn(List.of(
                new WorkoutSessionResponse(1L, 1L, null, finished.minusSeconds(3600), finished, null, List.of())));
        when(model.isAvailable()).thenReturn(true);
    }

    // Two reviews at once: the first holds its share of the budget for as long
    // as its call runs, so a second one that would pass the budget is refused
    // before it reaches the model.
    @Test
    void reviewInFlight_holdsItsShareOfTheBudget() {
        CoachSpendCap cap = new CoachSpendCap(properties.getMaxTokens(), Clock.systemUTC());
        CoachService service = service(cap);
        AtomicBoolean first = new AtomicBoolean(true);
        AtomicReference<Throwable> second = new AtomicReference<>();
        when(model.review(anyString(), anyString())).thenAnswer(call -> {
            if (first.getAndSet(false)) {
                try {
                    service.review(2L);
                } catch (Throwable t) {
                    second.set(t);
                }
            }
            return answer("ok", 100);
        });

        service.review(1L);

        assertThat(second.get()).isInstanceOf(CoachLimitException.class);
    }

    // After an answer only the real use stays counted, so the next review of
    // the day is not refused for tokens the first one never used.
    @Test
    void answeredReview_countsWhatItUsed() {
        CoachSpendCap cap = new CoachSpendCap(1_000_000, Clock.systemUTC());
        when(model.review(anyString(), anyString())).thenReturn(answer("ok", 4_640));

        service(cap).review(1L);

        assertThat(cap.usedToday()).isEqualTo(4_640);
    }

    // The user's own limit refuses after the reservation was taken: it is
    // handed back.
    @Test
    void userOverTheirOwnLimit_handsTheReservationBack() {
        CoachSpendCap cap = new CoachSpendCap(1_000_000, Clock.systemUTC());
        when(model.review(anyString(), anyString())).thenReturn(answer("ok", 0));
        CoachService service = service(cap);
        for (int i = 0; i < properties.getDailyLimit(); i++) {
            service.review(1L);
        }

        assertThatThrownBy(() -> service.review(1L)).isInstanceOf(CoachLimitException.class);

        assertThat(cap.usedToday()).isZero();
    }

    // No agreement: no training is read, and nothing is counted against anyone.
    @Test
    void withoutConsent_nothingIsReadOrCounted() {
        CoachSpendCap cap = new CoachSpendCap(1_000_000, Clock.systemUTC());
        doThrow(new CoachConsentRequiredException("agree first")).when(consentService).requireConsent(1L);
        CoachService service = service(cap);

        assertThatThrownBy(() -> service.review(1L)).isInstanceOf(CoachConsentRequiredException.class);

        verifyNoInteractions(sessionService, goalService);
        assertThat(cap.usedToday()).isZero();
        assertThat(service.status(1L).reviewsLeft()).isEqualTo(properties.getDailyLimit());
    }

    // The agreement is taken back while the training is being read.
    @Test
    void consentWithdrawnDuringTheReads_stopsTheCallAndCountsNothing() {
        CoachSpendCap cap = new CoachSpendCap(1_000_000, Clock.systemUTC());
        doNothing().doThrow(new CoachConsentRequiredException("agree first"))
                .when(consentService).requireConsent(1L);
        CoachService service = service(cap);

        assertThatThrownBy(() -> service.review(1L)).isInstanceOf(CoachConsentRequiredException.class);

        verify(model, never()).review(anyString(), anyString());
        assertThat(cap.usedToday()).isZero();
        assertThat(service.status(1L).reviewsLeft()).isEqualTo(properties.getDailyLimit());
    }

    // A call that fails may still be billed (a timeout after the model began to
    // answer), so its share stays counted.
    @Test
    void failedReview_staysCounted() {
        CoachSpendCap cap = new CoachSpendCap(1_000_000, Clock.systemUTC());
        CoachService service = service(cap);
        when(model.review(anyString(), anyString())).thenThrow(new CoachFailedException("timed out"));

        assertThatThrownBy(() -> service.review(1L)).isInstanceOf(CoachFailedException.class);

        assertThat(cap.usedToday()).isGreaterThanOrEqualTo(properties.getMaxTokens());
    }

    private CoachService service(CoachSpendCap cap) {
        return new CoachService(sessionService, goalService, consentService, model,
                new CoachRateLimiter(properties), cap, properties);
    }

    private static CoachModel.CoachAnswer answer(String text, long tokens) {
        return new CoachModel.CoachAnswer(text, tokens);
    }
}

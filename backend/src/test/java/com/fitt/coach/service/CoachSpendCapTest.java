package com.fitt.coach.service;

import org.junit.jupiter.api.Test;

import java.time.Clock;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;

import static org.assertj.core.api.Assertions.assertThat;

class CoachSpendCapTest {

    private static final Instant NOON = Instant.parse("2026-12-07T12:00:00Z");

    private static final class MovableClock extends Clock {
        private Instant now;

        MovableClock(Instant now) {
            this.now = now;
        }

        @Override
        public ZoneId getZone() {
            return ZoneOffset.UTC;
        }

        @Override
        public Clock withZone(ZoneId zone) {
            return this;
        }

        @Override
        public Instant instant() {
            return now;
        }
    }

    @Test
    void underTheBudget_reserved() {
        CoachSpendCap cap = new CoachSpendCap(10_000, new MovableClock(NOON));

        assertThat(cap.tryReserve(9_000)).isNotNull();
        assertThat(cap.usedToday()).isEqualTo(9_000);
    }

    // A reservation counts at once, so a second review started before the
    // first one ends is refused when the first already reached the budget.
    @Test
    void reservationInFlight_refusesTheNextOnceTheBudgetIsReached() {
        CoachSpendCap cap = new CoachSpendCap(10_000, new MovableClock(NOON));

        assertThat(cap.tryReserve(10_000)).isNotNull();

        assertThat(cap.tryReserve(1)).isNull();
    }

    @Test
    void settle_replacesTheReservationWithTheRealUse() {
        CoachSpendCap cap = new CoachSpendCap(10_000, new MovableClock(NOON));
        CoachSpendCap.Reservation reservation = cap.tryReserve(9_000);

        cap.settle(reservation, 1_200);

        assertThat(cap.usedToday()).isEqualTo(1_200);
        assertThat(cap.tryReserve(9_000)).isNotNull();
    }

    @Test
    void settleWithZero_handsTheReservationBack() {
        CoachSpendCap cap = new CoachSpendCap(10_000, new MovableClock(NOON));

        cap.settle(cap.tryReserve(9_000), 0);

        assertThat(cap.usedToday()).isZero();
    }

    @Test
    void reservationFromYesterday_chargesTodayWithTheRealUseOnly() {
        MovableClock clock = new MovableClock(Instant.parse("2026-12-07T23:59:30Z"));
        CoachSpendCap cap = new CoachSpendCap(10_000, clock);
        CoachSpendCap.Reservation reservation = cap.tryReserve(9_000);

        clock.now = Instant.parse("2026-12-08T00:00:20Z");
        cap.settle(reservation, 1_200);

        assertThat(cap.usedToday()).isEqualTo(1_200);
    }

    @Test
    void nextUtcDay_countStartsAgain() {
        MovableClock clock = new MovableClock(NOON);
        CoachSpendCap cap = new CoachSpendCap(10_000, clock);
        cap.tryReserve(25_000);

        clock.now = Instant.parse("2026-12-08T00:00:00Z");

        assertThat(cap.usedToday()).isZero();
        assertThat(cap.tryReserve(1)).isNotNull();
    }

    @Test
    void secondsUntilNextDay_fromNoon() {
        CoachSpendCap cap = new CoachSpendCap(10, new MovableClock(NOON));

        assertThat(cap.secondsUntilNextDay()).isEqualTo(12 * 60 * 60);
    }

    // Rounded up, so a client that waits the whole Retry-After is not refused
    // again for the part of a second the count left out.
    @Test
    void secondsUntilNextDay_roundsUp() {
        CoachSpendCap cap = new CoachSpendCap(10, new MovableClock(Instant.parse("2026-12-07T23:59:58.100Z")));

        assertThat(cap.secondsUntilNextDay()).isEqualTo(2);
    }

    @Test
    void negativeReservation_holdsNothing() {
        CoachSpendCap cap = new CoachSpendCap(10, new MovableClock(NOON));

        cap.tryReserve(-50);

        assertThat(cap.usedToday()).isZero();
    }
}

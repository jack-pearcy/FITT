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
    void underTheBudget_allowed() {
        CoachSpendCap cap = new CoachSpendCap(10_000, new MovableClock(NOON));

        cap.charge(9_999);

        assertThat(cap.secondsUntilAllowed()).isZero();
    }

    @Test
    void budgetReached_refusedUntilTheNextUtcDay() {
        CoachSpendCap cap = new CoachSpendCap(10_000, new MovableClock(NOON));

        cap.charge(10_000);

        assertThat(cap.secondsUntilAllowed()).isEqualTo(12 * 60 * 60);
    }

    @Test
    void nextUtcDay_countStartsAgain() {
        MovableClock clock = new MovableClock(NOON);
        CoachSpendCap cap = new CoachSpendCap(10_000, clock);
        cap.charge(25_000);

        clock.now = Instant.parse("2026-12-08T00:00:00Z");

        assertThat(cap.usedToday()).isZero();
        assertThat(cap.secondsUntilAllowed()).isZero();
    }

    @Test
    void lastSecondOfTheDay_refusedForAtLeastOneSecond() {
        CoachSpendCap cap = new CoachSpendCap(10, new MovableClock(Instant.parse("2026-12-07T23:59:59.900Z")));

        cap.charge(10);

        assertThat(cap.secondsUntilAllowed()).isEqualTo(1);
    }

    @Test
    void negativeCharge_ignored() {
        CoachSpendCap cap = new CoachSpendCap(10, new MovableClock(NOON));

        cap.charge(-50);

        assertThat(cap.usedToday()).isZero();
    }
}

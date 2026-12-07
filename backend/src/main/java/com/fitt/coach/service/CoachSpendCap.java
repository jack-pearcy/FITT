package com.fitt.coach.service;

import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Component;

import java.time.Clock;
import java.time.Duration;
import java.time.LocalDate;
import java.time.ZoneOffset;

// A ceiling on what all users together spend on the coach in one UTC day,
// counted in tokens: input, cache write, cache read and output added up.
// CoachRateLimiter bounds one account; this bounds the server's bill however
// many accounts there are.
//
// A review reserves its largest possible cost before the call, in the same
// locked step as the check, so reviews running at the same time each count
// from the start and the day can end at most one reservation over. After the
// call the reservation is settled to what the API reported. A call that fails
// keeps its whole reservation, since it may still have been billed.
//
// In memory and per instance, like CoachRateLimiter: right for one backend
// container. A restart starts the day's count again at zero.
@Component
public class CoachSpendCap {

    // A hold on part of one day's budget, returned by tryReserve.
    public record Reservation(LocalDate day, long tokens) {
    }

    private final long dailyTokenBudget;
    private final Clock clock;

    private LocalDate day;
    private long used;

    @Autowired
    public CoachSpendCap(CoachProperties properties) {
        this(properties.getDailyTokenBudget(), Clock.systemUTC());
    }

    CoachSpendCap(long dailyTokenBudget, Clock clock) {
        this.dailyTokenBudget = dailyTokenBudget;
        this.clock = clock;
    }

    // Holds the tokens and returns the reservation, or null when the day's
    // budget is already used up.
    public synchronized Reservation tryReserve(long tokens) {
        LocalDate today = rollOver();
        if (used >= dailyTokenBudget) {
            return null;
        }
        long held = Math.max(0, tokens);
        used += held;
        return new Reservation(today, held);
    }

    // Replaces the reservation with what the call really used. 0 hands the
    // whole reservation back. A reservation from a day already over only
    // charges today with the real use.
    public synchronized void settle(Reservation reservation, long actualTokens) {
        LocalDate today = rollOver();
        long actual = Math.max(0, actualTokens);
        if (reservation.day().equals(today)) {
            used = Math.max(0, used - reservation.tokens() + actual);
        } else {
            used += actual;
        }
    }

    // Seconds until the next UTC day, rounded up so a client that waits this
    // long is not refused again.
    public long secondsUntilNextDay() {
        long millis = Duration.between(clock.instant(),
                LocalDate.ofInstant(clock.instant(), ZoneOffset.UTC).plusDays(1).atStartOfDay(ZoneOffset.UTC).toInstant())
                .toMillis();
        return Math.max(1, (millis + 999) / 1000);
    }

    public synchronized long usedToday() {
        rollOver();
        return used;
    }

    private LocalDate rollOver() {
        LocalDate today = LocalDate.ofInstant(clock.instant(), ZoneOffset.UTC);
        if (!today.equals(day)) {
            day = today;
            used = 0;
        }
        return today;
    }
}

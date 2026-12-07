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
// Checked before each call and charged after it, from the usage the API
// reports. Calls already in flight when the budget runs out still finish, so
// the day can end a few reviews over; each is held to maxTokens of output.
//
// In memory and per instance, like CoachRateLimiter: right for one backend
// container. A restart starts the day's count again at zero.
@Component
public class CoachSpendCap {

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

    // 0 when a review may go ahead, otherwise the seconds until the next UTC day.
    public synchronized long secondsUntilAllowed() {
        LocalDate today = rollOver();
        if (used < dailyTokenBudget) {
            return 0;
        }
        long seconds = Duration.between(clock.instant(), today.plusDays(1).atStartOfDay(ZoneOffset.UTC).toInstant())
                .toSeconds();
        return Math.max(1, seconds);
    }

    public synchronized void charge(long tokens) {
        rollOver();
        used += Math.max(0, tokens);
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

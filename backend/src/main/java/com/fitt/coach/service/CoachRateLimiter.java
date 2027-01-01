package com.fitt.coach.service;

import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Component;

import java.time.Clock;
import java.util.ArrayDeque;
import java.util.Deque;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

// Caps how many reviews one user can ask for in 24 hours, because every review
// is a paid request to the model. A sliding window per user id.
//
// In memory and per instance, like AuthRateLimitFilter: right for one backend
// container, and a restart hands everyone a fresh allowance.
@Component
public class CoachRateLimiter {

    private static final long WINDOW_MILLIS = 24 * 60 * 60 * 1000L;

    private final int dailyLimit;
    private final Clock clock;
    private final Map<Long, Deque<Long>> reviewsByUser = new ConcurrentHashMap<>();

    @Autowired
    public CoachRateLimiter(CoachProperties properties) {
        this(properties.getDailyLimit(), Clock.systemUTC());
    }

    CoachRateLimiter(int dailyLimit, Clock clock) {
        this.dailyLimit = dailyLimit;
        this.clock = clock;
    }

    // What a user has left right now. retryAfterSeconds is 0 while left is above 0.
    public record Allowance(int left, long retryAfterSeconds) {
    }

    // Reads the allowance and uses none of it.
    public Allowance allowance(Long userId) {
        Deque<Long> reviews = reviewsByUser.get(userId);
        if (reviews == null) {
            return new Allowance(dailyLimit, 0);
        }
        synchronized (reviews) {
            long now = clock.millis();
            dropExpired(reviews, now);
            int left = Math.max(0, dailyLimit - reviews.size());
            return new Allowance(left, left > 0 ? 0 : secondsUntilOldestExpires(reviews, now));
        }
    }

    // Returns 0 when the review may go ahead (and counts it), otherwise the number
    // of seconds until the user may ask again.
    public long tryAcquire(Long userId) {
        long now = clock.millis();
        Deque<Long> reviews = reviewsByUser.computeIfAbsent(userId, k -> new ArrayDeque<>());
        synchronized (reviews) {
            dropExpired(reviews, now);
            if (reviews.size() >= dailyLimit) {
                return secondsUntilOldestExpires(reviews, now);
            }
            reviews.addLast(now);
            return 0;
        }
    }

    // For a deleted account: nothing about it stays in memory.
    public void forget(Long userId) {
        reviewsByUser.remove(userId);
    }

    private static void dropExpired(Deque<Long> reviews, long now) {
        while (!reviews.isEmpty() && now - reviews.peekFirst() >= WINDOW_MILLIS) {
            reviews.pollFirst();
        }
    }

    private static long secondsUntilOldestExpires(Deque<Long> reviews, long now) {
        return Math.max(1, (WINDOW_MILLIS - (now - reviews.peekFirst()) + 999) / 1000);
    }
}

package com.fitt.coach.dto;

import java.time.Instant;

// One coaching review. Nothing here is stored: it is built for this response only.
// reviewsLeft is what remains of the user's own allowance after this one.
public record CoachReviewResponse(
        String review,
        int sessionsReviewed,
        Instant generatedAt,
        int reviewsLeft
) {}

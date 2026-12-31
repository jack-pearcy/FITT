package com.fitt.coach.service;

import com.fitt.coach.dto.CoachReviewResponse;
import com.fitt.coach.dto.CoachStatusResponse;
import com.fitt.coach.service.exception.CoachLimitException;
import com.fitt.coach.service.exception.CoachUnavailableException;
import com.fitt.identity.domain.GoalDirection;
import com.fitt.identity.service.GoalService;
import com.fitt.workouts.dto.WorkoutSessionResponse;
import com.fitt.workouts.service.WorkoutSessionService;
import org.springframework.stereotype.Service;

import java.time.Clock;
import java.time.Instant;
import java.util.Comparator;
import java.util.List;

// Builds one coaching review from the user's recent training.
//
// Privacy rules this class and CoachPromptBuilder keep:
// - no review starts, and no call is made, unless the user's agreement is stored
//   (CoachConsentService). A call already on its way cannot be taken back;
// - only the fields CoachPromptBuilder writes leave the server;
// - nothing is stored: not the text sent, not the review;
// - neither is logged.
//
// No transaction here on purpose. The reads finish in their own short
// transactions, so no database connection is held during the slow model call.
@Service
public class CoachService {

    private final WorkoutSessionService sessionService;
    private final GoalService goalService;
    private final CoachConsentService consentService;
    private final CoachModel model;
    private final CoachRateLimiter rateLimiter;
    private final CoachSpendCap spendCap;
    private final CoachProperties properties;
    private final Clock clock = Clock.systemUTC();

    public CoachService(
            WorkoutSessionService sessionService,
            GoalService goalService,
            CoachConsentService consentService,
            CoachModel model,
            CoachRateLimiter rateLimiter,
            CoachSpendCap spendCap,
            CoachProperties properties) {
        this.sessionService = sessionService;
        this.goalService = goalService;
        this.consentService = consentService;
        this.model = model;
        this.rateLimiter = rateLimiter;
        this.spendCap = spendCap;
        this.properties = properties;
    }

    public CoachStatusResponse status(Long userId) {
        CoachRateLimiter.Allowance allowance = rateLimiter.allowance(userId);
        return new CoachStatusResponse(
                model.isAvailable(),
                consentService.isGranted(userId),
                consentService.currentVersion(),
                allowance.left(),
                properties.getDailyLimit(),
                allowance.retryAfterSeconds());
    }

    public CoachReviewResponse review(Long userId) {
        if (!model.isAvailable()) {
            throw new CoachUnavailableException("The coach is not set up on this server");
        }
        // Before any training is read: without a stored agreement nothing is sent.
        consentService.requireConsent(userId);

        List<WorkoutSessionResponse> recent = sessionService.listSessions(userId).stream()
                .filter(session -> session.finishedAt() != null)
                .sorted(Comparator.comparing(WorkoutSessionResponse::finishedAt).reversed())
                .limit(properties.getSessionsToReview())
                .toList();
        if (recent.isEmpty()) {
            throw new IllegalArgumentException("Finish at least one workout before asking the coach");
        }

        GoalDirection goal = goalService.hasGoals(userId) ? goalService.getGoals(userId).goalDirection() : null;
        Instant now = clock.instant();
        String summary = CoachPromptBuilder.trainingSummary(recent, goal, now);

        // Asked again after the reads, so an agreement taken back meanwhile still
        // stops the review, and before anything is counted against the user.
        consentService.requireConsent(userId);

        // The server-wide budget before the user's own count, so a day the budget
        // refuses does not use up one of the user's reviews. The reservation is
        // the most this call can cost.
        CoachSpendCap.Reservation reservation = spendCap.tryReserve(largestCost(summary));
        if (reservation == null) {
            throw new CoachLimitException(spendCap.secondsUntilNextDay(),
                    "The coach has answered all it can for today. Try again tomorrow");
        }

        // Checked last, so a request that could never reach the model does not use
        // up one of the day's reviews.
        long retryAfterSeconds = rateLimiter.tryAcquire(userId);
        if (retryAfterSeconds > 0) {
            spendCap.settle(reservation, 0);
            throw new CoachLimitException(retryAfterSeconds);
        }

        // A call that throws keeps its reservation: it may still have been billed.
        CoachModel.CoachAnswer answer = model.review(CoachPromptBuilder.INSTRUCTIONS, summary);
        spendCap.settle(reservation, answer.tokens());
        return new CoachReviewResponse(answer.text(), recent.size(), now, rateLimiter.allowance(userId).left());
    }

    // An upper estimate of one call: about one token per three characters of
    // what is sent (English runs nearer four), plus the most the model may
    // write.
    private long largestCost(String summary) {
        long sent = CoachPromptBuilder.INSTRUCTIONS.length() + summary.length();
        return (sent + 2) / 3 + properties.getMaxTokens();
    }
}

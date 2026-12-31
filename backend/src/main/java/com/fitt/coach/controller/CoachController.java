package com.fitt.coach.controller;

import com.fitt.coach.dto.CoachConsentRequest;
import com.fitt.coach.dto.CoachReviewResponse;
import com.fitt.coach.dto.CoachStatusResponse;
import com.fitt.coach.service.CoachConsentService;
import com.fitt.coach.service.CoachService;
import jakarta.validation.Valid;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.AccessDeniedException;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

// The AI coach. Same ownership guard every other controller uses: the path
// userId must match the one in the token.
@RestController
@RequestMapping("/api/users/{userId}/coach")
public class CoachController {

    private final CoachService coachService;
    private final CoachConsentService consentService;

    public CoachController(CoachService coachService, CoachConsentService consentService) {
        this.coachService = coachService;
        this.consentService = consentService;
    }

    // POST, not GET: every call is a new paid request to the model and gives a
    // new answer, so it must never be cached, prefetched or retried by a proxy.
    // No body: the server decides what is sent, the client cannot add to it.
    @PostMapping("/review")
    public ResponseEntity<CoachReviewResponse> review(
            @PathVariable Long userId,
            @AuthenticationPrincipal Jwt jwt
    ) {
        requireOwner(userId, jwt);
        return ResponseEntity.ok(coachService.review(userId));
    }

    @GetMapping
    public ResponseEntity<CoachStatusResponse> status(
            @PathVariable Long userId,
            @AuthenticationPrincipal Jwt jwt
    ) {
        requireOwner(userId, jwt);
        return ResponseEntity.ok(coachService.status(userId));
    }

    // The app names the version of the wording built into it, so an app with an
    // older text is refused instead of agreeing to the new one.
    @PostMapping("/consent")
    public ResponseEntity<Void> grantConsent(
            @PathVariable Long userId,
            @Valid @RequestBody CoachConsentRequest request,
            @AuthenticationPrincipal Jwt jwt
    ) {
        requireOwner(userId, jwt);
        consentService.grant(userId, request.version());
        return ResponseEntity.noContent().build();
    }

    @DeleteMapping("/consent")
    public ResponseEntity<Void> withdrawConsent(
            @PathVariable Long userId,
            @AuthenticationPrincipal Jwt jwt
    ) {
        requireOwner(userId, jwt);
        consentService.withdraw(userId);
        return ResponseEntity.noContent().build();
    }

    private static void requireOwner(Long userId, Jwt jwt) {
        if (!userId.equals(((Number) jwt.getClaim("uid")).longValue())) {
            throw new AccessDeniedException("access denied");
        }
    }
}

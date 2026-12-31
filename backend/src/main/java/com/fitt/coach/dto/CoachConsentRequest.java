package com.fitt.coach.dto;

import jakarta.validation.constraints.NotNull;

// The version of the wording the app showed when the user agreed.
public record CoachConsentRequest(
        @NotNull(message = "Consent version is required")
        Integer version
) {}

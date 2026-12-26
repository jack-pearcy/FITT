package com.fitt.identity.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

// The current password, typed again. A copied access token must not be enough
// to delete an account.
public record DeleteAccountRequest(

        @NotBlank(message = "Password is required")
        @Size(max = 256, message = "Password is too long")
        String password
) {
}

package com.fitt.identity.dto;

import java.util.List;

// Shown once. The server keeps only hashes and cannot show them again.
// Changing a sign-in factor ends every other sign-in, so the answer also
// carries the pair that keeps the caller signed in, as TokenResponse names it.
public record RecoveryCodesResponse(List<String> recoveryCodes, String token, String refreshToken) {
}

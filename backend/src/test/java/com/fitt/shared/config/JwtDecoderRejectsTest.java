package com.fitt.shared.config;

import com.fitt.identity.domain.UserEntity;
import com.fitt.identity.repository.UserRepository;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.HttpHeaders;
import org.springframework.security.oauth2.jose.jws.MacAlgorithm;
import org.springframework.security.oauth2.jwt.JwsHeader;
import org.springframework.security.oauth2.jwt.JwtClaimsSet;
import org.springframework.security.oauth2.jwt.JwtEncoder;
import org.springframework.security.oauth2.jwt.JwtEncoderParameters;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;

import javax.crypto.spec.SecretKeySpec;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.function.Consumer;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

// Sends bad access tokens through the real security chain. Every token here is
// the good one with a single thing wrong, so each test fails when the one check
// it names is gone. The expiry and issuer checks are listed in JwtBeansConfig, the
// user id check is in ExistingAccountValidator, and Spring's decoder checks the
// signature itself.
@SpringBootTest
@AutoConfigureMockMvc
@ActiveProfiles("test")
class JwtDecoderRejectsTest {

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private UserRepository userRepository;

    @Autowired
    private JwtEncoder jwtEncoder;

    private UserEntity user;

    @BeforeEach
    void createUser() {
        user = userRepository.saveAndFlush(
                new UserEntity("jwt-rejects-" + System.nanoTime() + "@example.com", "hash"));
    }

    @AfterEach
    void deleteUser() {
        userRepository.delete(user);
    }

    // The control: without it, a mistake in the helpers below would make every
    // other test here pass for the wrong reason.
    @Test
    void aGoodToken_isAccepted() throws Exception {
        callWith(token(jwtEncoder, claims -> { })).andExpect(status().isOk());
    }

    // An hour past its end, well outside the 60 seconds of clock skew allowed.
    @Test
    void anExpiredToken_isRefused() throws Exception {
        Instant now = Instant.now();

        callWith(token(jwtEncoder, claims -> claims
                .issuedAt(now.minusSeconds(7200))
                .expiresAt(now.minusSeconds(3600))))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void aTokenFromAnotherIssuer_isRefused() throws Exception {
        callWith(token(jwtEncoder, claims -> claims.issuer("someone-else")))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void aTokenSignedWithAnotherKey_isRefused() throws Exception {
        byte[] otherKey = "another-secret-key-of-at-least-32-characters".getBytes(StandardCharsets.UTF_8);
        JwtEncoder otherEncoder = new JwtBeansConfig().jwtEncoder(new SecretKeySpec(otherKey, "HmacSHA256"));

        callWith(token(otherEncoder, claims -> { })).andExpect(status().isUnauthorized());
    }

    @Test
    void aTokenWithNoUserId_isRefused() throws Exception {
        callWith(token(jwtEncoder, claims -> claims.claims(all -> all.remove("uid"))))
                .andExpect(status().isUnauthorized());
    }

    private ResultActions callWith(String token) throws Exception {
        return mockMvc.perform(get("/api/users/" + user.getId() + "/identity/onboarding/status")
                .header(HttpHeaders.AUTHORIZATION, "Bearer " + token));
    }

    private String token(JwtEncoder encoder, Consumer<JwtClaimsSet.Builder> change) {
        Instant now = Instant.now();
        JwtClaimsSet.Builder claims = JwtClaimsSet.builder()
                .issuer("fitt-api")
                .subject(String.valueOf(user.getId()))
                .issuedAt(now)
                .expiresAt(now.plusSeconds(3600))
                .claim("uid", user.getId())
                .claim("ver", user.getTokenVersion());
        change.accept(claims);
        return encoder.encode(JwtEncoderParameters.from(
                JwsHeader.with(MacAlgorithm.HS256).build(), claims.build())).getTokenValue();
    }
}

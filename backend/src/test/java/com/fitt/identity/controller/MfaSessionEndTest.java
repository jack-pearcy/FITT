package com.fitt.identity.controller;

import com.fitt.identity.repository.UserRepository;
import com.fitt.identity.service.AuthTokens;
import com.fitt.identity.service.DeviceLinkService;
import com.fitt.identity.service.IdentityAuthService;
import com.fitt.identity.service.Totp;
import com.jayway.jsonpath.JsonPath;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.context.TestConfiguration;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Primary;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;

import java.io.ByteArrayOutputStream;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.List;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

// A changed sign-in factor ends every other sign-in, the way a changed password
// does: turning two-step sign-in on, turning it off, and new recovery codes.
// Device A makes the change, device B is the one that must be signed out. Real
// tokens, the real security chain and a real database, no test-level
// transaction, so every change commits as it does live.
@SpringBootTest
@AutoConfigureMockMvc
@ActiveProfiles("test")
class MfaSessionEndTest {

    @TestConfiguration
    static class TestClockConfig {
        @Bean
        @Primary
        MovableClock testClock() {
            return new MovableClock(Instant.parse("2026-11-22T12:00:00Z"));
        }
    }

    static class MovableClock extends Clock {
        private Instant now;

        MovableClock(Instant start) {
            this.now = start;
        }

        void advance(Duration by) {
            now = now.plus(by);
        }

        @Override
        public Instant instant() {
            return now;
        }

        @Override
        public ZoneId getZone() {
            return ZoneOffset.UTC;
        }

        @Override
        public Clock withZone(ZoneId zone) {
            return this;
        }
    }

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private IdentityAuthService authService;

    @Autowired
    private DeviceLinkService deviceLinkService;

    @Autowired
    private UserRepository userRepository;

    @Autowired
    private JdbcTemplate jdbc;

    @Autowired
    private MovableClock clock;

    private record Account(long id, String email, String password) {
    }

    @Test
    void confirmFromDeviceA_endsDeviceBRefreshAndAccess() throws Exception {
        Account account = register();
        AuthTokens deviceA = authService.login(account.email(), account.password()).tokens();
        AuthTokens deviceB = authService.login(account.email(), account.password()).tokens();
        // A watch code device B asked for must not outlive the change either.
        String linkCode = deviceLinkService.issue(account.id(), deviceB.refreshToken()).code();
        byte[] secret = secretFrom(settingsPost(account, deviceA, "totp/setup",
                "{\"password\":\"" + account.password() + "\"}"));

        settingsPost(account, deviceA, "totp/confirm", "{\"code\":\"" + nextCode(secret) + "\"}")
                .andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.recoveryCodes.length()").value(10))
                .andExpect(jsonPath("$.token").isNotEmpty())
                .andExpect(jsonPath("$.refreshToken").isNotEmpty());

        assertSignedOut(account, deviceB);
        // Device A's own old pair is replaced by the one in the answer.
        assertSignedOut(account, deviceA);
        redeemLink(linkCode).andExpect(status().isUnauthorized());
    }

    @Test
    void disable_endsOtherSessions() throws Exception {
        Protected user = protectedAccount();
        AuthTokens deviceB = signInWithCode(user);
        String pending = challenge(user.account());

        String body = passwordAndCode(user, user.deviceA(), "totp/disable", nextCode(user.secret()))
                .andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.token").isNotEmpty())
                .andExpect(jsonPath("$.refreshToken").isNotEmpty())
                .andReturn().getResponse().getContentAsString();

        assertSignedOut(user.account(), deviceB);
        assertSignedOut(user.account(), user.deviceA());
        secondStep(pending, nextCode(user.secret())).andExpect(status().isUnauthorized());
        mfaStatus(user.account(), JsonPath.read(body, "$.token"))
                .andExpect(jsonPath("$.totpEnabled").value(false));
    }

    @Test
    void regenerate_endsOtherSessions() throws Exception {
        Protected user = protectedAccount();
        AuthTokens deviceB = signInWithCode(user);
        String pending = challenge(user.account());

        String body = passwordAndCode(user, user.deviceA(), "recovery-codes", nextCode(user.secret()))
                .andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.recoveryCodes.length()").value(10))
                .andExpect(jsonPath("$.token").isNotEmpty())
                .andExpect(jsonPath("$.refreshToken").isNotEmpty())
                .andReturn().getResponse().getContentAsString();

        assertSignedOut(user.account(), deviceB);
        assertSignedOut(user.account(), user.deviceA());
        // A sign-in that was half done when the codes changed has to start again.
        List<String> fresh = JsonPath.read(body, "$.recoveryCodes");
        secondStep(pending, fresh.get(0)).andExpect(status().isUnauthorized());
    }

    @Test
    void callingDeviceKeepsWorkingWithReturnedPair() throws Exception {
        Protected user = protectedAccount();
        assertKeepsWorking(user.account(), user.deviceA());

        String codes = passwordAndCode(user, user.deviceA(), "recovery-codes", nextCode(user.secret()))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        AuthTokens afterCodes = pairFrom(codes);
        assertKeepsWorking(user.account(), afterCodes);

        String off = passwordAndCode(user, afterCodes, "totp/disable", nextCode(user.secret()))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        assertKeepsWorking(user.account(), pairFrom(off));
    }

    // ---- what the user does ----

    private record Protected(Account account, AuthTokens deviceA, byte[] secret) {
    }

    // Two-step sign-in on, turned on from device A, which holds the pair the
    // confirm answered with.
    private Protected protectedAccount() throws Exception {
        Account account = register();
        AuthTokens first = authService.login(account.email(), account.password()).tokens();
        byte[] secret = secretFrom(settingsPost(account, first, "totp/setup",
                "{\"password\":\"" + account.password() + "\"}"));
        String body = settingsPost(account, first, "totp/confirm", "{\"code\":\"" + nextCode(secret) + "\"}")
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        return new Protected(account, pairFrom(body), secret);
    }

    private AuthTokens signInWithCode(Protected user) throws Exception {
        String body = secondStep(challenge(user.account()), nextCode(user.secret()))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        AuthTokens tokens = pairFrom(body);
        onboardingStatus(user.account().id(), tokens.accessToken()).andExpect(status().isOk());
        return tokens;
    }

    private void assertSignedOut(Account account, AuthTokens tokens) throws Exception {
        onboardingStatus(account.id(), tokens.accessToken()).andExpect(status().isUnauthorized());
        refresh(tokens.refreshToken()).andExpect(status().isUnauthorized());
    }

    // The access token works, the refresh token buys a new pair, and that one
    // login is the only one the account has.
    private void assertKeepsWorking(Account account, AuthTokens tokens) throws Exception {
        onboardingStatus(account.id(), tokens.accessToken()).andExpect(status().isOk());
        String refreshed = refresh(tokens.refreshToken()).andExpect(status().isOk())
                .andReturn().getResponse().getContentAsString();
        onboardingStatus(account.id(), JsonPath.read(refreshed, "$.token")).andExpect(status().isOk());
        assertThat(jdbc.queryForObject(
                "select count(distinct family_id) from refresh_tokens where owner_user_id = ? and revoked_at is null",
                Integer.class, account.id())).isEqualTo(1);
    }

    private static AuthTokens pairFrom(String body) {
        return new AuthTokens(JsonPath.read(body, "$.token"), JsonPath.read(body, "$.refreshToken"));
    }

    private String nextCode(byte[] secret) {
        clock.advance(Duration.ofSeconds(Totp.PERIOD_SECONDS));
        return Totp.codeAt(secret, Totp.stepAt(clock.instant()));
    }

    private byte[] secretFrom(ResultActions setup) throws Exception {
        String body = setup.andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        return base32Decode(JsonPath.read(body, "$.secret"));
    }

    private static byte[] base32Decode(String text) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        int buffer = 0;
        int bits = 0;
        for (char c : text.toCharArray()) {
            buffer = (buffer << 5) | "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".indexOf(c);
            bits += 5;
            if (bits >= 8) {
                out.write((buffer >> (bits - 8)) & 0xff);
                bits -= 8;
            }
        }
        return out.toByteArray();
    }

    private String challenge(Account account) throws Exception {
        String body = mockMvc.perform(post("/api/identity/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"email\":\"" + account.email() + "\",\"password\":\"" + account.password() + "\"}"))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString();
        return JsonPath.read(body, "$.mfaToken");
    }

    // ---- requests ----

    private ResultActions secondStep(String mfaToken, String code) throws Exception {
        return mockMvc.perform(post("/api/identity/auth/mfa")
                .contentType(MediaType.APPLICATION_JSON)
                .content("{\"mfaToken\":\"" + mfaToken + "\",\"code\":\"" + code + "\"}"));
    }

    private ResultActions passwordAndCode(Protected user, AuthTokens caller, String path, String code) throws Exception {
        return settingsPost(user.account(), caller, path,
                "{\"password\":\"" + user.account().password() + "\",\"code\":\"" + code + "\"}");
    }

    private ResultActions settingsPost(Account account, AuthTokens caller, String path, String json) throws Exception {
        return mockMvc.perform(post("/api/users/{userId}/identity/mfa/" + path, account.id())
                .header("Authorization", "Bearer " + caller.accessToken())
                .contentType(MediaType.APPLICATION_JSON)
                .content(json));
    }

    private ResultActions mfaStatus(Account account, String accessToken) throws Exception {
        return mockMvc.perform(get("/api/users/{userId}/identity/mfa", account.id())
                .header("Authorization", "Bearer " + accessToken));
    }

    private ResultActions refresh(String refreshToken) throws Exception {
        return mockMvc.perform(post("/api/identity/auth/refresh")
                .contentType(MediaType.APPLICATION_JSON)
                .content("{\"refreshToken\":\"" + refreshToken + "\"}"));
    }

    private ResultActions redeemLink(String code) throws Exception {
        return mockMvc.perform(post("/api/identity/auth/device-link")
                .contentType(MediaType.APPLICATION_JSON)
                .content("{\"code\":\"" + code + "\"}"));
    }

    // Any signed in route will do. This one answers 200 for a new account.
    private ResultActions onboardingStatus(long userId, String accessToken) throws Exception {
        return mockMvc.perform(get("/api/users/{userId}/identity/onboarding/status", userId)
                .header("Authorization", "Bearer " + accessToken));
    }

    private Account register() {
        String email = "factor-" + UUID.randomUUID() + "@example.com";
        String password = "pw-" + UUID.randomUUID();
        authService.register(email, password);
        return new Account(userRepository.findByEmail(email).orElseThrow().getId(), email, password);
    }
}

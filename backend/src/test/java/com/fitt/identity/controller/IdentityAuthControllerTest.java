package com.fitt.identity.controller;

import com.fitt.identity.domain.UserEntity;
import com.fitt.identity.repository.UserRepository;
import com.fitt.identity.service.AuthTokens;
import com.fitt.identity.service.IdentityAuthService;
import com.fitt.identity.service.LoginResult;
import com.fitt.identity.service.exception.EmailAlreadyExistsException;
import com.fitt.identity.service.exception.InvalidRefreshTokenException;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.system.CapturedOutput;
import org.springframework.boot.test.system.OutputCaptureExtension;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.security.authentication.BadCredentialsException;
import org.springframework.security.oauth2.jose.jws.MacAlgorithm;
import org.springframework.security.oauth2.jwt.JwsHeader;
import org.springframework.security.oauth2.jwt.JwtClaimsSet;
import org.springframework.security.oauth2.jwt.JwtEncoder;
import org.springframework.security.oauth2.jwt.JwtEncoderParameters;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import static org.springframework.test.web.servlet.result.MockMvcResultHandlers.print;
import org.springframework.test.web.servlet.MockMvc;

import java.time.Instant;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

// Controller test for the public auth endpoints. Matches the
// IdentityHealthControllerTest pattern using the full Spring context.
// IdentityAuthService is replaced with a MockitoBean so the test exercises
// only controller wiring and the exception handler chain.
@SpringBootTest
@AutoConfigureMockMvc
@ActiveProfiles("test")
@ExtendWith(OutputCaptureExtension.class)
class IdentityAuthControllerTest {

    private static final String VALID_EMAIL = "test@example.com";
    private static final String VALID_PASSWORD = "password1234";
    private static final String FAKE_TOKEN = "fake-jwt-token-for-test";
    private static final String FAKE_REFRESH = "fake-refresh-token-for-test";
    private static final AuthTokens FAKE_TOKENS = new AuthTokens(FAKE_TOKEN, FAKE_REFRESH);
    private static final String REFRESH_BODY = "{\"refreshToken\":\"fake-refresh-token-for-test\"}";
    private static final String REQUEST_BODY =
            "{\"email\":\"test@example.com\",\"password\":\"password1234\"}";

    @Autowired
    private MockMvc mockMvc;

    @MockitoBean
    private IdentityAuthService identityAuthService;

    @Autowired
    private UserRepository userRepository;

    @Autowired
    private JwtEncoder jwtEncoder;

    @Test
    void register_validRequest_returns201WithTokenInBody() throws Exception {
        when(identityAuthService.register(VALID_EMAIL, VALID_PASSWORD)).thenReturn(FAKE_TOKENS);

        mockMvc.perform(post("/api/identity/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(REQUEST_BODY))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.token").value(FAKE_TOKEN))
                .andExpect(jsonPath("$.refreshToken").value(FAKE_REFRESH));

        verify(identityAuthService).register(VALID_EMAIL, VALID_PASSWORD);
    }


    @Test
    void register_shortPassword_returns400() throws Exception {
        String shortPasswordBody = "{\"email\":\"test@example.com\",\"password\":\"short\"}";

        mockMvc.perform(post("/api/identity/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(shortPasswordBody))
                .andExpect(status().isBadRequest());

        verifyNoInteractions(identityAuthService);
    }
    @Test
    void register_invalidEmail_returns400() throws Exception{
        String invalidEmailBody = "{\"email\":\"test!example#com\",\"password\":\"password1234\"}";

        mockMvc.perform(post("/api/identity/auth/register")
                        .contentType(MediaType.APPLICATION_JSON) 
                        .content(invalidEmailBody))
                .andExpect(status().isBadRequest());

        verifyNoInteractions(identityAuthService);
    }

    @Test
    void register_shortPassword_returnsFieldErrorForPassword() throws Exception {
        String shortPasswordBody = "{\"email\":\"test@example.com\",\"password\":\"short\"}";

        mockMvc.perform(post("/api/identity/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(shortPasswordBody))
                .andDo(print())
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.properties.errors.password").exists());

        verifyNoInteractions(identityAuthService);
    }

    @Test
    void register_malformedJson_returns400() throws Exception {
        String brokenJson = "{\"email\":\"test@example.com\",\"password\":";

        mockMvc.perform(post("/api/identity/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(brokenJson))
                .andExpect(status().isBadRequest());

        verifyNoInteractions(identityAuthService);
    }

    @Test
    void register_existingEmail_returns409Conflict() throws Exception {
        when(identityAuthService.register(VALID_EMAIL, VALID_PASSWORD))
                .thenThrow(new EmailAlreadyExistsException("email already exists: " + VALID_EMAIL));

        mockMvc.perform(post("/api/identity/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(REQUEST_BODY))
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.title").value("Conflict"));
    }

    @Test
    void login_validCredentials_returns200WithTokenInBody() throws Exception {
        when(identityAuthService.login(VALID_EMAIL, VALID_PASSWORD)).thenReturn(LoginResult.signedIn(FAKE_TOKENS));

        mockMvc.perform(post("/api/identity/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(REQUEST_BODY))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.token").value(FAKE_TOKEN))
                .andExpect(jsonPath("$.refreshToken").value(FAKE_REFRESH));

        verify(identityAuthService).login(VALID_EMAIL, VALID_PASSWORD);
    }

    @Test
    void login_forAnAccountWithTwoStepSignIn_returnsTheSecondStepAndNoTokens() throws Exception {
        when(identityAuthService.login(VALID_EMAIL, VALID_PASSWORD))
                .thenReturn(LoginResult.needsSecondStep("challenge-token"));

        mockMvc.perform(post("/api/identity/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(REQUEST_BODY))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.mfaRequired").value(true))
                .andExpect(jsonPath("$.mfaToken").value("challenge-token"))
                .andExpect(jsonPath("$.token").doesNotExist())
                .andExpect(jsonPath("$.refreshToken").doesNotExist());
    }

    @Test
    void login_badCredentials_returns401Unauthorized() throws Exception {
        when(identityAuthService.login(VALID_EMAIL, VALID_PASSWORD))
                .thenThrow(new BadCredentialsException("invalid credentials"));

        mockMvc.perform(post("/api/identity/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(REQUEST_BODY))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.title").value("Bad Credentials"));
    }

    // No Authorization header on purpose: the access token has expired by the
    // time a client refreshes, so the route has to be public.
    @Test
    void refresh_validToken_returns200WithANewPair() throws Exception {
        when(identityAuthService.refresh(FAKE_REFRESH)).thenReturn(new AuthTokens("new-access", "new-refresh"));

        mockMvc.perform(post("/api/identity/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(REFRESH_BODY))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.token").value("new-access"))
                .andExpect(jsonPath("$.refreshToken").value("new-refresh"));
    }

    @Test
    void refresh_rejectedToken_returns401() throws Exception {
        when(identityAuthService.refresh(FAKE_REFRESH)).thenThrow(new InvalidRefreshTokenException());

        mockMvc.perform(post("/api/identity/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(REFRESH_BODY))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.title").value("Invalid Refresh Token"))
                .andExpect(jsonPath("$.detail").value("Refresh token is invalid or expired"));
    }

    @Test
    void refresh_blankToken_returns400WithFieldError() throws Exception {
        mockMvc.perform(post("/api/identity/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"refreshToken\":\"\"}"))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.properties.errors.refreshToken").exists());

        verifyNoInteractions(identityAuthService);
    }

    @Test
    void logout_returns204WithoutAnAccessToken() throws Exception {
        mockMvc.perform(post("/api/identity/auth/logout")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(REFRESH_BODY))
                .andExpect(status().isNoContent());

        verify(identityAuthService).logout(FAKE_REFRESH);
    }

    // The upper bounds below are not password or email policy. They stop
    // oversized input before any lookup or hashing happens.

    @Test
    void login_passwordOverTheBound_returns400BeforeTheServiceIsCalled() throws Exception {
        String body = "{\"email\":\"test@example.com\",\"password\":\"" + "a".repeat(257) + "\"}";

        mockMvc.perform(post("/api/identity/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.properties.errors.password").value("Password is too long"));

        verifyNoInteractions(identityAuthService);
    }

    @Test
    void login_passwordAtTheBound_reachesTheService() throws Exception {
        String password = "a".repeat(256);
        when(identityAuthService.login(VALID_EMAIL, password)).thenReturn(LoginResult.signedIn(FAKE_TOKENS));

        mockMvc.perform(post("/api/identity/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"email\":\"test@example.com\",\"password\":\"" + password + "\"}"))
                .andExpect(status().isOk());

        verify(identityAuthService).login(VALID_EMAIL, password);
    }

    @Test
    void login_emailOverTheBound_returns400BeforeTheServiceIsCalled() throws Exception {
        String body = "{\"email\":\"" + "a".repeat(256) + "\",\"password\":\"password1234\"}";

        mockMvc.perform(post("/api/identity/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.properties.errors.email").value("Email is too long"));

        verifyNoInteractions(identityAuthService);
    }

    @Test
    void register_emailOverTheBound_returns400WithFieldError() throws Exception {
        String email = "a".repeat(250) + "@example.com";

        mockMvc.perform(post("/api/identity/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"email\":\"" + email + "\",\"password\":\"password1234\"}"))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.properties.errors.email").exists());

        verifyNoInteractions(identityAuthService);
    }

    @Test
    void refresh_tokenOverTheBound_returns400BeforeTheServiceIsCalled() throws Exception {
        mockMvc.perform(post("/api/identity/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"refreshToken\":\"" + "a".repeat(129) + "\"}"))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.properties.errors.refreshToken").value("Refresh token is not valid"));

        verifyNoInteractions(identityAuthService);
    }

    @Test
    void logout_tokenOverTheBound_returns400BeforeTheServiceIsCalled() throws Exception {
        mockMvc.perform(post("/api/identity/auth/logout")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"refreshToken\":\"" + "a".repeat(129) + "\"}"))
                .andExpect(status().isBadRequest());

        verifyNoInteractions(identityAuthService);
    }

    // Two registrations of one address sent together both pass the exists check,
    // and the second insert hits the unique key. The service is a mock in this
    // class, so the mock stands in for that moment: each call waits until both
    // are past the check, then inserts through the real repository. The loser
    // gets the real exception, from the real database, through the real handler.
    @Test
    void concurrentRegisterSameEmail_secondIs409_andCapturedLogHasNoEmail(CapturedOutput output)
            throws Exception {
        String email = "race-" + System.nanoTime() + "@log-check.example";
        String body = "{\"email\":\"" + email + "\",\"password\":\"" + VALID_PASSWORD + "\"}";
        CyclicBarrier bothPastTheExistsCheck = new CyclicBarrier(2);
        when(identityAuthService.register(email, VALID_PASSWORD)).thenAnswer(invocation -> {
            bothPastTheExistsCheck.await(10, TimeUnit.SECONDS);
            userRepository.saveAndFlush(new UserEntity(email, "hash"));
            return FAKE_TOKENS;
        });
        Callable<Integer> register = () -> mockMvc.perform(post("/api/identity/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andReturn().getResponse().getStatus();

        ExecutorService pool = Executors.newFixedThreadPool(2);
        try {
            List<Future<Integer>> answers = pool.invokeAll(List.of(register, register), 30, TimeUnit.SECONDS);

            assertThat(List.of(answers.get(0).get(), answers.get(1).get()))
                    .containsExactlyInAnyOrder(201, 409);
            assertThat(userRepository.existsByEmail(email)).isTrue();
            // Both the handler's line and Hibernate's own SQL error lines land in
            // this output. The second assertion fails if either one quotes the row.
            assertThat(output.getAll())
                    .contains("Data integrity violation on constraint")
                    .doesNotContainIgnoringCase(email)
                    .doesNotContainIgnoringCase("log-check.example")
                    .doesNotContain("org.hibernate.orm.jdbc.error");
        } finally {
            pool.shutdownNow();
            userRepository.findByEmail(email).ifPresent(userRepository::delete);
        }
    }

    // An access token issued before the subject became the user id carries the
    // email as sub. It lives for up to an hour after the deploy, and has to keep
    // working: the server reads uid and ver, never sub.
    @Test
    void tokenIssuedWithEmailAsSub_stillAuthenticates() throws Exception {
        String email = "old-sub-" + System.nanoTime() + "@log-check.example";
        UserEntity user = userRepository.saveAndFlush(new UserEntity(email, "hash"));
        try {
            Instant now = Instant.now();
            JwtClaimsSet claims = JwtClaimsSet.builder()
                    .issuer("fitt-api")
                    .subject(email)
                    .issuedAt(now)
                    .expiresAt(now.plusSeconds(3600))
                    .claim("uid", user.getId())
                    .claim("ver", user.getTokenVersion())
                    .build();
            String oldToken = jwtEncoder.encode(JwtEncoderParameters.from(
                    JwsHeader.with(MacAlgorithm.HS256).build(), claims)).getTokenValue();

            mockMvc.perform(get("/api/users/" + user.getId() + "/identity/onboarding/status")
                            .header(HttpHeaders.AUTHORIZATION, "Bearer " + oldToken))
                    .andExpect(status().isOk());
        } finally {
            userRepository.delete(user);
        }
    }
}

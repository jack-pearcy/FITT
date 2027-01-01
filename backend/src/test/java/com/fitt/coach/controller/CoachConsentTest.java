package com.fitt.coach.controller;

import com.fitt.coach.service.CoachModel;
import com.fitt.identity.repository.UserRepository;
import com.fitt.identity.service.AuthTokens;
import com.fitt.identity.service.IdentityAuthService;
import com.fitt.workouts.dto.CreateWorkoutSessionRequest;
import com.fitt.workouts.dto.WorkoutSessionResponse;
import com.fitt.workouts.service.WorkoutSessionService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.HttpMethod;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;

import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.http.HttpMethod.DELETE;
import static org.springframework.http.HttpMethod.GET;
import static org.springframework.http.HttpMethod.POST;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.request;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

// The coach's consent end to end: real tokens, the real security chain and a
// real database. The model is replaced, so nothing reaches Anthropic.
@SpringBootTest
@AutoConfigureMockMvc
@ActiveProfiles("test")
class CoachConsentTest {

    private static final String AGREE = "{\"version\":1}";

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private IdentityAuthService authService;

    @Autowired
    private UserRepository userRepository;

    @Autowired
    private WorkoutSessionService sessionService;

    @Autowired
    private JdbcTemplate jdbc;

    @MockitoBean
    private CoachModel coachModel;

    private record Account(long id, AuthTokens tokens) {
    }

    @BeforeEach
    void theCoachIsOn() {
        when(coachModel.isAvailable()).thenReturn(true);
        when(coachModel.review(anyString(), anyString())).thenReturn(new CoachModel.CoachAnswer("ok", 100));
    }

    @Test
    void reviewWithoutConsent_is403WithACode_andTheModelIsNeverCalled() throws Exception {
        Account account = registerWithAFinishedWorkout();

        call(account, POST, account.id(), "review", null)
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.properties.code").value("COACH_CONSENT_REQUIRED"));

        verify(coachModel, never()).review(anyString(), anyString());
    }

    @Test
    void reviewAfterAgreeing_callsTheModelOnce() throws Exception {
        Account account = registerWithAFinishedWorkout();
        call(account, POST, account.id(), "consent", AGREE).andExpect(status().isNoContent());

        call(account, POST, account.id(), "review", null).andExpect(status().isOk());

        verify(coachModel, times(1)).review(anyString(), anyString());
    }

    @Test
    void reviewAfterWithdrawing_is403_andTheModelIsNeverCalled() throws Exception {
        Account account = registerWithAFinishedWorkout();
        call(account, POST, account.id(), "consent", AGREE).andExpect(status().isNoContent());
        call(account, DELETE, account.id(), "consent", null).andExpect(status().isNoContent());

        call(account, POST, account.id(), "review", null).andExpect(status().isForbidden());

        verify(coachModel, never()).review(anyString(), anyString());
        assertThat(rows(account)).isZero();
    }

    // A stored agreement to an older wording does not count for the current one.
    @Test
    void reviewAfterAgreeingToAnOlderWording_is403() throws Exception {
        Account account = registerWithAFinishedWorkout();
        jdbc.update("insert into coach_consents (owner_user_id, consent_version, consented_at) values (?, 0, now())",
                account.id());

        call(account, GET, account.id(), "", null).andExpect(jsonPath("$.consentGranted").value(false));
        call(account, POST, account.id(), "review", null).andExpect(status().isForbidden());

        verify(coachModel, never()).review(anyString(), anyString());
    }

    @Test
    void status_followsAgreeingAndWithdrawing() throws Exception {
        Account account = register();

        call(account, GET, account.id(), "", null)
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.available").value(true))
                .andExpect(jsonPath("$.consentGranted").value(false))
                .andExpect(jsonPath("$.consentVersion").value(1));
        call(account, POST, account.id(), "consent", AGREE).andExpect(status().isNoContent());
        call(account, GET, account.id(), "", null).andExpect(jsonPath("$.consentGranted").value(true));
        call(account, DELETE, account.id(), "consent", null).andExpect(status().isNoContent());
        call(account, GET, account.id(), "", null).andExpect(jsonPath("$.consentGranted").value(false));
    }

    @Test
    void status_countsTheReviewsLeft_andAskingForItUsesNone() throws Exception {
        Account account = registerWithAFinishedWorkout();
        call(account, POST, account.id(), "consent", AGREE).andExpect(status().isNoContent());

        call(account, GET, account.id(), "", null).andExpect(jsonPath("$.reviewsLeft").value(5));
        call(account, GET, account.id(), "", null)
                .andExpect(jsonPath("$.reviewsLeft").value(5))
                .andExpect(jsonPath("$.dailyLimit").value(5));
        call(account, POST, account.id(), "review", null).andExpect(status().isOk());
        call(account, GET, account.id(), "", null).andExpect(jsonPath("$.reviewsLeft").value(4));
    }

    @Test
    void status_withNoKeyConfigured_saysTheCoachIsNotAvailable() throws Exception {
        Account account = register();
        when(coachModel.isAvailable()).thenReturn(false);

        call(account, GET, account.id(), "", null)
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.available").value(false));
    }

    @Test
    void agreeingTwice_keepsOneRowAndTheFirstTime() throws Exception {
        Account account = register();
        jdbc.update("insert into coach_consents (owner_user_id, consent_version, consented_at) "
                + "values (?, 1, '2026-12-01 10:00:00')", account.id());
        Object first = consentedAt(account);

        call(account, POST, account.id(), "consent", AGREE).andExpect(status().isNoContent());

        assertThat(rows(account)).isEqualTo(1);
        assertThat(consentedAt(account)).isEqualTo(first);
    }

    @Test
    void agreeingAfterTheWordingChanged_replacesTheOldAgreement() throws Exception {
        Account account = register();
        jdbc.update("insert into coach_consents (owner_user_id, consent_version, consented_at) "
                + "values (?, 0, '2026-12-01 10:00:00')", account.id());
        Object first = consentedAt(account);

        call(account, POST, account.id(), "consent", AGREE).andExpect(status().isNoContent());

        call(account, GET, account.id(), "", null).andExpect(jsonPath("$.consentGranted").value(true));
        assertThat(rows(account)).isEqualTo(1);
        assertThat(consentedAt(account)).isNotEqualTo(first);
    }

    // The app's double tap or retry, for real: every copy is answered as agreed.
    @Test
    void agreeingManyTimesAtOnce_neverFails_andKeepsOneRow() throws Exception {
        for (int round = 0; round < 5; round++) {
            Account account = register();
            try (ExecutorService threads = Executors.newFixedThreadPool(8)) {
                CountDownLatch start = new CountDownLatch(1);
                List<Future<Integer>> answers = new ArrayList<>();
                for (int i = 0; i < 8; i++) {
                    answers.add(threads.submit(() -> {
                        start.await();
                        return call(account, POST, account.id(), "consent", AGREE)
                                .andReturn().getResponse().getStatus();
                    }));
                }
                start.countDown();
                for (Future<Integer> answer : answers) {
                    assertThat(answer.get()).isEqualTo(204);
                }
            }
            assertThat(rows(account)).isEqualTo(1);
        }
    }

    @Test
    void agreeingToAnotherWording_is409_andStoresNothing() throws Exception {
        Account account = register();

        call(account, POST, account.id(), "consent", "{\"version\":2}")
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.properties.code").value("COACH_CONSENT_VERSION"));

        assertThat(rows(account)).isZero();
    }

    @Test
    void agreeingWithNoVersion_is400() throws Exception {
        Account account = register();

        call(account, POST, account.id(), "consent", "{}")
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.properties.errors.version").value("Consent version is required"));
    }

    @Test
    void withdrawingWithNothingStored_is204() throws Exception {
        Account account = register();

        call(account, DELETE, account.id(), "consent", null).andExpect(status().isNoContent());
    }

    @Test
    void anotherUsersConsent_is403OnEveryRoute_andStaysAsItWas() throws Exception {
        Account caller = register();
        Account target = register();
        call(target, POST, target.id(), "consent", AGREE).andExpect(status().isNoContent());

        call(caller, GET, target.id(), "", null).andExpect(status().isForbidden());
        call(caller, POST, target.id(), "consent", AGREE).andExpect(status().isForbidden());
        call(caller, DELETE, target.id(), "consent", null).andExpect(status().isForbidden());

        assertThat(rows(target)).isEqualTo(1);
    }

    @Test
    void everyRouteWithoutAToken_is401_andTheAgreementStays() throws Exception {
        Account account = register();
        call(account, POST, account.id(), "consent", AGREE).andExpect(status().isNoContent());
        String coach = "/api/users/" + account.id() + "/coach";

        mockMvc.perform(request(GET, coach)).andExpect(status().isUnauthorized());
        mockMvc.perform(request(POST, coach + "/consent").contentType(MediaType.APPLICATION_JSON).content(AGREE))
                .andExpect(status().isUnauthorized());
        mockMvc.perform(request(DELETE, coach + "/consent")).andExpect(status().isUnauthorized());

        assertThat(rows(account)).isEqualTo(1);
    }

    private ResultActions call(Account caller, HttpMethod method, long userId, String route, String body)
            throws Exception {
        var call = request(method, "/api/users/{userId}/coach" + (route.isEmpty() ? "" : "/" + route), userId)
                .header("Authorization", "Bearer " + caller.tokens().accessToken());
        if (body != null) {
            call.contentType(MediaType.APPLICATION_JSON).content(body);
        }
        return mockMvc.perform(call);
    }

    private Object consentedAt(Account account) {
        return jdbc.queryForObject(
                "select consented_at from coach_consents where owner_user_id = ?", Object.class, account.id());
    }

    private int rows(Account account) {
        return jdbc.queryForObject(
                "select count(*) from coach_consents where owner_user_id = ?", Integer.class, account.id());
    }

    private Account registerWithAFinishedWorkout() {
        Account account = register();
        WorkoutSessionResponse session = sessionService.createSession(account.id(),
                new CreateWorkoutSessionRequest(Instant.now().minusSeconds(3600), null, null));
        sessionService.finishSession(account.id(), session.id());
        return account;
    }

    private Account register() {
        String email = "consent-" + UUID.randomUUID() + "@example.com";
        AuthTokens tokens = authService.register(email, "pw-" + UUID.randomUUID());
        return new Account(userRepository.findByEmail(email).orElseThrow().getId(), tokens);
    }
}

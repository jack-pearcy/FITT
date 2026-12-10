package com.fitt.workouts.controller;

import com.fitt.workouts.dto.WorkoutSessionResponse;
import com.fitt.workouts.service.WorkoutSessionService;
import com.jayway.jsonpath.JsonPath;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.web.servlet.MockMvc;

import java.time.Duration;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.concurrent.ThreadLocalRandom;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.jwt;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

// The start time a device sends with a new session, through the whole stack:
// real service, real database. WorkoutSessionControllerTest mocks the service,
// so it cannot show what is stored. Each test has its own user, because a user
// may have only one open session.
@SpringBootTest
@AutoConfigureMockMvc
@ActiveProfiles("test")
class SessionStartBoundTest {

    private static final String SESSIONS_URL = "/api/users/{userId}/workout-sessions";

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private WorkoutSessionService service;

    private long userId;

    @BeforeEach
    void aFreshUser() {
        userId = ThreadLocalRandom.current().nextLong(100_000L, 1_000_000_000L);
    }

    @Test
    void createSession_startInFarFuture_storesServerNow() throws Exception {
        Instant before = Instant.now();

        WorkoutSessionResponse stored = stored(create("2099-01-01T00:00:00Z"));

        assertServerNow(stored.startedAt(), before);
    }

    @Test
    void createSession_startBeyondYear9999_storesServerNow() throws Exception {
        Instant before = Instant.now();

        WorkoutSessionResponse stored = stored(create("+12000-01-01T00:00:00Z"));

        assertServerNow(stored.startedAt(), before);
    }

    @Test
    void createSession_startAFewMinutesAhead_clampedToNow() throws Exception {
        Instant before = Instant.now();

        WorkoutSessionResponse stored = stored(create(before.plus(Duration.ofMinutes(5)).toString()));

        assertServerNow(stored.startedAt(), before);
    }

    @Test
    void createSession_startBefore2000_storesServerNow() throws Exception {
        Instant before = Instant.now();

        WorkoutSessionResponse stored = stored(create("1970-01-01T00:00:00Z"));

        assertServerNow(stored.startedAt(), before);
    }

    @Test
    void createSession_pastStart_keptAsSent() throws Exception {
        // A workout started offline hours ago keeps its own start.
        Instant hoursAgo = Instant.now().minus(Duration.ofHours(3)).truncatedTo(ChronoUnit.SECONDS);

        WorkoutSessionResponse stored = stored(create(hoursAgo.toString()));

        assertThat(stored.startedAt()).isEqualTo(hoursAgo);
    }

    @Test
    void finishAfterClampedStart_finishNotBeforeStart() throws Exception {
        long sessionId = create("2099-01-01T00:00:00Z");

        mockMvc.perform(post(SESSIONS_URL + "/{sessionId}/finish", userId, sessionId)
                        .with(jwt().jwt(token -> token.claim("uid", userId))))
                .andExpect(status().isOk());

        WorkoutSessionResponse stored = service.getSession(userId, sessionId);
        assertThat(stored.finishedAt()).isNotNull();
        assertThat(stored.finishedAt()).isAfterOrEqualTo(stored.startedAt());
    }

    // Starts a session with the given start time and returns its id. A start the
    // server cannot use is replaced, never refused, so every start here is a 201.
    private long create(String startedAt) throws Exception {
        String body = mockMvc.perform(post(SESSIONS_URL, userId)
                        .with(jwt().jwt(token -> token.claim("uid", userId)))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"startedAt\":\"" + startedAt + "\"}"))
                .andExpect(status().isCreated())
                .andReturn().getResponse().getContentAsString();
        return ((Number) JsonPath.read(body, "$.id")).longValue();
    }

    private WorkoutSessionResponse stored(long sessionId) {
        return service.getSession(userId, sessionId);
    }

    private static void assertServerNow(Instant startedAt, Instant before) {
        assertThat(startedAt).isBetween(before.minusSeconds(1), Instant.now().plusSeconds(1));
    }
}

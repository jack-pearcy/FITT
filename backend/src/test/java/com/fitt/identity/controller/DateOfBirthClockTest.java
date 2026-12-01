package com.fitt.identity.controller;

import com.fitt.identity.service.OnboardingService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.context.TestConfiguration;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Primary;
import org.springframework.http.MediaType;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;

import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;

import static org.mockito.Mockito.verifyNoInteractions;
import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.jwt;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

// @Past and @MinimumAge on the date of birth must agree on what day it is. The app
// clock here is fixed just after a UTC midnight, when a zone behind UTC is still on
// the day before, and years away from the real date, so a check that read the JVM's
// own clock or zone instead of the app Clock bean would give the wrong message.
@SpringBootTest
@AutoConfigureMockMvc
@ActiveProfiles("test")
class DateOfBirthClockTest {

    private static final long USER_ID = 1L;

    @TestConfiguration
    static class FixedClockConfig {
        @Bean
        @Primary
        Clock fixedClock() {
            return Clock.fixed(Instant.parse("2030-12-01T00:30:00Z"), ZoneOffset.UTC);
        }
    }

    @Autowired
    private MockMvc mockMvc;

    @MockitoBean
    private OnboardingService onboardingService;

    private ResultActions saveWithDateOfBirth(String dateOfBirth) throws Exception {
        String body = """
                {
                  "heightCm": 180,
                  "weightKg": 80,
                  "dateOfBirth": "%s",
                  "biologicalSex": "MALE",
                  "activityLevel": "MODERATELY_ACTIVE",
                  "unitsPreference": "METRIC"
                }
                """.formatted(dateOfBirth);
        return mockMvc.perform(post("/api/users/{userId}/identity/onboarding/biometrics", USER_ID)
                .with(jwt().jwt(token -> token.claim("uid", USER_ID)))
                .contentType(MediaType.APPLICATION_JSON)
                .content(body));
    }

    @Test
    void dateOfBirthOnAppToday_getsOnlyThePastMessage() throws Exception {
        saveWithDateOfBirth("2030-12-01")
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.properties.errors.dateOfBirth").value("Date of birth must be in the past"));
        verifyNoInteractions(onboardingService);
    }

    @Test
    void dateOfBirthOnAppYesterday_getsTheAgeMessage() throws Exception {
        saveWithDateOfBirth("2030-11-30")
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.properties.errors.dateOfBirth").value("You must be at least 16 to use FITT"));
        verifyNoInteractions(onboardingService);
    }
}

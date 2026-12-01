package com.fitt.identity.controller;

import com.fitt.identity.service.OnboardingService;
import org.junit.jupiter.api.AfterAll;
import org.junit.jupiter.api.BeforeAll;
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
import org.springframework.validation.beanvalidation.LocalValidatorFactoryBean;

import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.TimeZone;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.jwt;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

// @Past and @MinimumAge on the date of birth must both read "today" from the app
// Clock bean. The app clock here is fixed years before the real date, so a date that
// is today or under 16 on the app clock is long past or over 16 on the real one, and
// a check that read the real clock gives a different answer. The app clock is also
// just after a UTC midnight, and the JVM's default zone is set behind UTC for this
// class, so a check that read the JVM's zone is still on the day before.
@SpringBootTest
@AutoConfigureMockMvc
@ActiveProfiles("test")
class DateOfBirthClockTest {

    private static final long USER_ID = 1L;
    private static final Clock APP_CLOCK =
            Clock.fixed(Instant.parse("2020-12-01T00:30:00Z"), ZoneOffset.UTC);

    private static TimeZone originalZone;

    @BeforeAll
    static void putJvmZoneBehindUtc() {
        originalZone = TimeZone.getDefault();
        TimeZone.setDefault(TimeZone.getTimeZone("America/Los_Angeles"));
    }

    @AfterAll
    static void restoreJvmZone() {
        TimeZone.setDefault(originalZone);
    }

    @TestConfiguration
    static class FixedClockConfig {
        @Bean
        @Primary
        Clock fixedClock() {
            return APP_CLOCK;
        }
    }

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private LocalValidatorFactoryBean validatorFactory;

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

    // @Past reads its clock from the validator factory's ClockProvider. Checked
    // directly, so a provider that reads another clock or zone fails here whatever
    // order the field errors come in.
    @Test
    void validatorClockProvider_isTheAppClock() {
        assertThat(validatorFactory.getClockProvider().getClock()).isEqualTo(APP_CLOCK);
    }

    // On the real clock this date is years in the past, so a @Past that read the
    // real clock would accept it and the request would pass.
    @Test
    void dateOfBirthOnAppToday_getsThePastMessage() throws Exception {
        saveWithDateOfBirth("2020-12-01")
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.properties.errors.dateOfBirth").value("Date of birth must be in the past"));
        verifyNoInteractions(onboardingService);
    }

    // 15 on the app clock and over 16 on the real clock, so a @MinimumAge that read
    // the real clock would accept it.
    @Test
    void dateOfBirthOneDayShortOf16OnAppClock_getsTheAgeMessage() throws Exception {
        saveWithDateOfBirth("2004-12-02")
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.properties.errors.dateOfBirth").value("You must be at least 16 to use FITT"));
        verifyNoInteractions(onboardingService);
    }

    // Exactly 16 on the app day in UTC. In the JVM's zone it is still the day before,
    // so a @MinimumAge that read the JVM's zone would count 15 and refuse it.
    @Test
    void dateOfBirthExactly16OnAppDayInUtc_isAccepted() throws Exception {
        saveWithDateOfBirth("2004-12-01")
                .andExpect(status().isNoContent());
        verify(onboardingService).saveBiometrics(eq(USER_ID), any());
    }
}

package com.fitt.identity.service;

import com.fitt.identity.domain.UserEntity;
import com.fitt.identity.repository.UserRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.context.TestConfiguration;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Primary;
import org.springframework.dao.DataAccessResourceFailureException;
import org.springframework.http.MediaType;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.bean.override.mockito.MockitoSpyBean;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.reset;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;

// The per-account lock on wrong passwords, through the real sign-in route. A
// locked account must answer exactly as a wrong password does, so the lock
// never tells anyone whether an email is registered. The app clock is driven
// by the test, so the lock window passes without sleeping.
@SpringBootTest
@AutoConfigureMockMvc
@ActiveProfiles("test")
class IdentityAuthServiceLoginThrottleTest {

    private static final String RIGHT = "the-right-password";
    private static final String WRONG = "a-wrong-password";

    static class DrivenClock extends Clock {
        private Instant now = Instant.parse("2026-01-01T00:00:00Z");
        void advance(Duration d) { now = now.plus(d); }
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { return this; }
        @Override public Instant instant() { return now; }
    }

    static final DrivenClock CLOCK = new DrivenClock();

    @TestConfiguration
    static class DrivenClockConfig {
        @Bean
        @Primary
        Clock drivenClock() {
            return CLOCK;
        }
    }

    @Autowired private MockMvc mockMvc;
    @Autowired private UserRepository userRepository;
    @Autowired private PasswordEncoder passwordEncoder;
    @MockitoSpyBean private IdentityUserDetailsService userDetailsService;

    private String email;

    @BeforeEach
    void newAccount() {
        email = "throttle-" + UUID.randomUUID() + "@example.com";
        userRepository.save(new UserEntity(email, passwordEncoder.encode(RIGHT)));
    }

    private MvcResult login(String address, String password) throws Exception {
        return login(address, password, null);
    }

    private MvcResult login(String address, String password, String language) throws Exception {
        var request = post("/api/identity/auth/login")
                .contentType(MediaType.APPLICATION_JSON)
                .content("{\"email\":\"" + address + "\",\"password\":\"" + password + "\"}");
        if (language != null) {
            request.header("Accept-Language", language);
        }
        return mockMvc.perform(request).andReturn();
    }

    private UserEntity reload() {
        return userRepository.findByEmail(email).orElseThrow();
    }

    @Test
    void fiveWrongPasswords_thenTheRightOne_isRefusedWithTheSame401AsAWrongPassword() throws Exception {
        MvcResult wrong = null;
        for (int i = 0; i < 5; i++) {
            wrong = login(email, WRONG);
        }
        MvcResult locked = login(email, RIGHT);

        assertThat(wrong.getResponse().getStatus()).isEqualTo(401);
        assertThat(locked.getResponse().getStatus()).isEqualTo(401);
        assertThat(locked.getResponse().getContentAsString()).isEqualTo(wrong.getResponse().getContentAsString());
        assertThat(locked.getResponse().getContentType()).isEqualTo(wrong.getResponse().getContentType());
        assertThat(locked.getResponse().getHeader("Retry-After")).isNull();
        assertThat(reload().getFailedLogins()).isEqualTo(5);
    }

    @Test
    void fourWrongPasswords_doNotLock() throws Exception {
        for (int i = 0; i < 4; i++) {
            login(email, WRONG);
        }
        assertThat(reload().getLoginLockedUntil()).isNull();
        assertThat(login(email, RIGHT).getResponse().getStatus()).isEqualTo(200);
        assertThat(reload().getFailedLogins()).isZero();
    }

    @Test
    void afterTheLockWindow_theRightPasswordWorks_andResetsTheCount() throws Exception {
        for (int i = 0; i < 5; i++) {
            login(email, WRONG);
        }
        assertThat(reload().getLoginLockedUntil()).isEqualTo(CLOCK.instant().plus(Duration.ofMinutes(1)));

        CLOCK.advance(Duration.ofMinutes(1));
        assertThat(login(email, RIGHT).getResponse().getStatus()).isEqualTo(200);

        UserEntity after = reload();
        assertThat(after.getFailedLogins()).isZero();
        assertThat(after.getLoginLockedUntil()).isNull();
    }

    @Test
    void eachFurtherMiss_doublesTheLock_upToAnHour() throws Exception {
        for (int i = 0; i < 4; i++) {
            login(email, WRONG);
        }
        long[] expectedMinutes = {1, 2, 4, 8, 16, 32, 60, 60};
        for (long minutes : expectedMinutes) {
            login(email, WRONG);
            assertThat(reload().getLoginLockedUntil()).isEqualTo(CLOCK.instant().plus(Duration.ofMinutes(minutes)));
            CLOCK.advance(Duration.ofMinutes(minutes));
        }
    }

    @Test
    void aWrongPasswordWhileLocked_isRefused_andDoesNotExtendTheLock() throws Exception {
        for (int i = 0; i < 5; i++) {
            login(email, WRONG);
        }
        Instant until = reload().getLoginLockedUntil();

        assertThat(login(email, WRONG).getResponse().getStatus()).isEqualTo(401);
        assertThat(reload().getLoginLockedUntil()).isEqualTo(until);
        assertThat(reload().getFailedLogins()).isEqualTo(5);
    }

    @Test
    void unknownEmail_answersTheSame401AsAWrongPassword() throws Exception {
        MvcResult wrong = login(email, WRONG);
        MvcResult unknown = login("nobody-" + UUID.randomUUID() + "@example.com", WRONG);

        assertThat(unknown.getResponse().getStatus()).isEqualTo(401);
        assertThat(unknown.getResponse().getContentAsString()).isEqualTo(wrong.getResponse().getContentAsString());
    }

    // Spring Security ships its own translations of the wrong-password text.
    // The answer for a locked account must come from the same source as the
    // provider's own, or a German Accept-Language header would show which
    // emails are registered by the language of the answer.
    @Test
    void lockedAccount_inAnotherLanguage_answersTheSameBodyAsAnUnknownEmail() throws Exception {
        for (int i = 0; i < 5; i++) {
            login(email, WRONG);
        }
        MvcResult locked = login(email, RIGHT, "de");
        MvcResult unknown = login("nobody-" + UUID.randomUUID() + "@example.com", WRONG, "de");
        MvcResult wrongOnOpen = login(registerAnother(), WRONG, "de");

        assertThat(locked.getResponse().getStatus()).isEqualTo(401);
        assertThat(locked.getResponse().getContentAsByteArray())
                .isEqualTo(unknown.getResponse().getContentAsByteArray())
                .isEqualTo(wrongOnOpen.getResponse().getContentAsByteArray());
    }

    // The count is of wrong passwords. A sign-in that fails before the password
    // is judged, here because the account lookup loses its database, gives its
    // try back, so an outage while the app retries cannot lock anyone out.
    @Test
    void aFailedLookup_isNotCountedAsAWrongPassword() throws Exception {
        for (int i = 0; i < 4; i++) {
            login(email, WRONG);
        }
        doThrow(new DataAccessResourceFailureException("no connection"))
                .when(userDetailsService).loadUserByUsername(email);

        for (int i = 0; i < 3; i++) {
            assertThat(login(email, RIGHT).getResponse().getStatus()).isEqualTo(500);
        }
        UserEntity during = reload();
        assertThat(during.getFailedLogins()).isEqualTo(4);
        assertThat(during.getLoginLockedUntil()).isNull();

        reset(userDetailsService);
        assertThat(login(email, RIGHT).getResponse().getStatus()).isEqualTo(200);
        assertThat(reload().getFailedLogins()).isZero();
    }

    // The same, on an account whose earlier lock has ended: the lock the failed
    // try set is taken back too.
    @Test
    void aFailedLookupPastTheFifthMiss_takesBackTheLockItSet() throws Exception {
        for (int i = 0; i < 6; i++) {
            login(email, WRONG);
            CLOCK.advance(Duration.ofHours(1));
        }
        doThrow(new DataAccessResourceFailureException("no connection"))
                .when(userDetailsService).loadUserByUsername(email);

        login(email, RIGHT);
        UserEntity during = reload();
        assertThat(during.getFailedLogins()).isEqualTo(6);
        assertThat(during.getLoginLockedUntil()).isBeforeOrEqualTo(CLOCK.instant());
    }

    private String registerAnother() {
        String other = "throttle-" + UUID.randomUUID() + "@example.com";
        userRepository.save(new UserEntity(other, passwordEncoder.encode(RIGHT)));
        return other;
    }
}

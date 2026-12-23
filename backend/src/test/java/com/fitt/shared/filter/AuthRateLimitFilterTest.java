package com.fitt.shared.filter;

import org.junit.jupiter.api.Test;
import org.springframework.mock.web.MockFilterChain;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.mock.web.MockHttpServletResponse;
import org.springframework.test.util.ReflectionTestUtils;

import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.Map;

import static org.assertj.core.api.Assertions.assertThat;

// Drives the filter with a fixed clock so the sliding window can be tested
// without sleeping.
class AuthRateLimitFilterTest {

    private static final String LOGIN = "/api/identity/auth/login";

    private static class MutableClock extends Clock {
        private long millis = 1_000_000L;
        void advanceSeconds(long s) { millis += s * 1000; }
        @Override public java.time.ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(java.time.ZoneId zone) { return this; }
        @Override public Instant instant() { return Instant.ofEpochMilli(millis); }
        @Override public long millis() { return millis; }
    }

    private MockHttpServletResponse call(AuthRateLimitFilter filter, String method, String path, String ip)
            throws Exception {
        MockHttpServletRequest request = new MockHttpServletRequest(method, path);
        request.setRemoteAddr(ip);
        MockHttpServletResponse response = new MockHttpServletResponse();
        filter.doFilter(request, response, new MockFilterChain());
        return response;
    }

    @Test
    void attemptsOverTheLimitInsideTheWindow_get429WithRetryAfter() throws Exception {
        AuthRateLimitFilter filter = new AuthRateLimitFilter(3, 60, new MutableClock());

        for (int i = 0; i < 3; i++) {
            assertThat(call(filter, "POST", LOGIN, "1.1.1.1").getStatus()).isEqualTo(200);
        }
        MockHttpServletResponse blocked = call(filter, "POST", LOGIN, "1.1.1.1");

        assertThat(blocked.getStatus()).isEqualTo(429);
        assertThat(blocked.getHeader("Retry-After")).isEqualTo("60");
        assertThat(blocked.getContentAsString()).contains("Too Many Requests");
    }

    @Test
    void windowSlides_allowsAgainOnceOldAttemptsAgeOut() throws Exception {
        MutableClock clock = new MutableClock();
        AuthRateLimitFilter filter = new AuthRateLimitFilter(2, 60, clock);

        call(filter, "POST", LOGIN, "1.1.1.1");
        call(filter, "POST", LOGIN, "1.1.1.1");
        assertThat(call(filter, "POST", LOGIN, "1.1.1.1").getStatus()).isEqualTo(429);

        clock.advanceSeconds(61);

        assertThat(call(filter, "POST", LOGIN, "1.1.1.1").getStatus()).isEqualTo(200);
    }

    @Test
    void eachClientAddressHasItsOwnBudget() throws Exception {
        AuthRateLimitFilter filter = new AuthRateLimitFilter(1, 60, new MutableClock());

        call(filter, "POST", LOGIN, "1.1.1.1");

        assertThat(call(filter, "POST", LOGIN, "1.1.1.1").getStatus()).isEqualTo(429);
        assertThat(call(filter, "POST", LOGIN, "2.2.2.2").getStatus()).isEqualTo(200);
    }

    // One IPv6 host is usually given a whole /64, so it could step through its
    // own block and get a fresh budget each time. The block shares one budget.
    @Test
    void twoAddressesInOneIpv6Slash64_shareABucket() throws Exception {
        AuthRateLimitFilter filter = new AuthRateLimitFilter(1, 60, new MutableClock());

        assertThat(call(filter, "POST", LOGIN, "2001:db8:1:2::1").getStatus()).isEqualTo(200);
        assertThat(call(filter, "POST", LOGIN, "2001:db8:1:2:ffff:ffff:ffff:ffff").getStatus()).isEqualTo(429);
        assertThat(call(filter, "POST", LOGIN, "2001:db8:1:3::1").getStatus()).isEqualTo(200);
    }

    @Test
    void ipv6Spellings_ofOneSlash64_giveOneKey() {
        assertThat(AuthRateLimitFilter.clientKey("2001:db8:1:2::1"))
                .isEqualTo(AuthRateLimitFilter.clientKey("2001:0DB8:0001:0002:abcd:0:0:9"))
                .isEqualTo(AuthRateLimitFilter.clientKey("[2001:db8:1:2::77]"));
        assertThat(AuthRateLimitFilter.clientKey("2001:db8:1:2::1"))
                .isNotEqualTo(AuthRateLimitFilter.clientKey("2001:db8:1:3::1"));
    }

    @Test
    void ipv4_unchanged() throws Exception {
        assertThat(AuthRateLimitFilter.clientKey("1.1.1.1")).isEqualTo("1.1.1.1");
        AuthRateLimitFilter filter = new AuthRateLimitFilter(1, 60, new MutableClock());

        assertThat(call(filter, "POST", LOGIN, "10.0.0.1").getStatus()).isEqualTo(200);
        assertThat(call(filter, "POST", LOGIN, "10.0.0.2").getStatus()).isEqualTo(200);
        assertThat(call(filter, "POST", LOGIN, "10.0.0.1").getStatus()).isEqualTo(429);
    }

    // An IPv4 client can arrive written in IPv6 form. It must not get a second
    // budget for the other spelling.
    @Test
    void ipv4WrittenAsIpv6_sharesTheBudgetOfThePlainAddress() throws Exception {
        AuthRateLimitFilter filter = new AuthRateLimitFilter(1, 60, new MutableClock());

        assertThat(call(filter, "POST", LOGIN, "::ffff:10.0.0.1").getStatus()).isEqualTo(200);
        assertThat(call(filter, "POST", LOGIN, "10.0.0.1").getStatus()).isEqualTo(429);
    }

    // The router decodes the path before it matches, so an encoded letter still
    // reaches the handler. The limit must count those requests too.
    @Test
    void percentEncodedPaths_areCountedLikeThePlainOnes() throws Exception {
        AuthRateLimitFilter filter = new AuthRateLimitFilter(2, 60, new MutableClock());

        assertThat(call(filter, "POST", LOGIN, "1.1.1.1").getStatus()).isEqualTo(200);
        assertThat(call(filter, "POST", "/api/identity/auth/%6Cogin", "1.1.1.1").getStatus()).isEqualTo(200);
        assertThat(call(filter, "POST", "/api/identity/auth/%6Cogin", "1.1.1.1").getStatus()).isEqualTo(429);
        assertThat(call(filter, "POST", "/api/identity/auth/%72egister", "1.1.1.1").getStatus()).isEqualTo(429);
        assertThat(call(filter, "POST", "/api/users/7/identity/account/%70assword", "1.1.1.1").getStatus())
                .isEqualTo(429);
        assertThat(call(filter, "POST", "/api/users/7/identity/account/%64elete", "1.1.1.1").getStatus())
                .isEqualTo(429);
    }

    @Test
    void aPathWithBrokenEncoding_isCounted() throws Exception {
        AuthRateLimitFilter filter = new AuthRateLimitFilter(1, 60, new MutableClock());

        assertThat(call(filter, "POST", "/api/identity/auth/%zzlogin", "1.1.1.1").getStatus()).isEqualTo(200);
        assertThat(call(filter, "POST", LOGIN, "1.1.1.1").getStatus()).isEqualTo(429);
    }

    @Test
    void otherPathsAndMethodsAreNeverCounted() throws Exception {
        AuthRateLimitFilter filter = new AuthRateLimitFilter(1, 60, new MutableClock());

        for (int i = 0; i < 5; i++) {
            assertThat(call(filter, "GET", LOGIN, "1.1.1.1").getStatus()).isEqualTo(200);
            assertThat(call(filter, "POST", "/api/users/1/workout-plans", "1.1.1.1").getStatus())
                    .isEqualTo(200);
        }
    }

    @Test
    void deleteAccount_isLimitedWhateverTheUserId_andOtherUserRoutesAreNot() throws Exception {
        AuthRateLimitFilter filter = new AuthRateLimitFilter(1, 60, new MutableClock());

        assertThat(call(filter, "POST", "/api/users/7/identity/account/delete", "1.1.1.1").getStatus())
                .isEqualTo(200);
        assertThat(call(filter, "POST", "/api/users/8/identity/account/delete", "1.1.1.1").getStatus())
                .isEqualTo(429);

        // Change password takes the password again too, and shares the same budget.
        assertThat(call(filter, "POST", "/api/users/7/identity/account/password", "3.3.3.3").getStatus())
                .isEqualTo(200);
        assertThat(call(filter, "POST", "/api/users/7/identity/account/password", "3.3.3.3").getStatus())
                .isEqualTo(429);

        // A route that takes no password is left alone, however often it is called.
        for (int i = 0; i < 3; i++) {
            assertThat(call(filter, "POST", "/api/users/7/identity/goals", "2.2.2.2").getStatus()).isEqualTo(200);
        }
    }

    @Test
    void logout_isLimited_andSharesTheBudgetWithLogin() throws Exception {
        AuthRateLimitFilter filter = new AuthRateLimitFilter(2, 60, new MutableClock());

        assertThat(call(filter, "POST", "/api/identity/auth/logout", "1.1.1.1").getStatus()).isEqualTo(200);
        assertThat(call(filter, "POST", LOGIN, "1.1.1.1").getStatus()).isEqualTo(200);

        assertThat(call(filter, "POST", "/api/identity/auth/logout", "1.1.1.1").getStatus()).isEqualTo(429);
    }

    @Test
    void refresh_isLimited_andSharesTheBudgetWithLogin() throws Exception {
        AuthRateLimitFilter filter = new AuthRateLimitFilter(2, 60, new MutableClock());

        assertThat(call(filter, "POST", "/api/identity/auth/refresh", "1.1.1.1").getStatus()).isEqualTo(200);
        assertThat(call(filter, "POST", LOGIN, "1.1.1.1").getStatus()).isEqualTo(200);

        assertThat(call(filter, "POST", "/api/identity/auth/refresh", "1.1.1.1").getStatus()).isEqualTo(429);
    }

    @Test
    void theSecondSignInStep_andTheTwoStepSettings_areLimited() throws Exception {
        for (String path : new String[] {
                "/api/identity/auth/mfa",
                "/api/users/7/identity/mfa/totp/setup",
                "/api/users/7/identity/mfa/totp/confirm",
                "/api/users/7/identity/mfa/totp/disable",
                "/api/users/7/identity/mfa/recovery-codes"}) {
            AuthRateLimitFilter filter = new AuthRateLimitFilter(1, 60, new MutableClock());

            assertThat(call(filter, "POST", path, "1.1.1.1").getStatus()).as(path).isEqualTo(200);
            assertThat(call(filter, "POST", path, "1.1.1.1").getStatus()).as(path).isEqualTo(429);
        }
    }

    @Test
    void bothHalvesOfConnectingADevice_areLimited() throws Exception {
        for (String path : new String[] {
                "/api/identity/auth/device-link",
                "/api/users/7/identity/device-link"}) {
            AuthRateLimitFilter filter = new AuthRateLimitFilter(1, 60, new MutableClock());

            assertThat(call(filter, "POST", path, "1.1.1.1").getStatus()).as(path).isEqualTo(200);
            assertThat(call(filter, "POST", path, "1.1.1.1").getStatus()).as(path).isEqualTo(429);
        }
    }

    @Test
    void readingTheTwoStepStatus_isNotCounted() throws Exception {
        AuthRateLimitFilter filter = new AuthRateLimitFilter(1, 60, new MutableClock());

        for (int i = 0; i < 3; i++) {
            assertThat(call(filter, "GET", "/api/users/7/identity/mfa", "1.1.1.1").getStatus()).isEqualTo(200);
        }
    }

    // Past 10,000 clients the filter drops the idle ones. A client is idle when its
    // newest attempt has aged out; one with a recent attempt must keep its count,
    // or a flood of addresses would hand it a fresh budget.
    @Test
    void sweepDropsOnlyIdleClients() {
        AuthRateLimitFilter filter = new AuthRateLimitFilter(2, 60, new MutableClock());
        filter.tryAcquire("active", 0);
        for (int i = 0; i < 10_000; i++) {
            filter.tryAcquire("idle-" + i, 0);
        }
        filter.tryAcquire("active", 30_000);
        assertThat(trackedClients(filter)).hasSize(10_001);

        assertThat(filter.tryAcquire("new", 61_000)).isZero();

        assertThat(trackedClients(filter)).containsOnlyKeys("active", "new");
        // The attempt at 30 s still counts, so one more is allowed and not two.
        assertThat(filter.tryAcquire("active", 61_000)).isZero();
        assertThat(filter.tryAcquire("active", 61_000)).isEqualTo(29);
    }

    @SuppressWarnings("unchecked")
    private static Map<String, ?> trackedClients(AuthRateLimitFilter filter) {
        return (Map<String, ?>) ReflectionTestUtils.getField(filter, "attemptsByClient");
    }
}

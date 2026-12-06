package com.fitt.identity.service;

import com.fitt.identity.service.exception.InvalidRefreshTokenException;
import org.junit.jupiter.api.Tag;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;
import org.testcontainers.containers.MySQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;

import static org.assertj.core.api.Assertions.assertThat;

// Rotation against the schema the migrations build on MySQL 8.4, where the row
// locks are real. RefreshTokenRotationTest covers the same rules on H2.
// No test-level transaction, so each service call commits by itself.
@SpringBootTest(properties = {
        "spring.jpa.hibernate.ddl-auto=validate",
        "spring.flyway.enabled=true"
})
@ActiveProfiles("integration")
@Testcontainers
@Tag("integration")
class RefreshTokenRotationIntegrationTest {

    @Container
    @ServiceConnection
    static MySQLContainer<?> mysql = new MySQLContainer<>("mysql:8.4");

    @Autowired
    private RefreshTokenService service;

    @Autowired
    private JdbcTemplate jdbc;

    @Test
    void concurrentGraceReplaysMintAtMostOneToken() throws Exception {
        long userId = 601L;
        String first = service.issue(userId);
        service.rotate(first);

        // Two retries of the same retired token arrive together. The row lock on
        // the presented token lets one in first: it is the quick retry and gets a
        // fresh token. The other then counts as a second replay and ends the login.
        int retries = 2;
        CyclicBarrier together = new CyclicBarrier(retries);
        Callable<RefreshTokenService.Rotation> retry = () -> {
            together.await(10, TimeUnit.SECONDS);
            return service.rotate(first);
        };

        List<RefreshTokenService.Rotation> accepted = new ArrayList<>();
        int refused = 0;
        ExecutorService pool = Executors.newFixedThreadPool(retries);
        try {
            for (Future<RefreshTokenService.Rotation> result : pool.invokeAll(List.of(retry, retry))) {
                try {
                    accepted.add(result.get());
                } catch (ExecutionException ex) {
                    assertThat(ex.getCause()).isInstanceOf(InvalidRefreshTokenException.class);
                    refused++;
                }
            }
        } finally {
            pool.shutdown();
        }

        assertThat(accepted).hasSize(1);
        assertThat(refused).isEqualTo(1);
        // The login, the normal rotation, and the one token the retry minted.
        assertThat(tokenCount(userId)).isEqualTo(3);
        assertThat(liveTokenCount(userId)).isZero();
    }

    @Test
    void quickRetryOnMySqlReturnsAWorkingToken() {
        long userId = 602L;
        String first = service.issue(userId);
        service.rotate(first);

        String retried = service.rotate(first).refreshToken();

        assertThat(service.rotate(retried).userId()).isEqualTo(userId);
        assertThat(liveTokenCount(userId)).isEqualTo(1);
    }

    private int tokenCount(long userId) {
        Integer count = jdbc.queryForObject(
                "select count(*) from refresh_tokens where owner_user_id = ?", Integer.class, userId);
        return count == null ? 0 : count;
    }

    private int liveTokenCount(long userId) {
        Integer count = jdbc.queryForObject(
                "select count(*) from refresh_tokens where owner_user_id = ? and revoked_at is null",
                Integer.class, userId);
        return count == null ? 0 : count;
    }
}

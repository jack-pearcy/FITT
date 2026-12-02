package com.fitt.identity.service;

import com.fitt.identity.domain.UserEntity;
import com.fitt.identity.repository.UserRepository;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.ActiveProfiles;

import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;

import static org.assertj.core.api.Assertions.assertThat;

// Two wrong passwords at the same moment must count as two. A read, add one and
// write would let both read the same count and lose one, which hands a guesser
// free tries. The count is one update statement, so the database adds them up.
@SpringBootTest
@ActiveProfiles("test")
class LoginAttemptConcurrencyTest {

    @Autowired private LoginAttemptService loginAttempts;
    @Autowired private UserRepository userRepository;

    @Test
    void twoFailuresAtOnce_countTwo() throws Exception {
        Long id = userRepository.save(new UserEntity("race-" + UUID.randomUUID() + "@example.com", "hash")).getId();
        ExecutorService pool = Executors.newFixedThreadPool(2);
        try {
            for (int round = 1; round <= 5; round++) {
                CountDownLatch start = new CountDownLatch(1);
                Future<?> first = pool.submit(() -> {
                    start.await();
                    loginAttempts.recordFailure(id);
                    return null;
                });
                Future<?> second = pool.submit(() -> {
                    start.await();
                    loginAttempts.recordFailure(id);
                    return null;
                });
                start.countDown();
                first.get(10, TimeUnit.SECONDS);
                second.get(10, TimeUnit.SECONDS);

                assertThat(userRepository.findById(id).orElseThrow().getFailedLogins()).isEqualTo(round * 2);
            }
        } finally {
            pool.shutdownNow();
        }
    }
}

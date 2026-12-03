package com.fitt.identity.service;

import com.fitt.identity.domain.UserEntity;
import com.fitt.identity.repository.UserRepository;
import com.fitt.identity.service.exception.IncorrectPasswordException;
import com.zaxxer.hikari.HikariDataSource;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.security.authentication.BadCredentialsException;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.context.ActiveProfiles;

import javax.sql.DataSource;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.Callable;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

// Tries at the same moment against one account. A read of the lock followed by
// a separate count would let a burst all read "open" before any of them is
// counted, which hands a guesser free tries. The claim is one update statement,
// so the database decides and counts in one step.
@SpringBootTest
@ActiveProfiles("test")
class LoginAttemptConcurrencyTest {

    private static final String RIGHT = "the-right-password";

    @Autowired private LoginAttemptService loginAttempts;
    @Autowired private IdentityAuthService authService;
    @Autowired private AccountService accountService;
    @Autowired private UserRepository userRepository;
    @Autowired private PasswordEncoder passwordEncoder;
    @Autowired private DataSource dataSource;

    private Long newAccount(String email) {
        return userRepository.save(new UserEntity(email, passwordEncoder.encode(RIGHT))).getId();
    }

    // Runs every task at once and hands back what each one returned.
    private static <T> List<T> together(List<Callable<T>> tasks) throws Exception {
        ExecutorService pool = Executors.newFixedThreadPool(tasks.size());
        try {
            CountDownLatch start = new CountDownLatch(1);
            List<Future<T>> futures = new ArrayList<>();
            for (Callable<T> task : tasks) {
                futures.add(pool.submit(() -> {
                    start.await();
                    return task.call();
                }));
            }
            start.countDown();
            List<T> results = new ArrayList<>();
            for (Future<T> future : futures) {
                results.add(future.get(20, TimeUnit.SECONDS));
            }
            return results;
        } finally {
            pool.shutdownNow();
        }
    }

    @Test
    void twoClaimsAtOnce_countTwo() throws Exception {
        Long id = newAccount("race-" + UUID.randomUUID() + "@example.com");
        for (int round = 1; round <= 2; round++) {
            List<Boolean> open = together(List.of(
                    () -> loginAttempts.claimAttempt(id).isOpen(),
                    () -> loginAttempts.claimAttempt(id).isOpen()));

            assertThat(open).containsOnly(true);
            assertThat(userRepository.findById(id).orElseThrow().getFailedLogins()).isEqualTo(round * 2);
        }
    }

    @Test
    void pastTheFourthMiss_onlyOneTryOfABurstIsLetThrough() throws Exception {
        Long id = newAccount("burst-" + UUID.randomUUID() + "@example.com");
        for (int i = 0; i < 4; i++) {
            assertThat(loginAttempts.claimAttempt(id).isOpen()).isTrue();
        }

        List<Callable<Boolean>> burst = new ArrayList<>();
        for (int i = 0; i < 11; i++) {
            burst.add(() -> loginAttempts.claimAttempt(id).isOpen());
        }
        List<Boolean> open = together(burst);

        assertThat(open.stream().filter(Boolean::booleanValue).count()).isEqualTo(1);
        UserEntity after = userRepository.findById(id).orElseThrow();
        assertThat(after.getFailedLogins()).isEqualTo(5);
        assertThat(after.getLoginLockedUntil()).isNotNull();
    }

    // The fifth try is still being checked when the right password arrives. The
    // right one must not get through, or clear the lock the fifth one set.
    @Test
    void aTryStillBeingChecked_keepsTheRightPasswordOut() {
        String email = "inflight-" + UUID.randomUUID() + "@example.com";
        Long id = newAccount(email);
        for (int i = 0; i < 5; i++) {
            assertThat(loginAttempts.claimAttempt(id).isOpen()).isTrue();
        }

        assertThatThrownBy(() -> authService.login(email, RIGHT)).isInstanceOf(BadCredentialsException.class);
        UserEntity after = userRepository.findById(id).orElseThrow();
        assertThat(after.getFailedLogins()).isEqualTo(5);
        assertThat(after.getLoginLockedUntil()).isNotNull();
    }

    // The password routes check the password inside their own transaction. The
    // count joins that transaction, so a full pool of these at once never waits
    // on a second connection that no one can give back.
    @Test
    void moreParallelPasswordChecksThanPoolConnections_allFinish() throws Exception {
        int connections = ((HikariDataSource) dataSource).getMaximumPoolSize();
        List<Callable<Boolean>> changes = new ArrayList<>();
        for (int i = 0; i < connections * 2; i++) {
            Long id = newAccount("pool-" + UUID.randomUUID() + "@example.com");
            changes.add(() -> {
                try {
                    authService.changePassword(id, "not-the-password", "pw-" + UUID.randomUUID());
                    return false;
                } catch (IncorrectPasswordException expected) {
                    return true;
                }
            });
        }

        assertThat(together(changes)).containsOnly(true);
    }

    // Two deletes sent together with the right password. The second can read
    // the account before the first commits, then wait on the first one's row
    // to count its try, and find the row gone. That is the work already done,
    // not a locked account, so neither may answer with a wrong password.
    @Test
    void twoDeletesAtOnce_withTheRightPassword_neitherSaysTheWrongPassword() throws Exception {
        Long id = newAccount("delete-race-" + UUID.randomUUID() + "@example.com");

        List<String> outcomes = together(List.of(
                () -> deleteOutcome(id),
                () -> deleteOutcome(id)));

        assertThat(outcomes).containsOnly("deleted");
        assertThat(userRepository.existsById(id)).isFalse();
    }

    private String deleteOutcome(Long id) {
        try {
            accountService.deleteAccount(id, RIGHT);
            return "deleted";
        } catch (IncorrectPasswordException wrong) {
            return "wrong password";
        }
    }
}

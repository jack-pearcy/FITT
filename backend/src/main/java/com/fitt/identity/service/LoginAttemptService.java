package com.fitt.identity.service;

import com.fitt.identity.domain.UserEntity;
import com.fitt.identity.repository.UserRepository;
import org.springframework.security.authentication.BadCredentialsException;
import org.springframework.security.core.SpringSecurityMessageSource;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;

// A per-account lock on wrong passwords. The address limit in AuthRateLimitFilter
// cannot stop a guesser who spreads tries over many addresses, so the count also
// lives on the account.
//
// From the fifth wrong password in a row the account is locked for 2^(n-5)
// minutes, n being the misses in a row, up to an hour. While locked, every
// password is refused, the right one too, with the answer a wrong one gets:
// a different answer would tell anyone which emails are registered. Misses
// while locked are not counted, so the lock never grows past what the last
// counted miss set.
//
// Each write runs in a transaction of its own, so a miss is counted even when
// the caller's own transaction rolls back on the refusal.
@Service
public class LoginAttemptService {

    static final int FREE_MISSES = 4;
    static final Duration LONGEST_LOCK = Duration.ofMinutes(60);

    private final UserRepository userRepository;
    private final PasswordEncoder passwordEncoder;
    private final Clock clock;
    private final TransactionTemplate ownTransaction;

    public LoginAttemptService(
            UserRepository userRepository,
            PasswordEncoder passwordEncoder,
            Clock clock,
            PlatformTransactionManager transactionManager
    ) {
        this.userRepository = userRepository;
        this.passwordEncoder = passwordEncoder;
        this.clock = clock;
        this.ownTransaction = new TransactionTemplate(transactionManager);
        this.ownTransaction.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
    }

    // The exact failure the sign-in provider throws for a wrong password or an
    // unknown email, so a locked account is answered with the same body.
    static BadCredentialsException badCredentials() {
        return new BadCredentialsException(SpringSecurityMessageSource.getAccessor().getMessage(
                "AbstractUserDetailsAuthenticationProvider.badCredentials", "Bad credentials"));
    }

    public boolean isLocked(Long userId) {
        Instant now = clock.instant();
        return userRepository.findLoginLockedUntil(userId).filter(now::isBefore).isPresent();
    }

    // The increment is one update statement, which holds the row until this
    // transaction commits, so a second miss at the same moment waits and then
    // adds its own one. The count read after it is this transaction's own.
    public void recordFailure(Long userId) {
        ownTransaction.executeWithoutResult(status -> {
            if (userRepository.addFailedLogin(userId) == 0) {
                return;
            }
            int misses = userRepository.findFailedLogins(userId).orElse(0);
            if (misses > FREE_MISSES) {
                userRepository.lockLoginUntil(userId, clock.instant().plus(lockFor(misses)));
            }
        });
    }

    public void recordSuccess(Long userId) {
        ownTransaction.executeWithoutResult(status -> userRepository.clearFailedLogins(userId));
    }

    // For the routes that ask a signed in user for the password again. A miss
    // there counts toward the same lock, and a locked account is refused there
    // too, or a stolen access token would give unlimited guesses. The hash is
    // checked even while locked, so a locked answer takes as long as any other.
    public boolean passwordMatches(UserEntity user, String rawPassword) {
        boolean locked = isLocked(user.getId());
        boolean matches = passwordEncoder.matches(rawPassword, user.getPassword());
        if (locked) {
            return false;
        }
        if (matches) {
            recordSuccess(user.getId());
        } else {
            recordFailure(user.getId());
        }
        return matches;
    }

    // 1, 2, 4, 8, 16 and 32 minutes, then an hour from the eleventh miss on.
    static Duration lockFor(int misses) {
        int doublings = misses - FREE_MISSES - 1;
        return doublings >= 6 ? LONGEST_LOCK : Duration.ofMinutes(1L << doublings);
    }
}

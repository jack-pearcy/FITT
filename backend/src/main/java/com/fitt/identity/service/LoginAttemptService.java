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
// Every try is claimed before its password is checked: one update statement
// adds a miss only if the account is not locked, and sets the lock at once when
// that miss is the fifth or later. A right password then takes the miss back.
// So the decision and the count are one step, and a burst of tries sent
// together cannot all read "not locked" before any of them is counted: past
// the fourth miss, only one try at a time is checked.
//
// The writes join the caller's transaction when there is one, so a route that
// asks for the password again never needs a second database connection. Such a
// route must not roll back on its wrong-password failure, or the miss is lost:
// see the noRollbackFor on each caller.
@Service
public class LoginAttemptService {

    static final int FREE_MISSES = 4;
    static final Duration LONGEST_LOCK = Duration.ofMinutes(60);

    private final UserRepository userRepository;
    private final PasswordEncoder passwordEncoder;
    private final Clock clock;
    private final TransactionTemplate transaction;

    public LoginAttemptService(
            UserRepository userRepository,
            PasswordEncoder passwordEncoder,
            Clock clock,
            PlatformTransactionManager transactionManager
    ) {
        this.userRepository = userRepository;
        this.passwordEncoder = passwordEncoder;
        this.clock = clock;
        this.transaction = new TransactionTemplate(transactionManager);
        this.transaction.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRED);
    }

    // The exact failure the sign-in provider throws for a wrong password or an
    // unknown email, so a locked account is answered with the same body.
    static BadCredentialsException badCredentials() {
        return new BadCredentialsException(SpringSecurityMessageSource.getAccessor().getMessage(
                "AbstractUserDetailsAuthenticationProvider.badCredentials", "Bad credentials"));
    }

    // Counts this try as a miss before its password is checked, and says
    // whether the account was open for it. False means locked: nothing is
    // counted and the try must be refused whatever its password. The update
    // holds the row until its transaction ends, so a second try at the same
    // moment waits, then sees this one's count and any lock it set.
    public boolean claimAttempt(Long userId) {
        Boolean open = transaction.execute(status -> {
            Instant now = clock.instant();
            if (userRepository.claimLoginAttempt(userId, now) == 0) {
                return false;
            }
            int misses = userRepository.findFailedLogins(userId).orElse(0);
            if (misses > FREE_MISSES) {
                userRepository.lockLoginUntil(userId, now.plus(lockFor(misses)));
            }
            return true;
        });
        return Boolean.TRUE.equals(open);
    }

    // A right password on a claimed try: the claimed miss, the ones before it
    // and any lock the claim set all go.
    public void recordSuccess(Long userId) {
        transaction.executeWithoutResult(status -> userRepository.clearFailedLogins(userId));
    }

    // For the routes that ask a signed in user for the password again. A miss
    // there counts toward the same lock, and a locked account is refused there
    // too, or a stolen access token would give unlimited guesses. The hash is
    // checked even while locked, so a locked answer takes as long as any other.
    public boolean passwordMatches(UserEntity user, String rawPassword) {
        boolean open = claimAttempt(user.getId());
        boolean matches = passwordEncoder.matches(rawPassword, user.getPassword());
        if (!open) {
            return false;
        }
        if (matches) {
            recordSuccess(user.getId());
        }
        return matches;
    }

    // 1, 2, 4, 8, 16 and 32 minutes, then an hour from the eleventh miss on.
    static Duration lockFor(int misses) {
        int doublings = misses - FREE_MISSES - 1;
        return doublings >= 6 ? LONGEST_LOCK : Duration.ofMinutes(1L << doublings);
    }
}

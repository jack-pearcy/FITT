package com.fitt.identity.service;

import com.fitt.identity.domain.UserEntity;
import com.fitt.identity.repository.UserRepository;
import org.springframework.context.MessageSource;
import org.springframework.context.support.MessageSourceAccessor;
import org.springframework.security.authentication.BadCredentialsException;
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
// Every try is claimed before its password is checked: one update adds a miss
// only if the account is not locked. In the same transaction, while that update
// still holds the row, a second update sets the lock when the miss is the fifth
// or later. A right password then takes the miss back, and so does a sign-in
// that failed for any reason other than a wrong password. So the decision and
// the count are one step, and a burst of tries sent together cannot all read
// "not locked" before any of them is counted: past the fourth miss, only one
// try at a time is checked.
//
// The writes join the caller's transaction when there is one, so a route that
// asks for the password again never needs a second database connection. Such a
// route must not roll back on its wrong-password failure, or the miss is lost:
// see the noRollbackFor on each caller.
@Service
public class LoginAttemptService {

    static final int FREE_MISSES = 4;
    static final Duration LONGEST_LOCK = Duration.ofMinutes(60);

    // What a claim found. GONE is an account deleted since the caller read it,
    // which the update alone cannot tell apart from a locked one.
    public enum Outcome { OPEN, LOCKED, GONE }

    // One claimed try. lockSet is the lock this claim set, or null.
    public record Claim(Long userId, Outcome outcome, Instant at, Instant lockSet) {
        public boolean isOpen() {
            return outcome == Outcome.OPEN;
        }
    }

    // The answer to a password asked for again by a signed in route.
    public enum PasswordCheck { RIGHT, WRONG, ACCOUNT_GONE }

    private final UserRepository userRepository;
    private final PasswordEncoder passwordEncoder;
    private final Clock clock;
    private final TransactionTemplate transaction;
    private final MessageSourceAccessor messages;

    public LoginAttemptService(
            UserRepository userRepository,
            PasswordEncoder passwordEncoder,
            Clock clock,
            PlatformTransactionManager transactionManager,
            MessageSource messageSource
    ) {
        this.userRepository = userRepository;
        this.passwordEncoder = passwordEncoder;
        this.clock = clock;
        this.transaction = new TransactionTemplate(transactionManager);
        this.transaction.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRED);
        this.messages = new MessageSourceAccessor(messageSource);
    }

    // The exact failure the sign-in provider throws for a wrong password or an
    // unknown email, so a locked account is answered with the same body. The
    // provider reads its text from the application's message source, not from
    // Spring Security's own translated bundle, so this does too: the language
    // of the answer must not depend on whether the account is locked.
    BadCredentialsException badCredentials() {
        return new BadCredentialsException(messages.getMessage(
                "AbstractUserDetailsAuthenticationProvider.badCredentials", "Bad credentials"));
    }

    // Counts this try as a miss before its password is checked, and says
    // whether the account was open for it. LOCKED means nothing is counted and
    // the try must be refused whatever its password. The update holds the row
    // until its transaction ends, so a second try at the same moment waits,
    // then sees this one's count and any lock it set.
    public Claim claimAttempt(Long userId) {
        return transaction.execute(status -> {
            Instant now = clock.instant();
            if (userRepository.claimLoginAttempt(userId, now) == 0) {
                // A locking read, so it sees a delete that committed while the
                // update waited, which a plain read in this transaction may not.
                Outcome outcome = userRepository.findForUpdateById(userId).isPresent()
                        ? Outcome.LOCKED : Outcome.GONE;
                return new Claim(userId, outcome, now, null);
            }
            int misses = userRepository.findFailedLogins(userId).orElse(0);
            Instant lockSet = null;
            if (misses > FREE_MISSES) {
                lockSet = now.plus(lockFor(misses));
                userRepository.lockLoginUntil(userId, lockSet);
            }
            return new Claim(userId, Outcome.OPEN, now, lockSet);
        });
    }

    // A right password on a claimed try: the claimed miss, the ones before it
    // and any lock the claim set all go.
    public void recordSuccess(Long userId) {
        transaction.executeWithoutResult(status -> userRepository.clearFailedLogins(userId));
    }

    // A claimed try that failed for a reason other than a wrong password, such
    // as a lost database connection: the password was never judged, so the miss
    // is taken back, and the lock this claim set too. A lock the claim found
    // had already ended, so ending this one at the claim's moment puts the
    // account back as it was.
    public void giveBack(Claim claim) {
        if (!claim.isOpen()) {
            return;
        }
        transaction.executeWithoutResult(status -> {
            userRepository.takeBackLoginAttempt(claim.userId());
            if (claim.lockSet() != null) {
                int misses = userRepository.findFailedLogins(claim.userId()).orElse(0);
                userRepository.replaceLoginLock(claim.userId(), claim.lockSet(),
                        misses > FREE_MISSES ? claim.at() : null);
            }
        });
    }

    // For the routes that ask a signed in user for the password again. A miss
    // there counts toward the same lock, and a locked account is refused there
    // too, or a stolen access token would give unlimited guesses. The hash is
    // checked even while locked, so a locked answer takes as long as any other.
    public PasswordCheck checkPassword(UserEntity user, String rawPassword) {
        Claim claim = claimAttempt(user.getId());
        boolean matches = passwordEncoder.matches(rawPassword, user.getPassword());
        if (claim.outcome() == Outcome.GONE) {
            return PasswordCheck.ACCOUNT_GONE;
        }
        if (!claim.isOpen() || !matches) {
            return PasswordCheck.WRONG;
        }
        recordSuccess(user.getId());
        return PasswordCheck.RIGHT;
    }

    // 1, 2, 4, 8, 16 and 32 minutes, then an hour from the eleventh miss on.
    static Duration lockFor(int misses) {
        int doublings = misses - FREE_MISSES - 1;
        return doublings >= 6 ? LONGEST_LOCK : Duration.ofMinutes(1L << doublings);
    }
}

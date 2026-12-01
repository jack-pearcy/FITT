package com.fitt.identity.service;

import com.fitt.identity.domain.MfaChallengeEntity;
import com.fitt.identity.domain.RecoveryCodeEntity;
import com.fitt.identity.domain.TotpCredentialEntity;
import com.fitt.identity.repository.MfaChallengeRepository;
import com.fitt.identity.repository.RecoveryCodeRepository;
import com.fitt.identity.repository.TotpCredentialRepository;
import com.fitt.identity.repository.UserRepository;
import com.fitt.identity.service.exception.InvalidMfaCodeException;
import com.fitt.identity.service.exception.MfaLockedException;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.security.crypto.password.PasswordEncoder;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.Base64;
import java.util.HashSet;
import java.util.Optional;
import java.util.Set;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.lenient;

// The lock on wrong second-step codes, with the clock in the test's hands. The
// repositories are mocked and hold one credential row in memory, so the count
// and the lock live on a real entity the test can drive through many rounds
// quickly. The cipher is real, with a throwaway key, so codes are checked the
// way the server checks them.
@ExtendWith(MockitoExtension.class)
class MfaServiceTest {

    private static final long USER_ID = 42L;
    private static final String RECOVERY_CODE = "ABCDEFGHJKLMNPQR";

    @Mock
    private TotpCredentialRepository totpRepository;
    @Mock
    private RecoveryCodeRepository recoveryCodeRepository;
    @Mock
    private MfaChallengeRepository challengeRepository;
    @Mock
    private UserRepository userRepository;
    @Mock
    private PasswordEncoder passwordEncoder;

    private final MovableClock clock = new MovableClock(Instant.parse("2026-11-30T12:00:00Z"));
    private final byte[] secret = new byte[20];
    private MfaService service;

    @BeforeEach
    void setUp() {
        for (int i = 0; i < secret.length; i++) {
            secret[i] = (byte) (i * 7 + 3);
        }
        // A key made up for this test only, 32 bytes of a counting pattern.
        byte[] key = new byte[32];
        for (int i = 0; i < key.length; i++) {
            key[i] = (byte) i;
        }
        TotpSecretCipher cipher = new TotpSecretCipher(Base64.getEncoder().encodeToString(key));
        service = new MfaService(totpRepository, recoveryCodeRepository, challengeRepository,
                userRepository, passwordEncoder, cipher, clock);

        TotpCredentialEntity credential =
                new TotpCredentialEntity(USER_ID, cipher.encrypt(USER_ID, secret), clock.instant());
        credential.confirm(clock.instant());
        lenient().when(totpRepository.findByUserIdForUpdate(USER_ID)).thenReturn(Optional.of(credential));
        // Every attempt gets a live challenge, so only the code decides.
        lenient().when(challengeRepository.findByTokenHashForUpdate(anyString())).thenAnswer(call ->
                Optional.of(new MfaChallengeEntity(USER_ID, "hash", clock.instant(),
                        clock.instant().plus(Duration.ofMinutes(5)))));
        lenient().when(recoveryCodeRepository.findByUserIdAndCodeHashAndUsedAtIsNull(
                        USER_ID, RefreshTokenService.hash(RECOVERY_CODE)))
                .thenAnswer(call -> Optional.of(new RecoveryCodeEntity(USER_ID, "hash", clock.instant())));
    }

    @Test
    void fiveWrongCodes_lockFor15Minutes() {
        wrong(5);

        assertLockedFor(Duration.ofMinutes(15));
        clock.advance(Duration.ofMinutes(15));
        assertThat(redeem(nextCode())).isEqualTo(USER_ID);
    }

    @Test
    void nextFiveWrongCodes_lockFor30Minutes() {
        wrong(5);
        clock.advance(Duration.ofMinutes(15));

        wrong(4);
        // Not yet a full second round, so no lock between rounds.
        wrong(1);

        assertLockedFor(Duration.ofMinutes(30));
    }

    @Test
    void lockGrowthIsCapped() {
        long[] minutes = {15, 30, 60, 120, 240, 480, 960, 1440, 1440};
        for (long expected : minutes) {
            wrong(5);
            assertLockedFor(Duration.ofMinutes(expected));
            clock.advance(Duration.ofMinutes(expected));
        }
    }

    @Test
    void afterCeiling_correctTotpIsRefused_recoveryCodeWorks() {
        for (int round = 0; round < 10; round++) {
            wrong(5);
            clock.advance(Duration.ofHours(24));
        }

        // The lock has run out, but six digits are no longer enough. The wait
        // offered is the longest lock, since no wait brings them back.
        for (int i = 0; i < 2; i++) {
            assertThatThrownBy(() -> redeem(nextCode()))
                    .isInstanceOfSatisfying(MfaLockedException.class, locked ->
                            assertThat(locked.getRetryAfterSeconds()).isEqualTo(Duration.ofHours(24).toSeconds()));
        }

        assertThat(redeem(RECOVERY_CODE)).isEqualTo(USER_ID);
        // The success cleared everything: the app's code works again.
        assertThat(redeem(nextCode())).isEqualTo(USER_ID);
    }

    @Test
    void aRefusedCorrectCodePastTheCeiling_isNotCountedAsAnotherWrongOne() {
        for (int round = 0; round < 10; round++) {
            wrong(5);
            clock.advance(Duration.ofHours(24));
        }
        for (int i = 0; i < 5; i++) {
            assertThatThrownBy(() -> redeem(nextCode())).isInstanceOf(MfaLockedException.class);
        }

        // No new lock was started by the refused codes, so a recovery code goes straight in.
        assertThat(redeem(RECOVERY_CODE)).isEqualTo(USER_ID);
    }

    @Test
    void aWrongCodePastTheCeiling_getsTheSameAnswerAsARightOne_andIsNotCounted() {
        for (int round = 0; round < 10; round++) {
            wrong(5);
            clock.advance(Duration.ofHours(24));
        }

        // Wrong six digits get the same refusal as right ones, so the reply
        // never says which guess was right.
        for (int i = 0; i < 6; i++) {
            assertThatThrownBy(() -> redeem(wrongCode()))
                    .isInstanceOfSatisfying(MfaLockedException.class, locked ->
                            assertThat(locked.getRetryAfterSeconds()).isEqualTo(Duration.ofHours(24).toSeconds()));
        }

        // The wrong codes started no new lock, so a recovery code goes straight in.
        assertThat(redeem(RECOVERY_CODE)).isEqualTo(USER_ID);
    }

    @Test
    void success_resetsCountAndLock() {
        wrong(5);
        clock.advance(Duration.ofMinutes(15));
        wrong(5);
        clock.advance(Duration.ofMinutes(30));

        assertThat(redeem(nextCode())).isEqualTo(USER_ID);

        // Back to the first round: four misses do not lock, and a success clears them.
        // A new run of five then locks for 15 minutes, not the doubled 30.
        wrong(4);
        assertThat(redeem(nextCode())).isEqualTo(USER_ID);
        wrong(5);
        assertLockedFor(Duration.ofMinutes(15));
    }

    // ---- helpers ----

    private Long redeem(String code) {
        return service.redeemChallenge("challenge-token", code);
    }

    private void wrong(int times) {
        for (int i = 0; i < times; i++) {
            assertThatThrownBy(() -> redeem(wrongCode())).isInstanceOf(InvalidMfaCodeException.class);
        }
    }

    private void assertLockedFor(Duration expected) {
        assertThatThrownBy(() -> redeem(currentCode()))
                .isInstanceOfSatisfying(MfaLockedException.class, locked ->
                        assertThat(locked.getRetryAfterSeconds()).isEqualTo(expected.toSeconds()));
        // Still locked a second before the end. The clock then goes back.
        clock.advance(expected.minusSeconds(1));
        assertThatThrownBy(() -> redeem(currentCode())).isInstanceOf(MfaLockedException.class);
        clock.advance(Duration.ofSeconds(1).minus(expected));
    }

    // Codes are single use, so each correct one waits for the next step.
    private String nextCode() {
        clock.advance(Duration.ofSeconds(Totp.PERIOD_SECONDS));
        return currentCode();
    }

    private String currentCode() {
        return Totp.codeAt(secret, Totp.stepAt(clock.instant()));
    }

    private String wrongCode() {
        long step = Totp.stepAt(clock.instant());
        Set<String> valid = new HashSet<>();
        for (long s = step - 2; s <= step + 2; s++) {
            valid.add(Totp.codeAt(secret, s));
        }
        for (int candidate = 0; ; candidate++) {
            String code = String.format("%06d", candidate);
            if (!valid.contains(code)) {
                return code;
            }
        }
    }

    static class MovableClock extends Clock {
        private Instant now;

        MovableClock(Instant start) {
            this.now = start;
        }

        void advance(Duration by) {
            now = now.plus(by);
        }

        @Override
        public Instant instant() {
            return now;
        }

        @Override
        public ZoneId getZone() {
            return ZoneOffset.UTC;
        }

        @Override
        public Clock withZone(ZoneId zone) {
            return this;
        }
    }
}

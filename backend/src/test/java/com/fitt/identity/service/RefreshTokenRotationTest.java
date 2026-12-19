package com.fitt.identity.service;

import com.fitt.identity.service.exception.InvalidRefreshTokenException;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.ActiveProfiles;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

// Rotation against a real database and real transactions. The point of this
// class is the one thing a mocked repository cannot show: that ending the
// sessions on a replay is committed even though the same call then throws.
// No test-level transaction on purpose, so each service call commits by itself.
@SpringBootTest
@ActiveProfiles("test")
class RefreshTokenRotationTest {

    @Autowired
    private RefreshTokenService service;

    @Test
    void eachRotationRetiresThePreviousToken() {
        String first = service.issue(101L);

        RefreshTokenService.Rotation second = service.rotate(first);
        RefreshTokenService.Rotation third = service.rotate(second.refreshToken());

        assertThat(second.userId()).isEqualTo(101L);
        assertThat(third.userId()).isEqualTo(101L);
        assertThat(third.refreshToken()).isNotEqualTo(second.refreshToken()).isNotEqualTo(first);
    }

    @Test
    void replayingAUsedTokenRevokesTheNewestTokenToo() {
        String first = service.issue(102L);
        String second = service.rotate(first).refreshToken();
        String third = service.rotate(second).refreshToken();

        // The copy of the first token is presented again. Its successor was
        // already used, so this is not the owner's quick retry.
        assertThatThrownBy(() -> service.rotate(first)).isInstanceOf(InvalidRefreshTokenException.class);

        // The legitimate holder of the newest token is signed out as well.
        assertThatThrownBy(() -> service.rotate(third)).isInstanceOf(InvalidRefreshTokenException.class);
    }

    // Whoever held the copy may have signed in a second device with it, so the
    // other logins of the user cannot be trusted either.
    @Test
    void aReplayInOneLoginEndsTheUsersOtherLoginsToo() {
        String phone = service.issue(103L);
        String laptop = service.issue(103L);
        String phoneNext = service.rotate(phone).refreshToken();
        String phoneLatest = service.rotate(phoneNext).refreshToken();

        assertThatThrownBy(() -> service.rotate(phone)).isInstanceOf(InvalidRefreshTokenException.class);
        assertThatThrownBy(() -> service.rotate(phoneLatest)).isInstanceOf(InvalidRefreshTokenException.class);

        assertThatThrownBy(() -> service.rotate(laptop)).isInstanceOf(InvalidRefreshTokenException.class);
    }

    @Test
    void aReplayLeavesAnotherUsersLoginAlone() {
        String phone = service.issue(109L);
        String phoneNext = service.rotate(phone).refreshToken();
        service.rotate(phoneNext);
        String someoneElse = service.issue(110L);

        assertThatThrownBy(() -> service.rotate(phone)).isInstanceOf(InvalidRefreshTokenException.class);

        assertThat(service.rotate(someoneElse).userId()).isEqualTo(110L);
    }

    @Test
    void aQuickRetryLeavesTheUsersOtherLoginAlone() {
        String phone = service.issue(111L);
        String laptop = service.issue(111L);
        service.rotate(phone);

        service.rotate(phone);

        assertThat(service.rotate(laptop).userId()).isEqualTo(111L);
    }

    @Test
    void aQuickRetryOfAJustRotatedTokenKeepsTheLogin() {
        String first = service.issue(106L);
        String lost = service.rotate(first).refreshToken();

        // The answer carrying the second token never reached the phone, so it
        // presents the first token again at once.
        String retried = service.rotate(first).refreshToken();

        assertThat(retried).isNotEqualTo(lost);
        assertThat(service.rotate(retried).userId()).isEqualTo(106L);
    }

    @Test
    void theSuccessorAQuickRetryRetiredGetsNoRetryOfItsOwn() {
        String first = service.issue(108L);
        String lost = service.rotate(first).refreshToken();
        String retried = service.rotate(first).refreshToken();

        // Whoever presents the retired successor is a second client on this login:
        // the phone that retried never received it. Checked through the stored
        // columns, so a coarser timestamp precision would show here.
        assertThatThrownBy(() -> service.rotate(lost)).isInstanceOf(InvalidRefreshTokenException.class);
        assertThatThrownBy(() -> service.rotate(retried)).isInstanceOf(InvalidRefreshTokenException.class);
    }

    // The watch signs out and its token comes back, say from a request that was
    // already on its way. That token was never replaced, so it proves no copy.
    @Test
    void aSignedOutTokenPresentedAgainLeavesTheUsersOtherLoginAlone() {
        String watch = service.issue(112L);
        String phone = service.issue(112L);
        String watchNext = service.rotate(watch).refreshToken();

        service.revoke(watchNext);

        assertThatThrownBy(() -> service.rotate(watchNext)).isInstanceOf(InvalidRefreshTokenException.class);
        assertThat(service.rotate(phone).userId()).isEqualTo(112L);
    }

    // A thief who refreshed a copied token cannot hide it by signing out: the
    // owner's token was replaced before the logout, so its return is a replay.
    @Test
    void aReplayAfterTheLoginWasSignedOutStillEndsTheUsersOtherLogins() {
        String owner = service.issue(113L);
        String other = service.issue(113L);
        String thief = service.rotate(owner).refreshToken();

        service.revoke(thief);

        assertThatThrownBy(() -> service.rotate(owner)).isInstanceOf(InvalidRefreshTokenException.class);
        assertThatThrownBy(() -> service.rotate(other)).isInstanceOf(InvalidRefreshTokenException.class);
    }

    @Test
    void replayAfterLogoutStillFails() {
        String first = service.issue(107L);
        String second = service.rotate(first).refreshToken();

        service.revoke(second);

        assertThatThrownBy(() -> service.rotate(first)).isInstanceOf(InvalidRefreshTokenException.class);
    }

    @Test
    void logoutEndsTheLogin() {
        String first = service.issue(104L);
        String second = service.rotate(first).refreshToken();

        service.revoke(second);

        assertThatThrownBy(() -> service.rotate(second)).isInstanceOf(InvalidRefreshTokenException.class);
    }

    @Test
    void logoutTwiceIsHarmless() {
        String token = service.issue(105L);

        service.revoke(token);
        service.revoke(token);
        service.revoke("never-issued");
    }
}

package com.fitt.identity.service;

import com.fitt.identity.domain.UserEntity;
import com.fitt.identity.repository.DeviceLinkCodeRepository;
import com.fitt.identity.repository.MfaChallengeRepository;
import com.fitt.identity.repository.RefreshTokenRepository;
import com.fitt.identity.repository.UserRepository;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.Optional;

// Ends every session of one account. The one place for it, shared by a changed
// password, a changed sign-in factor and a refresh token that was presented
// twice.
//
// It works on the repositories, not on RefreshTokenService or
// DeviceLinkService: RefreshTokenService calls this class and DeviceLinkService
// needs RefreshTokenService, so going through them would make a circle of beans.
@Service
public class SessionEndService {

    private final RefreshTokenRepository refreshTokenRepository;
    private final DeviceLinkCodeRepository deviceLinkCodeRepository;
    private final MfaChallengeRepository mfaChallengeRepository;
    private final UserRepository userRepository;

    public SessionEndService(
            RefreshTokenRepository refreshTokenRepository,
            DeviceLinkCodeRepository deviceLinkCodeRepository,
            MfaChallengeRepository mfaChallengeRepository,
            UserRepository userRepository
    ) {
        this.refreshTokenRepository = refreshTokenRepository;
        this.deviceLinkCodeRepository = deviceLinkCodeRepository;
        this.mfaChallengeRepository = mfaChallengeRepository;
        this.userRepository = userRepository;
    }

    // Removes everything a session can be continued or started from: the
    // refresh tokens of every device, a device link code that is waiting, and a
    // sign-in that got past the password and waits for its code. The access
    // tokens are not touched here. A caller that changes the token version
    // itself, as a password change does, uses this alone.
    @Transactional
    public void eraseSignIns(Long userId) {
        refreshTokenRepository.deleteAllForUser(userId);
        deviceLinkCodeRepository.deleteAllForUser(userId);
        mfaChallengeRepository.deleteAllForUser(userId);
    }

    // The full reset: the sign-ins go, and the new token version makes every
    // access token issued before now fail. Runs in the caller's transaction and
    // answers the account, or nothing when the account is already deleted.
    //
    // The row is read with a write lock, so the version is added to the latest
    // committed row and a password changed at the same moment is not written
    // back from an older read.
    @Transactional
    public Optional<UserEntity> endEverySession(Long userId) {
        Optional<UserEntity> user = userRepository.findForUpdateById(userId);
        eraseSignIns(userId);
        user.ifPresent(UserEntity::bumpTokenVersion);
        return user;
    }
}

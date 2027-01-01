package com.fitt.identity.service;

import com.fitt.identity.domain.UserEntity;
import com.fitt.identity.repository.UserRepository;
import com.fitt.identity.service.exception.DeviceLinkException;
import com.fitt.identity.service.exception.EmailAlreadyExistsException;
import com.fitt.identity.service.exception.IncorrectPasswordException;
import com.fitt.identity.service.exception.InvalidMfaCodeException;
import com.fitt.identity.service.exception.InvalidRefreshTokenException;
import com.fitt.identity.service.exception.MfaChallengeException;
import com.fitt.identity.service.exception.MfaLockedException;
import com.fitt.shared.properties.JwtProperties;
import org.springframework.security.access.AccessDeniedException;
import org.springframework.security.authentication.AuthenticationManager;
import org.springframework.security.authentication.BadCredentialsException;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.Authentication;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.oauth2.jose.jws.MacAlgorithm;
import org.springframework.security.oauth2.jwt.JwsHeader;
import org.springframework.security.oauth2.jwt.JwtClaimsSet;
import org.springframework.security.oauth2.jwt.JwtEncoder;
import org.springframework.security.oauth2.jwt.JwtEncoderParameters;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.List;
import java.util.Locale;

@Service
public class IdentityAuthService {

    private static final int MAX_PASSWORD_BYTES = 72;

    private final AuthenticationManager authenticationManager;
    private final JwtEncoder jwtEncoder;
    private final JwtProperties jwtProperties;
    private final UserRepository userRepository;
    private final PasswordEncoder passwordEncoder;
    private final RefreshTokenService refreshTokenService;
    private final MfaService mfaService;
    private final DeviceLinkService deviceLinkService;
    private final LoginAttemptService loginAttempts;
    private final SessionEndService sessionEndService;

    public IdentityAuthService(
            AuthenticationManager authenticationManager,
            JwtEncoder jwtEncoder,
            JwtProperties jwtProperties,
            UserRepository userRepository,
            PasswordEncoder passwordEncoder,
            RefreshTokenService refreshTokenService,
            MfaService mfaService,
            DeviceLinkService deviceLinkService,
            LoginAttemptService loginAttempts,
            SessionEndService sessionEndService
    ) {
        this.authenticationManager = authenticationManager;
        this.jwtEncoder = jwtEncoder;
        this.jwtProperties = jwtProperties;
        this.userRepository = userRepository;
        this.passwordEncoder = passwordEncoder;
        this.refreshTokenService = refreshTokenService;
        this.mfaService = mfaService;
        this.deviceLinkService = deviceLinkService;
        this.loginAttempts = loginAttempts;
        this.sessionEndService = sessionEndService;
    }

    // Duplicate check runs first so we return a clean 409 instead of letting
    // a DB constraint violation bubble up as a 500.
    // Password is hashed before the entity is built so plain text never hits the DB.
    // One transaction, so a user row never exists without its first refresh token.
    @Transactional
    public AuthTokens register(String rawEmail, String password) {
        requireWithinByteLimit(password);

        String email = normalizeEmail(rawEmail);
        if (userRepository.existsByEmail(email)) {
            throw new EmailAlreadyExistsException("email already registered");
        }

        String hash = passwordEncoder.encode(password);
        UserEntity saved = userRepository.save(new UserEntity(email, hash));

        return tokensFor(saved);
    }

    // AuthenticationManager runs the full verification chain.
    // Wrong credentials throw AuthenticationException and Spring Security returns 401.
    // Pattern matching instanceof checks the type and binds in one step.
    // In practice this never fails because loadUserByUsername always returns a UserEntity,
    // but failing fast here is cleaner than letting a ClassCastException surface later.
    //
    // A correct password is the whole sign-in only for an account without
    // two-step sign-in. With it, no token is issued here: the caller gets a
    // challenge, and completeMfaLogin issues the tokens once the code is right.
    //
    // The try is claimed, and counted as a miss, before the password is checked
    // (see LoginAttemptService), so tries sent together cannot all slip past the
    // lock. A locked account still runs the full check, so it takes as long as
    // any other answer, and is then refused with the same failure a wrong
    // password gets, whatever the password was. An unknown email has no row,
    // so nothing is counted for it. A try that fails for any other reason than
    // a wrong password, such as a lost database connection, is given back: the
    // count is of wrong passwords, and an outage must not lock anyone out.
    public LoginResult login(String email, String password) {
        String normalized = normalizeEmail(email);
        Long knownId = userRepository.findIdByEmail(normalized).orElse(null);
        LoginAttemptService.Claim claim = knownId == null ? null : loginAttempts.claimAttempt(knownId);

        UserEntity user;
        try {
            Authentication auth = authenticationManager.authenticate(
                    new UsernamePasswordAuthenticationToken(normalized, password));
            if (claim != null && !claim.isOpen()) {
                throw loginAttempts.badCredentials();
            }
            if (!(auth.getPrincipal() instanceof UserEntity principal)) {
                throw new IllegalStateException("unexpected principal type after authentication");
            }
            user = principal;
            loginAttempts.recordSuccess(user.getId());
        } catch (BadCredentialsException wrongPassword) {
            throw wrongPassword;
        } catch (RuntimeException notAWrongPassword) {
            if (claim != null) {
                try {
                    loginAttempts.giveBack(claim);
                } catch (RuntimeException alsoFailed) {
                    notAWrongPassword.addSuppressed(alsoFailed);
                }
            }
            throw notAWrongPassword;
        }

        if (mfaService.isRequiredAtLogin(user.getId())) {
            return LoginResult.needsSecondStep(mfaService.startChallenge(user.getId()));
        }
        return LoginResult.signedIn(tokensFor(user));
    }

    // The second step. The challenge names the user, so the email is not sent
    // again, and it is used up by a correct code.
    public AuthTokens completeMfaLogin(String mfaToken, String code) {
        Long userId = mfaService.redeemChallenge(mfaToken, code);
        UserEntity user = userRepository.findById(userId)
                .orElseThrow(MfaChallengeException::new);
        return tokensFor(user);
    }

    // Signs in a second device with a code the first one asked for. The pair
    // starts a token family of its own, so the two devices refresh and sign out
    // independently. Two-step sign-in is not asked again: the device that asked
    // for the code had already passed it.
    public AuthTokens redeemDeviceLink(String code) {
        Long userId = deviceLinkService.redeem(code);
        UserEntity user = userRepository.findById(userId)
                .orElseThrow(DeviceLinkException::new);
        return tokensFor(user);
    }

    // Trades a refresh token for a new pair. The presented token is retired, so
    // the caller must store the new one. Not transactional here on purpose: the
    // rotation commits on its own, including the end of every session that a
    // replay brings.
    public AuthTokens refresh(String refreshToken) {
        RefreshTokenService.Rotation rotation = refreshTokenService.rotate(refreshToken);
        UserEntity user = userRepository.findById(rotation.userId())
                .orElseThrow(InvalidRefreshTokenException::new);
        return new AuthTokens(buildToken(user), rotation.refreshToken());
    }

    // Ends the login the refresh token belongs to. The access token stays valid
    // until it expires, which is the accepted cost of a stateless JWT.
    public void logout(String refreshToken) {
        refreshTokenService.revoke(refreshToken);
    }

    // Replaces the password and ends every session of the account: the refresh
    // tokens are removed, and the new token version makes every access token
    // issued before this moment fail. The caller gets a fresh pair back, so the
    // device that made the change stays signed in and every other one is out.
    // One transaction, so the hash, the version and the tokens change together.
    // Not rolled back on a wrong current password, so the miss it counts stays counted.
    @Transactional(noRollbackFor = IncorrectPasswordException.class)
    public AuthTokens changePassword(Long userId, String currentPassword, String newPassword) {
        requireWithinByteLimit(newPassword);

        // The token check has already seen this user, so a miss means the account
        // was deleted between the two reads. The token is no longer good for anything.
        UserEntity user = userRepository.findById(userId)
                .orElseThrow(() -> new AccessDeniedException("access denied"));

        switch (loginAttempts.checkPassword(user, currentPassword)) {
            case ACCOUNT_GONE -> throw new AccessDeniedException("access denied");
            case WRONG -> throw new IncorrectPasswordException("currentPassword");
            case RIGHT -> { }
        }
        if (passwordEncoder.matches(newPassword, user.getPassword())) {
            throw new IllegalArgumentException("New password must be different from the current one");
        }

        // changePassword adds to the token version itself. The refresh tokens
        // go, and a code asked for under the old password must not outlive it,
        // and neither must a sign-in that got past it and waits for its code.
        user.changePassword(passwordEncoder.encode(newPassword));
        sessionEndService.eraseSignIns(userId);
        return tokensFor(user);
    }

    // The recovery codes, shown once, and the pair that keeps the caller signed in.
    public record RecoveryCodesAndTokens(List<String> recoveryCodes, AuthTokens tokens) {
    }

    // A changed sign-in factor ends every other sign-in, the same as a changed
    // password: two-step sign-in turned on or off, or the recovery codes
    // replaced. Each runs in one transaction with the change it follows, so the
    // factor and the sessions change together.
    @Transactional(noRollbackFor = {InvalidMfaCodeException.class, MfaLockedException.class})
    public RecoveryCodesAndTokens confirmTotp(Long userId, String code) {
        List<String> codes = mfaService.confirmTotp(userId, code);
        return new RecoveryCodesAndTokens(codes, endOtherSessions(userId));
    }

    // Not rolled back on a wrong password or code, so the miss MfaService
    // counts stays counted. Those throw before anything is ended.
    @Transactional(noRollbackFor = {InvalidMfaCodeException.class, MfaLockedException.class,
            IncorrectPasswordException.class})
    public AuthTokens disableTotp(Long userId, String password, String code) {
        mfaService.disable(userId, password, code);
        return endOtherSessions(userId);
    }

    @Transactional(noRollbackFor = {InvalidMfaCodeException.class, MfaLockedException.class,
            IncorrectPasswordException.class})
    public RecoveryCodesAndTokens regenerateRecoveryCodes(Long userId, String password, String code) {
        List<String> codes = mfaService.regenerateRecoveryCodes(userId, password, code);
        return new RecoveryCodesAndTokens(codes, endOtherSessions(userId));
    }

    // Ends every session of the account the way changePassword does: the refresh
    // tokens, any device link code and any half-done sign-in go, and the new
    // token version makes every access token issued before now fail. The fresh
    // pair returned keeps the caller signed in. Runs in the caller's transaction.
    // The reset itself is SessionEndService's, the same one a refresh token
    // presented twice gets.
    private AuthTokens endOtherSessions(Long userId) {
        UserEntity user = sessionEndService.endEverySession(userId)
                .orElseThrow(() -> new AccessDeniedException("access denied"));
        return tokensFor(user);
    }

    // BCrypt only reads the first 72 bytes. The DTO limits characters, but a
    // multibyte password can still exceed 72 bytes, so check bytes here.
    private static void requireWithinByteLimit(String password) {
        if (password.getBytes(StandardCharsets.UTF_8).length > MAX_PASSWORD_BYTES) {
            throw new IllegalArgumentException("Password must be 72 bytes or fewer");
        }
    }

    private AuthTokens tokensFor(UserEntity user) {
        return new AuthTokens(buildToken(user), refreshTokenService.issue(user.getId()));
    }

    // Same normalization on both sides so "Jack@Example.com " and "jack@example.com"
    // are one account, whatever the database collation does.
    private static String normalizeEmail(String email) {
        return email.trim().toLowerCase(Locale.ROOT);
    }

    // Shared by register, login, and refresh so token structure has one place to change.
    // The subject is the user id, not the email: the payload is Base64, not
    // encrypted, and it is stored on every device. Nothing reads sub, the server
    // and the apps go by uid, so a token from before this change (sub was the
    // email) keeps working until it expires.
    private String buildToken(UserEntity user) {
        Instant now = Instant.now();

        JwtClaimsSet claims = JwtClaimsSet.builder()
                .issuer(jwtProperties.getIssuer())
                .subject(String.valueOf(user.getId()))
                .issuedAt(now)
                .expiresAt(now.plusSeconds(jwtProperties.getTtlSeconds()))
                .claim("uid", user.getId())
                .claim("ver", user.getTokenVersion())
                .build();

        JwsHeader header = JwsHeader.with(MacAlgorithm.HS256).build();
        return jwtEncoder.encode(JwtEncoderParameters.from(header, claims)).getTokenValue();
    }
}
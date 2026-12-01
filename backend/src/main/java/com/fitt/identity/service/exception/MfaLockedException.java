package com.fitt.identity.service.exception;

// Too many wrong codes in a row. Either no code is accepted until the lock runs
// out, or, past the ceiling, six digits are refused for good and only a
// recovery code gets in. Both are what make six digits hard to guess.
public class MfaLockedException extends RuntimeException {

    private final long retryAfterSeconds;

    public MfaLockedException(long retryAfterSeconds) {
        super("Too many wrong codes, try again later");
        this.retryAfterSeconds = retryAfterSeconds;
    }

    public long getRetryAfterSeconds() {
        return retryAfterSeconds;
    }
}

package com.fitt.identity.repository;

import com.fitt.identity.domain.UserEntity;
import jakarta.persistence.LockModeType;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.time.Instant;
import java.util.Optional;

public interface UserRepository extends JpaRepository<UserEntity, Long> {

    Optional<UserEntity> findByEmail(String email);

    // Used in registration to check for duplicates before hitting the DB with a save.
    boolean existsByEmail(String email);

    @Query("select u.id from UserEntity u where u.email = :email")
    Optional<Long> findIdByEmail(@Param("email") String email);

    // Reads the row with a write lock, so it sees the latest committed state,
    // a delete included, and not the snapshot of an earlier read.
    @Lock(LockModeType.PESSIMISTIC_WRITE)
    Optional<UserEntity> findForUpdateById(Long id);

    @Query("select u.failedLogins from UserEntity u where u.id = :id")
    Optional<Integer> findFailedLogins(@Param("id") Long id);

    // Adds a miss only when the account is not locked at :now, and answers 0
    // when it is. One statement, so the check and the count cannot be split by
    // a second try at the same moment, and two misses add up to two.
    @Modifying
    @Query("update UserEntity u set u.failedLogins = u.failedLogins + 1 where u.id = :id"
            + " and (u.loginLockedUntil is null or u.loginLockedUntil <= :now)")
    int claimLoginAttempt(@Param("id") Long id, @Param("now") Instant now);

    @Modifying
    @Query("update UserEntity u set u.loginLockedUntil = :until where u.id = :id")
    void lockLoginUntil(@Param("id") Long id, @Param("until") Instant until);

    // Takes back one claimed miss.
    @Modifying
    @Query("update UserEntity u set u.failedLogins = u.failedLogins - 1 where u.id = :id and u.failedLogins > 0")
    void takeBackLoginAttempt(@Param("id") Long id);

    // Replaces the lock only if it is still the one :expected names.
    @Modifying
    @Query("update UserEntity u set u.loginLockedUntil = :replacement"
            + " where u.id = :id and u.loginLockedUntil = :expected")
    void replaceLoginLock(@Param("id") Long id, @Param("expected") Instant expected,
            @Param("replacement") Instant replacement);

    @Modifying
    @Query("update UserEntity u set u.failedLogins = 0, u.loginLockedUntil = null"
            + " where u.id = :id and (u.failedLogins > 0 or u.loginLockedUntil is not null)")
    void clearFailedLogins(@Param("id") Long id);
}
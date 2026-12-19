package com.fitt.identity.repository;

import com.fitt.identity.domain.RefreshTokenEntity;
import jakarta.persistence.LockModeType;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.time.Instant;
import java.util.List;
import java.util.Optional;

public interface RefreshTokenRepository extends JpaRepository<RefreshTokenEntity, Long> {

    // Row lock, so two requests presenting the same token cannot both rotate it.
    // The second waits, then sees the token already revoked.
    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select t from RefreshTokenEntity t where t.tokenHash = :tokenHash")
    Optional<RefreshTokenEntity> findByTokenHashForUpdate(@Param("tokenHash") String tokenHash);

    // The live tokens of one login, locked. A family holds one live token at a
    // time, so a replay of a retired token can find its successor here.
    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select t from RefreshTokenEntity t where t.familyId = :familyId and t.revokedAt is null")
    List<RefreshTokenEntity> findLiveInFamilyForUpdate(@Param("familyId") String familyId);

    // Whether a token was issued in the family after this one. Ids rise with
    // each insert, so this does not depend on any clock.
    boolean existsByFamilyIdAndIdGreaterThan(String familyId, Long id);

    // Read only, no lock. For checking a token without rotating it.
    Optional<RefreshTokenEntity> findByTokenHash(String tokenHash);

    @Modifying
    @Query("update RefreshTokenEntity t set t.revokedAt = :now where t.familyId = :familyId and t.revokedAt is null")
    int revokeFamily(@Param("familyId") String familyId, @Param("now") Instant now);

    @Modifying
    @Query("delete from RefreshTokenEntity t where t.ownerUserId = :ownerUserId and t.expiresAt < :now")
    int deleteExpired(@Param("ownerUserId") Long ownerUserId, @Param("now") Instant now);

    // Account deletion, and the end of every session. Every login on every
    // device ends with it.
    @Modifying
    @Query("delete from RefreshTokenEntity t where t.ownerUserId = :ownerUserId")
    int deleteAllForUser(@Param("ownerUserId") Long ownerUserId);
}

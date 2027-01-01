package com.fitt.coach.repository;

import com.fitt.coach.persistence.entity.CoachConsentEntity;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;

public interface CoachConsentRepository extends JpaRepository<CoachConsentEntity, Long> {

    boolean existsByOwnerUserIdAndConsentVersion(Long ownerUserId, int consentVersion);

    // Replaces an agreement to another wording. One statement, so a withdrawal at
    // the same moment leaves either no row or the new one. Returns the rows changed.
    @Transactional
    @Modifying(flushAutomatically = true, clearAutomatically = true)
    @Query("update CoachConsentEntity c set c.consentVersion = :version, c.consentedAt = :at "
            + "where c.ownerUserId = :userId and c.consentVersion <> :version")
    int moveToVersion(@Param("userId") Long userId, @Param("version") int version, @Param("at") Instant at);

    // One statement, so withdrawing twice at once is harmless.
    @Modifying(flushAutomatically = true, clearAutomatically = true)
    @Query("delete from CoachConsentEntity c where c.ownerUserId = :userId")
    void deleteAllForUser(@Param("userId") Long userId);
}

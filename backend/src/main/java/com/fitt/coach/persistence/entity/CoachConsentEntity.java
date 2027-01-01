package com.fitt.coach.persistence.entity;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.GeneratedValue;
import jakarta.persistence.GenerationType;
import jakarta.persistence.Id;
import jakarta.persistence.Table;

import java.time.Instant;

// One user's agreement to send their training data to the coach's model. The
// row exists only while the agreement stands: taking it back deletes the row.
@Entity
@Table(name = "coach_consents")
public class CoachConsentEntity {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    // By id only, like every other context, so the coach never imports identity's entities.
    @Column(name = "owner_user_id", nullable = false, unique = true)
    private Long ownerUserId;

    // The version of the wording the user agreed to.
    @Column(name = "consent_version", nullable = false)
    private int consentVersion;

    @Column(name = "consented_at", nullable = false)
    private Instant consentedAt;

    protected CoachConsentEntity() {}

    public CoachConsentEntity(Long ownerUserId, int consentVersion, Instant consentedAt) {
        this.ownerUserId = ownerUserId;
        this.consentVersion = consentVersion;
        this.consentedAt = consentedAt;
    }

    public Long getOwnerUserId() { return ownerUserId; }
    public int getConsentVersion() { return consentVersion; }
    public Instant getConsentedAt() { return consentedAt; }
}

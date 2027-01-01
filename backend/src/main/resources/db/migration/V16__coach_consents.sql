-- V16. A user's agreement to send training data to the AI coach.
--
-- One row per user who agreed, none for a user who never did or who took it
-- back. consent_version names the wording the user saw, so a change to that
-- wording can ask everyone again.

create table coach_consents (
    id bigint not null auto_increment,
    owner_user_id bigint not null,
    consent_version int not null,
    consented_at datetime(6) not null,
    primary key (id),
    constraint uk_coach_consents_owner unique (owner_user_id)
) engine=InnoDB default charset=utf8mb4 collate=utf8mb4_0900_ai_ci;

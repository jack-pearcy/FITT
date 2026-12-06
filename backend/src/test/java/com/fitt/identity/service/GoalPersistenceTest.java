package com.fitt.identity.service;

import com.fitt.identity.domain.ActivityLevel;
import com.fitt.identity.domain.BiologicalSex;
import com.fitt.identity.domain.CalorieGoalMode;
import com.fitt.identity.domain.GoalDirection;
import com.fitt.identity.domain.UnitsPreference;
import com.fitt.identity.dto.SaveBiometricsRequest;
import com.fitt.identity.dto.SaveGoalsRequest;
import com.fitt.identity.repository.UserRepository;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;

// Goal writes through the real services, repositories and database, with no
// mocked beans and no test-level transaction, so each call commits like it
// does live and the table is read back with plain SQL.
@SpringBootTest
@ActiveProfiles("test")
class GoalPersistenceTest {

    private static final LocalDate BORN = LocalDate.of(1990, 5, 1);

    @Autowired
    private IdentityAuthService authService;

    @Autowired
    private UserRepository userRepository;

    @Autowired
    private OnboardingService onboardingService;

    @Autowired
    private GoalService goalService;

    @Autowired
    private TdeeService tdeeService;

    @Autowired
    private JdbcTemplate jdbc;

    @Test
    void biometricsChange_recalculatedAutoGoalIsWrittenToTheTable() {
        long id = newUser();
        onboardingService.saveBiometrics(id, biometrics("80"));
        goalService.saveGoals(id, new SaveGoalsRequest(
                GoalDirection.MAINTAIN, null, null, CalorieGoalMode.AUTO, null, null, null));
        assertThat(storedCalorieGoal(id)).isEqualTo(estimate("80"));

        onboardingService.saveBiometrics(id, biometrics("95"));

        int expected = estimate("95");
        assertThat(expected).isNotEqualTo(estimate("80"));
        assertThat(storedCalorieGoal(id)).isEqualTo(expected);
    }

    @Test
    void biometricsChange_userSetMaintenance_tableUnchanged() {
        long id = newUser();
        onboardingService.saveBiometrics(id, biometrics("80"));
        goalService.saveGoals(id, new SaveGoalsRequest(
                GoalDirection.CUT, null, null, CalorieGoalMode.AUTO, null, 2600, -400));

        onboardingService.saveBiometrics(id, biometrics("95"));

        assertThat(storedCalorieGoal(id)).isEqualTo(2200);
    }

    private long newUser() {
        String email = "goal-" + UUID.randomUUID() + "@example.com";
        authService.register(email, "pw-" + UUID.randomUUID());
        return userRepository.findByEmail(email).orElseThrow().getId();
    }

    private static SaveBiometricsRequest biometrics(String weightKg) {
        return new SaveBiometricsRequest(
                new BigDecimal("180"), new BigDecimal(weightKg), BORN,
                BiologicalSex.MALE, ActivityLevel.ACTIVE, UnitsPreference.METRIC);
    }

    private int estimate(String weightKg) {
        return tdeeService.calculate(new BigDecimal("180"), new BigDecimal(weightKg), BORN,
                BiologicalSex.MALE, ActivityLevel.ACTIVE);
    }

    private int storedCalorieGoal(long id) {
        Integer goal = jdbc.queryForObject(
                "select calorie_goal from user_goals where owner_user_id = ?", Integer.class, id);
        return goal == null ? -1 : goal;
    }
}

package com.fitt.identity.service;

import com.fitt.identity.domain.ActivityLevel;
import com.fitt.identity.domain.BiologicalSex;
import com.fitt.identity.domain.CalorieGoalMode;
import com.fitt.identity.domain.GoalDirection;
import com.fitt.identity.domain.UnitsPreference;
import com.fitt.identity.domain.UserBiometricsEntity;
import com.fitt.identity.domain.UserGoalEntity;
import com.fitt.identity.dto.GoalsResponse;
import com.fitt.identity.dto.SaveGoalsRequest;
import com.fitt.identity.repository.UserBiometricsRepository;
import com.fitt.identity.repository.UserGoalRepository;
import com.fitt.identity.service.exception.BiometricsNotFoundException;
import com.fitt.identity.service.exception.InvalidGoalException;
import com.fitt.measurements.service.BodyWeightService;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.Optional;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

// Service test for GoalService. The repositories, TdeeService, and
// CalorieGoalCalculator are mocked because they reach JPA or own their own
// logic. The goal write path and the AUTO and MANUAL calorie resolution stay
// under test. AUTO now runs maintenance through the calculator, so these tests
// assert the adjusted number, not raw TDEE.
@ExtendWith(MockitoExtension.class)
class GoalServiceTest {

    private static final long USER_ID = 1L;

    @Mock
    private UserGoalRepository goalRepository;

    @Mock
    private UserBiometricsRepository biometricsRepository;

    @Mock
    private TdeeService tdeeService;

    @Mock
    private CalorieGoalCalculator calorieGoalCalculator;

    @Mock
    private BodyWeightService bodyWeightService;

    @InjectMocks
    private GoalService service;

    @Test
    void saveGoals_noBiometrics_throwsBiometricsNotFoundException() {
        when(biometricsRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.empty());
        SaveGoalsRequest request = new SaveGoalsRequest(
                GoalDirection.BULK, new BigDecimal("85"), 12,
                CalorieGoalMode.AUTO, null, null, null);

        assertThatThrownBy(() -> service.saveGoals(USER_ID, request))
                .isInstanceOf(BiometricsNotFoundException.class)
                .hasMessageContaining(String.valueOf(USER_ID));

        verifyNoInteractions(goalRepository);
        verifyNoInteractions(tdeeService);
        verifyNoInteractions(calorieGoalCalculator);
    }

    @Test
    void saveGoals_autoModeBulk_savesNewWithDirectionAdjustedGoal() {
        UserBiometricsEntity biometrics = sampleBiometrics();
        when(biometricsRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(biometrics));
        when(tdeeService.calculate(any(), any(), any(), any(), any())).thenReturn(2500);
        when(calorieGoalCalculator.adjustForGoal(2500, GoalDirection.BULK)).thenReturn(2875);
        when(goalRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.empty());

        SaveGoalsRequest request = new SaveGoalsRequest(
                GoalDirection.BULK, new BigDecimal("85"), 12,
                CalorieGoalMode.AUTO, null, null, null);

        service.saveGoals(USER_ID, request);

        ArgumentCaptor<UserGoalEntity> captor = ArgumentCaptor.forClass(UserGoalEntity.class);
        verify(goalRepository).save(captor.capture());
        UserGoalEntity saved = captor.getValue();
        assertThat(saved.getOwnerUserId()).isEqualTo(USER_ID);
        assertThat(saved.getGoalDirection()).isEqualTo(GoalDirection.BULK);
        assertThat(saved.getCalorieGoalMode()).isEqualTo(CalorieGoalMode.AUTO);
        // AUTO runs maintenance through the calculator, which applies the bulk surplus.
        assertThat(saved.getCalorieGoal()).isEqualTo(2875);
    }

    @Test
    void saveGoals_autoMode_existingGoals_updatesInPlaceAndDoesNotCallSave() {
        UserBiometricsEntity biometrics = sampleBiometrics();
        UserGoalEntity existing = new UserGoalEntity(
                USER_ID, GoalDirection.MAINTAIN, null, null,
                CalorieGoalMode.MANUAL, 2000);
        when(biometricsRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(biometrics));
        when(tdeeService.calculate(any(), any(), any(), any(), any())).thenReturn(2700);
        when(calorieGoalCalculator.adjustForGoal(2700, GoalDirection.CUT)).thenReturn(2160);
        when(goalRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(existing));

        SaveGoalsRequest request = new SaveGoalsRequest(
                GoalDirection.CUT, new BigDecimal("75"), 8,
                CalorieGoalMode.AUTO, null, null, null);

        service.saveGoals(USER_ID, request);

        assertThat(existing.getGoalDirection()).isEqualTo(GoalDirection.CUT);
        assertThat(existing.getCalorieGoalMode()).isEqualTo(CalorieGoalMode.AUTO);
        assertThat(existing.getCalorieGoal()).isEqualTo(2160);
        verify(goalRepository, never()).save(any(UserGoalEntity.class));
    }

    @Test
    void saveGoals_manualMode_validCalorieGoal_savesManualValueWithoutCallingTdee() {
        UserBiometricsEntity biometrics = sampleBiometrics();
        when(biometricsRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(biometrics));
        when(goalRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.empty());

        SaveGoalsRequest request = new SaveGoalsRequest(
                GoalDirection.MAINTAIN, null, null,
                CalorieGoalMode.MANUAL, 2300, null, null);

        service.saveGoals(USER_ID, request);

        ArgumentCaptor<UserGoalEntity> captor = ArgumentCaptor.forClass(UserGoalEntity.class);
        verify(goalRepository).save(captor.capture());
        // MANUAL uses the request value directly, so neither TdeeService nor the calculator runs.
        assertThat(captor.getValue().getCalorieGoal()).isEqualTo(2300);
        verifyNoInteractions(tdeeService);
        verifyNoInteractions(calorieGoalCalculator);
    }

    @Test
    void saveGoals_manualMode_nullCalorieGoal_throwsInvalidGoalOnCalorieGoal() {
        UserBiometricsEntity biometrics = sampleBiometrics();
        when(biometricsRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(biometrics));

        SaveGoalsRequest request = new SaveGoalsRequest(
                GoalDirection.MAINTAIN, null, null,
                CalorieGoalMode.MANUAL, null, null, null);

        assertThatThrownBy(() -> service.saveGoals(USER_ID, request))
                .isInstanceOf(InvalidGoalException.class)
                .hasMessage("Calorie goal is required when mode is MANUAL")
                .satisfies(ex -> assertThat(((InvalidGoalException) ex).getField()).isEqualTo("calorieGoal"));

        verify(goalRepository, never()).save(any(UserGoalEntity.class));
    }

    // The real calculator, so the stored goal and the weekly rate are the
    // numbers a client would see after the body details change.
    private GoalService withRealCalculator() {
        return new GoalService(goalRepository, biometricsRepository, tdeeService,
                new CalorieGoalCalculator(), bodyWeightService);
    }

    @Test
    void autoMaintain_thenWeightChanges_goalFollowsAndWeeklyRateIsZero() {
        GoalService real = withRealCalculator();
        // Saved at the old estimate of 2,500. The user then logs a heavier body.
        UserGoalEntity goal = new UserGoalEntity(
                USER_ID, GoalDirection.MAINTAIN, null, null, CalorieGoalMode.AUTO, 2500);
        when(goalRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(goal));
        when(biometricsRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(sampleBiometrics()));
        when(tdeeService.calculate(any(), any(), any(), any(), any())).thenReturn(2700);
        when(bodyWeightService.getLatestWeightKg(USER_ID)).thenReturn(Optional.empty());

        real.recalculateAuto(USER_ID);

        assertThat(goal.getCalorieGoal()).isEqualTo(2700);
        GoalsResponse response = real.getGoals(USER_ID);
        assertThat(response.maintenanceKcal()).isEqualTo(2700);
        assertThat(response.weeklyRateKg()).isEqualByComparingTo("0");
        assertThat(response.rateWarning()).isNull();
    }

    @Test
    void autoWithAdjustment_biometricsChange_goalKeepsTheAdjustment() {
        UserGoalEntity goal = new UserGoalEntity(
                USER_ID, GoalDirection.CUT, null, null, CalorieGoalMode.AUTO, 2100);
        goal.setCalorieInputs(null, -400);
        when(goalRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(goal));
        when(biometricsRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(sampleBiometrics()));
        when(tdeeService.calculate(any(), any(), any(), any(), any())).thenReturn(2700);

        withRealCalculator().recalculateAuto(USER_ID);

        assertThat(goal.getCalorieGoal()).isEqualTo(2300);
        assertThat(goal.getDailyAdjustmentKcal()).isEqualTo(-400);
    }

    @Test
    void autoBulk_biometricsChange_goalUsesTheBuiltInPercentage() {
        UserGoalEntity goal = new UserGoalEntity(
                USER_ID, GoalDirection.BULK, null, null, CalorieGoalMode.AUTO, 2875);
        when(goalRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(goal));
        when(biometricsRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(sampleBiometrics()));
        when(tdeeService.calculate(any(), any(), any(), any(), any())).thenReturn(2000);

        withRealCalculator().recalculateAuto(USER_ID);

        assertThat(goal.getCalorieGoal()).isEqualTo(2300);
    }

    @Test
    void autoRecalculation_outsideTheBounds_isClampedNotRefused() {
        UserGoalEntity low = new UserGoalEntity(
                USER_ID, GoalDirection.CUT, null, null, CalorieGoalMode.AUTO, 2000);
        when(goalRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(low));
        when(biometricsRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(sampleBiometrics()));
        when(tdeeService.calculate(any(), any(), any(), any(), any())).thenReturn(400);

        withRealCalculator().recalculateAuto(USER_ID);
        assertThat(low.getCalorieGoal()).isEqualTo(500);

        UserGoalEntity high = new UserGoalEntity(
                USER_ID, GoalDirection.BULK, null, null, CalorieGoalMode.AUTO, 3000);
        when(goalRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(high));
        when(tdeeService.calculate(any(), any(), any(), any(), any())).thenReturn(16000);

        withRealCalculator().recalculateAuto(USER_ID);
        assertThat(high.getCalorieGoal()).isEqualTo(10000);
    }

    @Test
    void autoWithOverride_biometricsChange_goalUnchanged() {
        UserGoalEntity goal = new UserGoalEntity(
                USER_ID, GoalDirection.CUT, null, null, CalorieGoalMode.AUTO, 2200);
        goal.setCalorieInputs(2600, -400);
        when(goalRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(goal));

        withRealCalculator().recalculateAuto(USER_ID);

        // The user's own maintenance does not move with their body details.
        assertThat(goal.getCalorieGoal()).isEqualTo(2200);
        verifyNoInteractions(tdeeService);
    }

    @Test
    void manualGoal_biometricsChange_goalUnchanged() {
        UserGoalEntity goal = new UserGoalEntity(
                USER_ID, GoalDirection.CUT, null, null, CalorieGoalMode.MANUAL, 2100);
        when(goalRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.of(goal));

        withRealCalculator().recalculateAuto(USER_ID);

        assertThat(goal.getCalorieGoal()).isEqualTo(2100);
        verifyNoInteractions(tdeeService);
    }

    @Test
    void noGoalYet_biometricsChange_doesNothing() {
        when(goalRepository.findByOwnerUserId(USER_ID)).thenReturn(Optional.empty());

        withRealCalculator().recalculateAuto(USER_ID);

        verify(goalRepository, never()).save(any(UserGoalEntity.class));
        verifyNoInteractions(tdeeService);
    }

    private UserBiometricsEntity sampleBiometrics() {
        return new UserBiometricsEntity(
                USER_ID, new BigDecimal("180"), new BigDecimal("80"),
                LocalDate.of(1995, 6, 15),
                BiologicalSex.MALE, ActivityLevel.MODERATELY_ACTIVE, UnitsPreference.METRIC);
    }
}
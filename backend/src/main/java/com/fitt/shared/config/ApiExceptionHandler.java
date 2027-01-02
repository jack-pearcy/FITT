package com.fitt.shared.config;

import com.fitt.identity.service.exception.EmailAlreadyExistsException;
import com.fitt.workouts.service.exception.ExerciseNotFoundException;
import com.fitt.workouts.service.exception.WorkoutPlanNotFoundException;
import com.fitt.workouts.service.exception.WorkoutSessionNotFoundException;
import com.fitt.workouts.service.exception.ExerciseInUseException;
import com.fitt.workouts.service.exception.OpenSessionExistsException;
import com.fitt.measurements.service.exception.BodyWeightEntryNotFoundException;
import com.fitt.nutrition.units.FoodNotFoundException;
import com.fitt.nutrition.units.InvalidAmountException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.HttpStatusCode;
import org.springframework.http.ProblemDetail;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.AccessDeniedException;
import org.springframework.security.authentication.BadCredentialsException;
import org.springframework.validation.FieldError;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.context.request.WebRequest;
import org.springframework.web.servlet.mvc.method.annotation.ResponseEntityExceptionHandler;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.dao.OptimisticLockingFailureException;
import org.springframework.http.converter.HttpMessageNotReadableException;
import com.fitt.coach.service.exception.CoachConsentRequiredException;
import com.fitt.coach.service.exception.CoachConsentVersionException;
import com.fitt.coach.service.exception.CoachFailedException;
import com.fitt.coach.service.exception.CoachLimitException;
import com.fitt.coach.service.exception.CoachUnavailableException;
import com.fitt.identity.service.exception.BiometricsNotFoundException;
import com.fitt.identity.service.exception.GoalNotFoundException;
import com.fitt.identity.service.exception.InvalidGoalException;
import com.fitt.identity.service.exception.IncorrectPasswordException;
import com.fitt.identity.service.exception.InvalidMfaCodeException;
import com.fitt.identity.service.exception.InvalidRefreshTokenException;
import com.fitt.identity.service.exception.DeviceLinkException;
import com.fitt.identity.service.exception.MfaChallengeException;
import com.fitt.identity.service.exception.MfaLockedException;
import com.fitt.identity.service.exception.MfaStateException;
import com.fitt.identity.service.exception.MfaUnavailableException;
import com.fitt.workouts.service.exception.ExerciseEntryNotFoundException;
import com.fitt.workouts.service.exception.SetEntryNotFoundException;
import com.fitt.workouts.service.exception.InvalidSessionEditException;

import org.hibernate.exception.ConstraintViolationException;

import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

// Extends ResponseEntityExceptionHandler so framework exceptions (404 for an unknown
// path, 405, 415, a missing request parameter, a path variable of the wrong type,
// and so on) keep their proper 4xx status and RFC 7807 body. Without it the
// catch-all Exception handler below would swallow them and answer 500.
@RestControllerAdvice
public class ApiExceptionHandler extends ResponseEntityExceptionHandler {

    private static final Logger log = LoggerFactory.getLogger(ApiExceptionHandler.class);

    private static final String UNKNOWN_CONSTRAINT = "unknown";
    // Every named constraint in the migrations, the SQL ones and the Java ones.
    // ApiExceptionHandlerTest reads both folders and fails when this set and the
    // migrations differ in either direction. Not private so that test can read it.
    static final Set<String> KNOWN_CONSTRAINTS = Set.of(
            "uk_users_email",
            "uk_user_biometrics_owner",
            "uk_user_goals_owner",
            "uk_user_progression_preferences_owner",
            "uk_body_weight_user_logged_at",
            "uk_coach_consents_owner",
            "uk_refresh_tokens_hash",
            "uk_mfa_challenges_hash",
            "uk_device_link_codes_hash",
            "uk_set_entries_entry_number",
            "uk_set_entries_entry_client",
            "uk_exercise_entries_session_order",
            "uk_exercise_entries_session_client",
            "uk_workout_sessions_owner_client",
            "uk_workout_sessions_open_owner",
            "fk_plan_days_plan",
            "fk_plan_day_exercises_day",
            "fk_plan_day_exercises_exercise",
            "fk_exercise_entries_session",
            "fk_exercise_entries_exercise",
            "fk_set_entries_exercise_entry",
            "uk_food_items_key",
            "uk_food_items_gtin",
            "uk_food_item_measures_order",
            "fk_food_item_measures_item");
    private static final int MAX_CAUSE_DEPTH = 16;

    @ExceptionHandler(WorkoutSessionNotFoundException.class)
    public ResponseEntity<ProblemDetail> handleWorkoutSessionNotFound(WorkoutSessionNotFoundException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.NOT_FOUND, ex.getMessage());
        problem.setTitle("Workout Session Not Found");
        return ResponseEntity.status(HttpStatus.NOT_FOUND).body(problem);
    }

    @ExceptionHandler(WorkoutPlanNotFoundException.class)
    public ResponseEntity<ProblemDetail> handleWorkoutPlanNotFound(WorkoutPlanNotFoundException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.NOT_FOUND, ex.getMessage());
        problem.setTitle("Workout Plan Not Found");
        return ResponseEntity.status(HttpStatus.NOT_FOUND).body(problem);
    }

    @ExceptionHandler(ExerciseNotFoundException.class)
    public ResponseEntity<ProblemDetail> handleExerciseNotFound(ExerciseNotFoundException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.NOT_FOUND, ex.getMessage());
        problem.setTitle("Exercise Not Found");
        return ResponseEntity.status(HttpStatus.NOT_FOUND).body(problem);
    }

    @ExceptionHandler(ExerciseEntryNotFoundException.class)
    public ResponseEntity<ProblemDetail> handleExerciseEntryNotFound(ExerciseEntryNotFoundException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.NOT_FOUND, ex.getMessage());
        problem.setTitle("Exercise Entry Not Found");
        return ResponseEntity.status(HttpStatus.NOT_FOUND).body(problem);
    }

    @ExceptionHandler(SetEntryNotFoundException.class)
    public ResponseEntity<ProblemDetail> handleSetEntryNotFound(SetEntryNotFoundException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.NOT_FOUND, ex.getMessage());
        problem.setTitle("Set Entry Not Found");
        return ResponseEntity.status(HttpStatus.NOT_FOUND).body(problem);
    }

    @ExceptionHandler(GoalNotFoundException.class)
    public ResponseEntity<ProblemDetail> handleGoalNotFound(GoalNotFoundException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.NOT_FOUND, ex.getMessage());
        problem.setTitle("Goal Not Found");
        return ResponseEntity.status(HttpStatus.NOT_FOUND).body(problem);
    }

    // 409 because the exercise is valid and owned, but a plan or logged session
    // references it, so deleting it would break those rows.
    @ExceptionHandler(ExerciseInUseException.class)
    public ResponseEntity<ProblemDetail> handleExerciseInUse(ExerciseInUseException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.CONFLICT, ex.getMessage());
        problem.setTitle("Exercise In Use");
        return ResponseEntity.status(HttpStatus.CONFLICT).body(problem);
    }

    // 409 because the user already has a workout in progress. openSessionId names
    // it, so the client resumes that session instead of starting another.
    @ExceptionHandler(OpenSessionExistsException.class)
    public ResponseEntity<ProblemDetail> handleOpenSessionExists(OpenSessionExistsException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.CONFLICT, ex.getMessage());
        problem.setTitle("Open Session Exists");
        problem.setProperty("openSessionId", ex.getOpenSessionId());
        return ResponseEntity.status(HttpStatus.CONFLICT).body(problem);
    }

    // 400 under the field, for a session edit that does not fit the session.
    @ExceptionHandler(InvalidSessionEditException.class)
    public ResponseEntity<ProblemDetail> handleInvalidSessionEdit(InvalidSessionEditException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.BAD_REQUEST, "Validation failed");
        problem.setTitle("Bad Request");
        problem.setProperty("errors", Map.of(ex.getField(), ex.getMessage()));
        return ResponseEntity.status(HttpStatus.BAD_REQUEST).body(problem);
    }

    @ExceptionHandler(BodyWeightEntryNotFoundException.class)
    public ResponseEntity<ProblemDetail> handleBodyWeightEntryNotFound(
            BodyWeightEntryNotFoundException ex) {
        ProblemDetail problemDetail = ProblemDetail.forStatusAndDetail(
                HttpStatus.NOT_FOUND, ex.getMessage());
        return ResponseEntity.status(HttpStatus.NOT_FOUND).body(problemDetail);
    }

    @ExceptionHandler(FoodNotFoundException.class)
    public ResponseEntity<ProblemDetail> handleFoodNotFound(FoodNotFoundException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.NOT_FOUND, ex.getMessage());
        problem.setTitle("Food Not Found");
        return ResponseEntity.status(HttpStatus.NOT_FOUND).body(problem);
    }

    // 400 under the field, for an amount or unit that does not fit the food.
    @ExceptionHandler(InvalidAmountException.class)
    public ResponseEntity<ProblemDetail> handleInvalidAmount(InvalidAmountException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.BAD_REQUEST, "Validation failed");
        problem.setTitle("Bad Request");
        problem.setProperty("errors", Map.of(ex.getField(), ex.getMessage()));
        return ResponseEntity.status(HttpStatus.BAD_REQUEST).body(problem);
    }

    @ExceptionHandler(BiometricsNotFoundException.class)
    public ResponseEntity<ProblemDetail> handleBiometricsNotFound(
            BiometricsNotFoundException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(
                HttpStatus.NOT_FOUND, ex.getMessage());
        problem.setTitle("Biometrics Not Found");
        return ResponseEntity.status(HttpStatus.NOT_FOUND).body(problem);
    }

    // Covers bad input from workouts domain: deleting a fixed exercise, bad entry IDs, etc.
    @ExceptionHandler(IllegalArgumentException.class)
    public ResponseEntity<ProblemDetail> handleIllegalArgument(IllegalArgumentException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.BAD_REQUEST, ex.getMessage());
        problem.setTitle("Bad Request");
        return ResponseEntity.status(HttpStatus.BAD_REQUEST).body(problem);
    }

    @Override
    protected ResponseEntity<Object> handleHttpMessageNotReadable(
            HttpMessageNotReadableException ex, HttpHeaders headers,
            HttpStatusCode status, WebRequest request) {
        ProblemDetail problem = ProblemDetail.forStatus(HttpStatus.BAD_REQUEST);
        problem.setTitle("Bad Request");
        problem.setDetail("Malformed request body");
        return ResponseEntity.status(HttpStatus.BAD_REQUEST).body(problem);
    }

    @Override
    protected ResponseEntity<Object> handleMethodArgumentNotValid(
            MethodArgumentNotValidException ex, HttpHeaders headers,
            HttpStatusCode status, WebRequest request) {
        ProblemDetail problem = ProblemDetail.forStatus(HttpStatus.BAD_REQUEST);
        problem.setTitle("Bad Request");
        problem.setDetail("Validation failed");

        // One message per field. A field with several violations keeps the first one
        // seen rather than the last, so the response is stable between runs.
        Map<String, String> errors = new LinkedHashMap<>();
        for (FieldError error : ex.getBindingResult().getFieldErrors()) {
            errors.putIfAbsent(error.getField(), error.getDefaultMessage());
        }

        problem.setProperty("errors", errors);
        return ResponseEntity.status(HttpStatus.BAD_REQUEST).body(problem);
    }

    // 409 because the request is valid but conflicts with existing state.
    @ExceptionHandler(EmailAlreadyExistsException.class)
    public ResponseEntity<ProblemDetail> handleEmailAlreadyExists(EmailAlreadyExistsException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.CONFLICT, ex.getMessage());
        problem.setTitle("Conflict");
        return ResponseEntity.status(HttpStatus.CONFLICT).body(problem);
    }

    // Safety net for races the service-level checks cannot close, such as two
    // simultaneous first-time writes that both pass an exists check and then hit a
    // unique constraint. A clean retryable 409 beats a 500. The detail is generic on
    // purpose, the driver message names tables and constraints.
    //
    // The log gets the constraint name and nothing else. The driver message quotes
    // the row value that collided ("Duplicate entry '<email>' for key ..."), and no
    // message in this chain is safe to print, because each wrapper repeats it.
    @ExceptionHandler(DataIntegrityViolationException.class)
    public ResponseEntity<ProblemDetail> handleDataIntegrity(DataIntegrityViolationException ex) {
        log.warn("Data integrity violation on constraint {}", constraintNameOf(ex));
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(
                HttpStatus.CONFLICT, "The request conflicts with existing data, please retry");
        problem.setTitle("Conflict");
        return ResponseEntity.status(HttpStatus.CONFLICT).body(problem);
    }

    // 409 for two changes to one row at the same moment, such as a delete sent twice.
    // The one that came second finds the row gone, and a retry gets the usual 404.
    @ExceptionHandler(OptimisticLockingFailureException.class)
    public ResponseEntity<ProblemDetail> handleLostRace(OptimisticLockingFailureException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(
                HttpStatus.CONFLICT, "Something else changed this at the same moment, please retry");
        problem.setTitle("Conflict");
        return ResponseEntity.status(HttpStatus.CONFLICT).body(problem);
    }

    // The name of the constraint that was hit, or "unknown".
    //
    // Hibernate cuts that name out of the driver message by the text around it. On
    // MySQL the collided value comes first in the message, so a value that holds
    // the same marker text moves the cut and the "name" is then part of the value.
    // A name that only looks like one is not enough: a piece of an email can look
    // like one too. So a name is logged only when the schema has it, and it is
    // logged as the schema spells it, without the table MySQL puts in front.
    private static String constraintNameOf(Throwable ex) {
        // Bounded, so a cause chain that loops back on itself cannot spin here.
        Throwable cause = ex;
        for (int depth = 0; cause != null && depth < MAX_CAUSE_DEPTH; depth++) {
            if (cause instanceof ConstraintViolationException violation) {
                return knownConstraint(violation.getConstraintName());
            }
            cause = cause.getCause();
        }
        return UNKNOWN_CONSTRAINT;
    }

    private static String knownConstraint(String name) {
        if (name == null) {
            return UNKNOWN_CONSTRAINT;
        }
        // MySQL names a key "table.key". Only the key is compared and logged, the
        // part in front of the dot could be part of the value as well.
        String key = name.substring(name.lastIndexOf('.') + 1).toLowerCase(Locale.ROOT);
        return KNOWN_CONSTRAINTS.contains(key) ? key : UNKNOWN_CONSTRAINT;
    }

    @ExceptionHandler(BadCredentialsException.class)
    public ResponseEntity<ProblemDetail> handleBadCredentials(BadCredentialsException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.UNAUTHORIZED, ex.getMessage());
        problem.setTitle("Bad Credentials");
        return ResponseEntity.status(HttpStatus.UNAUTHORIZED).body(problem);
    }

    // 400 with the message under the field, the same shape a validation failure has,
    // so a client shows it beside the password box. Not 401: the caller is signed in,
    // and a 401 would tell the client its session is over.
    @ExceptionHandler(IncorrectPasswordException.class)
    public ResponseEntity<ProblemDetail> handleIncorrectPassword(IncorrectPasswordException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.BAD_REQUEST, "Validation failed");
        problem.setTitle("Bad Request");
        problem.setProperty("errors", Map.of(ex.getField(), ex.getMessage()));
        return ResponseEntity.status(HttpStatus.BAD_REQUEST).body(problem);
    }

    // 400 under the field, for goal values that are each in range but do not
    // work together.
    @ExceptionHandler(InvalidGoalException.class)
    public ResponseEntity<ProblemDetail> handleInvalidGoal(InvalidGoalException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.BAD_REQUEST, "Validation failed");
        problem.setTitle("Bad Request");
        problem.setProperty("errors", Map.of(ex.getField(), ex.getMessage()));
        return ResponseEntity.status(HttpStatus.BAD_REQUEST).body(problem);
    }

    // 503: the coach is switched off here, which is the server's state, not a
    // mistake in the request.
    @ExceptionHandler(CoachUnavailableException.class)
    public ResponseEntity<ProblemDetail> handleCoachUnavailable(CoachUnavailableException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.SERVICE_UNAVAILABLE, ex.getMessage());
        problem.setTitle("Coach Unavailable");
        return ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE).body(problem);
    }

    // 403 with a code, so the app can tell "ask the user first" from any other 403.
    @ExceptionHandler(CoachConsentRequiredException.class)
    public ResponseEntity<ProblemDetail> handleCoachConsentRequired(CoachConsentRequiredException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.FORBIDDEN, ex.getMessage());
        problem.setTitle("Coach Consent Required");
        problem.setProperty("code", "COACH_CONSENT_REQUIRED");
        return ResponseEntity.status(HttpStatus.FORBIDDEN).body(problem);
    }

    // 409 with a code: the app has another wording than the server asks for, and
    // has to be updated. Sending the same request again cannot help.
    @ExceptionHandler(CoachConsentVersionException.class)
    public ResponseEntity<ProblemDetail> handleCoachConsentVersion(CoachConsentVersionException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.CONFLICT, ex.getMessage());
        problem.setTitle("Coach Consent Text Changed");
        problem.setProperty("code", "COACH_CONSENT_VERSION");
        return ResponseEntity.status(HttpStatus.CONFLICT).body(problem);
    }

    // 502: this server worked, the model behind it did not give an answer.
    @ExceptionHandler(CoachFailedException.class)
    public ResponseEntity<ProblemDetail> handleCoachFailed(CoachFailedException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.BAD_GATEWAY, ex.getMessage());
        problem.setTitle("Coach Failed");
        return ResponseEntity.status(HttpStatus.BAD_GATEWAY).body(problem);
    }

    @ExceptionHandler(CoachLimitException.class)
    public ResponseEntity<ProblemDetail> handleCoachLimit(CoachLimitException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.TOO_MANY_REQUESTS, ex.getMessage());
        problem.setTitle("Too Many Requests");
        return ResponseEntity.status(HttpStatus.TOO_MANY_REQUESTS)
                .header(HttpHeaders.RETRY_AFTER, String.valueOf(ex.getRetryAfterSeconds()))
                .body(problem);
    }

    // 401 so the client knows the session is over and sends the user to sign in.
    @ExceptionHandler(InvalidRefreshTokenException.class)
    public ResponseEntity<ProblemDetail> handleInvalidRefreshToken(InvalidRefreshTokenException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.UNAUTHORIZED, ex.getMessage());
        problem.setTitle("Invalid Refresh Token");
        return ResponseEntity.status(HttpStatus.UNAUTHORIZED).body(problem);
    }

    // 400 under the field, like a wrong password on a signed in route. The same
    // answer at the second sign-in step: nobody is signed in there yet, so there is
    // no session a 401 could wrongly end, and the client shows it beside the box.
    @ExceptionHandler(InvalidMfaCodeException.class)
    public ResponseEntity<ProblemDetail> handleInvalidMfaCode(InvalidMfaCodeException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.BAD_REQUEST, "Validation failed");
        problem.setTitle("Bad Request");
        problem.setProperty("errors", Map.of("code", ex.getMessage()));
        return ResponseEntity.status(HttpStatus.BAD_REQUEST).body(problem);
    }

    // 401: the first step has to be done again, which is what a client does on 401.
    @ExceptionHandler(MfaChallengeException.class)
    public ResponseEntity<ProblemDetail> handleMfaChallenge(MfaChallengeException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.UNAUTHORIZED, ex.getMessage());
        problem.setTitle("Sign-in Step Expired");
        return ResponseEntity.status(HttpStatus.UNAUTHORIZED).body(problem);
    }

    // 401: the device is not signed in, and the code has to be asked for again.
    @ExceptionHandler(DeviceLinkException.class)
    public ResponseEntity<ProblemDetail> handleDeviceLink(DeviceLinkException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.UNAUTHORIZED, ex.getMessage());
        problem.setTitle("Device Link Refused");
        return ResponseEntity.status(HttpStatus.UNAUTHORIZED).body(problem);
    }

    @ExceptionHandler(MfaLockedException.class)
    public ResponseEntity<ProblemDetail> handleMfaLocked(MfaLockedException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.TOO_MANY_REQUESTS, ex.getMessage());
        problem.setTitle("Too Many Requests");
        return ResponseEntity.status(HttpStatus.TOO_MANY_REQUESTS)
                .header(HttpHeaders.RETRY_AFTER, String.valueOf(ex.getRetryAfterSeconds()))
                .body(problem);
    }

    // 503: switched off on this server, the request itself was fine.
    @ExceptionHandler(MfaUnavailableException.class)
    public ResponseEntity<ProblemDetail> handleMfaUnavailable(MfaUnavailableException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.SERVICE_UNAVAILABLE, ex.getMessage());
        problem.setTitle("Two-step Sign-in Unavailable");
        return ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE).body(problem);
    }

    // 409: a valid request that does not fit the account's current state.
    @ExceptionHandler(MfaStateException.class)
    public ResponseEntity<ProblemDetail> handleMfaState(MfaStateException ex) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.CONFLICT, ex.getMessage());
        problem.setTitle("Conflict");
        return ResponseEntity.status(HttpStatus.CONFLICT).body(problem);
    }

    // Re-thrown so ExceptionTranslationFilter routes it to RestAccessDeniedHandler.
    // Without this the catch-all Exception handler swallows it and returns 500.
    @ExceptionHandler(AccessDeniedException.class)
    public void handleAccessDenied(AccessDeniedException ex) throws AccessDeniedException {
        throw ex;
    }

    // Safety net. Logs the full trace so we can track down anything unexpected.
    @ExceptionHandler(Exception.class)
    public ResponseEntity<ProblemDetail> handleUnexpected(Exception ex) {
        log.error("Unhandled exception", ex);
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.INTERNAL_SERVER_ERROR, "Unexpected error");
        problem.setTitle("Internal Server Error");
        return ResponseEntity.status(HttpStatus.INTERNAL_SERVER_ERROR).body(problem);
    }
}
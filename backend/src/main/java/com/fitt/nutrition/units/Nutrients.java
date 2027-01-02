package com.fitt.nutrition.units;

import jakarta.validation.constraints.DecimalMax;
import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.Digits;
import jakarta.validation.constraints.NotNull;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.function.UnaryOperator;

// The eight numbers FITT keeps for a food. Null means the source did not say, which is
// not the same as zero, so a null is never turned into one.
//
// The limits are checked where a request carries this record with @Valid. They mirror
// the columns (decimal(9,3)) and the largest entry, like LogSetRequest does.
public record Nutrients(

        @NotNull(message = "Calories are required")
        @DecimalMin(value = "0", message = "Calories cannot be negative")
        @DecimalMax(value = "20000", message = "Calories must be 20000 or less")
        @Digits(integer = 9, fraction = 3, message = "Calories can have at most 3 decimal places")
        BigDecimal kcal,

        @DecimalMin(value = "0", message = "Protein cannot be negative")
        @DecimalMax(value = "999999.999", message = "Protein must be 999999.999 or less")
        @Digits(integer = 9, fraction = 3, message = "Protein can have at most 3 decimal places")
        BigDecimal proteinG,

        @DecimalMin(value = "0", message = "Carbs cannot be negative")
        @DecimalMax(value = "999999.999", message = "Carbs must be 999999.999 or less")
        @Digits(integer = 9, fraction = 3, message = "Carbs can have at most 3 decimal places")
        BigDecimal carbsG,

        @DecimalMin(value = "0", message = "Fat cannot be negative")
        @DecimalMax(value = "999999.999", message = "Fat must be 999999.999 or less")
        @Digits(integer = 9, fraction = 3, message = "Fat can have at most 3 decimal places")
        BigDecimal fatG,

        @DecimalMin(value = "0", message = "Fiber cannot be negative")
        @DecimalMax(value = "999999.999", message = "Fiber must be 999999.999 or less")
        @Digits(integer = 9, fraction = 3, message = "Fiber can have at most 3 decimal places")
        BigDecimal fiberG,

        @DecimalMin(value = "0", message = "Sugar cannot be negative")
        @DecimalMax(value = "999999.999", message = "Sugar must be 999999.999 or less")
        @Digits(integer = 9, fraction = 3, message = "Sugar can have at most 3 decimal places")
        BigDecimal sugarG,

        @DecimalMin(value = "0", message = "Saturated fat cannot be negative")
        @DecimalMax(value = "999999.999", message = "Saturated fat must be 999999.999 or less")
        @Digits(integer = 9, fraction = 3, message = "Saturated fat can have at most 3 decimal places")
        BigDecimal saturatedFatG,

        @DecimalMin(value = "0", message = "Sodium cannot be negative")
        @DecimalMax(value = "999999.999", message = "Sodium must be 999999.999 or less")
        @Digits(integer = 9, fraction = 3, message = "Sodium can have at most 3 decimal places")
        BigDecimal sodiumMg
) {

    static final int SCALE = 3;
    private static final BigDecimal MAX_ENTRY_KCAL = new BigDecimal("20000");
    private static final BigDecimal MAX_STORED = new BigDecimal("999999.999");

    // The numbers for an amount of a food, ready to store. This record then holds the
    // numbers of the food: per 100 g, per 100 ml or per serving.
    public Nutrients forAmount(Basis basis, BigDecimal basisAmount) {
        BigDecimal factor = basis == Basis.SERVING ? basisAmount : basisAmount.movePointLeft(2);
        return scale(factor).requireEntrySize();
    }

    public Nutrients scale(BigDecimal factor) {
        return map(value -> value.multiply(factor).setScale(SCALE, RoundingMode.HALF_UP));
    }

    // Adds what is known. A number is null in the sum only when neither side has it, so
    // a sum on its own does not show that a part was missing. NutrientTotals does.
    public Nutrients plus(Nutrients other) {
        return new Nutrients(
                add(kcal, other.kcal),
                add(proteinG, other.proteinG),
                add(carbsG, other.carbsG),
                add(fatG, other.fatG),
                add(fiberG, other.fiberG),
                add(sugarG, other.sugarG),
                add(saturatedFatG, other.saturatedFatG),
                add(sodiumMg, other.sodiumMg));
    }

    // One entry has to fit its columns and stay a meal someone could eat. Salt by the
    // kilo passes the calorie limit and still overflows sodium, so every number is checked.
    public Nutrients requireEntrySize() {
        if (kcal != null && kcal.compareTo(MAX_ENTRY_KCAL) > 0) {
            throw new InvalidAmountException("quantity", "One entry can have at most 20000 kcal");
        }
        map(value -> {
            if (value.compareTo(MAX_STORED) > 0) {
                throw new InvalidAmountException("quantity", "That amount is too large for one entry");
            }
            return value;
        });
        return this;
    }

    private Nutrients map(UnaryOperator<BigDecimal> change) {
        return new Nutrients(
                apply(change, kcal),
                apply(change, proteinG),
                apply(change, carbsG),
                apply(change, fatG),
                apply(change, fiberG),
                apply(change, sugarG),
                apply(change, saturatedFatG),
                apply(change, sodiumMg));
    }

    private static BigDecimal apply(UnaryOperator<BigDecimal> change, BigDecimal value) {
        return value == null ? null : change.apply(value);
    }

    private static BigDecimal add(BigDecimal left, BigDecimal right) {
        if (left == null) {
            return right;
        }
        return right == null ? left : left.add(right);
    }
}

package com.fitt.nutrition.units;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.Arrays;
import java.util.List;
import java.util.Optional;

// Turns what a person typed ("2 tablespoons") into grams, milliliters or servings of
// one food.
//
// Weight and volume only meet through a measure of the food itself: when one cup is
// 33 g, a tablespoon is a sixteenth of that. A food without such a measure does not
// take the unit. Treating it as water would be wrong for nearly everything.
public final class AmountConverter {

    private static final BigDecimal MAX_QUANTITY = new BigDecimal("99999");
    private static final BigDecimal MIN_WEIGHT_OR_VOLUME = new BigDecimal("0.1");
    // Lower, because a teaspoon of a one-cup serving is only 0.021 of it.
    private static final BigDecimal MIN_SERVINGS = new BigDecimal("0.01");
    private static final BigDecimal MAX_BASIS_AMOUNT = new BigDecimal("100000");

    private AmountConverter() {
    }

    // unitLabel names the measure and is read only for MEASURE. Every refusal is an
    // InvalidAmountException, which the API answers as 400 under the field.
    public static BigDecimal toBasisAmount(FoodFacts food, BigDecimal quantity, FoodUnit unit, String unitLabel) {
        if (quantity == null || quantity.signum() <= 0 || quantity.compareTo(MAX_QUANTITY) > 0) {
            throw new InvalidAmountException("quantity", "Quantity must be above 0 and at most 99999");
        }
        // The column keeps 3 places, so a longer number would not be the one stored. This also
        // stops a number like 1E-100000000, which takes minutes to round.
        if (quantity.stripTrailingZeros().scale() > Nutrients.SCALE) {
            throw new InvalidAmountException("quantity", "Quantity can have at most 3 decimal places");
        }
        if (unit == null) {
            throw new InvalidAmountException("unit", "Unit is required");
        }

        BigDecimal amount = unit == FoodUnit.MEASURE
                ? quantity.multiply(measureNamed(food, unitLabel).basisAmount())
                : inUnit(food, quantity, unit);

        return requireBasisAmount(food.basis(), amount);
    }

    // Rounds an amount to what is stored and refuses one outside the limits. For a caller
    // that works out a new amount without the food, by scaling a stored one.
    public static BigDecimal requireBasisAmount(Basis basis, BigDecimal amount) {
        // Checked after rounding, because the rounded number is the one that is stored.
        BigDecimal rounded = amount.setScale(Nutrients.SCALE, RoundingMode.HALF_UP);
        if (rounded.compareTo(basis == Basis.SERVING ? MIN_SERVINGS : MIN_WEIGHT_OR_VOLUME) < 0) {
            throw new InvalidAmountException("quantity", "That amount is too small");
        }
        if (rounded.compareTo(MAX_BASIS_AMOUNT) > 0) {
            throw new InvalidAmountException("quantity", "That amount is too large");
        }
        return rounded;
    }

    // The units this food can be entered in. Everything else is refused above.
    public static List<FoodUnit> unitsFor(FoodFacts food) {
        return Arrays.stream(FoodUnit.values()).filter(unit -> takes(food, unit)).toList();
    }

    private static boolean takes(FoodFacts food, FoodUnit unit) {
        if (unit == FoodUnit.MEASURE) {
            return !food.measures().isEmpty();
        }
        return unit.basis() != null
                && (unit.basis() == food.basis() || bridgeTo(food, unit).isPresent());
    }

    private static BigDecimal inUnit(FoodFacts food, BigDecimal quantity, FoodUnit unit) {
        if (!takes(food, unit)) {
            throw new InvalidAmountException("unit", "This food cannot be entered in " + unit);
        }
        BigDecimal size = quantity.multiply(unit.size());
        if (unit.basis() == food.basis()) {
            return size;
        }
        Measure bridge = bridgeTo(food, unit).orElseThrow();
        // Divided last, so that a third of a cup does not lose anything on the way.
        return size.multiply(bridge.basisAmount())
                .divide(bridge.unit().size().multiply(bridge.unitQuantity()), 10, RoundingMode.HALF_UP);
    }

    // The measure that ties a unit to the basis of the food. One in the same unit comes
    // first: a cup the source weighed is better than a cup worked out from a spoon.
    private static Optional<Measure> bridgeTo(FoodFacts food, FoodUnit unit) {
        return food.measures().stream()
                .filter(measure -> measure.unit() == unit)
                .findFirst()
                .or(() -> food.measures().stream()
                        .filter(measure -> measure.unit().basis() == unit.basis())
                        .findFirst());
    }

    private static Measure measureNamed(FoodFacts food, String label) {
        return food.measures().stream()
                .filter(measure -> measure.label().equals(label))
                .findFirst()
                .orElseThrow(() -> new InvalidAmountException("unitLabel", "This food does not have that measure"));
    }
}

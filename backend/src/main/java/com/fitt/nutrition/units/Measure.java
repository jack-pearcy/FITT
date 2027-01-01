package com.fitt.nutrition.units;

import java.math.BigDecimal;

// A measure the food itself comes with: "1 large" is 50 g, "1 cup, sliced" is 110 g.
// basisAmount is what the whole label comes to, in the basis of the food.
// unit and unitQuantity say the same in a unit FITT knows (CUP, 1), which is what lets
// other units of that kind be worked out. A label with no such unit is a MEASURE.
public record Measure(String label, FoodUnit unit, BigDecimal unitQuantity, BigDecimal basisAmount) {

    public Measure {
        if (label == null || label.isBlank()) {
            throw new IllegalArgumentException("A measure needs a label");
        }
        if (basisAmount == null || basisAmount.signum() <= 0) {
            throw new IllegalArgumentException("A measure needs an amount above 0");
        }
        if (unit == null) {
            unit = FoodUnit.MEASURE;
        }
        if (unit.basis() != null && (unitQuantity == null || unitQuantity.signum() <= 0)) {
            throw new IllegalArgumentException("A measure in a unit needs a quantity above 0");
        }
    }
}

package com.fitt.nutrition.units;

import java.math.BigDecimal;

// The units an amount of food can be typed in. Cups and spoons are the sizes US food
// labels use (21 CFR 101.9(b)(5)(viii)), not the slightly smaller kitchen ones.
public enum FoodUnit {
    G(Basis.G, "1"),
    KG(Basis.G, "1000"),
    OZ(Basis.G, "28.349523125"),
    LB(Basis.G, "453.59237"),
    ML(Basis.ML, "1"),
    L(Basis.ML, "1000"),
    TSP(Basis.ML, "5"),
    TBSP(Basis.ML, "15"),
    FL_OZ(Basis.ML, "30"),
    CUP(Basis.ML, "240"),
    // One of the food's own measures, named by its label ("1 large").
    MEASURE(null, null),
    SERVING(Basis.SERVING, "1"),
    // Calories typed without a food. Never an amount of a food.
    KCAL(null, null);

    private final Basis basis;
    private final BigDecimal size;

    FoodUnit(Basis basis, String size) {
        this.basis = basis;
        this.size = size == null ? null : new BigDecimal(size);
    }

    // What this unit counts: grams, milliliters or servings. Null for MEASURE and KCAL.
    Basis basis() {
        return basis;
    }

    // How many grams, milliliters or servings one of this unit is.
    BigDecimal size() {
        return size;
    }
}

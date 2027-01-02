package com.fitt.nutrition.units;

import jakarta.persistence.Column;
import jakarta.persistence.Embeddable;

import java.math.BigDecimal;

// The eight nutrient columns, the same in every table that stores food numbers.
// Only calories are required, the rest stay null when the source did not say.
@Embeddable
public class NutrientValues {

    @Column(name = "kcal", nullable = false, precision = 9, scale = 3)
    private BigDecimal kcal;

    @Column(name = "protein_g", precision = 9, scale = 3)
    private BigDecimal proteinG;

    @Column(name = "carbs_g", precision = 9, scale = 3)
    private BigDecimal carbsG;

    @Column(name = "fat_g", precision = 9, scale = 3)
    private BigDecimal fatG;

    @Column(name = "fiber_g", precision = 9, scale = 3)
    private BigDecimal fiberG;

    @Column(name = "sugar_g", precision = 9, scale = 3)
    private BigDecimal sugarG;

    @Column(name = "saturated_fat_g", precision = 9, scale = 3)
    private BigDecimal saturatedFatG;

    @Column(name = "sodium_mg", precision = 9, scale = 3)
    private BigDecimal sodiumMg;

    protected NutrientValues() {
    }

    public static NutrientValues of(Nutrients nutrients) {
        NutrientValues values = new NutrientValues();
        values.kcal = nutrients.kcal();
        values.proteinG = nutrients.proteinG();
        values.carbsG = nutrients.carbsG();
        values.fatG = nutrients.fatG();
        values.fiberG = nutrients.fiberG();
        values.sugarG = nutrients.sugarG();
        values.saturatedFatG = nutrients.saturatedFatG();
        values.sodiumMg = nutrients.sodiumMg();
        return values;
    }

    public Nutrients toNutrients() {
        return new Nutrients(kcal, proteinG, carbsG, fatG, fiberG, sugarG, saturatedFatG, sodiumMg);
    }
}

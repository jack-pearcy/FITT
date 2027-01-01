package com.fitt.nutrition.units;

import java.math.BigDecimal;
import java.util.List;
import java.util.function.Function;

// A sum of entries that also says how many of them had each number. With known.fiberG 3
// and count 5, an app can show the fiber and say that 2 of 5 foods do not give it.
// The sum of no entries is zero. A number that no entry has is null.
public record NutrientTotals(int count, Nutrients nutrients, Known known) {

    public record Known(int kcal, int proteinG, int carbsG, int fatG,
                        int fiberG, int sugarG, int saturatedFatG, int sodiumMg) {
    }

    private static final BigDecimal ZERO = BigDecimal.ZERO.setScale(Nutrients.SCALE);
    private static final Nutrients NOTHING =
            new Nutrients(ZERO, ZERO, ZERO, ZERO, ZERO, ZERO, ZERO, ZERO);

    public static NutrientTotals of(List<Nutrients> entries) {
        return new NutrientTotals(
                entries.size(),
                entries.stream().reduce(Nutrients::plus).orElse(NOTHING),
                new Known(
                        known(entries, Nutrients::kcal),
                        known(entries, Nutrients::proteinG),
                        known(entries, Nutrients::carbsG),
                        known(entries, Nutrients::fatG),
                        known(entries, Nutrients::fiberG),
                        known(entries, Nutrients::sugarG),
                        known(entries, Nutrients::saturatedFatG),
                        known(entries, Nutrients::sodiumMg)));
    }

    private static int known(List<Nutrients> entries, Function<Nutrients, BigDecimal> number) {
        return (int) entries.stream().filter(entry -> number.apply(entry) != null).count();
    }
}
